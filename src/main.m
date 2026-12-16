#import <UIKit/UIKit.h>
#import "AppDelegate.h"
#import "Core/RootHelper.h"
#import <string.h>

int main(int argc, char * argv[]) {
    if (argc >= 2 && strcmp(argv[1], "--root-helper") == 0) {
        return runRootHelper(argc, argv);
    }
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
