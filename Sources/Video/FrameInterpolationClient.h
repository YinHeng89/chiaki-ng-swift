#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^CNInterpolatedFrameHandler)(CVPixelBufferRef frame, BOOL generated);

@interface CNFrameInterpolationClient : NSObject
@property(nonatomic, readonly) BOOL supported;
@property(nonatomic, readonly) NSDictionary<NSString *, NSNumber *> *statistics;
/// The last reason frames were not generated, or `nil` while none came up.
@property(nonatomic, readonly, nullable) NSString *problem;
/// Whether the interpolator turned down the stream's frames, so none are generated until frame
/// generation is turned on again.
@property(nonatomic, readonly) BOOL declining;
/// Called, on the client's queue, when ``declining`` changes, so the player can show frames at the
/// stream's own rate rather than on doubled refresh ticks with nothing between them.
@property(atomic, copy, nullable) void (^decliningChanged)(void);
/// How far frame generation stepped down for this stream: 0 not at all, 1 when three frames between
/// decoded ones kept taking longer than a frame so the player generates one instead, 2 when
/// interpolation kept falling behind even so and frames are shown at the stream's rate. Stepping
/// down is reported through ``decliningChanged``. Setting it, as for a new stream or a step down
/// remembered from before, starts counting falls behind afresh.
@property(nonatomic) NSInteger stepDown;
/// Whether the screen shows a slower generated rate evenly, which stepping down to 1 goes to;
/// without one, several frames between are kept until falling behind turns frame generation off.
@property(nonatomic) BOOL fallbackAvailable;
/// Reads how many generated frames the screen has dropped so far. A screen that drops most of them,
/// window after window, counts as interpolation too slow for several frames between, as the
/// frames come too late to have ticks of their own. Called on the delivery path, so it must not
/// block.
@property(atomic, copy, nullable) NSUInteger (^screenDrops)(void);
/// Judges no window for a few seconds, as while the screen changes its rate, so frames it drops
/// meanwhile do not step frame generation down.
- (void)settle;
/// Whether the app's own menu or a panel covers the picture, which makes the screen drop
/// generated frames that say nothing about the device: they do not count while it does.
@property(nonatomic) BOOL menuOverPicture;
- (void)setSourceFrameRate:(NSInteger)frameRate;
- (void)setEnabled:(BOOL)enabled;
/// How many frames to generate between two decoded ones, from 1 to 3.
- (void)setFramesBetween:(NSInteger)count;
- (void)offer:(CVPixelBufferRef)frame handler:(CNInterpolatedFrameHandler)handler;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
