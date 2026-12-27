#import <CoreMedia/CoreMedia.h>
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT OSStatus CNCreateAnnexBSample(const uint8_t *bytes, size_t length, id owner,
                                                CMVideoFormatDescriptionRef format, CMTime pts,
                                                CMSampleBufferRef _Nullable *_Nonnull sampleOut);
FOUNDATION_EXPORT OSStatus
CNCreateAnnexBFormat(const uint8_t *bytes, size_t length, BOOL hevc,
                     CMVideoFormatDescriptionRef _Nullable *_Nonnull formatOut);
FOUNDATION_EXPORT NSData *_Nullable CNCopyAnnexBParameterSets(const uint8_t *bytes, size_t length,
                                                              BOOL hevc);
FOUNDATION_EXPORT BOOL CNAnnexBHasPicture(const uint8_t *bytes, size_t length, BOOL hevc);
/// Reads the HDR mastering display and content light level SEI messages that come before the first
/// picture of an HEVC access unit, as the payloads of the matching pixel buffer attachments. Each
/// is left as it was when the access unit has none. `seen`, when given, is four 64-bit words to
/// which the type of every SEI message read below 256 is added as a bit, to tell what a stream
/// carries.
FOUNDATION_EXPORT void CNReadAnnexBHDRMetadata(const uint8_t *bytes, size_t length, BOOL hevc,
                                               NSData *_Nullable *_Nonnull mastering,
                                               NSData *_Nullable *_Nonnull light,
                                               uint64_t *_Nullable seen);
/// Whether HDR metadata, as the payload of its pixel buffer attachment, states what HDR can carry,
/// so damaged bytes, from the stream or the decoder, are not taken for it: a mastering display peak
/// from 100 to 10000 nits above its black level, and a content light level from 100 to 10000 nits,
/// with the frame average no brighter; a MaxCLL of 0, unknown, states nothing. Only these reach
/// tone mapping.
FOUNDATION_EXPORT BOOL CNHDRMasteringPlausible(NSData *_Nullable mastering);
FOUNDATION_EXPORT BOOL CNHDRLightPlausible(NSData *_Nullable light);
NS_ASSUME_NONNULL_END
