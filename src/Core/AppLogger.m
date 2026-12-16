#import "AppLogger.h"

@interface AppLogger ()
@property (nonatomic, strong) NSMutableString *buffer;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSDateFormatter *timeFmt;
@end

@implementation AppLogger

+ (instancetype)shared {
    static AppLogger *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[AppLogger alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _buffer = [NSMutableString string];
        _queue = dispatch_queue_create("com.xvandatalt.iconchanger.log", DISPATCH_QUEUE_SERIAL);
        _timeFmt = [[NSDateFormatter alloc] init];
        _timeFmt.dateFormat = @"HH:mm:ss";
    }
    return self;
}

- (void)log:(NSString *)format, ... {
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    dispatch_async(self.queue, ^{
        NSString *ts = [self.timeFmt stringFromDate:[NSDate date]];
        [self.buffer appendFormat:@"[%@] %@\n", ts, msg];
        if (self.buffer.length > 200000) {
            [self.buffer deleteCharactersInRange:NSMakeRange(0, 50000)];
        }
    });
}

- (NSString *)fullLog {
    __block NSString *copy = nil;
    dispatch_sync(self.queue, ^{
        copy = [self.buffer copy];
    });
    return copy ?: @"";
}

- (void)clear {
    dispatch_async(self.queue, ^{
        [self.buffer setString:@""];
    });
}

@end
