#import "AppEnumerator.h"
#import "AppLogger.h"
#import <objc/message.h>

@implementation InstalledAppInfo
@end

@implementation AppEnumerator

+ (NSSet<NSString *> *)excludedBundleIDs {
    static NSSet<NSString *> *excluded = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        excluded = [NSSet setWithArray:@[
            @"com.apple.mobiletimer", // Clock (dynamic SpringBoard icon)
            @"com.apple.mobilecal"    // Calendar (dynamic SpringBoard icon)
        ]];
    });
    return excluded;
}

+ (NSArray<InstalledAppInfo *> *)installedApplicationsIncludingHidden:(BOOL)includeHidden {
    Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
    if (!wsClass) {
        [[AppLogger shared] log:@"[ERR] LSApplicationWorkspace not available"];
        return @[];
    }
    SEL defSel = NSSelectorFromString(@"defaultWorkspace");
    id ws = ((id (*)(id, SEL))objc_msgSend)(wsClass, defSel);
    if (!ws) return @[];

    SEL allSel = NSSelectorFromString(@"allInstalledApplications");
    if (![ws respondsToSelector:allSel]) {
        allSel = NSSelectorFromString(@"allApplications");
    }
    NSArray *proxies = ((id (*)(id, SEL))objc_msgSend)(ws, allSel);
    if (![proxies isKindOfClass:[NSArray class]]) return @[];

    NSSet<NSString *> *excluded = [self excludedBundleIDs];
    NSMutableArray<InstalledAppInfo *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    SEL bidSel = NSSelectorFromString(@"applicationIdentifier");
    SEL nameSel = NSSelectorFromString(@"localizedName");
    SEL typeSel = NSSelectorFromString(@"applicationType");
    SEL tagsSel = NSSelectorFromString(@"appTags");

    for (id proxy in proxies) {
        if (![proxy respondsToSelector:bidSel]) continue;
        NSString *bid = ((id (*)(id, SEL))objc_msgSend)(proxy, bidSel);
        if (![bid isKindOfClass:[NSString class]] || bid.length == 0) continue;
        if ([seen containsObject:bid]) continue;

        NSString *appType = [proxy respondsToSelector:typeSel]
            ? ((id (*)(id, SEL))objc_msgSend)(proxy, typeSel) : @"User";
        BOOL isSystem = [appType isKindOfClass:[NSString class]] && [appType isEqualToString:@"System"];

        if (!includeHidden && isSystem) {
            if ([proxy respondsToSelector:tagsSel]) {
                NSArray *tags = ((id (*)(id, SEL))objc_msgSend)(proxy, tagsSel);
                if ([tags isKindOfClass:[NSArray class]] && [tags containsObject:@"hidden"]) {
                    continue;
                }
            }
            // Skip internal non-UI Apple helper bundles that have no localized display name
            if ([bid hasPrefix:@"com.apple.webapp"] || [bid hasPrefix:@"com.apple.CTCarrierSpace"]) {
                continue;
            }
        }

        NSString *name = [proxy respondsToSelector:nameSel]
            ? ((id (*)(id, SEL))objc_msgSend)(proxy, nameSel) : nil;
        if (![name isKindOfClass:[NSString class]] || name.length == 0) {
            if (!includeHidden && isSystem) continue;
            name = bid;
        }

        [seen addObject:bid];

        InstalledAppInfo *info = [[InstalledAppInfo alloc] init];
        info.bundleID = bid;
        info.displayName = name;
        info.isSystemApp = isSystem;
        info.isExcluded = [excluded containsObject:bid];
        [result addObject:info];
    }

    [result sortUsingComparator:^NSComparisonResult(InstalledAppInfo *a, InstalledAppInfo *b) {
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];

    [[AppLogger shared] log:@"[APPS] Enumerated %lu apps (includeHidden=%@)",
     (unsigned long)result.count, includeHidden ? @"YES" : @"NO"];
    return result;
}

@end
