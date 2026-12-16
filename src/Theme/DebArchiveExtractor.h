#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface DebArchiveExtractor : NSObject

/// Extracts all *.theme folders from a Debian (.deb) package into destThemesDir.
/// Supports data.tar.gz, data.tar.xz, data.tar.lzma, data.tar.bz2, data.tar.zst, and data.tar.
/// Returns array of extracted .theme directory names, or nil on error.
+ (nullable NSArray<NSString *> *)extractDebAtPath:(NSString *)debPath
                                 toThemesDirectory:(NSString *)destThemesDir
                                             error:(NSError * _Nullable * _Nullable)errorOut;

/// Extracts all *.theme folders from a .zip archive into destThemesDir.
+ (nullable NSArray<NSString *> *)extractZipAtPath:(NSString *)zipPath
                                 toThemesDirectory:(NSString *)destThemesDir
                                             error:(NSError * _Nullable * _Nullable)errorOut;

@end

NS_ASSUME_NONNULL_END
