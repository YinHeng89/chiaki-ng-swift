// Checks the HDR metadata SEI reader against a clip x265 encoded with known HDR10 metadata: a
// mastering display up to 1000 nits, MaxCLL 1000 and MaxFALL 400.
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>

#import "AnnexBSample.h"

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    assert(argc == 2);
    NSData *clip = [NSData dataWithContentsOfFile:@(argv[1])];
    assert(clip.length > 0);
    NSData *mastering = nil;
    NSData *light = nil;
    uint64_t seen[4] = {0};
    // The first access unit: the reader stops at its picture
    CNReadAnnexBHDRMetadata(clip.bytes, clip.length, YES, &mastering, &light, seen);
    assert(seen[2] & (UINT64_C(1) << (137 - 128)));
    assert(seen[2] & (UINT64_C(1) << (144 - 128)));
    assert(mastering.length == 24);
    const uint8_t *volume = mastering.bytes;
    const uint32_t peak = (uint32_t)volume[16] << 24 | (uint32_t)volume[17] << 16 |
                          (uint32_t)volume[18] << 8 | volume[19];
    assert(peak == 10000000);
    const uint8_t expected[] = {0x03, 0xe8, 0x01, 0x90};
    assert(light.length == 4 && memcmp(light.bytes, expected, 4) == 0);
    puts("PASS: HDR metadata SEI read from an x265 HDR10 clip");
  }
  return 0;
}
