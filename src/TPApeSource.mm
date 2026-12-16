#import "TPApeSource.h"
#import "TPApeTags.h"
#import "TPID3.h"
#include "All.h"
#include "MACLib.h"
#include "IAPETag.h"

#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/*
 * Convert an NSString path from UTF-8 to the SDK's platform-native
 * str_utfn (wchar_t). On Apple platforms wchar_t is UTF-32.
 * The UTF-16 branch keeps this helper portable if that ever changes.
 */
static APE::str_utfn *TPApeWidePath(NSString *path)
{
    NSData *data = [path dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return NULL;

    const uint8_t *p = (const uint8_t *)[data bytes];
    size_t n = (size_t)[data length];

    APE::str_utfn *out = (APE::str_utfn *)calloc(n + 1, sizeof(APE::str_utfn));
    if (!out) return NULL;

    size_t i = 0;
    size_t o = 0;

    while (i < n) {
        uint32_t cp;
        uint8_t c = p[i++];
        unsigned extra;

        if (c < 0x80) {
            cp = c;
            extra = 0;
        } else if (c >= 0xC2 && c <= 0xDF) {
            cp = c & 0x1F;
            extra = 1;
        } else if (c >= 0xE0 && c <= 0xEF) {
            cp = c & 0x0F;
            extra = 2;
        } else if (c >= 0xF0 && c <= 0xF4) {
            cp = c & 0x07;
            extra = 3;
        } else {
            free(out);
            return NULL;
        }

        if (i + extra > n) {
            free(out);
            return NULL;
        }

        for (unsigned k = 0; k < extra; ++k) {
            uint8_t tail = p[i++];
            if ((tail & 0xC0) != 0x80) {
                free(out);
                return NULL;
            }
            cp = (cp << 6) | (tail & 0x3F);
        }

        if ((extra == 1 && cp < 0x80) ||
            (extra == 2 && cp < 0x800) ||
            (extra == 3 && cp < 0x10000) ||
            cp > 0x10FFFF ||
            (cp >= 0xD800 && cp <= 0xDFFF)) {
            free(out);
            return NULL;
        }

        if (sizeof(APE::str_utfn) == 2 && cp > 0xFFFF) {
            cp -= 0x10000;
            out[o++] = (APE::str_utfn)(0xD800 + (cp >> 10));
            out[o++] = (APE::str_utfn)(0xDC00 + (cp & 0x3FF));
        } else {
            out[o++] = (APE::str_utfn)cp;
        }
    }

    out[o] = 0;
    return out;
}


// Open an APE file for metadata access. Do not impose the playback bridge's
// 16-bit PCM restriction here: metadata is useful for 8/24-bit files too.
static APE::IAPEDecompress *TPApeOpenMetadataReader(NSString *path)
{
    APE::str_utfn *widePath = TPApeWidePath(path);
    if (!widePath) return NULL;

    int error = 0;
    APE::IAPEDecompress *d =
        ::CreateIAPEDecompress(widePath, &error, true, true, false);

    free(widePath);

    if (!d || error != APE_ERROR_SUCCESS) {
        if (d) delete d;
        return NULL;
    }

    return d;
}

// Decode an APE text-field segment. APEv2 normally stores UTF-8,
// but some older Chinese rippers wrote GBK bytes into version-2000 tags.
static NSString *TPApeDecodeTagSegment(const unsigned char *bytes,
                                       size_t length)
{
    if (!bytes || length == 0) return nil;

    // APEv2 normally stores UTF-8.
    NSString *value = [[[NSString alloc]
        initWithBytes:bytes length:length
        encoding:NSUTF8StringEncoding] autorelease];

    // Legacy Chinese APE tags sometimes contain GB18030/GBK bytes.
    if (!value) {
        CFStringRef decoded = CFStringCreateWithBytes(
            kCFAllocatorDefault,
            bytes,
            (CFIndex)length,
            (CFStringEncoding)0x0632,  // GB_18030_2000
            false
        );

        // GBK fallback.
        if (!decoded) {
            decoded = CFStringCreateWithBytes(
                kCFAllocatorDefault,
                bytes,
                (CFIndex)length,
                (CFStringEncoding)0x0631,  // GBK
                false
            );
        }

        if (decoded)
            value = [(NSString *)decoded autorelease];
    }

    value = [value stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];

    return [value length] ? value : nil;
}

// Read the raw field bytes instead of asking the SDK to convert them.
// Its UTF-8 conversion replaces invalid GBK sequences with U+FFFD,
// destroying the original Chinese characters.
static NSString *TPApeStringField(APE::IAPETag *tag,
                                  const APE::str_utfn *fieldName)
{
    if (!tag || !fieldName) return nil;

    APE::IAPETagField *field = tag->GetTagField(fieldName);
    if (!field) return nil;

    int type = field->GetFieldFlags() & TAG_FIELD_FLAG_DATA_TYPE_MASK;
    if (type != TAG_FIELD_FLAG_DATA_TYPE_TEXT_UTF8) return nil;

    int size = field->GetFieldValueSize();
    const unsigned char *bytes =
        (const unsigned char *)field->GetFieldValue();

    if (!bytes || size <= 0 || size > 1024 * 1024) return nil;

    // APE text fields may contain NUL-separated multiple values.
    NSMutableArray *values = [NSMutableArray array];
    size_t offset = 0;
    size_t total = (size_t)size;

    while (offset < total) {
        size_t end = offset;
        while (end < total && bytes[end] != 0) end++;

        if (end > offset) {
            NSString *part =
                TPApeDecodeTagSegment(bytes + offset, end - offset);
            if ([part length]) [values addObject:part];
        }

        offset = end + 1;
    }

    if (![values count]) return nil;

    return [values componentsJoinedByString:@"; "];
}

// Empty and generic ripper placeholders should use the normal model fallback.
static NSString *TPApeCleanField(NSString *value)
{
    if (![value length]) return nil;

    value = [value stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];

    static NSArray *placeholders = nil;
    if (!placeholders) {
        placeholders = [[NSArray alloc] initWithObjects:
            @"Unknown",
            @"Unknown Title",
            @"Unknown Album",
            @"Unknown Artist",
            @"N/A",
            @"None",
            nil];
    }

    for (NSString *placeholder in placeholders) {
        if ([value caseInsensitiveCompare:placeholder] == NSOrderedSame)
            return nil;
    }

    return [value length] ? value : nil;
}

// Exact Audio Copy sometimes stores its source image path as the track title.
// Never display a Windows drive path as a song title.
static NSString *TPApeCleanTitle(NSString *value)
{
    value = TPApeCleanField(value);
    if (![value length]) return nil;

    if ([value length] >= 3) {
        unichar first = [value characterAtIndex:0];
        unichar colon = [value characterAtIndex:1];
        unichar slash = [value characterAtIndex:2];

        BOOL driveLetter =
            ((first >= 'A' && first <= 'Z') ||
             (first >= 'a' && first <= 'z'));

        if (driveLetter && colon == ':' &&
            (slash == 0x5C || slash == '/')) {
            return nil;
        }
    }

    return value;
}

// APE cover-art fields contain an image extension / filename, a NUL byte,
// then the actual image bytes. Return only valid JPEG or PNG image data.
static BOOL TPApeFindArtwork(APE::IAPETag *tag,
                             const unsigned char **imageBytes,
                             size_t *imageLength)
{
    if (imageBytes) *imageBytes = NULL;
    if (imageLength) *imageLength = 0;
    if (!tag) return NO;

    APE::IAPETagField *field =
        tag->GetTagField(APE_TAG_FIELD_COVER_ART_FRONT);

    if (!field) return NO;

    int flags = field->GetFieldFlags();
    if ((flags & TAG_FIELD_FLAG_DATA_TYPE_MASK) !=
        TAG_FIELD_FLAG_DATA_TYPE_BINARY)
        return NO;

    int total = field->GetFieldValueSize();
    const unsigned char *raw =
        (const unsigned char *)field->GetFieldValue();

    if (!raw || total < 5) return NO;

    const unsigned char *separator =
        (const unsigned char *)memchr(raw, 0, (size_t)total);

    if (!separator) return NO;

    size_t offset = (size_t)(separator - raw) + 1;
    if (offset >= (size_t)total) return NO;

    const unsigned char *data = raw + offset;
    size_t length = (size_t)total - offset;

    BOOL jpeg = length >= 3 &&
                data[0] == 0xFF &&
                data[1] == 0xD8 &&
                data[2] == 0xFF;

    static const unsigned char pngSignature[8] = {
        0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A
    };

    BOOL png = length >= sizeof(pngSignature) &&
               memcmp(data, pngSignature, sizeof(pngSignature)) == 0;

    if (!jpeg && !png) return NO;

    if (imageBytes) *imageBytes = data;
    if (imageLength) *imageLength = length;
    return YES;
}

// Read APE tags and duration for the library scanner.
extern "C" TPID3Info *TPApeReadTagsForPath(NSString *path)
{
    APE::IAPEDecompress *d = TPApeOpenMetadataReader(path);
    if (!d) return nil;

    TPID3Info *info = [[[TPID3Info alloc] init] autorelease];

    int sampleRate =
        (int)d->GetInfo(APE::IAPEDecompress::APE_INFO_SAMPLE_RATE);

    APE::int64 totalBlocks =
        d->GetInfo(APE::IAPEDecompress::APE_DECOMPRESS_TOTAL_BLOCKS);

    if (sampleRate > 0 && totalBlocks > 0) {
        info.duration = (double)totalBlocks / (double)sampleRate;
    }

    APE::IAPETag *tag = d->GetTag();

    if (tag) {
        info.title = TPApeCleanTitle(
            TPApeStringField(tag, APE_TAG_FIELD_TITLE));
        info.artist = TPApeCleanField(
            TPApeStringField(tag, APE_TAG_FIELD_ARTIST));
        info.albumArtist = TPApeCleanField(
            TPApeStringField(tag, APE_TAG_FIELD_ALBUM_ARTIST));
        info.album = TPApeCleanField(
            TPApeStringField(tag, APE_TAG_FIELD_ALBUM));

        int track = tag->GetFieldNumber(APE_TAG_FIELD_TRACK, 0);
        int disc = tag->GetFieldNumber(APE_TAG_FIELD_DISC, 0);
        int year = tag->GetFieldNumber(APE_TAG_FIELD_YEAR, 0);

        info.trackNumber = track > 0 ? track : 0;
        info.discNumber = disc > 0 ? disc : 0;
        info.year = year > 0 ? year : 0;

        const unsigned char *coverBytes = NULL;
        size_t coverLength = 0;
        info.hasArtwork =
            TPApeFindArtwork(tag, &coverBytes, &coverLength) ? YES : NO;
    }

    delete d;
    return info;
}

// Read embedded front-cover image on demand, not during every library scan.
extern "C" NSData *TPApeReadArtworkForPath(NSString *path)
{
    APE::IAPEDecompress *d = TPApeOpenMetadataReader(path);
    if (!d) return nil;

    NSData *artwork = nil;
    APE::IAPETag *tag = d->GetTag();

    const unsigned char *bytes = NULL;
    size_t length = 0;

    if (TPApeFindArtwork(tag, &bytes, &length)) {
        artwork = [NSData dataWithBytes:bytes length:length];
    }

    delete d;
    return artwork;
}

@implementation TPApeSource

- (void)dealloc
{
    if (_decoder) {
        delete (APE::IAPEDecompress *)_decoder;
        _decoder = NULL;
    }
    [super dealloc];
}

- (BOOL)openPath:(NSString *)path
{
    if (_decoder) {
        delete (APE::IAPEDecompress *)_decoder;
        _decoder = NULL;
    }

    _channels = 0;
    _sampleRate = 0;
    _totalFrames = 0;

    APE::str_utfn *widePath = TPApeWidePath(path);
    if (!widePath) return NO;

    int error = 0;
    APE::IAPEDecompress *d =
        ::CreateIAPEDecompress(widePath, &error, true, true, false);

    free(widePath);

    if (!d || error != 0) {
        if (d) delete d;
        return NO;
    }

    // iPad 2 has two CPU cores; one decoder thread avoids excess contention.
    d->SetNumberOfThreads(1);

    int channels = (int)d->GetInfo(APE::IAPEDecompress::APE_INFO_CHANNELS);
    int bits = (int)d->GetInfo(APE::IAPEDecompress::APE_INFO_BITS_PER_SAMPLE);
    int rate = (int)d->GetInfo(APE::IAPEDecompress::APE_INFO_SAMPLE_RATE);
    int blockAlign = (int)d->GetInfo(APE::IAPEDecompress::APE_INFO_BLOCK_ALIGN);
    int flags = (int)d->GetInfo(APE::IAPEDecompress::APE_INFO_FORMAT_FLAGS);

    // First implementation: signed 16-bit little-endian PCM, mono or stereo.
    // SDK format flags: big-endian = bit 9; floating-point = bit 12.
    if ((channels != 1 && channels != 2) ||
        bits != 16 ||
        rate < 8000 ||
        blockAlign != channels * 2 ||
        (flags & (1 << 9)) ||
        (flags & (1 << 12))) {
        delete d;
        return NO;
    }

    APE::int64 frames =
        d->GetInfo(APE::IAPEDecompress::APE_DECOMPRESS_TOTAL_BLOCKS);

    if (frames <= 0) {
        delete d;
        return NO;
    }

    _decoder = d;
    _channels = channels;
    _sampleRate = (double)rate;
    _totalFrames = (long long)frames;
    return YES;
}

- (int)channels
{
    return _channels;
}

- (double)sampleRate
{
    return _sampleRate;
}

- (long long)totalFrames
{
    return _totalFrames;
}

- (int)readFrames:(int16_t *)dst max:(int)maxFrames
{
    if (!_decoder || !dst || maxFrames <= 0) return 0;

    APE::int64 retrieved = 0;
    APE::IAPEDecompress *d = (APE::IAPEDecompress *)_decoder;

    APE::IAPEDecompress::APE_GET_DATA_PROCESSING processing;
    processing.bApplyFloatProcessing = false;
    processing.bApplySigned8BitProcessing = false;
    processing.bApplyBigEndianProcessing = false;

    int result = d->GetData(
        (unsigned char *)dst,
        (APE::int64)maxFrames,
        &retrieved,
        &processing
    );

    if (result != 0 || retrieved <= 0) return 0;
    if (retrieved > maxFrames) retrieved = maxFrames;

    return (int)retrieved;
}

- (void)seekToFrame:(long long)frame
{
    if (!_decoder) return;

    if (frame < 0) frame = 0;
    if (frame > _totalFrames) frame = _totalFrames;

    ((APE::IAPEDecompress *)_decoder)->Seek((APE::int64)frame);
}

- (BOOL)supportsGapless
{
    return YES;
}

@end
