#import "AppsViewController.h"
#import "../Core/AppEnumerator.h"
#import "../Core/IconsCacheEngine.h"
#import "../Core/BackupManager.h"
#import "../Core/AppLogger.h"
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface AppsViewController () <UISearchResultsUpdating, PHPickerViewControllerDelegate, UIDocumentPickerDelegate>
@property (nonatomic, strong) NSArray<InstalledAppInfo *> *allApps;
@property (nonatomic, strong) NSArray<InstalledAppInfo *> *filteredApps;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) InstalledAppInfo *selectedAppForPick;
@property (nonatomic, assign) BOOL includeHidden;
@property (nonatomic, strong) dispatch_queue_t iconLoadQueue;
@end

@implementation AppsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Apps";
    self.iconLoadQueue = dispatch_queue_create("com.xvandatalt.iconchanger.iconload", DISPATCH_QUEUE_CONCURRENT);
    self.tableView.rowHeight = 64;

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Search app name or bundle ID";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                                                           target:self
                                                                                           action:@selector(reloadData)];
    [self reloadData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)reloadData {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [[IconsCacheEngine shared] reloadStoreIndex];
        NSArray<InstalledAppInfo *> *apps = [AppEnumerator installedApplicationsIncludingHidden:self.includeHidden];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.allApps = apps;
            [self applyFilter];
        });
    });
}

- (void)applyFilter {
    NSString *q = self.searchController.searchBar.text;
    if (q.length == 0) {
        self.filteredApps = self.allApps ?: @[];
    } else {
        NSMutableArray *res = [NSMutableArray array];
        for (InstalledAppInfo *a in self.allApps) {
            if ([a.displayName localizedCaseInsensitiveContainsString:q] ||
                [a.bundleID localizedCaseInsensitiveContainsString:q]) {
                [res addObject:a];
            }
        }
        self.filteredApps = res;
    }
    [self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self applyFilter];
}

#pragma mark - TableView

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.filteredApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"AppCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.imageView.layer.cornerRadius = 10;
        cell.imageView.clipsToBounds = YES;
        cell.imageView.contentMode = UIViewContentModeScaleAspectFit;
    }

    InstalledAppInfo *app = self.filteredApps[indexPath.row];
    cell.textLabel.text = app.displayName;
    cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];

    NSString *subtitle = app.bundleID;
    if (app.isExcluded) {
        subtitle = [subtitle stringByAppendingString:@"  •  Excluded (Dynamic)"];
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else {
        cell.textLabel.textColor = [UIColor labelColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if ([[BackupManager shared] hasBackupForBundleID:app.bundleID]) {
            subtitle = [subtitle stringByAppendingString:@"  •  Backed up"];
        }
    }
    cell.detailTextLabel.text = subtitle;
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12];

    // Placeholder 44x44 icon
    static UIImage *placeholder = nil;
    if (!placeholder) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(44, 44), NO, 0);
        [[UIColor tertiarySystemFillColor] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 44, 44) cornerRadius:10] fill];
        placeholder = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    }
    cell.imageView.image = placeholder;
    cell.tag = indexPath.row;

    NSString *bid = app.bundleID;
    NSInteger expectedRow = indexPath.row;
    dispatch_async(self.iconLoadQueue, ^{
        UIImage *img = [[IconsCacheEngine shared] previewIconForBundleIdentifier:bid];
        if (!img) return;
        // Resize cleanly to 44x44pt so UITableViewCell imageView stays uniform
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(44, 44), NO, 0);
        [img drawInRect:CGRectMake(0, 0, 44, 44)];
        UIImage *thumb = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        dispatch_async(dispatch_get_main_queue(), ^{
            UITableViewCell *visibleCell = [tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:expectedRow inSection:0]];
            if (visibleCell && visibleCell.tag == expectedRow) {
                visibleCell.imageView.image = thumb;
            }
        });
    });

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    InstalledAppInfo *app = self.filteredApps[indexPath.row];

    if (app.isExcluded) {
        UIAlertController *info = [UIAlertController alertControllerWithTitle:app.displayName
                                                                      message:@"Clock and Calendar icons are rendered dynamically by SpringBoard and are excluded."
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [info addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:info animated:YES completion:nil];
        return;
    }

    self.selectedAppForPick = app;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:app.displayName
                                                                   message:app.bundleID
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Choose Icon from Photos" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self pickFromPhotos];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Choose PNG from Files" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self pickFromFiles];
    }]];
    if ([[BackupManager shared] hasBackupForBundleID:app.bundleID]) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"Restore Original Icon" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [self restoreSingleApp:app];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = [tableView cellForRowAtIndexPath:indexPath];
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Pickers & Apply

- (void)pickFromPhotos {
    if (@available(iOS 14.0, *)) {
        PHPickerConfiguration *cfg = [[PHPickerConfiguration alloc] init];
        cfg.selectionLimit = 1;
        cfg.filter = [PHPickerFilter imagesFilter];
        PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:cfg];
        p.delegate = self;
        [self presentViewController:p animated:YES completion:nil];
    }
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results API_AVAILABLE(ios(14.0)) {
    [picker dismissViewControllerAnimated:YES completion:nil];
    PHPickerResult *first = results.firstObject;
    if (!first || !self.selectedAppForPick) return;
    InstalledAppInfo *target = self.selectedAppForPick;
    if ([first.itemProvider canLoadObjectOfClass:[UIImage class]]) {
        [first.itemProvider loadObjectOfClass:[UIImage class] completionHandler:^(id<NSItemProviderReading> obj, NSError *err) {
            if ([obj isKindOfClass:[UIImage class]]) {
                [self applyImage:(UIImage *)obj toApp:target];
            }
        }];
    }
}

- (void)pickFromFiles {
    if (@available(iOS 14.0, *)) {
        UIDocumentPickerViewController *dp = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeImage]];
        dp.delegate = self;
        dp.allowsMultipleSelection = NO;
        [self presentViewController:dp animated:YES completion:nil];
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url || !self.selectedAppForPick) return;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    UIImage *img = [UIImage imageWithContentsOfFile:url.path];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (img) {
        [self applyImage:img toApp:self.selectedAppForPick];
    }
}

- (void)applyImage:(UIImage *)img toApp:(InstalledAppInfo *)app {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [[BackupManager shared] saveCustomIcon:img forBundleID:app.bundleID];
        IconsCacheApplyResult *res = [[IconsCacheEngine shared] applyIconMap:@{ app.bundleID: img } progress:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.tableView reloadData];
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:(res.success ? @"Icon Updated" : @"Failed")
                                                                           message:res.summary
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            if (res.success) {
                [alert addAction:[UIAlertAction actionWithTitle:@"Respring Now" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                    [[IconsCacheEngine shared] triggerRespring];
                }]];
            }
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        });
    });
}

- (void)restoreSingleApp:(InstalledAppInfo *)app {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL ok = [[IconsCacheEngine shared] restoreBundleIdentifier:app.bundleID];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.tableView reloadData];
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:(ok ? @"Restored" : @"Restore Failed")
                                                                           message:(ok ? @"Original icon restored. Respring to apply." : @"Could not restore backup.")
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            if (ok) {
                [alert addAction:[UIAlertAction actionWithTitle:@"Respring Now" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                    [[IconsCacheEngine shared] triggerRespring];
                }]];
            }
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        });
    });
}

@end
