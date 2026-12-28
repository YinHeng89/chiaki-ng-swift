#import "FrameInterpolationClient.h"
#import <TargetConditionals.h>
#include <stdatomic.h>

#if TARGET_OS_SIMULATOR

@implementation CNFrameInterpolationClient {
  atomic_bool _enabled;
  atomic_bool _stopped;
  _Atomic NSUInteger _bypassed;
}

- (BOOL)supported {
  return NO;
}

- (void)setSourceFrameRate:(NSInteger)frameRate {
}

- (void)setEnabled:(BOOL)enabled {
  atomic_store_explicit(&_enabled, enabled, memory_order_relaxed);
}

- (void)setFramesBetween:(NSInteger)count {
}

- (void)settle {
}

- (void)setMenuOverPicture:(BOOL)over {
}

- (BOOL)menuOverPicture {
  return NO;
}

- (void)offer:(CVPixelBufferRef)frame handler:(CNInterpolatedFrameHandler)handler {
  if (atomic_load_explicit(&_stopped, memory_order_relaxed)) {
    return;
  }
  atomic_fetch_add_explicit(&_bypassed, 1, memory_order_relaxed);
  handler(frame, NO);
}

- (NSDictionary<NSString *, NSNumber *> *)statistics {
  return @{
    @"supported" : @NO,
    @"enabled" : @(atomic_load_explicit(&_enabled, memory_order_relaxed)),
    @"generated" : @0,
    @"bypassed" : @(atomic_load_explicit(&_bypassed, memory_order_relaxed)),
    @"failures" : @0
  };
}

- (nullable NSString *)problem {
  return nil;
}

- (BOOL)declining {
  return NO;
}

- (NSInteger)stepDown {
  return 0;
}

- (void)setFallbackAvailable:(BOOL)available {
}

- (BOOL)fallbackAvailable {
  return NO;
}

- (void)setStepDown:(NSInteger)stepDown {
}

- (void)stop {
  atomic_store_explicit(&_stopped, true, memory_order_relaxed);
}

@end

#else

#import <CoreMedia/CoreMedia.h>
#import <IOSurface/IOSurfaceRef.h>
#import <QuartzCore/QuartzCore.h>
#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
#else
#import <UIKit/UIKit.h>
#endif
#import <VideoToolbox/VTFrameProcessor.h>
#import <VideoToolbox/VTFrameProcessor_LowLatencyFrameInterpolation.h>
#include <pthread.h>

/// How many frames each check of whether interpolations keep up covers.
static const NSUInteger CNFrameInterpolationCheckFrames = 60;
/// The most frames generated between two decoded ones, as for a 30 fps stream shown at 120.
static const NSUInteger CNMostFramesBetween = 3;
/// How long after the app comes back to the foreground no window is judged: the decoder restarts
/// from a keyframe and the interpolator from a new session, so the first seconds are slower than
/// the device.
static const CFTimeInterval CNFrameInterpolationSettleSeconds = 5;
/// The longest no window is judged while the app is only inactive and its stream still shows.
static const CFTimeInterval CNFrameInterpolationInactiveSeconds = 10;

@implementation CNFrameInterpolationClient {
  dispatch_queue_t _queue;
  VTFrameProcessor *_processor;
  VTLowLatencyFrameInterpolationConfiguration *_configuration;
  CVPixelBufferPoolRef _pool;
  CVPixelBufferRef _previous;
  atomic_bool _enabled;
  BOOL _stopped;
  pthread_mutex_t _deliveryLock;
  // Held while frames are handed on, so a generated frame cannot reach the screen after the
  // decoded frames that follow it; taken before the delivery lock
  pthread_mutex_t _orderLock;
  // Interpolations the interpolator is still working on, which the session outlives
  dispatch_group_t _working;
  pthread_cond_t _delivered;
  NSUInteger _delivering;
  BOOL _busy;
  // The decoded frame being generated from, until it is shown: a newer frame that arrives first
  // shows it before itself, so it is not lost, and only its generated frame is given up
  CVPixelBufferRef _inFlight;
  // A decoded frame that arrived while the interpolator was busy, held until it finishes and then
  // generated from next, so the frame generated before it is not given up; a second early frame
  // gives up instead, so frames are never held longer than one interpolation
  CVPixelBufferRef _held;
  CNInterpolatedFrameHandler _heldHandler;
  /// The newest frame shown straight away while busy, which the next generated frame starts from.
  CVPixelBufferRef _shownWhileBusy;
  BOOL _stopRequested;
  uint64_t _generation;
  int32_t _sourceFrameRate;
  // Frames generated between two decoded ones, from one to three
  NSUInteger _framesBetween;
  int64_t _sequence;
  _Atomic NSUInteger _generated;
  _Atomic NSUInteger _bypassed;
  _Atomic NSUInteger _failures;
  NSString *_problem;
  // The size and pixel format the interpolator turned down, so later frames like it pass straight
  // on
  size_t _declinedWidth;
  size_t _declinedHeight;
  OSType _declinedFormat;
  atomic_bool _declining;
  // The value of `declining` the player last heard
  atomic_bool _reportedDeclining;
  // Frames offered since the last check, and how many of them arrived while the interpolator was
  // still busy, which costs a generated frame
  NSUInteger _recentOffers;
  NSUInteger _recentWaited;
  NSUInteger _strugglingWindows;
  // The last judged windows, newest in the lowest bit, set where interpolations took too long even
  // for one frame between
  uint8_t _lateWindows;
  BOOL _graceWindow;
  // Before this time no window is judged: while the app is in the background, and for a while
  // after it comes back, frames stop and restart with the decoder, so they say nothing about the
  // device
  CFTimeInterval _judgeAfter;
  // Struggling windows in a row that were slow only because the screen dropped generated frames,
  // which names the screen as the reason for a step down
  NSUInteger _screenOnlyWindows;
  NSArray *_activityObservers;
  // On a Mac, the observer of switches of Space, which the workspace's own centre posts
  id<NSObject> _spaceObserver;
  uint64_t _windowProcessed;
  uint64_t _windowMicroseconds;
  // Frames generated, and generated frames the screen dropped, when the window started
  NSUInteger _windowGenerated;
  NSUInteger _windowDrops;
  atomic_int _stepDown;
  atomic_bool _fallbackAvailable;
  // Whether the app's own menu or a panel covers the picture
  atomic_bool _menuOverPicture;
  atomic_uint _framesBetweenNow;
  _Atomic NSUInteger _late;
  // Times frame generation stepped down to fewer frames between or to the stream's rate
  _Atomic NSUInteger _stepDowns;
  // How long interpolations took in all, and how many took longer than a source frame
  _Atomic uint64_t _processedMicroseconds;
  _Atomic NSUInteger _processed;
  _Atomic NSUInteger _slow;
}

- (instancetype)init {
  self = [super init];
  if (!self) {
    return nil;
  }
  _sourceFrameRate = 60;
  _framesBetween = 1;
  atomic_store_explicit(&_framesBetweenNow, 1u, memory_order_relaxed);
  pthread_mutex_init(&_deliveryLock, NULL);
  pthread_mutex_init(&_orderLock, NULL);
  _working = dispatch_group_create();
  pthread_cond_init(&_delivered, NULL);
  // As urgent as decoding: a generated frame that is late is passed on
  dispatch_queue_attr_t urgent =
      dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
  _queue = dispatch_queue_create("io.github.chiaki-ng.frame-interpolation", urgent);
  [self watchActivity];
  return self;
}

/// Holds judging while the app is in the background, as with Control Center or another app over
/// it, and for ``CNFrameInterpolationSettleSeconds`` after it comes back. Only inactive, as under a
/// glance at Control Center or a banner, it holds for at most
/// ``CNFrameInterpolationInactiveSeconds``: beside another app on an iPad the stream still shows,
/// and is judged again after that. On a Mac it holds while the app is hidden, and for a moment
/// after a switch of Space, as with Mission Control.
- (void)watchActivity {
  __weak CNFrameInterpolationClient *weakSelf = self;
#if !TARGET_OS_OSX
  NSNotificationCenter *centre = NSNotificationCenter.defaultCenter;
  id<NSObject> backgrounded = [centre addObserverForName:UIApplicationDidEnterBackgroundNotification
                                                  object:nil
                                                   queue:nil
                                              usingBlock:^(NSNotification *note) {
                                                [weakSelf holdJudgingUntil:INFINITY];
                                              }];
  id<NSObject> foregrounded = [centre
      addObserverForName:UIApplicationWillEnterForegroundNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification *note) {
                [weakSelf
                    holdJudgingUntil:CACurrentMediaTime() + CNFrameInterpolationSettleSeconds];
              }];
  id<NSObject> resigned =
      [centre addObserverForName:UIApplicationWillResignActiveNotification
                          object:nil
                           queue:nil
                      usingBlock:^(NSNotification *note) {
                        [weakSelf holdJudgingAtLeastUntil:CACurrentMediaTime() +
                                                          CNFrameInterpolationInactiveSeconds];
                      }];
  id<NSObject> activated = [centre
      addObserverForName:UIApplicationDidBecomeActiveNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification *note) {
                [weakSelf
                    holdJudgingUntil:CACurrentMediaTime() + CNFrameInterpolationSettleSeconds];
              }];
  _activityObservers = @[ backgrounded, foregrounded, resigned, activated ];
#else
  NSNotificationCenter *centre = NSNotificationCenter.defaultCenter;
  id<NSObject> hidden = [centre addObserverForName:NSApplicationDidHideNotification
                                            object:nil
                                             queue:nil
                                        usingBlock:^(NSNotification *note) {
                                          [weakSelf holdJudgingUntil:INFINITY];
                                        }];
  id<NSObject> shown = [centre
      addObserverForName:NSApplicationDidUnhideNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification *note) {
                [weakSelf
                    holdJudgingUntil:CACurrentMediaTime() + CNFrameInterpolationSettleSeconds];
              }];
  _activityObservers = @[ hidden, shown ];
  _spaceObserver = [NSWorkspace.sharedWorkspace.notificationCenter
      addObserverForName:NSWorkspaceActiveSpaceDidChangeNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification *note) {
                [weakSelf settle];
              }];
#endif
}

- (void)setMenuOverPicture:(BOOL)over {
  if (atomic_exchange_explicit(&_menuOverPicture, over, memory_order_relaxed) == over) {
    return;
  }
  // Drops are counted once the screen replaces frames, so those from while it covered the picture
  // can land in the window it changes in: that window says nothing of drops, as it no longer
  // generated a frame for each offered since. How long interpolation takes still counts
  pthread_mutex_lock(&_deliveryLock);
  _windowGenerated = atomic_load_explicit(&_generated, memory_order_relaxed);
  _windowDrops = [self screenDropCount];
  pthread_mutex_unlock(&_deliveryLock);
}

- (BOOL)menuOverPicture {
  return atomic_load_explicit(&_menuOverPicture, memory_order_relaxed);
}

- (void)settle {
  [self holdJudgingAtLeastUntil:CACurrentMediaTime() + CNFrameInterpolationSettleSeconds];
}

/// Judges no window before a time, or later where a hold already lasts longer, as while the app
/// is in the background, which only its return lifts; and starts counting afresh.
- (void)holdJudgingAtLeastUntil:(CFTimeInterval)time {
  pthread_mutex_lock(&_deliveryLock);
  _judgeAfter = MAX(_judgeAfter, time);
  [self restartWindows];
  pthread_mutex_unlock(&_deliveryLock);
}

/// Judges no window before a time, and starts counting afresh.
- (void)holdJudgingUntil:(CFTimeInterval)time {
  pthread_mutex_lock(&_deliveryLock);
  _judgeAfter = time;
  [self restartWindows];
  pthread_mutex_unlock(&_deliveryLock);
}

/// Whether the interpolator runs here for frames of a size, within its limits on this device.
+ (BOOL)supportsWidth:(NSInteger)width height:(NSInteger)height {
  if (!VTLowLatencyFrameInterpolationConfiguration.isSupported) {
    return NO;
  }
  if (@available(macOS 27.0, iOS 27.0, *)) {
    return [VTLowLatencyFrameInterpolationConfiguration maximumDimensionForSpatialScaleFactor:1] >=
               MAX(width, height) &&
           [VTLowLatencyFrameInterpolationConfiguration maximumPixelCountForSpatialScaleFactor:1] >=
               width * height;
  }
  return YES;
}

/// Whether the interpolator runs here for 720p, the smallest stream frame generation takes; each
/// frame is checked against the device's limits as it arrives.
- (BOOL)supported {
  return [CNFrameInterpolationClient supportsWidth:1280 height:720];
}

/// Notes why frames are not being generated, for the stream's health line.
- (void)noteProblem:(NSString *)problem {
  @synchronized(self) {
    _problem = problem;
  }
}

- (nullable NSString *)problem {
  @synchronized(self) {
    return _problem;
  }
}

- (void)setSourceFrameRate:(NSInteger)frameRate {
  dispatch_async(_queue, ^{
    int32_t bounded = frameRate == 30 ? 30 : 60;
    if (self->_sourceFrameRate != bounded) {
      self->_sourceFrameRate = bounded;
      [self resetSession];
    }
  });
}

- (void)setFramesBetween:(NSInteger)count {
  dispatch_async(_queue, ^{
    const NSUInteger bounded = (NSUInteger)MAX(1, MIN(count, (NSInteger)CNMostFramesBetween));
    if (self->_framesBetween != bounded) {
      self->_framesBetween = bounded;
      atomic_store_explicit(&self->_framesBetweenNow, (unsigned)bounded, memory_order_relaxed);
      [self resetSession];
      pthread_mutex_lock(&self->_deliveryLock);
      [self restartWindows];
      pthread_mutex_unlock(&self->_deliveryLock);
    }
  });
}

- (void)setEnabled:(BOOL)enabled {
  dispatch_async(_queue, ^{
    pthread_mutex_lock(&self->_deliveryLock);
    BOOL stopped = self->_stopRequested;
    pthread_mutex_unlock(&self->_deliveryLock);
    if (stopped) {
      return;
    }
    if (atomic_load_explicit(&self->_enabled, memory_order_relaxed) == enabled && !self->_stopped) {
      return;
    }
    pthread_mutex_lock(&self->_deliveryLock);
    [self restartWindows];
    atomic_store_explicit(&self->_enabled, enabled, memory_order_relaxed);
    pthread_mutex_unlock(&self->_deliveryLock);
    self->_stopped = NO;
    [self resetSession];
    self->_declinedFormat = 0;
    [self setDeclining:NO];
    pthread_mutex_lock(&self->_deliveryLock);
    [self restartWindows];
    pthread_mutex_unlock(&self->_deliveryLock);
  });
}

- (BOOL)beginDelivery:(uint64_t)ticket frame:(CVPixelBufferRef)frame generated:(BOOL)generated {
  pthread_mutex_lock(&_deliveryLock);
  BOOL current = !_stopRequested && ticket == _generation;
  if (current) {
    _delivering++;
    if (!generated && frame == _inFlight) {
      CVPixelBufferRelease(_inFlight);
      _inFlight = NULL;
    }
  }
  pthread_mutex_unlock(&_deliveryLock);
  return current;
}

- (void)endDelivery {
  pthread_mutex_lock(&_deliveryLock);
  _delivering--;
  if (_delivering == 0) {
    pthread_cond_broadcast(&_delivered);
  }
  pthread_mutex_unlock(&_deliveryLock);
}

- (BOOL)deliver:(CVPixelBufferRef)frame
      generated:(BOOL)generated
         ticket:(uint64_t)ticket
        handler:(CNInterpolatedFrameHandler)handler {
  pthread_mutex_lock(&_orderLock);
  if (![self beginDelivery:ticket frame:frame generated:generated]) {
    pthread_mutex_unlock(&_orderLock);
    return NO;
  }
  handler(frame, generated);
  [self endDelivery];
  pthread_mutex_unlock(&_orderLock);
  return YES;
}

- (void)finishOffer {
  pthread_mutex_lock(&_deliveryLock);
  if (_inFlight) {
    CVPixelBufferRelease(_inFlight);
    _inFlight = NULL;
  }
  CVPixelBufferRef held = _held;
  CNInterpolatedFrameHandler handler = _heldHandler;
  _held = NULL;
  _heldHandler = nil;
  if (held && !_stopRequested) {
    // Stays busy, so no newer frame overtakes the held one
    _inFlight = CVPixelBufferRetain(held);
    const uint64_t ticket = _generation;
    pthread_mutex_unlock(&_deliveryLock);
    dispatch_async(_queue, ^{
      [self generateFrom:held ticket:ticket handler:handler];
    });
    return;
  }
  _busy = NO;
  pthread_mutex_unlock(&_deliveryLock);
  if (held) {
    CVPixelBufferRelease(held);
  }
}

- (void)offer:(CVPixelBufferRef)frame handler:(CNInterpolatedFrameHandler)handler {
  pthread_mutex_lock(&_orderLock);
  [self offerInOrder:frame handler:handler];
  pthread_mutex_unlock(&_orderLock);
}

/// Offers a frame with the order lock held.
- (void)offerInOrder:(CVPixelBufferRef)frame handler:(CNInterpolatedFrameHandler)handler {
  pthread_mutex_lock(&_deliveryLock);
  if (_stopRequested) {
    pthread_mutex_unlock(&_deliveryLock);
    return;
  }
  [self countOffer];
  if (_busy && !_held && atomic_load_explicit(&_enabled, memory_order_relaxed)) {
    _held = CVPixelBufferRetain(frame);
    _heldHandler = handler;
    pthread_mutex_unlock(&_deliveryLock);
    return;
  }
  uint64_t ticket = ++_generation;
  if (_busy) {
    // Frames arrive faster than they are generated from: show them all now, in order
    CVPixelBufferRef waiting = _inFlight;
    CVPixelBufferRef held = _held;
    CNInterpolatedFrameHandler heldHandler = _heldHandler;
    _inFlight = NULL;
    _held = NULL;
    _heldHandler = nil;
    _delivering++;
    pthread_mutex_unlock(&_deliveryLock);
    atomic_fetch_add_explicit(&_bypassed, 1, memory_order_relaxed);
    if (waiting) {
      handler(waiting, NO);
      CVPixelBufferRelease(waiting);
    }
    if (held) {
      heldHandler(held, NO);
      CVPixelBufferRelease(held);
    }
    handler(frame, NO);
    pthread_mutex_lock(&_deliveryLock);
    if (!_stopRequested) {
      if (_shownWhileBusy) {
        CVPixelBufferRelease(_shownWhileBusy);
      }
      _shownWhileBusy = CVPixelBufferRetain(frame);
    }
    pthread_mutex_unlock(&_deliveryLock);
    [self endDelivery];
    return;
  }
  _busy = YES;
  _inFlight = CVPixelBufferRetain(frame);
  pthread_mutex_unlock(&_deliveryLock);
  CVPixelBufferRetain(frame);
  dispatch_async(_queue, ^{
    [self generateFrom:frame ticket:ticket handler:handler];
  });
}

/// Generates the frame before `frame` and shows both, on the interpolation queue. Takes over a
/// retain of `frame`.
- (void)generateFrom:(CVPixelBufferRef)frame
              ticket:(uint64_t)ticket
             handler:(CNInterpolatedFrameHandler)handler {
  const BOOL off = self->_stopped || !atomic_load_explicit(&self->_enabled, memory_order_relaxed);
  // Frames generation cannot take leave the player at the stream's rate
  const BOOL refused = !off && (!self.supported || ![self accepts:frame] || [self declined:frame]);
  if (off || refused) {
    if (refused) {
      [self setDeclining:YES];
    }
    atomic_fetch_add_explicit(&self->_bypassed, 1, memory_order_relaxed);
    [self deliver:frame generated:NO ticket:ticket handler:handler];
    CVPixelBufferRelease(frame);
    [self finishOffer];
    return;
  }
  BOOL permanent = NO;
  if (![self prepareFor:frame permanent:&permanent]) {
    // Only a refusal of the size or format is remembered; a session or its buffers failing is
    // tried again with the next frame
    if (permanent) {
      [self decline:frame];
    }
    atomic_fetch_add_explicit(&self->_failures, 1, memory_order_relaxed);
    [self deliver:frame generated:NO ticket:ticket handler:handler];
    CVPixelBufferRelease(frame);
    [self finishOffer];
    return;
  }
  [self setDeclining:NO];
  pthread_mutex_lock(&self->_deliveryLock);
  const BOOL stale = ticket != self->_generation;
  CVPixelBufferRef shown = self->_shownWhileBusy;
  self->_shownWhileBusy = NULL;
  pthread_mutex_unlock(&self->_deliveryLock);
  if (stale) {
    // Its frame was already shown straight away, with newer ones: the next frame generated starts
    // from the newest of them
    if (shown) {
      [self replacePrevious:shown];
      CVPixelBufferRelease(shown);
    }
    CVPixelBufferRelease(frame);
    [self finishOffer];
    return;
  }
  if (shown) {
    // Frames shown while busy are newer than the one generation last started from
    if (self->_previous) {
      [self replacePrevious:shown];
    }
    CVPixelBufferRelease(shown);
  }
  if (!self->_previous) {
    self->_previous = CVPixelBufferRetain(frame);
    [self deliver:frame generated:NO ticket:ticket handler:handler];
    CVPixelBufferRelease(frame);
    [self finishOffer];
    return;
  }
  const NSUInteger count = self->_framesBetween;
  CVPixelBufferRef generated[CNMostFramesBetween] = {};
  for (NSUInteger index = 0; index < count; index++) {
    CVReturn allocation = CVPixelBufferPoolCreatePixelBuffer(NULL, self->_pool, &generated[index]);
    if (allocation != kCVReturnSuccess || !generated[index]) {
      atomic_fetch_add_explicit(&self->_failures, 1, memory_order_relaxed);
      [self noteProblem:[NSString
                            stringWithFormat:@"no buffer for a generated frame (%d)", allocation]];
      for (NSUInteger made = 0; made < index; made++) {
        CVPixelBufferRelease(generated[made]);
      }
      [self replacePrevious:frame];
      [self deliver:frame generated:NO ticket:ticket handler:handler];
      CVPixelBufferRelease(frame);
      [self finishOffer];
      return;
    }
    CVBufferPropagateAttachments(frame, generated[index]);
  }
  // Decoded frames are `count + 1` steps apart on the generated frames' timeline
  const int32_t steps = (int32_t)count + 1;
  const int32_t timescale = self->_sourceFrameRate * steps;
  VTFrameProcessorFrame *previous =
      [[VTFrameProcessorFrame alloc] initWithBuffer:self->_previous
                              presentationTimeStamp:CMTimeMake(self->_sequence * steps, timescale)];
  VTFrameProcessorFrame *current = [[VTFrameProcessorFrame alloc]
             initWithBuffer:frame
      presentationTimeStamp:CMTimeMake((self->_sequence + 1) * steps, timescale)];
  NSMutableArray<VTFrameProcessorFrame *> *destinations = [NSMutableArray array];
  NSMutableArray<NSNumber *> *phases = [NSMutableArray array];
  for (NSUInteger index = 0; index < count; index++) {
    const int64_t step = self->_sequence * steps + (int64_t)index + 1;
    [destinations
        addObject:[[VTFrameProcessorFrame alloc] initWithBuffer:generated[index]
                                          presentationTimeStamp:CMTimeMake(step, timescale)]];
    [phases addObject:@((float)(index + 1) / (float)steps)];
  }
  self->_sequence++;
  VTLowLatencyFrameInterpolationParameters *parameters =
      [[VTLowLatencyFrameInterpolationParameters alloc] initWithSourceFrame:current
                                                              previousFrame:previous
                                                         interpolationPhase:phases
                                                          destinationFrames:destinations];
  [self replacePrevious:frame];
  if (!parameters) {
    atomic_fetch_add_explicit(&self->_failures, 1, memory_order_relaxed);
    [self noteProblem:@"the interpolator's parameters could not be made"];
    [self deliver:frame generated:NO ticket:ticket handler:handler];
    for (NSUInteger index = 0; index < count; index++) {
      CVPixelBufferRelease(generated[index]);
    }
    CVPixelBufferRelease(frame);
    [self finishOffer];
    return;
  }
  // Kept for the completion handler, which a C array cannot be captured by
  NSMutableArray *outputs = [NSMutableArray array];
  for (NSUInteger index = 0; index < count; index++) {
    [outputs addObject:(__bridge_transfer id)generated[index]];
  }
  const uint64_t started = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  const uint64_t budget = 1000000 / (uint64_t)self->_sourceFrameRate;
  const int64_t first = (self->_sequence - 1) * steps + 1;
  // Submitted without waiting, so the queue is free while the GPU works. A generated frame reported
  // before the last may still be being written, so all are shown once the last is reported, in
  // order, and the decoded one after them
  dispatch_group_enter(self->_working);
  __block NSUInteger reported = 0;
  __block BOOL ended = NO;
  void (^output)(CMTime, BOOL, NSError *) = ^(CMTime time, BOOL last, NSError *error) {
    if (ended) {
      return;
    }
    if (!error) {
      const int64_t step =
          CMTimeConvertScale(time, timescale, kCMTimeRoundingMethod_RoundHalfAwayFromZero).value;
      const int64_t index = step - first;
      if (CMTIME_IS_NUMERIC(time) && index >= 0 && index < (int64_t)count) {
        reported |= (NSUInteger)1 << index;
      }
    } else {
      atomic_fetch_add_explicit(&self->_failures, 1, memory_order_relaxed);
      [self noteProblem:[NSString stringWithFormat:@"generating failed: %@ (%ld)",
                                                   error.localizedDescription, (long)error.code]];
    }
    if (!last && !error) {
      return;
    }
    ended = YES;
    if (!error) {
      for (NSUInteger index = 0; index < count; index++) {
        if (!(reported & ((NSUInteger)1 << index))) {
          continue;
        }
        // The interpolator is not bound to keep the attachments copied before it ran, so the
        // frame each was generated toward gives them again, its arrival time with them
        CVBufferPropagateAttachments(frame, (__bridge CVPixelBufferRef)outputs[index]);
        if ([self deliver:(__bridge CVPixelBufferRef)outputs[index]
                generated:YES
                   ticket:ticket
                  handler:handler]) {
          atomic_fetch_add_explicit(&self->_generated, 1, memory_order_relaxed);
        } else {
          atomic_fetch_add_explicit(&self->_late, 1, memory_order_relaxed);
        }
      }
    }
    const uint64_t took = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - started) / 1000;
    atomic_fetch_add_explicit(&self->_processedMicroseconds, took, memory_order_relaxed);
    atomic_fetch_add_explicit(&self->_processed, 1, memory_order_relaxed);
    if (took > budget) {
      atomic_fetch_add_explicit(&self->_slow, 1, memory_order_relaxed);
    }
    [self deliver:frame generated:NO ticket:ticket handler:handler];
    CVPixelBufferRelease(frame);
    (void)outputs;
    [self finishOffer];
    dispatch_group_leave(self->_working);
  };
  [self->_processor processWithParameters:parameters
                       frameOutputHandler:^(id<VTFrameProcessorParameters> _Nonnull done,
                                            CMTime time, BOOL last, NSError *_Nullable error) {
                         (void)done;
                         // Nothing promises the outputs are reported one at a time
                         @synchronized(outputs) {
                           output(time, last, error);
                         }
                       }];
}

- (BOOL)accepts:(CVPixelBufferRef)frame {
  size_t width = CVPixelBufferGetWidth(frame);
  size_t height = CVPixelBufferGetHeight(frame);
  OSType format = CVPixelBufferGetPixelFormatType(frame);
  if (!((width == 1920 && height == 1080) || (width == 1280 && height == 720))) {
    [self noteProblem:[NSString stringWithFormat:@"frames are %zux%zu, not 1920x1080 or 1280x720",
                                                 width, height]];
    return NO;
  }
  if (![CNFrameInterpolationClient supportsWidth:(NSInteger)width height:(NSInteger)height]) {
    [self noteProblem:[NSString stringWithFormat:@"this device cannot generate %zux%zu frames",
                                                 width, height]];
    return NO;
  }
  if (!CVPixelBufferGetIOSurface(frame)) {
    [self noteProblem:@"frames have no IOSurface"];
    return NO;
  }
  if (format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
      format != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange &&
      format != kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange &&
      format != kCVPixelFormatType_420YpCbCr10BiPlanarFullRange) {
    [self noteProblem:[NSString stringWithFormat:@"frames are in pixel format %@",
                                                 [self describeFormat:format]]];
    return NO;
  }
  return YES;
}

- (NSString *)describeFormat:(OSType)format {
  char code[5] = {(char)(format >> 24), (char)(format >> 16), (char)(format >> 8), (char)format, 0};
  return [NSString stringWithFormat:@"'%s'", code];
}

/// Whether the interpolator already turned down frames of this size and pixel format.
- (BOOL)declined:(CVPixelBufferRef)frame {
  return _declinedFormat != 0 && CVPixelBufferGetWidth(frame) == _declinedWidth &&
         CVPixelBufferGetHeight(frame) == _declinedHeight &&
         CVPixelBufferGetPixelFormatType(frame) == _declinedFormat;
}

/// Remembers that the interpolator turned down frames of this size and pixel format.
- (void)decline:(CVPixelBufferRef)frame {
  _declinedWidth = CVPixelBufferGetWidth(frame);
  _declinedHeight = CVPixelBufferGetHeight(frame);
  _declinedFormat = CVPixelBufferGetPixelFormatType(frame);
  [self setDeclining:YES];
}

- (BOOL)declining {
  return atomic_load_explicit(&_declining, memory_order_relaxed);
}

- (NSInteger)stepDown {
  return atomic_load_explicit(&_stepDown, memory_order_relaxed);
}

- (void)setFallbackAvailable:(BOOL)available {
  atomic_store_explicit(&_fallbackAvailable, available, memory_order_relaxed);
}

- (BOOL)fallbackAvailable {
  return atomic_load_explicit(&_fallbackAvailable, memory_order_relaxed);
}

/// Whether step downs are turned off for testing, with
/// `defaults write io.github.chiaki-ng.chiaki-ng FrameGenerationStepDownOff -bool YES` or the debug
/// build's bundle identifier: the fastest rate is kept, and remembered step downs are ignored.
+ (BOOL)stepDownOff {
  return [NSUserDefaults.standardUserDefaults boolForKey:@"FrameGenerationStepDownOff"];
}

- (void)setStepDown:(NSInteger)stepDown {
  if ([CNFrameInterpolationClient stepDownOff]) {
    stepDown = 0;
  }
  pthread_mutex_lock(&_deliveryLock);
  // A new start: earlier windows no longer count
  atomic_store_explicit(&_stepDown, (int)MIN(MAX(stepDown, 0), 2), memory_order_relaxed);
  [self restartWindows];
  pthread_mutex_unlock(&_deliveryLock);
}

- (void)setDeclining:(BOOL)declining {
  atomic_store_explicit(&_declining, declining, memory_order_relaxed);
  [self reportDeclining];
}

/// Tells the player when ``declining`` changed, so it shows frames at the right rate.
- (void)reportDeclining {
  const BOOL declining = self.declining;
  if (atomic_exchange_explicit(&_reportedDeclining, declining, memory_order_relaxed) == declining) {
    return;
  }
  void (^changed)(void) = self.decliningChanged;
  if (changed) {
    changed();
  }
}

/// Counts a frame offered while frame generation is on, and steps down once, for the rest of the
/// stream, when the interpolator keeps failing to keep up: generated frames would come late or be
/// lost, and pacing at the generated rate would only space decoded frames unevenly. With several
/// frames between it steps down to fewer, else to the stream's own rate; it never steps back up
/// within the stream, as each switch of rate shows. Called with the delivery lock held.

- (void)countOffer {
  if (!atomic_load_explicit(&_enabled, memory_order_relaxed)) {
    return;
  }
  const CFTimeInterval now = CACurrentMediaTime();
  _recentOffers++;
  _recentWaited += _busy ? 1 : 0;
  if (_recentOffers < CNFrameInterpolationCheckFrames) {
    return;
  }
  // Judged by the average interpolation, however few finished: three frames between must keep
  // within a decoded frame's time, and stepping back allows a quarter more. A quarter of the frames
  // shown straight away, because the interpolator had fallen behind, is struggling too; frames the
  // network bunches only now and then are kept up with
  const uint64_t processed =
      atomic_load_explicit(&_processed, memory_order_relaxed) - _windowProcessed;
  const uint64_t microseconds =
      atomic_load_explicit(&_processedMicroseconds, memory_order_relaxed) - _windowMicroseconds;
  const uint64_t budget = 1000000 / (uint64_t)MAX(_sourceFrameRate, 1);
  // Only interpolations measured too slow, or none finishing in a whole window while most frames
  // waited for them: frames the network bunched say nothing about the device
  const BOOL stalled = processed == 0 && _recentWaited * 2 > _recentOffers;
  // Most generated frames dropped by the screen while interpolation takes nearly a frame's time:
  // they finish together, too late for ticks of their own, so the screen shows a slower rate
  // unevenly and later than the stream's own frames. Drops while interpolation is quick come from
  // frames the network bunched, a covered window or a slower screen, and say nothing about the
  // device
  const NSUInteger generated =
      atomic_load_explicit(&_generated, memory_order_relaxed) - _windowGenerated;
  const NSUInteger drops = [self screenDropCount] - _windowDrops;
  const BOOL nearlyTooSlow = processed > 0 && microseconds * 4 > budget * 3 * processed;
  // Only on iPhone and iPad, whose screen can be held slower than asked; on a Mac drops come from
  // windows over the stream, Mission Control or another Space. And only in a window that generated
  // a frame for each it was offered at least, as drops are counted once the screen replaces frames,
  // so those of a burst before can land in the next window
#if TARGET_OS_OSX
  const BOOL dropped = NO;
  (void)drops;
#else
  // Nor while the app's own menu or a panel covers the picture
  const BOOL dropped = nearlyTooSlow && generated >= _recentOffers && drops * 2 > generated &&
                       !atomic_load_explicit(&_menuOverPicture, memory_order_relaxed);
#endif
  // Interpolation itself too slow, as opposed to frames the network bunched: over a frame's time
  // on average, it falls further behind with every frame, even with one frame between
  const BOOL tooSlow = stalled || (processed > 0 && microseconds > budget * processed);
  const BOOL slow = tooSlow || dropped;
  const BOOL grace = _graceWindow;
  [self startWindow];
  if (grace) {
    // The first window after a change, as a new session starts, is not judged
    return;
  }
  // While the app settles after it was in the background, or for a while it is only inactive,
  // nothing counts toward a step down
  const BOOL settling = now < _judgeAfter;
  if (!settling) {
    _lateWindows = (uint8_t)((_lateWindows << 1) | (tooSlow ? 1 : 0)) & 0x1F;
  }
  // Only interpolations too slow for several frames between count toward giving them up
  _strugglingWindows = slow && !settling ? _strugglingWindows + 1 : 0;
  // The screen is blamed only while the struggling windows were slow from its drops alone
  _screenOnlyWindows = slow && !settling && !tooSlow ? _screenOnlyWindows + 1 : 0;
  // Several frames between can give way to fewer only where the screen shows a slower rate evenly
  const BOOL several = !settling &&
                       atomic_load_explicit(&_framesBetweenNow, memory_order_relaxed) >= 2 &&
                       atomic_load_explicit(&_stepDown, memory_order_relaxed) == 0 &&
                       atomic_load_explicit(&_fallbackAvailable, memory_order_relaxed);
  if (several && slow) {
    if (_strugglingWindows < 2) {
      // A moment's slowdown does not give up several frames between
      return;
    }
    // The player switches to the slower rate the screen shows evenly, or the stream's own, for the
    // rest of the stream rather than stepping back again and again
    const BOOL screen = _screenOnlyWindows >= _strugglingWindows;
    [self stepDownTo:1
                 why:screen ? @"the screen kept dropping most generated frames, so fewer are "
                              @"generated"
                            : @"several frames between kept taking longer than a frame, so "
                              @"fewer are generated"];
    return;
  }
  // Too slow even with no fewer frames between to go to: only interpolation itself taking too
  // long, in 3 of the last 5 windows, as frames the network bunched say nothing about the device
  // and a slowdown that comes and goes in two windows does not give frame generation up, while one
  // late every other window still does. Frames are then shown at the stream's rate for the rest of
  // the stream rather than stuttering
  if (__builtin_popcount(_lateWindows) >= 3) {
    [self stepDownTo:2
                 why:@"interpolation kept falling behind, so frames are shown at the stream's "
                     @"rate for the rest of the stream"];
  }
}

/// Steps frame generation down for the rest of the stream and tells the player. Called with the
/// delivery lock held.
- (void)stepDownTo:(int)stepDown why:(NSString *)why {
  _strugglingWindows = 0;
  _lateWindows = 0;
  if ([CNFrameInterpolationClient stepDownOff]) {
    dispatch_async(_queue, ^{
      [self
          noteProblem:[why stringByAppendingString:@" (not stepped down: turned off for testing)"]];
    });
    return;
  }
  atomic_store_explicit(&_stepDown, stepDown, memory_order_relaxed);
  atomic_fetch_add_explicit(&_stepDowns, 1, memory_order_relaxed);
  dispatch_async(_queue, ^{
    [self noteProblem:why];
    void (^changed)(void) = self.decliningChanged;
    if (changed) {
      changed();
    }
  });
}

/// Starts counting afresh after a change, as when frame generation is turned on or the frames
/// between change: earlier windows no longer count, and the first new one is not judged.
/// Called with the delivery lock held.
- (void)restartWindows {
  [self startWindow];
  _strugglingWindows = 0;
  _screenOnlyWindows = 0;
  _lateWindows = 0;
  _graceWindow = YES;
}

/// Starts counting a new window of offers. Called with the delivery lock held.
- (void)startWindow {
  _recentOffers = 0;
  _recentWaited = 0;
  _graceWindow = NO;
  _windowProcessed = atomic_load_explicit(&_processed, memory_order_relaxed);
  _windowMicroseconds = atomic_load_explicit(&_processedMicroseconds, memory_order_relaxed);
  _windowGenerated = atomic_load_explicit(&_generated, memory_order_relaxed);
  _windowDrops = [self screenDropCount];
}

/// How many generated frames the screen has dropped so far, or 0 when nothing reports it.
- (NSUInteger)screenDropCount {
  NSUInteger (^screenDrops)(void) = self.screenDrops;
  return screenDrops ? screenDrops() : 0;
}

/// Starts a session for frames like this one, unless one is running.
///
/// - Parameter permanent: Set to whether a failure was the interpolator refusing the frame's size
///   or format, which later frames like it would meet too.
- (BOOL)prepareFor:(CVPixelBufferRef)frame permanent:(BOOL *)permanent {
  *permanent = NO;
  if (_previous &&
      (CVPixelBufferGetWidth(_previous) != CVPixelBufferGetWidth(frame) ||
       CVPixelBufferGetHeight(_previous) != CVPixelBufferGetHeight(frame) ||
       CVPixelBufferGetPixelFormatType(_previous) != CVPixelBufferGetPixelFormatType(frame))) {
    [self resetSession];
  }
  if (_processor && _pool) {
    return YES;
  }
  _configuration = [[VTLowLatencyFrameInterpolationConfiguration alloc]
              initWithFrameWidth:CVPixelBufferGetWidth(frame)
                     frameHeight:CVPixelBufferGetHeight(frame)
      // Set up for 2^n - 1 points; the phases asked for need not be among them
      numberOfInterpolatedFrames:_framesBetween > 1 ? 2 : 1];
  if (!_configuration) {
    [self noteProblem:@"the interpolator declined the frame size"];
    *permanent = YES;
    return NO;
  }
  if (![_configuration.frameSupportedPixelFormats
          containsObject:@(CVPixelBufferGetPixelFormatType(frame))]) {
    NSMutableArray<NSString *> *taken = [NSMutableArray array];
    for (NSNumber *format in _configuration.frameSupportedPixelFormats) {
      [taken addObject:[self describeFormat:format.unsignedIntValue]];
    }
    [self
        noteProblem:[NSString
                        stringWithFormat:@"the interpolator does not take pixel format %@, only %@",
                                         [self
                                             describeFormat:CVPixelBufferGetPixelFormatType(frame)],
                                         [taken componentsJoinedByString:@", "]]];
    _configuration = nil;
    *permanent = YES;
    return NO;
  }
  _processor = [VTFrameProcessor new];
  NSError *error = nil;
  if (![_processor startSessionWithConfiguration:_configuration error:&error]) {
    [self noteProblem:[NSString stringWithFormat:@"the interpolator did not start: %@ (%ld)",
                                                 error.localizedDescription ?: @"no error",
                                                 (long)error.code]];
    _processor = nil;
    _configuration = nil;
    return NO;
  }
  // A new session is slower than the device at first, however it came to start: as a stream
  // starts, frame generation is turned on, or its rates or the picture change
  [self settle];
  NSMutableDictionary *attributes = [_configuration.destinationPixelBufferAttributes mutableCopy];
  attributes[(NSString *)kCVPixelBufferIOSurfacePropertiesKey] = @{};
  attributes[(NSString *)kCVPixelBufferMetalCompatibilityKey] = @YES;
  NSDictionary *poolAttributes =
      @{(NSString *)kCVPixelBufferPoolMinimumBufferCountKey : @(2 * _framesBetween)};
  CVReturn result = CVPixelBufferPoolCreate(NULL, (__bridge CFDictionaryRef)poolAttributes,
                                            (__bridge CFDictionaryRef)attributes, &_pool);
  if (result != kCVReturnSuccess) {
    [self noteProblem:[NSString stringWithFormat:@"no buffers for generated frames (%d)", result]];
    [_processor endSession];
    _processor = nil;
    _configuration = nil;
    return NO;
  }
  return YES;
}

- (void)replacePrevious:(CVPixelBufferRef)frame {
  if (_previous) {
    CVPixelBufferRelease(_previous);
  }
  _previous = CVPixelBufferRetain(frame);
}

- (void)resetSession {
  // The session must outlive the interpolation it is working on
  if (dispatch_group_wait(_working, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4)) != 0) {
    [self noteProblem:@"an interpolation did not finish before its session ended"];
  }
  if (_processor) {
    [_processor endSession];
    _processor = nil;
  }
  _configuration = nil;
  if (_pool) {
    CFRelease(_pool);
    _pool = NULL;
  }
  if (_previous) {
    CVPixelBufferRelease(_previous);
    _previous = NULL;
  }
  _sequence = 0;
}

- (NSDictionary<NSString *, NSNumber *> *)statistics {
  return @{
    @"supported" : @(self.supported),
    @"enabled" : @(atomic_load_explicit(&_enabled, memory_order_relaxed)),
    @"generated" : @(atomic_load_explicit(&_generated, memory_order_relaxed)),
    @"bypassed" : @(atomic_load_explicit(&_bypassed, memory_order_relaxed)),
    @"failures" : @(atomic_load_explicit(&_failures, memory_order_relaxed)),
    @"processed" : @(atomic_load_explicit(&_processed, memory_order_relaxed)),
    @"processedMicroseconds" :
        @(atomic_load_explicit(&_processedMicroseconds, memory_order_relaxed)),
    @"slow" : @(atomic_load_explicit(&_slow, memory_order_relaxed)),
    @"late" : @(atomic_load_explicit(&_late, memory_order_relaxed)),
    @"stepDowns" : @(atomic_load_explicit(&_stepDowns, memory_order_relaxed))
  };
}

- (void)stop {
  pthread_mutex_lock(&_deliveryLock);
  if (_stopRequested) {
    pthread_mutex_unlock(&_deliveryLock);
    return;
  }
  _stopRequested = YES;
  ++_generation;
  if (_inFlight) {
    CVPixelBufferRelease(_inFlight);
    _inFlight = NULL;
  }
  if (_shownWhileBusy) {
    CVPixelBufferRelease(_shownWhileBusy);
    _shownWhileBusy = NULL;
  }
  if (_held) {
    CVPixelBufferRelease(_held);
    _held = NULL;
    _heldHandler = nil;
  }
  while (_delivering > 0) {
    pthread_cond_wait(&_delivered, &_deliveryLock);
  }
  pthread_mutex_unlock(&_deliveryLock);
  dispatch_async(_queue, ^{
    self->_stopped = YES;
    [self resetSession];
  });
}

- (void)dealloc {
  for (id<NSObject> observer in _activityObservers) {
    [NSNotificationCenter.defaultCenter removeObserver:observer];
  }
#if TARGET_OS_OSX
  if (_spaceObserver) {
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:_spaceObserver];
  }
#endif
  [self resetSession];
  CVPixelBufferRef left[] = {_inFlight, _held, _shownWhileBusy};
  for (size_t index = 0; index < sizeof(left) / sizeof(left[0]); index++) {
    if (left[index]) {
      CVPixelBufferRelease(left[index]);
    }
  }
  pthread_cond_destroy(&_delivered);
  pthread_mutex_destroy(&_orderLock);
  pthread_mutex_destroy(&_deliveryLock);
}

@end

#endif
