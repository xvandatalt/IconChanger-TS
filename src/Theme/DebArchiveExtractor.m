#import "DebArchiveExtractor.h"
#import "../Core/AppLogger.h"
#import <zlib.h>
#import <bzlib.h>
#import <compression.h>
#import "zstd.h"

@implementation DebArchiveExtractor

#pragma mark - Decompression Helpers

+ (nullable NSData *)decompressGzip:(NSData *)input {
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    if (inflateInit2(&strm, 16 + MAX_WBITS) != Z_OK) return nil;

    strm.next_in = (Bytef *)input.bytes;
    strm.avail_in = (uInt)input.length;

    NSMutableData *out = [NSMutableData dataWithCapacity:input.length * 2];
    uint8_t chunk[65536];
    int ret = Z_OK;
    do {
        strm.next_out = chunk;
        strm.avail_out = sizeof(chunk);
        ret = inflate(&strm, Z_NO_FLUSH);
        if (ret != Z_OK && ret != Z_STREAM_END) {
            inflateEnd(&strm);
            return nil;
        }
        size_t have = sizeof(chunk) - strm.avail_out;
        if (have > 0) [out appendBytes:chunk length:have];
    } while (ret != Z_STREAM_END);

    inflateEnd(&strm);
    return out;
}

+ (nullable NSData *)decompressRawDeflate:(const uint8_t *)bytes length:(size_t)length expectedSize:(size_t)expectedSize {
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    if (inflateInit2(&strm, -MAX_WBITS) != Z_OK) return nil;

    strm.next_in = (Bytef *)bytes;
    strm.avail_in = (uInt)length;

    NSMutableData *out = [NSMutableData dataWithCapacity:expectedSize > 0 ? expectedSize : length * 2];
    uint8_t chunk[65536];
    int ret = Z_OK;
    do {
        strm.next_out = chunk;
        strm.avail_out = sizeof(chunk);
        ret = inflate(&strm, Z_NO_FLUSH);
        if (ret != Z_OK && ret != Z_STREAM_END) {
            inflateEnd(&strm);
            return nil;
        }
        size_t have = sizeof(chunk) - strm.avail_out;
        if (have > 0) [out appendBytes:chunk length:have];
    } while (ret != Z_STREAM_END);

    inflateEnd(&strm);
    return out;
}

+ (nullable NSData *)decompressLZMAOrXZ:(NSData *)input {
    compression_stream stream;
    if (compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA) != COMPRESSION_STATUS_OK) {
        return nil;
    }

    stream.src_ptr = (const uint8_t *)input.bytes;
    stream.src_size = input.length;

    NSMutableData *out = [NSMutableData dataWithCapacity:input.length * 3];
    uint8_t chunk[65536];
    compression_status status = COMPRESSION_STATUS_OK;

    do {
        stream.dst_ptr = chunk;
        stream.dst_size = sizeof(chunk);
        status = compression_stream_process(&stream, 0);
        if (status == COMPRESSION_STATUS_ERROR) {
            compression_stream_destroy(&stream);
            return nil;
        }
        size_t have = sizeof(chunk) - stream.dst_size;
        if (have > 0) [out appendBytes:chunk length:have];
    } while (status == COMPRESSION_STATUS_OK);

    compression_stream_destroy(&stream);
    return (status == COMPRESSION_STATUS_END) ? out : nil;
}

+ (nullable NSData *)decompressBzip2:(NSData *)input {
    bz_stream strm;
    memset(&strm, 0, sizeof(strm));
    if (BZ2_bzDecompressInit(&strm, 0, 0) != BZ_OK) return nil;

    strm.next_in = (char *)input.bytes;
    strm.avail_in = (unsigned int)input.length;

    NSMutableData *out = [NSMutableData dataWithCapacity:input.length * 3];
    char chunk[65536];
    int ret = BZ_OK;
    do {
        strm.next_out = chunk;
        strm.avail_out = sizeof(chunk);
        ret = BZ2_bzDecompress(&strm);
        if (ret != BZ_OK && ret != BZ_STREAM_END) {
            BZ2_bzDecompressEnd(&strm);
            return nil;
        }
        size_t have = sizeof(chunk) - strm.avail_out;
        if (have > 0) [out appendBytes:chunk length:have];
    } while (ret != BZ_STREAM_END);

    BZ2_bzDecompressEnd(&strm);
    return out;
}

+ (nullable NSData *)decompressZstd:(NSData *)input {
    ZSTD_DStream *dstream = ZSTD_createDStream();
    if (!dstream) return nil;
    size_t initRes = ZSTD_initDStream(dstream);
    if (ZSTD_isError(initRes)) {
        ZSTD_freeDStream(dstream);
        return nil;
    }

    ZSTD_inBuffer inBuf = { input.bytes, input.length, 0 };
    NSMutableData *out = [NSMutableData dataWithCapacity:input.length * 3];
    uint8_t chunk[65536];

    while (inBuf.pos < inBuf.size) {
        ZSTD_outBuffer outBuf = { chunk, sizeof(chunk), 0 };
        size_t res = ZSTD_decompressStream(dstream, &outBuf, &inBuf);
        if (ZSTD_isError(res)) {
            ZSTD_freeDStream(dstream);
            return nil;
        }
        if (outBuf.pos > 0) {
            [out appendBytes:chunk length:outBuf.pos];
        }
    }

    ZSTD_freeDStream(dstream);
    return out;
}

#pragma mark - Theme Path Normalization

/// Given an archive member path (e.g. "./var/jb/Library/Themes/Felicity.theme/IconBundles/com.apple.mobilesafari-large.png"),
/// extracts the relative path starting from "<ThemeName>.theme/..." if it belongs to a .theme directory.
+ (nullable NSString *)themeRelativePathFromArchivePath:(NSString *)rawPath themeNameOut:(NSString * _Nullable * _Nullable)themeNameOut {
    NSString *clean = [rawPath stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    NSArray<NSString *> *parts = [clean pathComponents];
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSString *p = parts[i];
        if ([p isEqualToString:@".."] || [p isEqualToString:@"__MACOSX"]) return nil;
    }
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSString *p = parts[i];
        if ([p.lowercaseString hasSuffix:@".theme"] && p.length > 6) {
            if (i + 1 >= parts.count) return nil; // directory itself
            NSArray<NSString *> *sub = [parts subarrayWithRange:NSMakeRange(i, parts.count - i)];
            // Skip macOS AppleDouble metadata files (._*)
            if ([sub.lastObject hasPrefix:@"._"]) return nil;
            if (themeNameOut) *themeNameOut = p;
            return [NSString pathWithComponents:sub];
        }
    }
    return nil;
}

#pragma mark - TAR Parser (USTAR + GNU LongName + PAX)

static uint64_t parseOctal(const uint8_t *buf, size_t len) {
    uint64_t val = 0;
    size_t i = 0;
    while (i < len && (buf[i] == ' ' || buf[i] == '\0')) i++;
    while (i < len && buf[i] >= '0' && buf[i] <= '7') {
        val = (val << 3) | (uint64_t)(buf[i] - '0');
        i++;
    }
    return val;
}

+ (NSArray<NSString *> *)extractThemesFromTarData:(NSData *)tarData toThemesDirectory:(NSString *)destThemesDir {
    const uint8_t *bytes = (const uint8_t *)tarData.bytes;
    size_t totalLen = tarData.length;
    size_t offset = 0;

    NSMutableSet<NSString *> *extractedThemes = [NSMutableSet set];
    NSString *pendingLongName = nil;
    NSString *pendingPaxPath = nil;
    NSFileManager *fm = [NSFileManager defaultManager];

    while (offset + 512 <= totalLen) {
        const uint8_t *hdr = bytes + offset;
        BOOL allZero = YES;
        for (int i = 0; i < 512; i++) {
            if (hdr[i] != 0) { allZero = NO; break; }
        }
        if (allZero) break;

        uint64_t fileSize = parseOctal(hdr + 124, 12);
        char typeFlag = (char)hdr[156];
        size_t dataOffset = offset + 512;
        size_t paddedSize = ((size_t)fileSize + 511) & ~(size_t)511;
        if (dataOffset + fileSize > totalLen) break;

        if (typeFlag == 'L') {
            // GNU long filename
            size_t slen = (size_t)fileSize;
            while (slen > 0 && bytes[dataOffset + slen - 1] == '\0') slen--;
            pendingLongName = [[NSString alloc] initWithBytes:(bytes + dataOffset) length:slen encoding:NSUTF8StringEncoding];
        } else if (typeFlag == 'x') {
            // PAX extended header ("<len> path=<value>\n")
            NSString *pax = [[NSString alloc] initWithBytes:(bytes + dataOffset) length:(size_t)fileSize encoding:NSUTF8StringEncoding];
            for (NSString *line in [pax componentsSeparatedByString:@"\n"]) {
                NSRange r = [line rangeOfString:@" path="];
                if (r.location != NSNotFound) {
                    pendingPaxPath = [line substringFromIndex:r.location + r.length];
                }
            }
        } else if (typeFlag == '0' || typeFlag == '\0') {
            // Regular file
            NSString *entryPath = pendingPaxPath ?: pendingLongName;
            if (!entryPath) {
                char nameBuf[101]; memset(nameBuf, 0, sizeof(nameBuf));
                memcpy(nameBuf, hdr, 100);
                char prefixBuf[156]; memset(prefixBuf, 0, sizeof(prefixBuf));
                memcpy(prefixBuf, hdr + 345, 155);
                NSString *nameStr = [NSString stringWithUTF8String:nameBuf] ?: @"";
                NSString *prefStr = [NSString stringWithUTF8String:prefixBuf] ?: @"";
                entryPath = prefStr.length > 0 ? [prefStr stringByAppendingPathComponent:nameStr] : nameStr;
            }
            pendingLongName = nil;
            pendingPaxPath = nil;

            NSString *themeName = nil;
            NSString *relPath = [self themeRelativePathFromArchivePath:entryPath themeNameOut:&themeName];
            if (relPath && themeName) {
                NSString *fullDst = [destThemesDir stringByAppendingPathComponent:relPath];
                [fm createDirectoryAtPath:[fullDst stringByDeletingLastPathComponent]
              withIntermediateDirectories:YES attributes:nil error:nil];
                NSData *fileData = [NSData dataWithBytes:(bytes + dataOffset) length:(size_t)fileSize];
                if ([fileData writeToFile:fullDst atomically:YES]) {
                    [extractedThemes addObject:themeName];
                }
            }
        } else {
            pendingLongName = nil;
            pendingPaxPath = nil;
        }

        offset = dataOffset + paddedSize;
    }

    return [extractedThemes.allObjects sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

#pragma mark - DEB Extractor

+ (nullable NSArray<NSString *> *)extractDebAtPath:(NSString *)debPath
                                 toThemesDirectory:(NSString *)destThemesDir
                                             error:(NSError * _Nullable * _Nullable)errorOut {
    NSData *debData = [NSData dataWithContentsOfFile:debPath];
    if (!debData || debData.length < 68 || memcmp(debData.bytes, "!<arch>\n", 8) != 0) {
        if (errorOut) {
            *errorOut = [NSError errorWithDomain:@"IconChangerTS" code:100 userInfo:@{
                NSLocalizedDescriptionKey: @"Invalid .deb file (missing ar magic header)."
            }];
        }
        return nil;
    }

    const uint8_t *bytes = (const uint8_t *)debData.bytes;
    size_t total = debData.length;
    size_t pos = 8;

    NSString *dataMemberName = nil;
    NSData *dataMemberPayload = nil;

    while (pos + 60 <= total) {
        char nameBuf[17]; memset(nameBuf, 0, sizeof(nameBuf));
        memcpy(nameBuf, bytes + pos, 16);
        char sizeBuf[11]; memset(sizeBuf, 0, sizeof(sizeBuf));
        memcpy(sizeBuf, bytes + pos + 48, 10);

        long memberSize = atol(sizeBuf);
        if (memberSize < 0 || pos + 60 + (size_t)memberSize > total) break;

        NSString *name = [[NSString stringWithUTF8String:nameBuf]
                          stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" /"]];
        if ([name hasPrefix:@"data.tar"]) {
            dataMemberName = name;
            dataMemberPayload = [NSData dataWithBytes:(bytes + pos + 60) length:(size_t)memberSize];
            break;
        }

        pos += 60 + (size_t)memberSize;
        if (pos & 1) pos++; // ar entries are 2-byte aligned
    }

    if (!dataMemberName || !dataMemberPayload) {
        if (errorOut) {
            *errorOut = [NSError errorWithDomain:@"IconChangerTS" code:101 userInfo:@{
                NSLocalizedDescriptionKey: @"No data.tar.* payload found inside .deb archive."
            }];
        }
        return nil;
    }

    [[AppLogger shared] log:@"[DEB] Found %@ (%lu bytes)", dataMemberName, (unsigned long)dataMemberPayload.length];

    NSData *tarData = nil;
    if ([dataMemberName isEqualToString:@"data.tar"]) {
        tarData = dataMemberPayload;
    } else if ([dataMemberName hasSuffix:@".gz"]) {
        tarData = [self decompressGzip:dataMemberPayload];
    } else if ([dataMemberName hasSuffix:@".xz"] || [dataMemberName hasSuffix:@".lzma"]) {
        tarData = [self decompressLZMAOrXZ:dataMemberPayload];
    } else if ([dataMemberName hasSuffix:@".bz2"]) {
        tarData = [self decompressBzip2:dataMemberPayload];
    } else if ([dataMemberName hasSuffix:@".zst"]) {
        tarData = [self decompressZstd:dataMemberPayload];
    } else {
        if (errorOut) {
            *errorOut = [NSError errorWithDomain:@"IconChangerTS" code:102 userInfo:@{
                NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Unsupported compression format: %@", dataMemberName]
            }];
        }
        return nil;
    }

    if (!tarData || tarData.length < 512) {
        if (errorOut) {
            *errorOut = [NSError errorWithDomain:@"IconChangerTS" code:103 userInfo:@{
                NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to decompress %@", dataMemberName]
            }];
        }
        return nil;
    }

    NSArray<NSString *> *themes = [self extractThemesFromTarData:tarData toThemesDirectory:destThemesDir];
    if (themes.count == 0) {
        if (errorOut) {
            *errorOut = [NSError errorWithDomain:@"IconChangerTS" code:104 userInfo:@{
                NSLocalizedDescriptionKey: @"No .theme folder found inside this .deb package."
            }];
        }
        return nil;
    }
    [[AppLogger shared] log:@"[DEB] Extracted %lu theme(s): %@", (unsigned long)themes.count, [themes componentsJoinedByString:@", "]];
    return themes;
}

#pragma mark - ZIP Extractor

+ (nullable NSArray<NSString *> *)extractZipAtPath:(NSString *)zipPath
                                 toThemesDirectory:(NSString *)destThemesDir
                                             error:(NSError * _Nullable * _Nullable)errorOut {
    NSData *zipData = [NSData dataWithContentsOfFile:zipPath];
    if (!zipData || zipData.length < 22) {
        if (errorOut) {
            *errorOut = [NSError errorWithDomain:@"IconChangerTS" code:200 userInfo:@{
                NSLocalizedDescriptionKey: @"Invalid .zip file."
            }];
        }
        return nil;
    }

    const uint8_t *b = (const uint8_t *)zipData.bytes;
    size_t len = zipData.length;

    // Locate End of Central Directory (0x06054b50)
    ssize_t eocd = -1;
    size_t minSearch = (len > 65557) ? (len - 65557) : 0;
    for (ssize_t i = (ssize_t)len - 22; i >= (ssize_t)minSearch; i--) {
        if (b[i] == 0x50 && b[i+1] == 0x4b && b[i+2] == 0x05 && b[i+3] == 0x06) {
            eocd = i;
            break;
        }
    }
    if (eocd < 0) {
        if (errorOut) {
            *errorOut = [NSError errorWithDomain:@"IconChangerTS" code:201 userInfo:@{
                NSLocalizedDescriptionKey: @"ZIP central directory not found."
            }];
        }
        return nil;
    }

    uint32_t cdSize = 0, cdOffset = 0;
    memcpy(&cdSize, b + eocd + 12, 4);
    memcpy(&cdOffset, b + eocd + 16, 4);
    if ((size_t)cdOffset + (size_t)cdSize > len) return nil;

    NSMutableSet<NSString *> *extractedThemes = [NSMutableSet set];
    NSFileManager *fm = [NSFileManager defaultManager];

    size_t pos = cdOffset;
    size_t cdEnd = (size_t)cdOffset + (size_t)cdSize;
    while (pos + 46 <= cdEnd) {
        if (!(b[pos] == 0x50 && b[pos+1] == 0x4b && b[pos+2] == 0x01 && b[pos+3] == 0x02)) break;
        uint16_t method = 0, nameLen = 0, extraLen = 0, commentLen = 0;
        uint32_t compSize = 0, uncompSize = 0, localOff = 0;
        memcpy(&method,     b + pos + 10, 2);
        memcpy(&compSize,   b + pos + 20, 4);
        memcpy(&uncompSize, b + pos + 24, 4);
        memcpy(&nameLen,    b + pos + 28, 2);
        memcpy(&extraLen,   b + pos + 30, 2);
        memcpy(&commentLen, b + pos + 32, 2);
        memcpy(&localOff,   b + pos + 42, 4);

        if (pos + 46 + nameLen > cdEnd) break;
        NSString *entryName = [[NSString alloc] initWithBytes:(b + pos + 46) length:nameLen encoding:NSUTF8StringEncoding];
        pos += 46 + nameLen + extraLen + commentLen;

        if (!entryName || [entryName hasSuffix:@"/"]) continue;
        NSString *themeName = nil;
        NSString *relPath = [self themeRelativePathFromArchivePath:entryName themeNameOut:&themeName];
        if (!relPath || !themeName) continue;

        if ((size_t)localOff + 30 > len) continue;
        uint16_t lNameLen = 0, lExtraLen = 0;
        memcpy(&lNameLen,  b + localOff + 26, 2);
        memcpy(&lExtraLen, b + localOff + 28, 2);
        size_t dataStart = (size_t)localOff + 30 + lNameLen + lExtraLen;
        if (dataStart + compSize > len) continue;

        NSData *outData = nil;
        if (method == 0) {
            outData = [NSData dataWithBytes:(b + dataStart) length:compSize];
        } else if (method == 8) {
            outData = [self decompressRawDeflate:(b + dataStart) length:compSize expectedSize:uncompSize];
        }
        if (!outData) continue;

        NSString *fullDst = [destThemesDir stringByAppendingPathComponent:relPath];
        [fm createDirectoryAtPath:[fullDst stringByDeletingLastPathComponent]
      withIntermediateDirectories:YES attributes:nil error:nil];
        if ([outData writeToFile:fullDst atomically:YES]) {
            [extractedThemes addObject:themeName];
        }
    }

    NSArray<NSString *> *list = [extractedThemes.allObjects sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    if (list.count == 0 && errorOut) {
        *errorOut = [NSError errorWithDomain:@"IconChangerTS" code:202 userInfo:@{
            NSLocalizedDescriptionKey: @"No .theme folder found inside this .zip archive."
        }];
    }
    return list.count > 0 ? list : nil;
}

@end
