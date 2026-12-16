#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AppLogger : NSObject
+ (instancetype)shared;
- (void)log:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
- (NSString *)fullLog;
- (void)clear;
@end

NS_ASSUME_NONNULL_END
