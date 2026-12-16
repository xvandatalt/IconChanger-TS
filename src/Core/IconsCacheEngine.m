#import "IconsCacheEngine.h"
#import "AppEnumerator.h"
#import "BackupManager.h"
#import "RootHelper.h"
#import "AppLogger.h"
#import <dlfcn.h>
#import <objc/message.h>

static NSString * const kDefaultIconsCacheDir = @"/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.lsd.iconscache/Library/Caches/com.apple.IconsCache";

// Declare private IconServices selectors via protocol so ARC handles init/ownership cleanly without colliding with CoreImage's digest
@protocol IconServicesIconSPI <NSObject>
@optional
- (instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier;
- (void)prepareImagesForImageDescriptors:(NSArray *)descriptors;
- (id<IconServicesIconSPI>)imageForDescriptor:(id)descriptor;
- (id<IconServicesIconSPI>)imageForImageDescriptor:(id)descriptor;
- (CGImageRef)CGImageForImageDescriptor:(id)descriptor;
- (NSUUID *)uuid;
- (NSUUID *)UUID;
- (NSUUID *)digest;
- (NSUUID *)_digest;
- (id<IconServicesIconSPI>)_identity;
+ (id)imageDescriptorNamed:(NSString *)name;
+ (id)sharedInstance;
- (NSURL *)cacheURL;
@end

#pragma pack(push, 1)
typedef struct {
    uint32_t version;
    float    widthPt;
    float    heightPt;
    uint32_t scale;
    uint32_t payloadSize;
    float    minWidthPt;
    float    minHeightPt;
    uint32_t flags;
} ISDataHeader;
#pragma pack(pop)

@implementation IconsCacheEntry
@end

@implementation IconsCacheApplyResult
@end

@interface IconsCacheEngine ()
@property (nonatomic, copy) NSString *activeIconsCacheDir;
@property (nonatomic, strong) NSDictionary<NSData *, NSArray<IconsCacheEntry *> *> *indexMap;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *previewCache;
@property (nonatomic, strong) NSCache<NSString *, NSUUID *> *digestCache;
@property (nonatomic, assign) BOOL iconServicesLoaded;
@property (nonatomic, assign) BOOL indexLoadAttempted;
@end

@implementation IconsCacheEngine

+ (instancetype)shared {
    static IconsCacheEngine *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[IconsCacheEngine alloc] init];
    });
    return inst;
}

+ (NSString *)iconsCacheDirectory {
    return [[self shared] activeIconsCacheDir] ?: kDefaultIconsCacheDir;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _activeIconsCacheDir = kDefaultIconsCacheDir;
        _previewCache = [[NSCache alloc] init];
        _previewCache.countLimit = 250;
        _digestCache = [[NSCache alloc] init];
        _digestCache.countLimit = 500;
        _indexMap = @{};
    }
    return self;
}

- (void)ensureIconServicesLoaded {
    if (self.iconServicesLoaded) return;
    void *h = dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_NOW);
    if (h) {
        self.iconServicesLoaded = YES;
    } else {
        [[AppLogger shared] log:@"[ERR] dlopen IconServices failed: %s", dlerror()];
    }
}

- (NSString *)workTempDirectory {
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"IconsCacheTSWork"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (nullable NSData *)readCacheFileAtPath:(NSString *)cachePath logError:(BOOL)logError {
    NSData *direct = [NSData dataWithContentsOfFile:cachePath];
    if (direct && direct.length > 0) return direct;

    NSString *tmpDst = [[self workTempDirectory] stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"r_%@.bin", [[NSUUID UUID] UUIDString]]];
    NSString *out = nil;
    int rc = spawnRootHelper(@[@"copy-out", cachePath, tmpDst], &out);
    if (rc != 0) {
        if (logError) {
            [[AppLogger shared] log:@"[ERR] copy-out failed (rc=%d) for %@: %@",
             rc, cachePath, [out stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]]];
        }
        return nil;
    }
    NSData *data = [NSData dataWithContentsOfFile:tmpDst];
    [[NSFileManager defaultManager] removeItemAtPath:tmpDst error:nil];
    return data;
}

- (nullable NSData *)readCacheFileAtPath:(NSString *)cachePath {
    return [self readCacheFileAtPath:cachePath logError:NO];
}

- (BOOL)discoverIconsCacheDirectory {
    // 1. Ask IconServices' own ISIconCacheClient for the live cacheURL
    [self ensureIconServicesLoaded];
    Class clientClass = NSClassFromString(@"ISIconCacheClient");
    if (clientClass && [clientClass respondsToSelector:@selector(sharedInstance)]) {
        id<IconServicesIconSPI> client = [(Class<IconServicesIconSPI>)clientClass sharedInstance];
        if (client && [client respondsToSelector:@selector(cacheURL)]) {
            NSURL *url = [client cacheURL];
            if ([url isKindOfClass:[NSURL class]] && url.path.length > 0) {
                self.activeIconsCacheDir = url.path;
                [[AppLogger shared] log:@"[CACHE] ISIconCacheClient cacheURL = %@", url.path];
            }
        }
    }

    // 2. Ask RootHelper to verify/discover the actual store.index directory on disk
    NSString *out = nil;
    int rc = spawnRootHelper(@[@"discover-cache"], &out);
    NSString *trimmed = [out stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (rc == 0 && [trimmed hasPrefix:@"CACHE_DIR:"]) {
        NSString *found = [trimmed substringFromIndex:10];
        if (found.length > 0) {
            self.activeIconsCacheDir = found;
            [[AppLogger shared] log:@"[CACHE] Discovered active cache dir: %@", found];
            return YES;
        }
    }

    [[AppLogger shared] log:@"[WARN] discover-cache rc=%d: %@", rc, trimmed];
    return NO;
}

- (BOOL)reloadStoreIndex {
    self.indexLoadAttempted = YES;
    BOOL found = [self discoverIconsCacheDirectory];
    if (!found) {
        // After TrollStore "Rebuild Icon Cache", iconservicesagent can still hold an unlinked fd to the deleted store.index.
        // Restarting iconservicesagent (without respringing SpringBoard) forces it to create a fresh store.index on disk.
        [[AppLogger shared] log:@"[CACHE] store.index missing on disk; restarting iconservicesagent & warming cache..."];
        NSString *out = nil;
        spawnRootHelper(@[@"restart-iconservices"], &out);
        usleep(350000);
        [self digestUUIDForBundleIdentifier:@"com.apple.mobilesafari" ensureCached:YES];
        usleep(400000);
        [self discoverIconsCacheDirectory];
    }

    NSString *indexPath = [self.activeIconsCacheDir stringByAppendingPathComponent:@"store.index"];
    NSData *idxData = [self readCacheFileAtPath:indexPath logError:YES];
    if (!idxData || idxData.length < 32) {
        [[AppLogger shared] log:@"[ERR] Failed to read store.index at %@", indexPath];
        return NO;
    }

    const uint8_t *bytes = (const uint8_t *)idxData.bytes;
    uint32_t version = 0, valid = 0, entryCount = 0;
    memcpy(&version, bytes + 0, 4);
    memcpy(&valid, bytes + 4, 4);
    memcpy(&entryCount, bytes + 8, 4);

    // Build key_uuid (16-byte NSData) -> list of unique IconsCacheEntry
    NSMutableDictionary<NSData *, NSMutableArray<IconsCacheEntry *> *> *map = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSData *, NSMutableSet<NSString *> *> *seenPerKey = [NSMutableDictionary dictionary];

    // Scan 4-byte aligned offsets for active 152-byte nodes (flags == 1, valid dimensions, UUIDv3 key)
    NSUInteger limit = (idxData.length > 120) ? (idxData.length - 120) : 0;
    for (NSUInteger e = 32; e < limit; e += 4) {
        uint32_t flags = 0;
        memcpy(&flags, bytes + e, 4);
        if (flags != 1) continue;

        uint32_t scale = 0;
        memcpy(&scale, bytes + e + 44, 4);
        if (scale < 1 || scale > 4) continue;

        double minSz = 0, w = 0, h = 0;
        memcpy(&minSz, bytes + e + 20, 8);
        memcpy(&w,     bytes + e + 28, 8);
        memcpy(&h,     bytes + e + 36, 8);

        if (!(w >= 8.0 && w <= 1024.0 && h >= 8.0 && h <= 1024.0 && minSz >= 0.0 && minSz <= 1024.0)) {
            continue;
        }
        // Check that w and h are finite integer-ish point sizes
        if (w != floor(w) || h != floor(h)) continue;

        // Verify data_uuid is non-zero
        const uint8_t *dataPtr = bytes + e + 64;
        BOOL allZero = YES;
        for (int k = 0; k < 16; k++) {
            if (dataPtr[k] != 0) { allZero = NO; break; }
        }
        if (allZero) continue;

        NSData *keyData = [NSData dataWithBytes:(bytes + e + 4) length:16];
        uuid_t du;
        memcpy(du, dataPtr, 16);
        NSString *uuidStr = [[[NSUUID alloc] initWithUUIDBytes:du] UUIDString];

        NSMutableSet<NSString *> *seen = seenPerKey[keyData];
        if (!seen) {
            seen = [NSMutableSet set];
            seenPerKey[keyData] = seen;
        }
        if ([seen containsObject:uuidStr]) continue;
        [seen addObject:uuidStr];

        IconsCacheEntry *entry = [[IconsCacheEntry alloc] init];
        entry.dataUUID = uuidStr;
        entry.filePath = [self.activeIconsCacheDir stringByAppendingPathComponent:[uuidStr stringByAppendingString:@".isdata"]];
        entry.widthPt = w;
        entry.heightPt = h;
        entry.scale = scale;

        NSMutableArray<IconsCacheEntry *> *arr = map[keyData];
        if (!arr) {
            arr = [NSMutableArray array];
            map[keyData] = arr;
        }
        [arr addObject:entry];
    }

    // Sort each app's entries largest-first
    for (NSMutableArray<IconsCacheEntry *> *arr in map.allValues) {
        [arr sortUsingComparator:^NSComparisonResult(IconsCacheEntry *a, IconsCacheEntry *b) {
            double areaA = a.widthPt * a.heightPt * a.scale;
            double areaB = b.widthPt * b.heightPt * b.scale;
            if (areaA > areaB) return NSOrderedAscending;
            if (areaA < areaB) return NSOrderedDescending;
            return NSOrderedSame;
        }];
    }

    self.indexMap = [map copy];
    [[AppLogger shared] log:@"[INDEX] Loaded store.index (ver=%u, entries=%u, uniqueKeys=%lu)",
     version, entryCount, (unsigned long)self.indexMap.count];
    return YES;
}

- (nullable NSUUID *)digestUUIDForBundleIdentifier:(NSString *)bundleID ensureCached:(BOOL)ensureCached {
    if (bundleID.length == 0) return nil;
    if (!ensureCached) {
        NSUUID *cached = [self.digestCache objectForKey:bundleID];
        if (cached) return cached;
    }

    @synchronized (self) {
        if (!ensureCached) {
            NSUUID *cached = [self.digestCache objectForKey:bundleID];
            if (cached) return cached;
        }

        [self ensureIconServicesLoaded];
        Class ISIconClass = NSClassFromString(@"ISIcon");
        Class ISBundleIconClass = NSClassFromString(@"ISBundleIcon");

        id<IconServicesIconSPI> icon = nil;
        if (ISIconClass) {
            icon = [(id<IconServicesIconSPI>)[ISIconClass alloc] initWithBundleIdentifier:bundleID];
        }
        if (!icon && ISBundleIconClass) {
            icon = [(id<IconServicesIconSPI>)[ISBundleIconClass alloc] initWithBundleIdentifier:bundleID];
        }
        if (!icon) return nil;

        if (ensureCached) {
            Class ISImageDescriptorClass = NSClassFromString(@"ISImageDescriptor");
            if (ISImageDescriptorClass && [ISImageDescriptorClass respondsToSelector:@selector(imageDescriptorNamed:)]) {
                id desc = [(Class<IconServicesIconSPI>)ISImageDescriptorClass imageDescriptorNamed:@"com.apple.IconServices.ImageDescriptor.HomeScreen"];
                if (desc && [icon respondsToSelector:@selector(prepareImagesForImageDescriptors:)]) {
                    [icon prepareImagesForImageDescriptors:@[desc]];
                }
                if (desc && [icon respondsToSelector:@selector(CGImageForImageDescriptor:)]) {
                    CGImageRef cg = [icon CGImageForImageDescriptor:desc];
                    (void)cg;
                }
            }
        }

        NSUUID *digest = nil;
        if ([icon respondsToSelector:@selector(digest)]) {
            id v = [icon digest];
            if ([v isKindOfClass:[NSUUID class]]) digest = v;
        }
        if (!digest && [icon respondsToSelector:@selector(_digest)]) {
            id v = [icon _digest];
            if ([v isKindOfClass:[NSUUID class]]) digest = v;
        }
        if (!digest && [icon respondsToSelector:@selector(_identity)]) {
            id<IconServicesIconSPI> ident = [icon _identity];
            if (ident && [ident respondsToSelector:@selector(digest)]) {
                id v = [ident digest];
                if ([v isKindOfClass:[NSUUID class]]) digest = v;
            }
        }

        if (digest) {
            [self.digestCache setObject:digest forKey:bundleID];
        }
        return digest;
    }
}

- (NSArray<IconsCacheEntry *> *)directImageUUIDEntriesForBundleIdentifier:(NSString *)bundleID {
    @synchronized (self) {
        [self ensureIconServicesLoaded];
        Class ISIconClass = NSClassFromString(@"ISIcon");
        Class ISDescClass = NSClassFromString(@"ISImageDescriptor");
        if (!ISIconClass || !ISDescClass) return @[];

        id<IconServicesIconSPI> icon = [(id<IconServicesIconSPI>)[ISIconClass alloc] initWithBundleIdentifier:bundleID];
        if (!icon) return @[];

        NSArray<NSString *> *descNames = @[
            @"com.apple.IconServices.ImageDescriptor.HomeScreen",
            @"com.apple.IconServices.ImageDescriptor.Spotlight",
            @"com.apple.IconServices.ImageDescriptor.TableUIName",
            @"com.apple.IconServices.ImageDescriptor.Notification"
        ];
        NSMutableArray *descs = [NSMutableArray array];
        for (NSString *dn in descNames) {
            if ([ISDescClass respondsToSelector:@selector(imageDescriptorNamed:)]) {
                id d = [(Class<IconServicesIconSPI>)ISDescClass imageDescriptorNamed:dn];
                if (d) [descs addObject:d];
            }
        }
        if (descs.count > 0 && [icon respondsToSelector:@selector(prepareImagesForImageDescriptors:)]) {
            [icon prepareImagesForImageDescriptors:descs];
        }

        NSMutableArray<IconsCacheEntry *> *found = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (id d in descs) {
            id<IconServicesIconSPI> img = nil;
            if ([icon respondsToSelector:@selector(imageForDescriptor:)]) {
                img = [icon imageForDescriptor:d];
            } else if ([icon respondsToSelector:@selector(imageForImageDescriptor:)]) {
                img = [icon imageForImageDescriptor:d];
            }
            if (!img) continue;
            NSUUID *u = nil;
            if ([img respondsToSelector:@selector(uuid)]) u = [img uuid];
            else if ([img respondsToSelector:@selector(UUID)]) u = [img UUID];
            if (![u isKindOfClass:[NSUUID class]]) continue;
            NSString *uStr = [u UUIDString];
            if ([seen containsObject:uStr]) continue;
            [seen addObject:uStr];

            IconsCacheEntry *entry = [[IconsCacheEntry alloc] init];
            entry.dataUUID = uStr;
            entry.filePath = [self.activeIconsCacheDir stringByAppendingPathComponent:[uStr stringByAppendingString:@".isdata"]];
            entry.widthPt = 60.0;
            entry.heightPt = 60.0;
            entry.scale = 3;
            [found addObject:entry];
        }
        return found;
    }
}

- (NSArray<IconsCacheEntry *> *)entriesForBundleIdentifier:(NSString *)bundleID {
    if (!self.indexLoadAttempted) {
        [self reloadStoreIndex];
    }
    if (self.indexMap.count > 0) {
        NSUUID *digest = [self digestUUIDForBundleIdentifier:bundleID ensureCached:NO];
        if (digest) {
            uuid_t u;
            [digest getUUIDBytes:u];
            NSData *key = [NSData dataWithBytes:u length:16];
            NSArray<IconsCacheEntry *> *arr = self.indexMap[key];
            if (arr.count > 0) return arr;
        }
    }
    // Fallback: query ISImage.uuid directly via IconServices XPC (works even if store.index is missing on disk)
    return [self directImageUUIDEntriesForBundleIdentifier:bundleID];
}

- (nullable UIImage *)decodeIsDataBytes:(NSData *)data isMasked:(BOOL * _Nullable)isMaskedOut {
    if (!data || data.length < sizeof(ISDataHeader)) return nil;
    ISDataHeader hdr;
    memcpy(&hdr, data.bytes, sizeof(ISDataHeader));
    int wPx = (int)llroundf(hdr.widthPt * (float)hdr.scale);
    int hPx = (int)llroundf(hdr.heightPt * (float)hdr.scale);
    size_t expected = (size_t)wPx * (size_t)hPx * 4;
    if (wPx <= 0 || hPx <= 0 || data.length < sizeof(ISDataHeader) + expected) return nil;

    const uint8_t *pixels = (const uint8_t *)data.bytes + sizeof(ISDataHeader);
    if (isMaskedOut) *isMaskedOut = (pixels[3] == 0);

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, wPx, hPx, 8, wPx * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;

    memcpy(CGBitmapContextGetData(ctx), pixels, expected);
    CGImageRef cgImg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!cgImg) return nil;

    UIImage *img = [UIImage imageWithCGImage:cgImg scale:(CGFloat)hdr.scale orientation:UIImageOrientationUp];
    CGImageRelease(cgImg);
    return img;
}

- (nullable UIImage *)previewIconForBundleIdentifier:(NSString *)bundleID {
    UIImage *cached = [self.previewCache objectForKey:bundleID];
    if (cached) return cached;

    NSArray<IconsCacheEntry *> *entries = [self entriesForBundleIdentifier:bundleID];
    UIImage *best = nil;
    for (IconsCacheEntry *e in entries) {
        NSData *d = [self readCacheFileAtPath:e.filePath];
        if (!d) continue;
        BOOL masked = NO;
        UIImage *img = [self decodeIsDataBytes:d isMasked:&masked];
        if (img) {
            best = img;
            if (masked) break;
        }
    }
    if (best) {
        [self.previewCache setObject:best forKey:bundleID];
    }
    return best;
}

- (void)invalidatePreviewCacheForBundleID:(nullable NSString *)bundleID {
    if (bundleID) {
        [self.previewCache removeObjectForKey:bundleID];
    } else {
        [self.previewCache removeAllObjects];
    }
}

- (nullable NSData *)buildPatchedIsDataFromOriginal:(NSData *)origData replacementImage:(UIImage *)replacementImage {
    if (!origData || origData.length < sizeof(ISDataHeader) || !replacementImage) return nil;
    ISDataHeader hdr;
    memcpy(&hdr, origData.bytes, sizeof(ISDataHeader));
    int wPx = (int)llroundf(hdr.widthPt * (float)hdr.scale);
    int hPx = (int)llroundf(hdr.heightPt * (float)hdr.scale);
    size_t pixelBytes = (size_t)wPx * (size_t)hPx * 4;
    if (wPx <= 0 || hPx <= 0 || origData.length < sizeof(ISDataHeader) + pixelBytes) return nil;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, wPx, hPx, 8, wPx * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;

    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextTranslateCTM(ctx, 0, hPx);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    UIGraphicsPushContext(ctx);
    [replacementImage drawInRect:CGRectMake(0, 0, wPx, hPx)];
    UIGraphicsPopContext();

    uint8_t *newPixels = (uint8_t *)CGBitmapContextGetData(ctx);
    const uint8_t *origPixels = (const uint8_t *)origData.bytes + sizeof(ISDataHeader);

    if (origPixels[3] == 0) {
        for (size_t i = 0; i < pixelBytes; i += 4) {
            uint8_t maskA = origPixels[i + 3];
            if (maskA == 0) {
                newPixels[i] = 0; newPixels[i+1] = 0; newPixels[i+2] = 0; newPixels[i+3] = 0;
            } else if (maskA < 255) {
                uint32_t m = maskA;
                newPixels[i]   = (uint8_t)((newPixels[i]   * m + 127) / 255);
                newPixels[i+1] = (uint8_t)((newPixels[i+1] * m + 127) / 255);
                newPixels[i+2] = (uint8_t)((newPixels[i+2] * m + 127) / 255);
                newPixels[i+3] = (uint8_t)((newPixels[i+3] * m + 127) / 255);
            }
        }
    }

    NSMutableData *patched = [NSMutableData dataWithCapacity:sizeof(ISDataHeader) + pixelBytes];
    [patched appendBytes:&hdr length:sizeof(ISDataHeader)];
    [patched appendBytes:newPixels length:pixelBytes];
    CGContextRelease(ctx);
    return patched;
}

- (IconsCacheApplyResult *)applyIconMap:(NSDictionary<NSString *, id> *)bundleToImageOrPath
                               progress:(nullable IconsCacheProgressBlock)progress {
    IconsCacheApplyResult *result = [[IconsCacheApplyResult alloc] init];
    NSSet<NSString *> *excluded = [AppEnumerator excludedBundleIDs];
    [self reloadStoreIndex];

    NSString *batchDir = [[self workTempDirectory] stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"batch_%@", [[NSUUID UUID] UUIDString]]];
    [[NSFileManager defaultManager] createDirectoryAtPath:batchDir withIntermediateDirectories:YES attributes:nil error:nil];

    NSMutableArray<NSDictionary<NSString *, NSString *> *> *writeManifest = [NSMutableArray array];
    NSArray<NSString *> *bundleIDs = bundleToImageOrPath.allKeys;
    NSUInteger total = bundleIDs.count;
    NSUInteger idx = 0;

    // Pre-warm any apps not yet present in store.index in one pass, then reload store.index once
    NSMutableArray<NSString *> *missingApps = [NSMutableArray array];
    for (NSString *bundleID in bundleIDs) {
        if ([excluded containsObject:bundleID]) continue;
        if ([self entriesForBundleIdentifier:bundleID].count == 0) {
            [missingApps addObject:bundleID];
        }
    }
    if (missingApps.count > 0) {
        if (progress) {
            progress(0, total, [NSString stringWithFormat:@"Warming cache for %lu app(s)...", (unsigned long)missingApps.count]);
        }
        for (NSString *bid in missingApps) {
            [self digestUUIDForBundleIdentifier:bid ensureCached:YES];
        }
        usleep(300000);
        [self reloadStoreIndex];
    }

    for (NSString *bundleID in bundleIDs) {
        idx++;
        if ([excluded containsObject:bundleID]) {
            result.appsSkipped++;
            continue;
        }

        if (progress) {
            progress(idx, total, [NSString stringWithFormat:@"Preparing %@ (%lu/%lu)...",
                                  bundleID, (unsigned long)idx, (unsigned long)total]);
        }

        id val = bundleToImageOrPath[bundleID];
        UIImage *img = nil;
        if ([val isKindOfClass:[UIImage class]]) {
            img = (UIImage *)val;
        } else if ([val isKindOfClass:[NSString class]]) {
            img = [UIImage imageWithContentsOfFile:(NSString *)val];
        }
        if (!img) {
            result.appsSkipped++;
            continue;
        }

        NSArray<IconsCacheEntry *> *entries = [self entriesForBundleIdentifier:bundleID];
        if (entries.count == 0) {
            result.appsSkipped++;
            continue;
        }

        BOOL appHadAnyFile = NO;
        for (IconsCacheEntry *entry in entries) {
            NSString *filename = entry.filePath.lastPathComponent;
            // Always prefer immutable backup as clean source for header + squircle mask
            NSData *origData = [[BackupManager shared] originalBackupDataForFilename:filename];
            if (!origData) {
                origData = [self readCacheFileAtPath:entry.filePath];
                if (origData) {
                    [[BackupManager shared] recordOriginalBackupData:origData filename:filename forBundleID:bundleID];
                }
            }
            if (!origData) continue;

            NSData *patched = [self buildPatchedIsDataFromOriginal:origData replacementImage:img];
            if (!patched) continue;

            NSString *tmpPath = [batchDir stringByAppendingPathComponent:filename];
            if ([patched writeToFile:tmpPath atomically:YES]) {
                [writeManifest addObject:@{ @"src": tmpPath, @"dst": entry.filePath }];
                appHadAnyFile = YES;
            }
        }

        if (appHadAnyFile) {
            result.appsProcessed++;
            [self invalidatePreviewCacheForBundleID:bundleID];
        } else {
            result.appsSkipped++;
        }
    }

    if (writeManifest.count > 0) {
        if (progress) {
            progress(total, total, [NSString stringWithFormat:@"Writing %lu .isdata files as root...",
                                    (unsigned long)writeManifest.count]);
        }
        NSString *manifestPath = [batchDir stringByAppendingPathComponent:@"manifest.json"];
        NSData *json = [NSJSONSerialization dataWithJSONObject:writeManifest options:0 error:nil];
        [json writeToFile:manifestPath atomically:YES];

        NSString *out = nil;
        int rc = spawnRootHelper(@[@"batch-write", manifestPath], &out);
        [[AppLogger shared] log:@"[APPLY] batch-write rc=%d files=%lu out=%@",
         rc, (unsigned long)writeManifest.count, [out stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]]];
        result.success = (rc == 0);
        result.filesPatched = (rc == 0) ? writeManifest.count : 0;
    } else {
        result.success = NO;
    }

    [[NSFileManager defaultManager] removeItemAtPath:batchDir error:nil];
    result.summary = [NSString stringWithFormat:@"Applied %lu app(s) (%lu cache files). Skipped %lu.",
                      (unsigned long)result.appsProcessed, (unsigned long)result.filesPatched, (unsigned long)result.appsSkipped];
    [[AppLogger shared] log:@"[APPLY] %@", result.summary];
    return result;
}

- (BOOL)restoreBundleIdentifier:(NSString *)bundleID {
    NSArray<NSString *> *files = [[BackupManager shared] backedUpFilenamesForBundleID:bundleID];
    if (files.count == 0) return NO;

    NSString *backupDir = [[BackupManager shared] originalBackupDirectory];
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *manifest = [NSMutableArray array];
    for (NSString *fn in files) {
        NSString *src = [backupDir stringByAppendingPathComponent:fn];
        NSString *dst = [self.activeIconsCacheDir stringByAppendingPathComponent:fn];
        if ([[NSFileManager defaultManager] fileExistsAtPath:src]) {
            [manifest addObject:@{ @"src": src, @"dst": dst }];
        }
    }
    if (manifest.count == 0) return NO;

    NSString *mPath = [[self workTempDirectory] stringByAppendingPathComponent:@"restore_one.json"];
    [[NSJSONSerialization dataWithJSONObject:manifest options:0 error:nil] writeToFile:mPath atomically:YES];
    NSString *out = nil;
    int rc = spawnRootHelper(@[@"batch-write", mPath], &out);
    [[NSFileManager defaultManager] removeItemAtPath:mPath error:nil];
    if (rc == 0) {
        [[BackupManager shared] removeCustomIconForBundleID:bundleID];
        [self invalidatePreviewCacheForBundleID:bundleID];
        [[AppLogger shared] log:@"[RESTORE] Restored %@ (%lu files)", bundleID, (unsigned long)manifest.count];
    }
    return (rc == 0);
}

- (NSUInteger)restoreAllBackups {
    NSArray<NSString *> *files = [[BackupManager shared] allBackedUpFilenames];
    if (files.count == 0) return 0;

    [self discoverIconsCacheDirectory];
    NSString *backupDir = [[BackupManager shared] originalBackupDirectory];
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *manifest = [NSMutableArray array];
    for (NSString *fn in files) {
        NSString *src = [backupDir stringByAppendingPathComponent:fn];
        NSString *dst = [self.activeIconsCacheDir stringByAppendingPathComponent:fn];
        [manifest addObject:@{ @"src": src, @"dst": dst }];
    }

    NSString *mPath = [[self workTempDirectory] stringByAppendingPathComponent:@"restore_all.json"];
    [[NSJSONSerialization dataWithJSONObject:manifest options:0 error:nil] writeToFile:mPath atomically:YES];
    NSString *out = nil;
    int rc = spawnRootHelper(@[@"batch-write", mPath], &out);
    [[NSFileManager defaultManager] removeItemAtPath:mPath error:nil];
    if (rc == 0) {
        [[BackupManager shared] setActiveThemeName:nil];
        [self invalidatePreviewCacheForBundleID:nil];
        [[AppLogger shared] log:@"[RESTORE] Restored ALL %lu original .isdata files", (unsigned long)manifest.count];
        return manifest.count;
    }
    [[AppLogger shared] log:@"[ERR] Restore all failed rc=%d: %@", rc, out];
    return 0;
}

- (BOOL)triggerRespring {
    NSString *out = nil;
    int rc = spawnRootHelper(@[@"respring"], &out);
    [[AppLogger shared] log:@"[RESPRING] rc=%d %@", rc, out];
    return (rc == 0);
}

@end
