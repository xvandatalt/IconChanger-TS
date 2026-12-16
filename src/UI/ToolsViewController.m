#import "ToolsViewController.h"
#import "../Core/BackupManager.h"
#import "../Core/IconsCacheEngine.h"
#import "../Core/AppEnumerator.h"
#import "../Core/AppLogger.h"
#import "../Theme/SnowBoardThemeManager.h"

@interface ToolsViewController ()
@property (nonatomic, assign) NSUInteger backupCount;
@property (nonatomic, assign) unsigned long long backupBytes;
@end

@implementation ToolsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Backup & Tools";
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshStats];
}

- (void)refreshStats {
    self.backupCount = [[BackupManager shared] allBackedUpFilenames].count;
    self.backupBytes = [[BackupManager shared] totalBackupSizeBytes];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"Backup Status";
    if (section == 1) return @"Actions";
    return @"Diagnostics";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 2;
    if (section == 1) return 3;
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    if (indexPath.section == 0) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"Original .isdata Backups";
            double mb = (double)self.backupBytes / (1024.0 * 1024.0);
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu files (%.1f MB)", (unsigned long)self.backupCount, mb];
        } else {
            cell.textLabel.text = @"Active Theme";
            cell.detailTextLabel.text = [[BackupManager shared] activeThemeName] ?: @"None";
        }
    } else if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"Re-apply Current Theme & Custom Icons";
            cell.textLabel.textColor = [UIColor systemBlueColor];
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"Restore All Original Icons";
            cell.textLabel.textColor = [UIColor systemOrangeColor];
        } else {
            cell.textLabel.text = @"Respring (Reload Icon Cache)";
            cell.textLabel.textColor = [UIColor systemRedColor];
        }
    } else {
        cell.textLabel.text = @"View / Copy Diagnostic Log";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        if (indexPath.row == 0) [self onReapplyAll];
        else if (indexPath.row == 1) [self onRestoreAll];
        else if (indexPath.row == 2) [self onRespring];
    } else if (indexPath.section == 2) {
        [self onShowLog];
    }
}

- (void)onReapplyAll {
    NSString *themeName = [[BackupManager shared] activeThemeName];
    NSDictionary<NSString *, NSString *> *customs = [[BackupManager shared] allCustomIconPaths];
    if (!themeName && customs.count == 0) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Nothing to Re-apply"
                                                                   message:@"No active theme or custom icons saved yet."
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }

    UIAlertController *busy = [UIAlertController alertControllerWithTitle:@"Re-applying Icons..."
                                                                  message:@"Please wait..."
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:busy animated:YES completion:^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSMutableDictionary<NSString *, id> *combined = [NSMutableDictionary dictionary];
            if (themeName) {
                SnowBoardTheme *t = [[SnowBoardThemeManager shared] themeNamed:themeName];
                if (t) {
                    NSArray<InstalledAppInfo *> *apps = [AppEnumerator installedApplicationsIncludingHidden:NO];
                    NSMutableSet *eligible = [NSMutableSet set];
                    for (InstalledAppInfo *a in apps) if (!a.isExcluded) [eligible addObject:a.bundleID];
                    for (NSString *bid in t.bundleToIconPath) {
                        if ([eligible containsObject:bid]) combined[bid] = t.bundleToIconPath[bid];
                    }
                }
            }
            // Custom per-app icons override theme icons
            for (NSString *bid in customs) {
                combined[bid] = customs[bid];
            }
            IconsCacheApplyResult *res = [[IconsCacheEngine shared] applyIconMap:combined progress:^(NSUInteger c, NSUInteger tot, NSString *s) {
                dispatch_async(dispatch_get_main_queue(), ^{ busy.message = s; });
            }];
            dispatch_async(dispatch_get_main_queue(), ^{
                [busy dismissViewControllerAnimated:YES completion:^{
                    [self refreshStats];
                    UIAlertController *done = [UIAlertController alertControllerWithTitle:@"Re-apply Complete"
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

- (void)onRestoreAll {
    if (self.backupCount == 0) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"No Backups"
                                                                   message:@"No original icons have been backed up yet."
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }

    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Restore All Original Icons?"
                                                                     message:[NSString stringWithFormat:@"Restore %lu backed-up .isdata files to IconsCache?", (unsigned long)self.backupCount]
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Restore All" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSUInteger count = [[IconsCacheEngine shared] restoreAllBackups];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self refreshStats];
                UIAlertController *done = [UIAlertController alertControllerWithTitle:@"Restored"
                                                                              message:[NSString stringWithFormat:@"Restored %lu original cache files. Respring to apply.", (unsigned long)count]
                                                                       preferredStyle:UIAlertControllerStyleAlert];
                if (count > 0) {
                    [done addAction:[UIAlertAction actionWithTitle:@"Respring Now" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *ac) {
                        [[IconsCacheEngine shared] triggerRespring];
                    }]];
                }
                [done addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:done animated:YES completion:nil];
            });
        });
    }]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)onRespring {
    [[IconsCacheEngine shared] triggerRespring];
}

- (void)onShowLog {
    NSString *logText = [[AppLogger shared] fullLog];
    if (logText.length == 0) logText = @"(Log is empty)";
    UIViewController *vc = [[UIViewController alloc] init];
    vc.title = @"Diagnostic Log";
    UITextView *tv = [[UITextView alloc] initWithFrame:vc.view.bounds];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.editable = NO;
    tv.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    tv.text = logText;
    [vc.view addSubview:tv];
    vc.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Copy"
                                                                            style:UIBarButtonItemStylePlain
                                                                           target:self
                                                                           action:@selector(copyLogToClipboard)];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)copyLogToClipboard {
    [UIPasteboard generalPasteboard].string = [[AppLogger shared] fullLog];
}

@end
