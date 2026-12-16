#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SnowBoardTheme : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *folderName;
@property (nonatomic, copy) NSString *themePath;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *bundleToIconPath;
@property (nonatomic, strong) NSArray<NSString *> *previewIconPaths;
@end

@interface SnowBoardThemeManager : NSObject

+ (instancetype)shared;

- (NSString *)themesDirectory;

/// Scans Documents/Themes for all imported .theme bundles.
- (NSArray<SnowBoardTheme *> *)loadAllThemes;

/// Finds a theme by its display name.
- (nullable SnowBoardTheme *)themeNamed:(NSString *)name;

/// Imports a .theme folder, a .deb package, or a .zip archive.
/// Returns the imported theme folder names, or nil on error.
- (nullable NSArray<NSString *> *)importFromURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)errorOut;

/// Deletes an imported theme folder.
- (BOOL)deleteTheme:(SnowBoardTheme *)theme;

@end

NS_ASSUME_NONNULL_END
