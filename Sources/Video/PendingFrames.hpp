#pragma once

#ifdef __cplusplus
#include <CoreVideo/CoreVideo.h>

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <utility>

#include "Owned.hpp"
#include "PresentTiming.hpp"

namespace video {

using PixelBuffer = Owned<CVPixelBufferRef>;

class PendingFrames {
 public:
  enum class Offer : std::uint8_t {
    queued,
    generated_refused,
    generated_replaced,
    decoded_replaced,
  };

  /// A frame taken for presentation, with when it reached the surface.
  struct Taken {
    PixelBuffer surface;
    double offered{};
    /// When the decoded frames whose motion this is the first to show
    /// reached the player, or empty for the frames after them.
    MotionMarks motion{};
    bool generated{};
    /// Whether it repeats the picture last shown, so it shows nothing new.
    bool repeated{};
    /// Older frames left unshown to take it, after a long wait.
    std::size_t skipped{};
  };

  /// Sets how many frames may wait, from two up to five. Two keep on-arrival
  /// and paced presentation at their latency. While frames are generated, the
  /// frames generated before a decoded one arrive with it, so room for them and
  /// one more keeps any from being dropped before the refreshes show them.
  /// Shrinking drops the oldest frames beyond the new limit.
  void set_capacity(std::size_t capacity) noexcept {
    capacity_ = std::clamp<std::size_t>(capacity, 2, frames_.size());
    overfull_ = 0;
    while (count_ > capacity_) {
      remove(0);
    }
  }

  /// Sets whether frames are paced to refresh ticks. Only then does a frame
  /// left waiting hold back every frame after it, so only then do the oldest
  /// waiting frames give way; frames shown on arrival are all kept.
  void set_paced(bool paced) noexcept {
    paced_ = paced;
    overfull_ = 0;
  }

  /// Queues a frame. A repeated one is a decoded picture repeating the one
  /// before it.
  auto offer(PixelBuffer surface, bool generated, double offered = 0,
             double motion = 0, bool repeated = false) noexcept -> Offer {
    auto outcome = Offer::queued;
    if (count_ == capacity_) {
      std::size_t drop = count_;
      for (std::size_t index = 0; index < count_; ++index) {
        if (frames_[index].generated) {
          drop = index;
          break;
        }
      }
      if (drop == count_) {
        if (generated) {
          // The motion it was the first to show is first shown by the next
          carried_motion_.add(motion);
          return Offer::generated_refused;
        }
        drop = 0;
      }
      outcome = frames_[drop].generated ? Offer::generated_replaced
                                        : Offer::decoded_replaced;
      remove(drop);
    }
    MotionMarks marks = carried_motion_;
    marks.add(motion);
    carried_motion_ = {};
    // After a new picture that was never shown, this one is the first to show
    // it, so it is new too
    const bool shows_nothing_new = repeated && !carried_change_;
    carried_change_ = false;
    frames_[count_] =
        Frame{std::move(surface), generated, offered, marks, shows_nothing_new};
    ++count_;
    if (!generated && outcome == Offer::queued) {
      outcome = catch_up(offered);
    }
    return outcome;
  }

  /// Takes the oldest waiting frame. Outside paced presentation, once the
  /// oldest has waited longer than stale_after at `now`, as when no drawable
  /// came while the window moved between spaces, the newest is taken and the
  /// older ones are left unshown, so the picture catches up at once.
  auto take(double now = 0) noexcept -> std::optional<Taken> {
    if (count_ == 0) {
      return std::nullopt;
    }
    std::size_t skipped = 0;
    if (!paced_ && now > 0 && count_ > 1 &&
        now - frames_[0].offered > stale_after) {
      skipped = count_ - 1;
      while (count_ > 1) {
        remove(0);
      }
    }
    Taken taken{
        std::move(frames_[0].surface), frames_[0].offered,  frames_[0].motion,
        frames_[0].generated,          frames_[0].repeated, skipped};
    // Shown, so neither its motion nor its picture is passed on
    frames_[0].motion = {};
    frames_[0].repeated = true;
    remove(0);
    return taken;
  }

  /// Passes on the motion a taken frame was the first to show, and whether it
  /// showed a new picture, when it was never shown: to the frame waiting next,
  /// or the next frame offered.
  void carry(const MotionMarks& motion, bool repeated = true) noexcept {
    if (count_ > 0) {
      frames_[0].motion.add(motion);
      frames_[0].repeated = frames_[0].repeated && repeated;
      return;
    }
    carried_motion_.add(motion);
    carried_change_ = carried_change_ || !repeated;
  }

  void clear() noexcept {
    frames_ = {};
    count_ = 0;
    carried_motion_ = {};
    carried_change_ = false;
    overfull_ = 0;
  }

  auto empty() const noexcept -> bool { return count_ == 0; }

 private:
  struct Frame {
    PixelBuffer surface;
    bool generated{};
    double offered{};
    MotionMarks motion{};
    bool repeated{};
  };

  /// How long the oldest frame shown on arrival may have waited before the
  /// newest is taken in its place, in seconds: longer than frames bunched by
  /// the network wait, as long as a few frames of a 60 fps stream.
  static constexpr double stale_after = 0.05;

  /// How long every decoded frame must find a frame more waiting before the
  /// oldest are dropped, in seconds.
  static constexpr double catch_up_after = 0.25;

  /// While frames are generated, a decoded frame arrives with the frames
  /// generated before it, as many as the refreshes until the next one show.
  /// One frame more left waiting, as after a missed refresh, would stay and
  /// hold back every frame after it, so once every decoded frame for a
  /// quarter of a second has found one, the oldest waiting frames are
  /// dropped. Frames bunched by the network leave one only for a moment,
  /// and are kept. Without generated frames the burst is the decoded frame
  /// alone: paced at the stream's rate, one frame left waiting would add a
  /// frame's time to every frame after it.
  auto catch_up(double offered) noexcept -> Offer {
    const std::size_t burst = capacity_ - 1;
    if (!paced_ || count_ <= burst) {
      overfull_ = 0;
      return Offer::queued;
    }
    if (overfull_ == 0) {
      overfull_ = 1;
      overfull_since_ = offered;
      return Offer::queued;
    }
    if (offered - overfull_since_ < catch_up_after) {
      return Offer::queued;
    }
    overfull_ = 0;
    const auto outcome = frames_[0].generated ? Offer::generated_replaced
                                              : Offer::decoded_replaced;
    while (count_ > burst) {
      remove(0);
    }
    return outcome;
  }

  /// Removes a frame without showing it. The motion it was the first to show,
  /// and a new picture it held, pass to the frame after it, or to the next
  /// frame offered.
  void remove(std::size_t index) noexcept {
    if (index + 1 < count_) {
      frames_[index + 1].motion.add(frames_[index].motion);
      frames_[index + 1].repeated =
          frames_[index + 1].repeated && frames_[index].repeated;
    } else {
      carried_motion_.add(frames_[index].motion);
      carried_change_ = carried_change_ || !frames_[index].repeated;
    }
    for (std::size_t next = index; next + 1 < count_; ++next) {
      frames_[next] = std::move(frames_[next + 1]);
    }
    frames_[count_ - 1] = Frame{};
    --count_;
  }

  std::array<Frame, 5> frames_{};
  std::size_t capacity_{2};
  std::size_t count_{};
  std::size_t overfull_{};
  bool paced_{};
  MotionMarks carried_motion_{};
  /// Whether a new picture was left unshown since the last frame offered.
  bool carried_change_{};
  double overfull_since_{};
};

}  // namespace video

#endif
