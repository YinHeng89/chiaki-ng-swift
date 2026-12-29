#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/CAMetalDisplayLink.h>
#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
#else
#import <UIKit/UIKit.h>
#endif

#import "RenderStatistics.h"
#import "VideoOptions.h"

NS_ASSUME_NONNULL_BEGIN

typedef struct {
  float brightness;
  float contrast;
  float saturation;
  float gamma;
  float hdrReferenceWhite;
  BOOL deband;
} CNPictureAdjustment;

#if TARGET_OS_OSX
@interface CNVideoSurface : NSView <CAMetalDisplayLinkDelegate>
#else
@interface CNVideoSurface : UIView <CAMetalDisplayLinkDelegate>
#endif
@property(nonatomic, copy, nullable) void (^firstFramePresentedHandler)(void);
@property(nonatomic) CNVideoUpscaler videoUpscaler;
@property(nonatomic) NSInteger targetOutputHeight;
@property(nonatomic) NSInteger presentationFrameRate;
/// While paced, how many refresh ticks each frame is shown for: the display link ticks this many
/// times faster than presentationFrameRate, so frames keep their spacing and one that comes late
/// waits only for the next of the faster ticks. 1 by default.
@property(nonatomic) NSInteger ticksPerFrame;
/// How many frames may wait to be shown, from two up to five: two by default, and more while frames
/// are generated, so those generated before a decoded frame are not dropped as they arrive with it.
- (void)setWaitingFrames:(NSInteger)count;
/// When decoded frames reach the screen; CNPresentationModeSynced until set.
@property(nonatomic) CNPresentationMode presentationMode;
@property(nonatomic) CNVideoDiagnosticMode videoDiagnosticMode;
@property(nonatomic) CNPictureAdjustment pictureAdjustment;
@property(nonatomic, readonly) CGPoint lightMarker;
@property(nonatomic) BOOL lightMarkerShown;
@property(nonatomic) BOOL measuresLight;
- (void)setLightMarkerX:(double)x y:(double)y;
/// Places the brightness marker under a point in window coordinates, clamped to the picture.
- (void)setLightMarkerAtWindowPoint:(CGPoint)point;
/// The brightness marker's ring while the HDR heatmap shows it: a square around the ring, in window
/// coordinates with the origin at the top left, or the null rectangle while it is hidden.
@property(nonatomic, readonly) CGRect lightMarkerRing;
/// The statistics drawn into the picture: an image and where it shows, in window coordinates with
/// the origin at the top left. A NULL image removes them. Returns whether they are drawn: not while
/// no frames are drawn, when they do not fit in the picture, or when they cannot be made a texture,
/// so they can show over the picture instead.
- (BOOL)setStatisticsImage:(nullable CGImageRef)image windowFrame:(CGRect)frame;
/// Whether the statistics show over the picture instead, which the statistics report.
@property(nonatomic) BOOL statisticsOverPicture;

- (nullable instancetype)initWithShader:(NSString *)shader fsrcnnWeights:(NSData *)fsrcnnWeights;
/// Forgets what the last stream measured, as its brightest, and the HDR metadata it stated, for a
/// new stream.
- (void)resetForNewStream;
/// Notes HDR metadata the stream states, by its SEI messages or the decoder's attachments, as the
/// payloads of the matching pixel buffer attachments; nil leaves what was stated. It holds for the
/// stream until the stream states something else or a new one starts. Returns what it kept, as
/// only what HDR can carry is: 1 for the mastering display, 2 for the content light level.
- (NSUInteger)noteStreamMastering:(nullable NSData *)mastering light:(nullable NSData *)light;
- (void)offer:(CVPixelBufferRef)surface generated:(BOOL)generated;
/// Offers a frame, with when the decoded frame whose motion it is the first to show reached the
/// player, or 0 for the frames after that one.
- (void)offer:(CVPixelBufferRef)surface generated:(BOOL)generated motion:(CFTimeInterval)motion;
/// As above, for a decoded picture that may repeat the one before it, as every second one does when
/// a 60 fps stream carries a 30 fps game; the health line's intervals leave such pictures out.
- (void)offer:(CVPixelBufferRef)surface
    generated:(BOOL)generated
       motion:(CFTimeInterval)motion
     repeated:(BOOL)repeated;
- (void)presentWithoutVideo;
- (void)close;
- (CNSurfaceStatistics)statistics;
/// Generated frames the screen had no tick for, because newer frames replaced them while they
/// waited; read without a lock, so frame generation can check it as frames are offered.
- (NSUInteger)generatedDrops;
/// Windows shown over the picture, which make the system composite every frame and can hold the
/// screen at a slower rate: on a Mac any app's windows above the stream window, on iOS this app's
/// own; the system's panels on iOS, such as Live Captions, are not visible to apps. Each entry
/// names the window's app or kind and its level. Call on the main thread.
- (NSArray<NSString *> *)windowsAbove;
/// The apps whose windows sit over the picture while the stream window is in full screen and in
/// sight, where any window above it makes the system composite every frame; empty in a window, on
/// another Space and on iOS. Only apps someone can quit are named, each once, never parts of macOS
/// such as the menu bar or Control Center. Call on the main thread.
- (NSArray<NSString *> *)appsAboveFullScreen;
@end

NS_ASSUME_NONNULL_END
