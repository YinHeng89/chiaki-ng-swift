#ifndef CHIAKI_VIDEO_PRESENT_TIMING_HPP
#define CHIAKI_VIDEO_PRESENT_TIMING_HPP

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>

namespace video {

/// When the decoded frames whose motion a frame is the first to show reached
/// the player, in CACurrentMediaTime seconds. A frame usually shows its own
/// decoded frame's motion first; one that follows frames that were never shown
/// also shows theirs first, and each mark is a sample.
struct MotionMarks {
  /// More than a burst of frames held back by the network ever drops in a row;
  /// past it the newest marks are kept, which only leaves out the oldest.
  static constexpr std::size_t capacity = 8;

  std::array<double, capacity> marks{};
  std::size_t count{};

  auto empty() const noexcept -> bool { return count == 0; }
  auto begin() const noexcept { return marks.begin(); }
  auto end() const noexcept { return marks.begin() + count; }

  void add(double mark) noexcept {
    if (mark <= 0) return;
    if (count < capacity) {
      marks[count++] = mark;
      return;
    }
    // Full: the oldest gives way
    auto oldest = std::min_element(marks.begin(), marks.end());
    if (*oldest < mark) *oldest = mark;
  }

  void add(const MotionMarks& other) noexcept {
    for (const double mark : other) add(mark);
  }
};

/// When one frame passed each step from reaching the surface to the screen,
/// in CACurrentMediaTime seconds; a step that did not happen stays 0.
struct FrameStages {
  double offered{};
  /// When the decoded frames whose motion this frame is the first to show
  /// reached the player, before any frames were generated from them; empty
  /// for the frames after them.
  MotionMarks motion{};
  /// Whether the frame was generated.
  bool generated{};
  /// Whether it is a decoded picture repeating the one before, as every second
  /// one does when a 60 fps stream carries a 30 fps game.
  bool repeated{};
  /// The order the frame was drawn in, counted from 1.
  std::uint64_t rendered{};
  /// The display tick that took the frame.
  double ticked{};
  /// When the tick asked the frame to be on screen.
  double target{};
  /// When drawing started on the render queue.
  double started{};
  double committed{};
  double gpu_start{};
  double gpu_end{};
  double presented{};
};

/// How long decoded frames took to reach the screen over one run of
/// PresentTiming::window presented frames, and how far apart they landed.
struct PresentTimingSummary {
  /// Counts up with each finished run; 0 until the first one.
  std::uint64_t sequence{};
  double mean_ms{};
  double p95_ms{};
  double best_ms{};
  /// Gaps between presentations near 8, 17, 25 and 33 or more ms, between
  /// frames showing a new picture: a decoded frame that repeats the one before
  /// is left out, outside frame generation.
  std::array<std::uint32_t, 4> intervals{};
  /// Shown frames left out of the intervals for repeating the one before.
  std::uint32_t repeats{};
  /// The shortest step between any two frames reaching the screen one after
  /// the other, repeats included: with V-Sync, frames land on refreshes, so
  /// this is how often the screen refreshed at most, or a multiple of it when
  /// frames never came faster than every second refresh. 0 when none.
  double shortest_step_ms{};
  /// Mean milliseconds spent queued, waiting for the render queue, waiting for
  /// the GPU, on the GPU, and from the GPU finishing to the screen; then the
  /// mean distance from the tick to its target time.
  std::array<double, 6> stages_ms{};
  /// From a decoded frame reaching the player to the first frame showing its
  /// motion on screen: a generated frame while frames are generated, the frame
  /// itself otherwise. 0 when none was measured.
  double motion_mean_ms{};
  double motion_p95_ms{};
};

/// Measures the time from a decoded frame reaching the surface to the
/// drawable's presented time, and the steps in between, summarised every
/// PresentTiming::window frames.
class PresentTiming {
 public:
  static constexpr std::size_t window = 300;
  /// Frames held from one window to the next, more than are reported out of
  /// order.
  static constexpr std::size_t held = 4;

  /// Records one frame's steps. A frame with no offered or presented time,
  /// such as one that was never shown, is ignored.
  /// A first-motion sample, in seconds, for a frame whose own stages were
  /// already noted. One longer than a second spans a pause, not a delay, and
  /// is left out.
  void note_motion(double seconds) noexcept {
    if (seconds < 0 || seconds > 1 || motion_count_ >= motion_.size()) return;
    motion_[motion_count_++] = seconds * 1000;
  }

  void note(const FrameStages& frame) noexcept {
    const double offered = frame.offered;
    const double presented = frame.presented;
    if (offered <= 0 || presented <= 0 || presented < offered) return;
    for (const double mark : frame.motion) note_motion(presented - mark);
    const auto span = [](double from, double to) {
      return from > 0 && to >= from ? (to - from) * 1000 : 0.0;
    };
    stage_totals_[0] += span(offered, frame.ticked);
    stage_totals_[1] += span(frame.ticked, frame.started);
    stage_totals_[2] += span(frame.committed, frame.gpu_start);
    stage_totals_[3] += span(frame.gpu_start, frame.gpu_end);
    stage_totals_[4] += span(frame.gpu_end, presented);
    stage_totals_[5] += span(frame.ticked, frame.target);
    // The gaps are worked out once the window is full, in the order frames
    // reached the screen, as frames can be reported out of order
    bool repeated = frame.repeated;
    for (auto& marked : marked_new_) {
      if (frame.rendered != 0 && marked == frame.rendered) {
        repeated = false;
        marked = 0;
      }
    }
    shown_[shown_count_++] =
        Shown{frame.rendered, presented, repeated, frame.generated};
    samples_[count_++] = (presented - offered) * 1000;
    if (count_ == window) summarise();
  }

  /// Marks a frame as showing a new picture, when the drawable before it that
  /// held one turns out to have been dropped: one noted already, or else the
  /// next noted with that number. A frame whose gaps were counted already is
  /// left as it was.
  void mark_new(std::uint64_t rendered) noexcept {
    if (rendered == 0) return;
    for (std::size_t i = 0; i < shown_count_; ++i) {
      if (shown_[i].rendered == rendered) {
        shown_[i].repeated = false;
        return;
      }
    }
    marked_new_[marked_next_++ % marked_new_.size()] = rendered;
  }

  /// Forgets the run in progress, as when a stream starts again.
  void reset() noexcept {
    count_ = 0;
    shown_count_ = 0;
    marked_new_ = {};
    last_presented_ = 0;
    last_shown_ = 0;
    last_generated_ = 0;
    stage_totals_ = {};
    motion_count_ = 0;
  }

  /// The last finished run.
  auto summary() const noexcept -> PresentTimingSummary { return summary_; }

 private:
  /// Counts the gaps between frames in the order they reached the screen. A
  /// repeated picture lands soon after the one it repeats and is followed by a
  /// long gap, which would make evenly shown pictures look uneven, so the gaps
  /// are between new pictures. While frames are generated every shown frame
  /// counts, as their pacing is what the gaps show.
  /// The last frames to reach the screen are held for the next window, with
  /// which they are sorted, so a frame reported after them is still counted
  /// in its place.
  void count_gaps() noexcept {
    std::sort(shown_.begin(), shown_.begin() + shown_count_,
              [](const Shown& a, const Shown& b) {
                return a.presented < b.presented;
              });
    const std::size_t counted = shown_count_ > held ? shown_count_ - held : 0;
    std::array<std::uint32_t, 4> intervals{};
    std::uint32_t repeats = 0;
    double shortest_step = 0;
    for (std::size_t i = 0; i < counted; ++i) {
      const Shown& frame = shown_[i];
      if (last_shown_ > 0 && frame.presented > last_shown_) {
        const double step_ms = (frame.presented - last_shown_) * 1000;
        if (step_ms >= shortest_step_floor_ms &&
            (shortest_step == 0 || step_ms < shortest_step)) {
          shortest_step = step_ms;
        }
      }
      last_shown_ = std::max(last_shown_, frame.presented);
      if (frame.generated)
        last_generated_ = std::max(last_generated_, frame.presented);
      const bool generating =
          last_generated_ > 0 &&
          frame.presented - last_generated_ < generating_within;
      if (frame.repeated && !generating) {
        ++repeats;
        continue;
      }
      if (last_presented_ > 0 && frame.presented > last_presented_) {
        const double gap_ms = (frame.presented - last_presented_) * 1000;
        const std::size_t bucket = gap_ms < 12.5   ? 0
                                   : gap_ms < 20.8 ? 1
                                   : gap_ms < 29.2 ? 2
                                                   : 3;
        ++intervals[bucket];
      }
      last_presented_ = std::max(last_presented_, frame.presented);
    }
    summary_.intervals = intervals;
    summary_.repeats = repeats;
    summary_.shortest_step_ms = shortest_step;
    std::move(shown_.begin() + counted, shown_.begin() + shown_count_,
              shown_.begin());
    shown_count_ -= counted;
  }

  void summarise() noexcept {
    count_gaps();
    double total = 0;
    for (std::size_t i = 0; i < count_; ++i) total += samples_[i];
    std::sort(samples_.begin(), samples_.begin() + count_);
    summary_.sequence += 1;
    summary_.mean_ms = total / static_cast<double>(count_);
    summary_.p95_ms = samples_[(count_ * 95) / 100];
    summary_.best_ms = samples_[0];
    for (std::size_t i = 0; i < stage_totals_.size(); ++i)
      summary_.stages_ms[i] = stage_totals_[i] / static_cast<double>(count_);
    summary_.motion_mean_ms = 0;
    summary_.motion_p95_ms = 0;
    if (motion_count_ > 0) {
      double motion_total = 0;
      for (std::size_t i = 0; i < motion_count_; ++i)
        motion_total += motion_[i];
      std::sort(motion_.begin(), motion_.begin() + motion_count_);
      summary_.motion_mean_ms =
          motion_total / static_cast<double>(motion_count_);
      summary_.motion_p95_ms = motion_[(motion_count_ * 95) / 100];
    }
    motion_count_ = 0;
    count_ = 0;
    stage_totals_ = {};
  }

  std::array<double, window> samples_{};
  std::size_t count_{};
  /// How soon after a generated frame a frame still counts as shown while
  /// frames are generated, in seconds.
  static constexpr double generating_within = 0.5;

  /// A frame shown in the window in progress.
  struct Shown {
    std::uint64_t rendered{};
    double presented{};
    bool repeated{};
    bool generated{};
  };

  std::array<Shown, window + held> shown_{};
  std::size_t shown_count_{};
  /// Frames marked new before they were noted; 0 for none.
  std::array<std::uint64_t, 8> marked_new_{};
  std::size_t marked_next_{};
  /// When the last new picture and the last generated frame counted reached
  /// the screen, carried from one window to the next.
  double last_presented_{};
  /// When the last frame counted reached the screen, repeat or not.
  double last_shown_{};
  double last_generated_{};
  /// Steps shorter than this are frames reported at the same refresh, not a
  /// refresh apart, in milliseconds.
  static constexpr double shortest_step_floor_ms = 1;
  std::array<double, 6> stage_totals_{};
  // One per decoded frame, and a window counts presented frames, of which
  // there are fewer than decoded ones only when frames are dropped
  std::array<double, window * 4> motion_{};
  std::size_t motion_count_{};
  PresentTimingSummary summary_{};
};

}  // namespace video

#endif
