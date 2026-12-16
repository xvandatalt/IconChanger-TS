#import "SnowBoardThemeManager.h"
#import "DebArchiveExtractor.h"
#import "../Core/AppLogger.h"

@implementation SnowBoardTheme
@end

@implementation SnowBoardThemeManager

+ (instancetype)shared {
    static SnowBoardThemeManager *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[SnowBoardThemeManager alloc] init];
    });
    return inst;
}

- (NSString *)themesDirectory {
    NSArray *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *dir = [docs.firstObject stringByAppendingPathComponent:@"Themes"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (int)priorityForIconFilename:(NSString *)filename bundleIDOut:(NSString * _Nullable * _Nullable)bundleIDOut {
    NSString *lower = filename.lowercaseString;
    if (![lower hasSuffix:@".png"]) return 0;
    NSString *base = [filename substringToIndex:filename.length - 4];

    if ([base.lowercaseString hasSuffix:@"-large"]) {
        if (bundleIDOut) *bundleIDOut = [base substringToIndex:base.length - 6];
        return 4;
    }
    if ([base.lowercaseString hasSuffix:@"@3x"]) {
        if (bundleIDOut) *bundleIDOut = [base substringToIndex:base.length - 3];
        return 3;
    }
    if ([base.lowercaseString hasSuffix:@"@2x"]) {
        if (bundleIDOut) *bundleIDOut = [base substringToIndex:base.length - 3];
        return 2;
    }
    if (bundleIDOut) *bundleIDOut = base;
    return 1;
}

- (SnowBoardTheme *)parseThemeAtPath:(NSString *)themePath {
    SnowBoardTheme *theme = [[SnowBoardTheme alloc] init];
    theme.themePath = themePath;
    theme.folderName = themePath.lastPathComponent;
    theme.name = [theme.folderName hasSuffix:@".theme"]
        ? [theme.folderName substringToIndex:theme.folderName.length - 6]
        : theme.folderName;

    NSString *iconBundlesDir = [themePath stringByAppendingPathComponent:@"IconBundles"];
    NSArray<NSString *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:iconBundlesDir error:nil];

    NSMutableDictionary<NSString *, NSString *> *bestPaths = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *bestPrio = [NSMutableDictionary dictionary];

    for (NSString *file in files) {
        if ([file hasPrefix:@"."]) continue;
        NSString *bid = nil;
        int prio = [SnowBoardThemeManager priorityForIconFilename:file bundleIDOut:&bid];
        if (prio <= 0 || bid.length == 0) continue;

        NSNumber *existing = bestPrio[bid];
        if (!existing || prio > existing.intValue) {
            bestPrio[bid] = @(prio);
            bestPaths[bid] = [iconBundlesDir stringByAppendingPathComponent:file];
        }
    }

    theme.bundleToIconPath = [bestPaths copy];

    // Pick up to 4 representative preview icons
    NSArray<NSString *> *preferred = @[
        @"com.apple.mobilesafari",
        @"com.apple.MobileSMS",
        @"com.apple.mobileslideshow",
        @"com.apple.Preferences",
        @"com.apple.camera",
        @"com.apple.Music",
        @"com.apple.mobilenotes",
        @"com.apple.AppStore"
    ];
    NSMutableArray<NSString *> *previews = [NSMutableArray array];
    for (NSString *bid in preferred) {
        NSString *p = bestPaths[bid];
        if (p) {
            [previews addObject:p];
            if (previews.count >= 4) break;
        }
    }
    if (previews.count < 4) {
        for (NSString *p in bestPaths.allValues) {
            if (![previews containsObject:p]) {
                [previews addObject:p];
                if (previews.count >= 4) break;
            }
        }
    }
    theme.previewIconPaths = previews;
    return theme;
}

- (NSArray<SnowBoardTheme *> *)loadAllThemes {
    NSString *dir = [self themesDirectory];
    NSArray<NSString *> *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
    NSMutableArray<SnowBoardTheme *> *themes = [NSMutableArray array];
    for (NSString *item in items) {
        if (![item.lowercaseString hasSuffix:@".theme"]) continue;
        NSString *full = [dir stringByAppendingPathComponent:item];
        BOOL isDir = NO;
        if ([[NSFileManager defaultManager] fileExistsAtPath:full isDirectory:&isDir] && isDir) {
            [themes addObject:[self parseThemeAtPath:full]];
        }
    }
    [themes sortUsingComparator:^NSComparisonResult(SnowBoardTheme *a, SnowBoardTheme *b) {
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    return themes;
}

- (nullable SnowBoardTheme *)themeNamed:(NSString *)name {
    for (SnowBoardTheme *t in [self loadAllThemes]) {
        if ([t.name isEqualToString:name] || [t.folderName isEqualToString:name]) return t;
    }
    return nil;
}

- (nullable NSArray<NSString *> *)importFromURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)errorOut {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    @try {
        NSString *srcPath = url.path;
        NSFileManager *fm = [NSFileManager defaultManager];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:srcPath isDirectory:&isDir]) {
            if (errorOut) {
                *errorOut = [NSError errorWithDomain:@"IconChangerTS" code:300 userInfo:@{
                    NSLocalizedDescriptionKey: @"Selected item does not exist."
                }];
            }
            return nil;
        }

        NSString *destDir = [self themesDirectory];
        NSString *lowerName = srcPath.lastPathComponent.lowercaseString;

        if (isDir) {
            NSMutableArray<NSString *> *imported = [NSMutableArray array];
            if ([lowerName hasSuffix:@".theme"]) {
                NSString *dst = [destDir stringByAppendingPathComponent:srcPath.lastPathComponent];
                [fm removeItemAtPath:dst error:nil];
                if (![fm copyItemAtPath:srcPath toPath:dst error:errorOut]) return nil;
                [imported addObject:srcPath.lastPathComponent];
            } else {
                // Check if folder contains *.theme subdirectories
                NSArray<NSString *> *children = [fm contentsOfDirectoryAtPath:srcPath error:nil];
                for (NSString *child in children) {
                    if ([child.lowercaseString hasSuffix:@".theme"]) {
                        NSString *cSrc = [srcPath stringByAppendingPathComponent:child];
                        NSString *cDst = [destDir stringByAppendingPathComponent:child];
                        [fm removeItemAtPath:cDst error:nil];
                        if ([fm copyItemAtPath:cSrc toPath:cDst error:nil]) {
                            [imported addObject:child];
                        }
                    }
                }
            }
            if (imported.count == 0) {
                if (errorOut) {
                    *errorOut = [NSError errorWithDomain:@"IconChangerTS" code:301 userInfo:@{
                        NSLocalizedDescriptionKey: @"Selected folder is not a .theme folder and contains no .theme subfolders."
                    }];
                }
                return nil;
            }
            [[AppLogger shared] log:@"[THEME] Imported folder(s): %@", [imported componentsJoinedByString:@", "]];
            return imported;
        }

        if ([lowerName hasSuffix:@".deb"]) {
            return [DebArchiveExtractor extractDebAtPath:srcPath toThemesDirectory:destDir error:errorOut];
        }
        if ([lowerName hasSuffix:@".zip"]) {
            return [DebArchiveExtractor extractZipAtPath:srcPath toThemesDirectory:destDir error:errorOut];
        }

        if (errorOut) {
            *errorOut = [NSError errorWithDomain:@"IconChangerTS" code:302 userInfo:@{
                NSLocalizedDescriptionKey: @"Unsupported file type. Please choose a .theme folder, .deb package, or .zip archive."
            }];
        }
        return nil;
    } @finally {
        if (scoped) [url stopAccessingSecurityScopedResource];
    }
}

- (BOOL)deleteTheme:(SnowBoardTheme *)theme {
    return [[NSFileManager defaultManager] removeItemAtPath:theme.themePath error:nil];
}

@end
