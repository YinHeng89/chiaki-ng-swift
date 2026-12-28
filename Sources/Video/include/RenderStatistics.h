#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, CNToneMapSource) {
  CNToneMapSourceNone,
  CNToneMapSourceStream,
  CNToneMapSourceDefault,
  /// The brightest the stream measured so far, above the assumed peak, as it sends no HDR metadata.
  CNToneMapSourceMeasured,
};

typedef struct {
  NSUInteger submitted;
  NSUInteger completed;
  NSUInteger rejected;
  NSUInteger noDrawable;
  NSUInteger generatedDrops;
  NSUInteger replacedFrames;
  NSUInteger idleTicks;
  /// Refresh ticks the display link delivered, apart from the first after it stopped.
  NSUInteger refreshTicks;
  /// The time those ticks spanned, in microseconds, leaving out gaps while the link was stopped.
  NSUInteger refreshTickMicroseconds;
  /// The rate asked for at each of those ticks times its gap in microseconds, summed.
  NSUInteger requestedTickRates;
  NSUInteger deadlineMisses;
  NSInteger gpuError;
  BOOL spatialUpscaling;
  BOOL advancedSpatial;
  BOOL advancedBudgetFallback;
  NSUInteger sourceWidth;
  NSUInteger sourceHeight;
  NSUInteger outputWidth;
  NSUInteger outputHeight;
  BOOL tenBit;
  BOOL pq;
  BOOL bt2020;
  BOOL layerHDR;
  CNToneMapSource toneMapSource;
  double contentPeakNits;
  /// HDR metadata found in the stream: 1 its mastering display, 2 its content light level, as SEI
  /// messages; 4 when the decoder attached it to the frames itself.
  NSUInteger streamHDRMetadata;
  /// The types of the SEI messages the stream carried before its pictures, as bits.
  uint64_t seiTypes[4];
  double referenceWhiteNits;
  double gpuMilliseconds;
  NSInteger presentationFrameRate;
  /// The CNPresentationMode frames are shown with.
  NSInteger presentationMode;
  NSInteger diagnosticMode;
  double width;
  double height;
  BOOL attached;
  NSInteger displayMaximumFPS;
  double displayMaximumEDR;
  double displayPotentialEDR;
  NSUInteger lightMeasurements;
  double lightSeconds;
  double lightPeakNits;
  double lightAverageNits;
  double lightAbovePercent;
  double maxCLL;
  double maxFALL;
  double sessionAbovePercent;
  double sessionNearWhitePercent;
  /// What the picture sends to the screen, analysis colours aside, where 1 is SDR white: the
  /// brightest channel of the last measured frame and of the window, and the luminance at the
  /// brightness marker.
  double outputPeak;
  double maxOutput;
  double markerOutput;
  /// The output peaks of the last measured frame and the window as a share of the headroom tone
  /// mapping filled for them, in percent.
  double outputShare;
  double maxOutputShare;
  /// The headroom tone mapping fills, where 1 is SDR white: all the screen shows now, or what a
  /// reference display reproduces.
  double toneMapHeadroom;
  double markerNits;
  BOOL markerFollowsPointer;
  BOOL markerVisible;
  uint64_t presentTimingSequence;
  double presentMeanMilliseconds;
  double presentP95Milliseconds;
  double presentBestMilliseconds;
  NSUInteger presentIntervals8;
  NSUInteger presentIntervals17;
  NSUInteger presentIntervals25;
  NSUInteger presentIntervals33;
  /// Shown pictures left out of the intervals for repeating the one before.
  NSUInteger presentRepeats;
  /// The shortest step between frames reaching the screen, which with V-Sync is how often the
  /// screen refreshed at most; 0 when none, or without V-Sync, where it says nothing of the
  /// refreshes.
  double presentShortestStepMilliseconds;
  double presentQueuedMilliseconds;
  double presentDispatchMilliseconds;
  double presentGPUWaitMilliseconds;
  double presentGPUMilliseconds;
  double presentToScreenMilliseconds;
  double presentTargetMilliseconds;
  double presentMotionMeanMilliseconds;
  double presentMotionP95Milliseconds;
  /// Whether the statistics show over the picture rather than drawn into it, which makes the system
  /// composite every frame.
  BOOL statisticsOverPicture;
  /// Whether the picture shows in a window rather than full screen on a Mac, which also makes the
  /// system composite every frame.
  BOOL windowed;
} CNSurfaceStatistics;
