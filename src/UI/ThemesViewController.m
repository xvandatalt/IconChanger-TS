#import "ThemesViewController.h"
#import "../Theme/SnowBoardThemeManager.h"
#import "../Core/AppEnumerator.h"
#import "../Core/IconsCacheEngine.h"
#import "../Core/BackupManager.h"
#import "../Core/AppLogger.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface ThemesViewController () <UIDocumentPickerDelegate>
@property (nonatomic, strong) NSArray<SnowBoardTheme *> *themes;
@property (nonatomic, strong) NSSet<NSString *> *installedEligibleBundleIDs;
@end

@implementation ThemesViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Themes";
    self.tableView.rowHeight = 92;

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                           target:self
                                                                                           action:@selector(onImportTapped)];
    [self reloadThemes];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadThemes];
}

- (void)reloadThemes {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<InstalledAppInfo *> *apps = [AppEnumerator installedApplicationsIncludingHidden:NO];
        NSMutableSet<NSString *> *eligible = [NSMutableSet set];
        for (InstalledAppInfo *a in apps) {
            if (!a.isExcluded) [eligible addObject:a.bundleID];
        }
        NSArray<SnowBoardTheme *> *list = [[SnowBoardThemeManager shared] loadAllThemes];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.installedEligibleBundleIDs = eligible;
            self.themes = list;
            [self.tableView reloadData];
        });
    });
}

- (void)onImportTapped {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Import SnowBoard Theme"
                                                                   message:@"Choose a .deb package, .zip archive, or .theme folder"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Import .deb or .zip File" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self presentFilePickerForFolder:NO];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Import .theme Folder" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self presentFilePickerForFolder:YES];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentFilePickerForFolder:(BOOL)isFolder {
    if (@available(iOS 14.0, *)) {
        NSArray<UTType *> *types = isFolder ? @[UTTypeFolder] : @[UTTypeData, UTTypeArchive, UTTypeItem];
        UIDocumentPickerViewController *dp = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types];
        dp.delegate = self;
        dp.allowsMultipleSelection = NO;
        [self presentViewController:dp animated:YES completion:nil];
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;

    UIAlertController *busy = [UIAlertController alertControllerWithTitle:@"Importing Theme..."
                                                                  message:url.lastPathComponent
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:busy animated:YES completion:^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSError *err = nil;
            NSArray<NSString *> *imported = [[SnowBoardThemeManager shared] importFromURL:url error:&err];
            dispatch_async(dispatch_get_main_queue(), ^{
                [busy dismissViewControllerAnimated:YES completion:^{
                    [self reloadThemes];
                    NSString *title = imported ? @"Theme Imported" : @"Import Failed";
                    NSString *msg = imported
                        ? [NSString stringWithFormat:@"Imported %lu theme(s):\n%@", (unsigned long)imported.count, [imported componentsJoinedByString:@"\n"]]
                        : (err.localizedDescription ?: @"Unknown error");
                    UIAlertController *res = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
                    [res addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                    [self presentViewController:res animated:YES completion:nil];
                }];
            });
        });
    }];
}

#pragma mark - TableView

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.themes.count == 0) {
        UILabel *empty = [[UILabel alloc] init];
        empty.text = @"No themes imported yet.\nTap '+' to import a SnowBoard .deb, .zip, or .theme folder.";
        empty.numberOfLines = 0;
        empty.textAlignment = NSTextAlignmentCenter;
        empty.textColor = [UIColor secondaryLabelColor];
        empty.font = [UIFont systemFontOfSize:15];
        tableView.backgroundView = empty;
    } else {
        tableView.backgroundView = nil;
    }
    return (NSInteger)self.themes.count;
}

- (NSUInteger)matchedCountForTheme:(SnowBoardTheme *)theme {
    NSUInteger c = 0;
    for (NSString *bid in theme.bundleToIconPath) {
        if ([self.installedEligibleBundleIDs containsObject:bid]) c++;
    }
    return c;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"ThemeCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }

    SnowBoardTheme *t = self.themes[indexPath.row];
    NSString *active = [[BackupManager shared] activeThemeName];
    BOOL isActive = [active isEqualToString:t.name];

    cell.textLabel.text = isActive ? [NSString stringWithFormat:@"✓ %@", t.name] : t.name;
    cell.textLabel.font = [UIFont boldSystemFontOfSize:16];

    NSUInteger matched = [self matchedCountForTheme:t];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu icons in theme  •  Matches %lu installed apps",
                                 (unsigned long)t.bundleToIconPath.count, (unsigned long)matched];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:13];

    // Render 2x2 preview collage of up to 4 icons
    CGSize sz = CGSizeMake(56, 56);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0);
    [[UIColor tertiarySystemFillColor] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 56, 56) cornerRadius:12] fill];
    CGRect slots[4] = {
        CGRectMake(4, 4, 22, 22), CGRectMake(30, 4, 22, 22),
        CGRectMake(4, 30, 22, 22), CGRectMake(30, 30, 22, 22)
    };
    for (NSUInteger i = 0; i < MIN(4, t.previewIconPaths.count); i++) {
        UIImage *im = [UIImage imageWithContentsOfFile:t.previewIconPaths[i]];
        if (im) {
            CGContextSaveGState(UIGraphicsGetCurrentContext());
            [[UIBezierPath bezierPathWithRoundedRect:slots[i] cornerRadius:5] addClip];
            [im drawInRect:slots[i]];
            CGContextRestoreGState(UIGraphicsGetCurrentContext());
        }
    }
    cell.imageView.image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    SnowBoardTheme *t = self.themes[indexPath.row];
    NSUInteger matched = [self matchedCountForTheme:t];

    NSString *msg = [NSString stringWithFormat:@"Apply \"%@\" to %lu matching apps?\n(Clock & Calendar are automatically excluded; originals are backed up safely.)",
                     t.name, (unsigned long)matched];
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Apply SnowBoard Theme"
                                                                     message:msg
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Apply Theme" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self applyTheme:t];
    }]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Delete Theme" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [[SnowBoardThemeManager shared] deleteTheme:t];
        [self reloadThemes];
    }]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)applyTheme:(SnowBoardTheme *)theme {
    UIAlertController *progressAlert = [UIAlertController alertControllerWithTitle:@"Applying Theme..."
                                                                         message:@"Scanning IconsCache..."
                                                                  preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progressAlert animated:YES completion:^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            // Filter theme map to installed non-excluded apps
            NSMutableDictionary<NSString *, NSString *> *toApply = [NSMutableDictionary dictionary];
            for (NSString *bid in theme.bundleToIconPath) {
                if ([self.installedEligibleBundleIDs containsObject:bid]) {
                    toApply[bid] = theme.bundleToIconPath[bid];
                }
            }
            IconsCacheApplyResult *res = [[IconsCacheEngine shared] applyIconMap:toApply progress:^(NSUInteger c, NSUInteger tot, NSString *status) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    progressAlert.message = status;
                });
            }];
            if (res.success) {
                [[BackupManager shared] setActiveThemeName:theme.name];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [progressAlert dismissViewControllerAnimated:YES completion:^{
                    [self.tableView reloadData];
                    UIAlertController *done = [UIAlertController alertControllerWithTitle:(res.success ? @"Theme Applied!" : @"Apply Finished")
                                                                                  message:res.summary
                                                                           preferredStyle:UIAlertControllerStyleAlert];
                    if (res.success) {
                        [done addAction:[UIAlertAction actionWithTitle:@"Respring Now" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                            [[IconsCacheEngine shared] triggerRespring];
                        }]];
                    }
                    [done addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                    [self presentViewController:done animated:YES completion:nil];
                }];
            });
        });
    }];
}

@end
