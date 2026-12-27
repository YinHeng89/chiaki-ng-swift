#pragma once

#ifdef __cplusplus
#include <algorithm>
#include <bit>
#include <cstddef>
#include <cstdint>

namespace video {

struct LightSample {
  std::uint32_t peak;
  std::uint32_t total;
  std::uint32_t samples;
  std::uint32_t above;
  std::uint32_t marker;
  std::uint32_t nearWhite;
  /// The peak tone mapping follows, as a float's bits: in BT.709, from codes in
  /// their nominal range, reached by at least two samples of a group.
  std::uint32_t tonePeak;
  /// What the picture sends to the screen, analysis colours aside, as floats'
  /// bits where 1 is SDR white: the brightest channel, and the luminance at the
  /// brightness marker.
  std::uint32_t outputPeak;
  std::uint32_t outputMarker;
};

class LightLevelWindow {
 public:
  void reset(double now) noexcept {
    *this = LightLevelWindow{};
    started_ = now;
  }

  /// Notes a frame's light levels, with the headroom tone mapping filled for
  /// it.
  void note(const LightSample& sample, double headroom) noexcept {
    if (sample.samples == 0) {
      return;
    }
    const auto samples = static_cast<double>(sample.samples);
    peak_ = std::bit_cast<float>(sample.peak);
    average_ = sample.total / samples;
    above_ = sample.above * 100.0 / samples;
    maxCLL_ = std::max(maxCLL_, peak_);
    maxFALL_ = std::max(maxFALL_, average_);
    sessionAbove_ = std::max(sessionAbove_, above_);
    sessionNearWhite_ =
        std::max(sessionNearWhite_, sample.nearWhite * 100.0 / samples);
    marker_ = std::bit_cast<float>(sample.marker);
    outputPeak_ = std::bit_cast<float>(sample.outputPeak);
    outputShare_ = headroom > 0 ? outputPeak_ / headroom * 100 : 0;
    // The highest output with its own frame's share, so the two read as one
    if (outputPeak_ > maxOutput_) {
      maxOutput_ = outputPeak_;
      maxOutputShare_ = outputShare_;
    }
    outputMarker_ = std::bit_cast<float>(sample.outputMarker);
    ++measurements_;
  }

  auto measurements() const noexcept -> std::size_t { return measurements_; }
  auto seconds(double now) const noexcept -> double {
    return measurements_ > 0 ? now - started_ : 0;
  }
  auto peak() const noexcept -> double { return peak_; }
  auto average() const noexcept -> double { return average_; }
  auto above() const noexcept -> double { return above_; }
  auto maxCLL() const noexcept -> double { return maxCLL_; }
  auto maxFALL() const noexcept -> double { return maxFALL_; }
  auto sessionAbove() const noexcept -> double { return sessionAbove_; }
  auto sessionNearWhite() const noexcept -> double { return sessionNearWhite_; }
  auto marker() const noexcept -> double { return marker_; }
  /// What the picture sends to the screen, analysis colours aside in the last
  /// measured frame and the window, where 1 is SDR white.
  auto outputPeak() const noexcept -> double { return outputPeak_; }
  auto maxOutput() const noexcept -> double { return maxOutput_; }
  auto outputMarker() const noexcept -> double { return outputMarker_; }
  /// The output peak of the last measured frame and of the highest one, each as
  /// a share of the headroom of its frame, in percent.
  auto outputShare() const noexcept -> double { return outputShare_; }
  auto maxOutputShare() const noexcept -> double { return maxOutputShare_; }

 private:
  double started_{};
  double peak_{};
  double average_{};
  double above_{};
  double maxCLL_{};
  double maxFALL_{};
  double sessionAbove_{};
  double outputPeak_{};
  double maxOutput_{};
  double outputMarker_{};
  double outputShare_{};
  double maxOutputShare_{};
  double sessionNearWhite_{};
  double marker_{};
  std::size_t measurements_{};
};

}  // namespace video

#endif
