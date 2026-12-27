#include <assert.h>
#import "AnnexBSample.h"
int main(void) {
  @autoreleasepool {
    CMVideoFormatDescriptionRef format = NULL;
    assert(CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_H264, 640, 360, NULL, &format) ==
           noErr);
    CMSampleBufferRef sample = NULL;
    __weak id weakOwner;
    @autoreleasepool {
      const uint8_t fixture[] = {0, 0, 0, 1, 0x65, 0xab, 0xcd, 0, 0, 1, 0x41, 0xef};
      NSData *owner = [NSData dataWithBytes:fixture length:sizeof(fixture)];
      weakOwner = owner;
      assert(CNCreateAnnexBSample(owner.bytes, owner.length, owner, format, CMTimeMake(1, 60),
                                  &sample) == noErr);
      CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
      char *pointer = NULL;
      assert(CMBlockBufferGetDataPointer(block, 4, NULL, NULL, &pointer) == noErr);
      assert(pointer == (char *)owner.bytes + 4);
      assert(CMBlockBufferGetDataPointer(block, 11, NULL, NULL, &pointer) == noErr);
      assert(pointer == (char *)owner.bytes + 10);
      uint8_t actual[13];
      const uint8_t expected[] = {0, 0, 0, 3, 0x65, 0xab, 0xcd, 0, 0, 0, 2, 0x41, 0xef};
      assert(CMBlockBufferCopyDataBytes(block, 0, sizeof(actual), actual) == noErr);
      assert(memcmp(actual, expected, sizeof(actual)) == 0);
    }
    @autoreleasepool {
      assert(weakOwner != nil);
    }
    CFRelease(sample);
    sample = NULL;
    assert(weakOwner == nil);
    NSData *owner = [NSData data];
    const uint8_t empty[] = {0, 0, 1};
    assert(CNCreateAnnexBSample(empty, sizeof(empty), owner, format, kCMTimeZero, &sample) !=
               noErr &&
           !sample);
    const uint8_t noPrefix[] = {0x65, 0xab};
    assert(CNCreateAnnexBSample(noPrefix, sizeof(noPrefix), owner, format, kCMTimeZero, &sample) !=
               noErr &&
           !sample);
    NSMutableData *sliced = [NSMutableData data];
    const uint8_t aud[] = {0, 0, 0, 1, 0x09, 0xf0};
    const uint8_t sei[] = {0, 0, 1, 0x06, 0x05, 0x01, 0xaa, 0x80};
    [sliced appendBytes:aud length:sizeof aud];
    [sliced appendBytes:sei length:sizeof sei];
    for (int i = 0; i < 200; i++) {
      const uint8_t slice[] = {0, 0, 1, 0x65, (uint8_t)(0x80 | i), 0x11};
      [sliced appendBytes:slice length:sizeof slice];
    }
    assert(CNCreateAnnexBSample(sliced.bytes, sliced.length, sliced, format, kCMTimeZero,
                                &sample) == noErr &&
           sample);
    CMBlockBufferRef slicedBlock = CMSampleBufferGetDataBuffer(sample);
    assert(CMBlockBufferGetDataLength(slicedBlock) == 4 + 2 + 4 + 5 + 200 * (4 + 3));
    uint8_t lastSlice[7];
    assert(CMBlockBufferCopyDataBytes(slicedBlock, CMBlockBufferGetDataLength(slicedBlock) - 7, 7,
                                      lastSlice) == noErr);
    const uint8_t expectedLast[] = {0, 0, 0, 3, 0x65, 0x80 | 199, 0x11};
    assert(memcmp(lastSlice, expectedLast, sizeof expectedLast) == 0);
    char *slicePointer = NULL;
    assert(CMBlockBufferGetDataPointer(slicedBlock, CMBlockBufferGetDataLength(slicedBlock) - 3,
                                       NULL, NULL, &slicePointer) == noErr);
    assert(slicePointer == (char *)sliced.bytes + sliced.length - 3);
    CFRelease(sample);
    sample = NULL;
    assert(CNAnnexBHasPicture(sliced.bytes, sliced.length, NO));
    assert(!CNCopyAnnexBParameterSets(sliced.bytes, sliced.length, NO));
    const uint8_t parameters[] = {0,    0,    0,    1,    0x09, 0x10, 0,    0,    0,    1,    0x67,
                                  0x42, 0xc0, 0x2a, 0xda, 0x01, 0xe0, 0x08, 0x9f, 0x97, 0x01, 0x10,
                                  0x00, 0x00, 0x03, 0x00, 0x10, 0x00, 0x00, 0x07, 0x80, 0xf1, 0x83,
                                  0x2a, 0,    0,    1,    0x06, 0x05, 0x01, 0xaa, 0x80, 0,    0,
                                  0,    1,    0x68, 0xce, 0x0f, 0xc8, 0,    0,    0};
    assert(!CNAnnexBHasPicture(parameters, sizeof parameters, NO));
    NSData *sets = CNCopyAnnexBParameterSets(parameters, sizeof parameters, NO);
    assert(sets.length == 4 + 24 + 4 + 4);
    CMVideoFormatDescriptionRef withExtras = NULL;
    assert(CNCreateAnnexBFormat(parameters, sizeof parameters, NO, &withExtras) == noErr &&
           withExtras);
    CMVideoDimensions dimensions = CMVideoFormatDescriptionGetDimensions(withExtras);
    assert(dimensions.width == 1920 && dimensions.height == 1080);
    CFRelease(withExtras);
    // An HEVC prefix SEI with a mastering display and a content light level message, then a slice.
    // The light level's 0x00 0x00 0x03 0x01 carries an emulation prevention byte, which is removed
    const uint8_t hdr[] = {
        0,    0,    0,    1,    0x4e, 0x01,  // prefix SEI
        137,  24,   0x33, 0xc2, 0x86, 0xc4, 0x1d, 0x4c, 0x0b, 0xb8, 0x84, 0xd0, 0x3e,
        0x80, 0x3d, 0x13, 0x40, 0x42, 0x00, 0x98, 0x96, 0x80, 0x00, 0x00, 0x00, 0x32,  // 1000 nits
        144,  4,    0x01, 0x00, 0x00, 0x03, 0x01,  // MaxCLL 256, MaxFALL 1, with 0x03 inserted
        0x80,                                      // trailing bits
        0,    0,    1,    0x26, 0x01, 0xaf, 0x00,  // IDR slice
        0,    0,    1,    0x4e, 0x01, 144,  4,    0x07, 0xd0, 0x01, 0x90, 0x80  // SEI after the
                                                                                // picture
    };
    NSData *mastering = nil;
    NSData *light = nil;
    uint64_t seen[4] = {0};
    CNReadAnnexBHDRMetadata(hdr, sizeof hdr, YES, &mastering, &light, seen);
    // Both message types before the picture are seen, nothing else
    assert(seen[0] == 0 && seen[1] == 0 && seen[3] == 0);
    assert(seen[2] == ((UINT64_C(1) << (137 - 128)) | (UINT64_C(1) << (144 - 128))));
    assert(mastering.length == 24);
    const uint8_t *volume = mastering.bytes;
    assert(volume[16] == 0x00 && volume[17] == 0x98 && volume[18] == 0x96 && volume[19] == 0x80);
    const uint8_t expectedLight[] = {0x01, 0x00, 0x00, 0x01};
    assert(light.length == 4 && memcmp(light.bytes, expectedLight, 4) == 0);
    // Values HDR cannot carry, as from damaged bytes, are not taken for metadata: a mastering peak
    // above 10000 nits, and a MaxCLL of 65000 nits
    const uint8_t damaged[] = {
        0,    0,    0,    1,    0x4e, 0x01, 137,  24,   0x33, 0xc2, 0x86, 0xc4, 0x1d, 0x4c, 0x0b,
        0xb8, 0x84, 0xd0, 0x3e, 0x80, 0x3d, 0x13, 0x40, 0x42, 0x7f, 0xff, 0xff, 0xff, 0x00, 0x00,
        0x00, 0x32, 144,  4,    0xfd, 0xe8, 0x01, 0x90, 0x80, 0,    0,    1,    0x26, 0x01, 0xaf};
    NSData *damagedMastering = nil;
    NSData *damagedLight = nil;
    CNReadAnnexBHDRMetadata(damaged, sizeof damaged, YES, &damagedMastering, &damagedLight, NULL);
    assert(damagedMastering == nil && damagedLight == nil);
    // The same rules for metadata the decoder attaches: MaxCLL 0 is unknown and states nothing, 1
    // nit is damage
    const uint8_t unknownCLL[] = {0x00, 0x00, 0x01, 0x90};
    const uint8_t tinyCLL[] = {0x00, 0x01, 0x00, 0x00};
    const uint8_t brightCLL[] = {0x0f, 0xa0, 0x01, 0x90};
    assert(!CNHDRLightPlausible([NSData dataWithBytes:unknownCLL length:4]));
    assert(!CNHDRLightPlausible([NSData dataWithBytes:tinyCLL length:4]));
    assert(CNHDRLightPlausible([NSData dataWithBytes:brightCLL length:4]));
    assert(!CNHDRLightPlausible(nil) && !CNHDRMasteringPlausible(nil));
    assert(CNHDRMasteringPlausible(mastering));
    // A structure of pictures message, type 128 or 0x80 like the trailing bits, before the light
    // level does not end the messages
    const uint8_t afterPictures[] = {0,    0,    0,    1,    0x4e, 0x01, 128, 2, 0x11, 0x22, 144, 4,
                                     0x07, 0xd0, 0x01, 0x90, 0x80, 0,    0,   1, 0x26, 0x01, 0xaf};
    NSData *noMastering = nil;
    NSData *laterLight = nil;
    CNReadAnnexBHDRMetadata(afterPictures, sizeof afterPictures, YES, &noMastering, &laterLight,
                            NULL);
    const uint8_t expectedLater[] = {0x07, 0xd0, 0x01, 0x90};
    assert(!noMastering && laterLight.length == 4 &&
           memcmp(laterLight.bytes, expectedLater, 4) == 0);
    // Not HEVC, or no SEI: left as they were
    NSData *untouched = nil;
    NSData *untouchedLight = nil;
    CNReadAnnexBHDRMetadata(hdr, sizeof hdr, NO, &untouched, &untouchedLight, NULL);
    assert(!untouched && !untouchedLight);
    CFRelease(format);
    puts("PASS: Annex-B payload pointer identity, mixed prefixes, owner lifetime, malformed input, "
         "AUD/SEI, "
         "multi-slice access units and HDR metadata SEI");
  }
}
