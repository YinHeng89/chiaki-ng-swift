#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, CNToneMapSource) {
  CNToneMapSourceNone,
  CNToneMapSourceStream,
  CNToneMapSourceDefault,
};

typedef struct {
  NSUInteger submitted;
  NSUInteger completed;
  NSUInteger rejected;
  NSUInteger noDrawable;
  NSUInteger generatedDrops;
  NSUInteger replacedFrames;
  NSUInteger idleTicks;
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
