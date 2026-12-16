#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^IconsCacheProgressBlock)(NSUInteger completed, NSUInteger total, NSString *status);

@interface IconsCacheEntry : NSObject
@property (nonatomic, copy) NSString *dataUUID;
@property (nonatomic, copy) NSString *filePath;
@property (nonatomic, assign) double widthPt;
@property (nonatomic, assign) double heightPt;
@property (nonatomic, assign) uint32_t scale;
@end

@interface IconsCacheApplyResult : NSObject
@property (nonatomic, assign) NSUInteger appsProcessed;
@property (nonatomic, assign) NSUInteger appsSkipped;
@property (nonatomic, assign) NSUInteger filesPatched;
@property (nonatomic, assign) BOOL success;
@property (nonatomic, copy) NSString *summary;
@end

@interface IconsCacheEngine : NSObject

+ (instancetype)shared;

+ (NSString *)iconsCacheDirectory;

/// Loads and indexes store.index into memory for fast multi-app lookups.
- (BOOL)reloadStoreIndex;

/// Resolves 16-byte IconServices digest UUID for a bundle identifier.
- (nullable NSUUID *)digestUUIDForBundleIdentifier:(NSString *)bundleID ensureCached:(BOOL)ensureCached;

/// Returns all cached .isdata entries for a bundle identifier from the loaded store.index.
- (NSArray<IconsCacheEntry *> *)entriesForBundleIdentifier:(NSString *)bundleID;

/// Decodes a preview UIImage for a bundle identifier (cached in memory for fast table scrolling).
- (nullable UIImage *)previewIconForBundleIdentifier:(NSString *)bundleID;
- (void)invalidatePreviewCacheForBundleID:(nullable NSString *)bundleID;

/// Batch-applies a map of bundleID -> UIImage (or NSString PNG path) using a single root-helper batch-write.
/// Automatically skips excluded apps (Clock & Calendar) and backs up original .isdata files.
- (IconsCacheApplyResult *)applyIconMap:(NSDictionary<NSString *, id> *)bundleToImageOrPath
                               progress:(nullable IconsCacheProgressBlock)progress;

/// Restores a single app's backed-up .isdata files.
- (BOOL)restoreBundleIdentifier:(NSString *)bundleID;

/// Restores ALL backed-up .isdata files in a single batch-write.
- (NSUInteger)restoreAllBackups;

/// Kills iconservicesagent + SpringBoard via root helper.
- (BOOL)triggerRespring;

@end

NS_ASSUME_NONNULL_END
