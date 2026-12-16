#import "AppDelegate.h"
#import "UI/AppsViewController.h"
#import "UI/ThemesViewController.h"
#import "UI/ToolsViewController.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];

    UINavigationController *appsNav = [[UINavigationController alloc] initWithRootViewController:[[AppsViewController alloc] init]];
    appsNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Apps"
                                                       image:[UIImage systemImageNamed:@"square.grid.2x2"]
                                                         tag:0];

    UINavigationController *themesNav = [[UINavigationController alloc] initWithRootViewController:[[ThemesViewController alloc] init]];
    themesNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Themes"
                                                         image:[UIImage systemImageNamed:@"paintbrush"]
                                                           tag:1];

    UINavigationController *toolsNav = [[UINavigationController alloc] initWithRootViewController:[[ToolsViewController alloc] init]];
    toolsNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Backup & Tools"
                                                        image:[UIImage systemImageNamed:@"arrow.counterclockwise.circle"]
                                                          tag:2];

    UITabBarController *tabs = [[UITabBarController alloc] init];
    tabs.viewControllers = @[appsNav, themesNav, toolsNav];

    self.window.rootViewController = tabs;
    [self.window makeKeyAndVisible];
    return YES;
}

@end
