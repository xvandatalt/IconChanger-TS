#import "BackupManager.h"
#import "AppLogger.h"

@interface BackupManager ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *bundleToFiles;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *appliedState;
@property (nonatomic, strong) dispatch_queue_t syncQueue;
@end

@implementation BackupManager

+ (instancetype)shared {
    static BackupManager *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[BackupManager alloc] init];
    });
    return inst;
}

- (NSString *)documentsDirectory {
    NSArray *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    return docs.firstObject ?: NSTemporaryDirectory();
}

- (NSString *)originalBackupDirectory {
    NSString *dir = [[self documentsDirectory] stringByAppendingPathComponent:@"OriginalBackup"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (NSString *)customIconsDirectory {
    NSString *dir = [[self documentsDirectory] stringByAppendingPathComponent:@"CustomIcons"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (NSString *)manifestPath {
    return [[self documentsDirectory] stringByAppendingPathComponent:@"BackupManifest.json"];
}

- (NSString *)appliedStatePath {
    return [[self documentsDirectory] stringByAppendingPathComponent:@"AppliedState.json"];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _syncQueue = dispatch_queue_create("com.xvandatalt.iconchanger.backup", DISPATCH_QUEUE_SERIAL);
        _bundleToFiles = [NSMutableDictionary dictionary];
        _appliedState = [NSMutableDictionary dictionary];
        [self loadManifest];
        [self loadAppliedState];
    }
    return self;
}

- (void)loadManifest {
    NSData *d = [NSData dataWithContentsOfFile:[self manifestPath]];
    if (!d) return;
    NSDictionary *obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *map = obj[@"bundleToFiles"];
        if ([map isKindOfClass:[NSDictionary class]]) {
            for (NSString *bid in map) {
                NSArray *arr = map[bid];
                if ([arr isKindOfClass:[NSArray class]]) {
                    self.bundleToFiles[bid] = [arr mutableCopy];
                }
            }
        }
    }
}

- (void)saveManifestLocked {
    NSDictionary *payload = @{ @"bundleToFiles": self.bundleToFiles };
    NSData *d = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted error:nil];
    if (d) [d writeToFile:[self manifestPath] atomically:YES];
}

- (void)loadAppliedState {
    NSData *d = [NSData dataWithContentsOfFile:[self appliedStatePath]];
    if (!d) return;
    NSDictionary *obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if ([obj isKindOfClass:[NSDictionary class]]) {
        self.appliedState = [obj mutableCopy];
    }
}

- (void)saveAppliedStateLocked {
    NSData *d = [NSJSONSerialization dataWithJSONObject:self.appliedState options:NSJSONWritingPrettyPrinted error:nil];
    if (d) [d writeToFile:[self appliedStatePath] atomically:YES];
}

- (void)recordOriginalBackupData:(NSData *)origData
                        filename:(NSString *)filename
                     forBundleID:(NSString *)bundleID {
    if (!origData || filename.length == 0 || bundleID.length == 0) return;

    dispatch_sync(self.syncQueue, ^{
        NSString *dst = [[self originalBackupDirectory] stringByAppendingPathComponent:filename];
        if (![[NSFileManager defaultManager] fileExistsAtPath:dst]) {
            [origData writeToFile:dst atomically:YES];
        }
        NSMutableArray<NSString *> *list = self.bundleToFiles[bundleID];
        if (!list) {
            list = [NSMutableArray array];
            self.bundleToFiles[bundleID] = list;
        }
        if (![list containsObject:filename]) {
            [list addObject:filename];
            [self saveManifestLocked];
        }
    });
}

- (nullable NSData *)originalBackupDataForFilename:(NSString *)filename {
    NSString *dst = [[self originalBackupDirectory] stringByAppendingPathComponent:filename];
    return [NSData dataWithContentsOfFile:dst];
}

- (BOOL)hasBackupForBundleID:(NSString *)bundleID {
    __block BOOL exists = NO;
    dispatch_sync(self.syncQueue, ^{
        NSArray<NSString *> *list = self.bundleToFiles[bundleID];
        exists = (list.count > 0);
    });
    return exists;
}

- (NSArray<NSString *> *)backedUpFilenamesForBundleID:(NSString *)bundleID {
    __block NSArray<NSString *> *res = @[];
    dispatch_sync(self.syncQueue, ^{
        NSArray<NSString *> *list = self.bundleToFiles[bundleID];
        if (list) res = [list copy];
    });
    return res;
}

- (NSArray<NSString *> *)allBackedUpFilenames {
    NSArray<NSString *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self originalBackupDirectory] error:nil];
    NSMutableArray<NSString *> *res = [NSMutableArray array];
    for (NSString *f in files) {
        if ([f hasSuffix:@".isdata"]) [res addObject:f];
    }
    return res;
}

- (unsigned long long)totalBackupSizeBytes {
    NSString *dir = [self originalBackupDirectory];
    NSArray<NSString *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
    unsigned long long total = 0;
    for (NSString *f in files) {
        if (![f hasSuffix:@".isdata"]) continue;
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:[dir stringByAppendingPathComponent:f] error:nil];
        total += [attrs fileSize];
    }
    return total;
}

- (nullable NSString *)saveCustomIcon:(UIImage *)image forBundleID:(NSString *)bundleID {
    NSData *png = UIImagePNGRepresentation(image);
    if (!png || bundleID.length == 0) return nil;
    NSString *path = [[self customIconsDirectory] stringByAppendingPathComponent:[bundleID stringByAppendingString:@".png"]];
    if (![png writeToFile:path atomically:YES]) return nil;

    dispatch_sync(self.syncQueue, ^{
        NSMutableDictionary *customs = [self.appliedState[@"customIcons"] mutableCopy] ?: [NSMutableDictionary dictionary];
        customs[bundleID] = path;
        self.appliedState[@"customIcons"] = customs;
        [self saveAppliedStateLocked];
    });
    return path;
}

- (void)removeCustomIconForBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return;
    NSString *path = [[self customIconsDirectory] stringByAppendingPathComponent:[bundleID stringByAppendingString:@".png"]];
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    dispatch_sync(self.syncQueue, ^{
        NSMutableDictionary *customs = [self.appliedState[@"customIcons"] mutableCopy];
        if (customs) {
            [customs removeObjectForKey:bundleID];
            self.appliedState[@"customIcons"] = customs;
            [self saveAppliedStateLocked];
        }
    });
}

- (nullable UIImage *)loadCustomIconForBundleID:(NSString *)bundleID {
    NSString *path = [[self customIconsDirectory] stringByAppendingPathComponent:[bundleID stringByAppendingString:@".png"]];
    return [UIImage imageWithContentsOfFile:path];
}

- (NSDictionary<NSString *, NSString *> *)allCustomIconPaths {
    __block NSDictionary *res = @{};
    dispatch_sync(self.syncQueue, ^{
        NSDictionary *customs = self.appliedState[@"customIcons"];
        if ([customs isKindOfClass:[NSDictionary class]]) res = [customs copy];
    });
    return res;
}

- (void)setActiveThemeName:(nullable NSString *)themeName {
    dispatch_sync(self.syncQueue, ^{
        if (themeName.length > 0) {
            self.appliedState[@"activeThemeName"] = themeName;
        } else {
            [self.appliedState removeObjectForKey:@"activeThemeName"];
        }
        [self saveAppliedStateLocked];
    });
}

- (nullable NSString *)activeThemeName {
    __block NSString *name = nil;
    dispatch_sync(self.syncQueue, ^{
        id v = self.appliedState[@"activeThemeName"];
        if ([v isKindOfClass:[NSString class]]) name = v;
    });
    return name;
}

@end
