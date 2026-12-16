#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface InstalledAppInfo : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, assign) BOOL isSystemApp;
@property (nonatomic, assign) BOOL isExcluded;
@end

@interface AppEnumerator : NSObject

/// Bundle IDs excluded by default (Clock & Calendar are dynamically drawn by SpringBoard).
+ (NSSet<NSString *> *)excludedBundleIDs;

/// Enumerates installed visible applications (System + User).
+ (NSArray<InstalledAppInfo *> *)installedApplicationsIncludingHidden:(BOOL)includeHidden;

@end

NS_ASSUME_NONNULL_END
