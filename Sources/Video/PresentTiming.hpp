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
  /// Gaps between presentations near 8, 17, 25 and 33 or more ms.
  std::array<std::uint32_t, 4> intervals{};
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
    if (last_presented_ > 0) {
      const double gap_ms = (presented - last_presented_) * 1000;
      const std::size_t bucket = gap_ms < 12.5   ? 0
                                 : gap_ms < 20.8 ? 1
                                 : gap_ms < 29.2 ? 2
                                                 : 3;
      ++intervals_[bucket];
    }
    last_presented_ = presented;
    samples_[count_++] = (presented - offered) * 1000;
    if (count_ == window) summarise();
  }

  /// Forgets the run in progress, as when a stream starts again.
  void reset() noexcept {
    count_ = 0;
    last_presented_ = 0;
    intervals_ = {};
    stage_totals_ = {};
    motion_count_ = 0;
  }

  /// The last finished run.
  auto summary() const noexcept -> PresentTimingSummary { return summary_; }

 private:
  void summarise() noexcept {
    double total = 0;
    for (std::size_t i = 0; i < count_; ++i) total += samples_[i];
    std::sort(samples_.begin(), samples_.begin() + count_);
    summary_.sequence += 1;
    summary_.mean_ms = total / static_cast<double>(count_);
    summary_.p95_ms = samples_[(count_ * 95) / 100];
    summary_.best_ms = samples_[0];
    summary_.intervals = intervals_;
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
    intervals_ = {};
    stage_totals_ = {};
  }

  std::array<double, window> samples_{};
  std::size_t count_{};
  double last_presented_{};
  std::array<std::uint32_t, 4> intervals_{};
  std::array<double, 6> stage_totals_{};
  // One per decoded frame, and a window counts presented frames, of which
  // there are fewer than decoded ones only when frames are dropped
  std::array<double, window * 4> motion_{};
  std::size_t motion_count_{};
  PresentTimingSummary summary_{};
};

}  // namespace video

#endif
