// Checks the frame queue's handling of repeated pictures and of frames left
// waiting too long, and how presentation timing counts the gaps between frames.
#include <cstdio>
#include <cstdlib>

#include "PendingFrames.hpp"
#include "PresentTiming.hpp"

namespace {

int failures = 0;

/// Frames whose gaps the first window counts; the last few wait for the next.
constexpr std::size_t counted =
    video::PresentTiming::window - video::PresentTiming::held;

void expect(bool condition, const char* what) {
  if (!condition) {
    std::fprintf(stderr, "FAIL: %s\n", what);
    ++failures;
  }
}

video::FrameStages shown(double offered, double presented, bool repeated,
                         bool generated = false) {
  video::FrameStages stages;
  stages.offered = offered;
  stages.presented = presented;
  stages.repeated = repeated;
  stages.generated = generated;
  return stages;
}

void repeatedPicturesAreLeftOutOfTheGaps() {
  video::PresentTiming timing;
  // A 30 fps game in a 60 fps stream: a new picture every 33 ms, each
  // followed 6 ms later by its repeat
  double time = 1;
  for (std::size_t index = 0; index < video::PresentTiming::window; ++index) {
    const bool repeated = index % 2 == 1;
    timing.note(shown(time, time + 0.004, repeated));
    time += repeated ? 0.0273 : 0.006;
  }
  const auto summary = timing.summary();
  expect(summary.sequence == 1, "a window of shown frames is summarised");
  expect(summary.repeats == counted / 2,
         "every repeated picture is counted as left out");
  expect(summary.intervals[3] == counted / 2 - 1,
         "new pictures land 33 ms apart");
  expect(summary.intervals[0] == 0, "no 8 ms gaps from the repeats");
}

void theShortestStepShowsHowOftenTheScreenRefreshed() {
  // A 60 fps stream on a 120 Hz screen: frames 17 ms apart, now and then one
  // a refresh early or late
  video::PresentTiming fast;
  for (std::size_t index = 0; index < video::PresentTiming::window; ++index) {
    const double early = index % 10 == 5 ? 1.0 / 120 : 0;
    const double at = 1 + static_cast<double>(index) * 2 / 120 - early;
    fast.note(shown(at - 0.004, at, false));
  }
  const double fast_step = fast.summary().shortest_step_ms;
  expect(fast_step > 8 && fast_step < 9,
         "a frame a refresh early shows the screen refreshing every 8.3 ms");
  // A 30 fps game in a 60 fps stream on a 60 Hz screen: the repeats land a
  // refresh after the pictures they repeat
  video::PresentTiming slow;
  double time = 1;
  for (std::size_t index = 0; index < video::PresentTiming::window; ++index) {
    slow.note(shown(time - 0.004, time, index % 2 == 1));
    time += 1.0 / 60;
  }
  const double slow_step = slow.summary().shortest_step_ms;
  expect(slow_step > 16 && slow_step < 17,
         "repeats count, so a 60 Hz screen shows 16.7 ms steps");
}

void repeatsCountWhileFramesAreGenerated() {
  video::PresentTiming timing;
  double time = 1;
  for (std::size_t index = 0; index < video::PresentTiming::window; ++index) {
    const bool generated = index % 2 == 0;
    timing.note(shown(time, time + 0.004, !generated, generated));
    time += 1.0 / 60;
  }
  const auto summary = timing.summary();
  expect(summary.repeats == 0,
         "while frames are generated no frame is left out");
  expect(summary.intervals[1] == counted - 1,
         "every generated and decoded frame counts, 17 ms apart");
}

void gapsFollowWhenFramesReachedTheScreen() {
  video::PresentTiming timing;
  // Frames 17 ms apart, each pair reported in the wrong order
  for (std::size_t index = 0; index < video::PresentTiming::window;
       index += 2) {
    const double first = 1 + static_cast<double>(index) / 60;
    const double second = first + 1.0 / 60;
    timing.note(shown(second - 0.004, second, false));
    timing.note(shown(first - 0.004, first, false));
  }
  const auto summary = timing.summary();
  expect(summary.intervals[1] == counted - 1,
         "frames reported out of order still land 17 ms apart");
  expect(summary.intervals[0] == 0, "no short gaps from the reporting order");
}

void aRepeatMarkedNewCountsAsNew() {
  video::PresentTiming timing;
  double time = 1;
  for (std::size_t index = 0; index < video::PresentTiming::window; ++index) {
    auto stages = shown(time, time + 0.004, index == 10);
    stages.rendered = index + 1;
    timing.note(stages);
    // The drawable before it held a new picture and was dropped
    if (index == 10) timing.mark_new(index + 1);
    time += 1.0 / 60;
  }
  const auto summary = timing.summary();
  expect(summary.repeats == 0, "a repeat marked new is not left out");
  expect(summary.intervals[1] == counted - 1, "it counts in the gaps");
}

void aRepeatMarkedNewBeforeItIsNotedCountsAsNew() {
  video::PresentTiming timing;
  timing.mark_new(11);
  double time = 1;
  for (std::size_t index = 0; index < video::PresentTiming::window; ++index) {
    auto stages = shown(time, time + 0.004, index == 10);
    stages.rendered = index + 1;
    timing.note(stages);
    time += 1.0 / 60;
  }
  expect(timing.summary().repeats == 0,
         "a mark that comes before the frame is noted still applies");
}

void framesReportedOutOfOrderAcrossWindowsKeepTheirPlace() {
  video::PresentTiming timing;
  double time = 1;
  // Each window's last frame is reported after the next window's first
  for (std::size_t round = 0; round < 3; ++round) {
    for (std::size_t index = 0; index + 1 < video::PresentTiming::window;
         ++index) {
      timing.note(shown(time, time + 0.004, false));
      time += 1.0 / 60;
    }
    const double late = time;
    time += 1.0 / 60;
    timing.note(shown(time, time + 0.004, false));
    timing.note(shown(late, late + 0.004, false));
    time += 1.0 / 60;
  }
  const auto summary = timing.summary();
  expect(summary.intervals[3] == 0, "no long gap where windows meet");
  expect(summary.intervals[0] == 0, "no short gap where windows meet");
}

void aNewPictureLeftUnshownMakesTheNextOneNew() {
  video::PendingFrames frames;
  frames.set_capacity(2);
  frames.offer({}, false, 1.000, 1.000, false);
  frames.offer({}, false, 1.006, 0, true);
  // The queue is full, so the new picture gives way to this repeat's repeat
  frames.offer({}, false, 1.012, 0, true);
  auto first = frames.take();
  expect(first && !first->repeated,
         "a repeat after a dropped new picture shows it, so it is new");
  auto second = frames.take();
  expect(second && second->repeated, "the repeat after it is still a repeat");
}

void unpacedFramesSkipToTheNewestAfterALongWait() {
  video::PendingFrames frames;
  frames.set_capacity(2);
  frames.offer({}, false, 1.000, 1.000, false);
  frames.offer({}, false, 1.016, 1.016, false);
  auto taken = frames.take(1.200);
  expect(taken && taken->skipped == 1, "the older frame is left unshown");
  expect(taken && taken->offered == 1.016, "the newest frame is taken");
  expect(taken && taken->motion.count == 2,
         "the newest carries the motion the older one was first to show");
  expect(frames.empty(), "nothing is left waiting");
}

void bunchedFramesAreAllShown() {
  video::PendingFrames frames;
  frames.set_capacity(2);
  frames.offer({}, false, 1.000, 1.000, false);
  frames.offer({}, false, 1.004, 1.004, false);
  auto taken = frames.take(1.010);
  expect(taken && taken->skipped == 0 && taken->offered == 1.000,
         "frames the network bunched are shown in turn");
}

void pacedFramesNeverSkip() {
  video::PendingFrames frames;
  frames.set_capacity(3);
  frames.set_paced(true);
  frames.offer({}, false, 1.000, 1.000, false);
  frames.offer({}, false, 1.016, 1.016, false);
  auto taken = frames.take(1.200);
  expect(taken && taken->skipped == 0 && taken->offered == 1.000,
         "paced frames are left to the catch-up rule");
}

}  // namespace

int main() {
  repeatedPicturesAreLeftOutOfTheGaps();
  theShortestStepShowsHowOftenTheScreenRefreshed();
  repeatsCountWhileFramesAreGenerated();
  gapsFollowWhenFramesReachedTheScreen();
  aRepeatMarkedNewCountsAsNew();
  aRepeatMarkedNewBeforeItIsNotedCountsAsNew();
  framesReportedOutOfOrderAcrossWindowsKeepTheirPlace();
  aNewPictureLeftUnshownMakesTheNextOneNew();
  unpacedFramesSkipToTheNewestAfterALongWait();
  bunchedFramesAreAllShown();
  pacedFramesNeverSkip();
  if (failures > 0) return EXIT_FAILURE;
  std::puts("PASS pending frames");
  return EXIT_SUCCESS;
}
