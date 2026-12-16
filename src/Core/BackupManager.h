#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface BackupManager : NSObject

+ (instancetype)shared;

- (NSString *)originalBackupDirectory;
- (NSString *)customIconsDirectory;

/// Saves an original .isdata file if not already backed up (immutable once saved).
/// Also records bundleID -> filename in BackupManifest.json.
- (void)recordOriginalBackupData:(NSData *)origData
                        filename:(NSString *)filename
                     forBundleID:(NSString *)bundleID;

/// Returns backed-up original .isdata data if it exists, otherwise nil.
- (nullable NSData *)originalBackupDataForFilename:(NSString *)filename;

/// Returns YES if the bundleID has at least one backed-up file.
- (BOOL)hasBackupForBundleID:(NSString *)bundleID;

/// Returns all backed-up filenames associated with a specific bundleID.
- (NSArray<NSString *> *)backedUpFilenamesForBundleID:(NSString *)bundleID;

/// Returns all backed-up .isdata filenames across all apps.
- (NSArray<NSString *> *)allBackedUpFilenames;

/// Total size in bytes of all backed-up .isdata files.
- (unsigned long long)totalBackupSizeBytes;

/// Saves a custom per-app icon PNG for re-apply support.
- (nullable NSString *)saveCustomIcon:(UIImage *)image forBundleID:(NSString *)bundleID;
- (void)removeCustomIconForBundleID:(NSString *)bundleID;
- (nullable UIImage *)loadCustomIconForBundleID:(NSString *)bundleID;
- (NSDictionary<NSString *, NSString *> *)allCustomIconPaths;

/// Active theme persistence for Re-apply.
- (void)setActiveThemeName:(nullable NSString *)themeName;
- (nullable NSString *)activeThemeName;

@end

NS_ASSUME_NONNULL_END
