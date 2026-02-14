#import "BGDebugLogger.h"

#if DEBUG
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <ifaddrs.h>

static NSMutableArray<NSString *> *_logBuffer;
static NSLock *_lock;
static const NSInteger kMaxLogs = 1000;

static NSNetService *_bonjourService;

@interface BGDebugLogger : NSObject
@end

@implementation BGDebugLogger

+ (void)load {
    _logBuffer = [NSMutableArray array];
    _lock = [[NSLock alloc] init];
    [self startHTTPServer];
    [self startBonjour];
    BGDebugLog(__FILE__, __LINE__, @"BGDebugLogger ready");
}

+ (void)startBonjour {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        _bonjourService = [[NSNetService alloc] initWithDomain:@"" type:@"_bgdebug._tcp." name:@"" port:8765];
        [_bonjourService publish];
        NSLog(@"[BGDebugLogger] Bonjour: _bgdebug._tcp. published");
    });
}

+ (NSString *)localIPAddress {
    struct ifaddrs *interfaces = NULL;
    struct ifaddrs *temp = NULL;
    NSString *address = @"0.0.0.0";
    if (getifaddrs(&interfaces) == 0) {
        temp = interfaces;
        while (temp != NULL) {
            if (temp->ifa_addr->sa_family == AF_INET) {
                NSString *name = [NSString stringWithUTF8String:temp->ifa_name];
                if ([name isEqualToString:@"en0"]) {
                    address = [NSString stringWithUTF8String:inet_ntoa(((struct sockaddr_in *)temp->ifa_addr)->sin_addr)];
                    break;
                }
            }
            temp = temp->ifa_next;
        }
    }
    freeifaddrs(interfaces);
    return address;
}

+ (void)startHTTPServer {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        int server_fd = socket(AF_INET, SOCK_STREAM, 0);
        if (server_fd < 0) return;

        int opt = 1;
        setsockopt(server_fd, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));

        struct sockaddr_in addr;
        memset(&addr, 0, sizeof(addr));
        addr.sin_family = AF_INET;
        addr.sin_addr.s_addr = INADDR_ANY;
        addr.sin_port = htons(8765);

        if (bind(server_fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
            close(server_fd);
            NSLog(@"[BGDebugLogger] bind failed on port 8765");
            return;
        }
        listen(server_fd, 5);

        NSString *ip = [self localIPAddress];
        NSLog(@"[BGDebugLogger] http://%@:8765/logs", ip);

        while (1) {
            int client_fd = accept(server_fd, NULL, NULL);
            if (client_fd < 0) continue;

            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                char buf[1024];
                ssize_t n = recv(client_fd, buf, sizeof(buf) - 1, 0);
                if (n <= 0) { close(client_fd); return; }
                buf[n] = '\0';

                NSString *request = [NSString stringWithUTF8String:buf];
                NSString *body = @"";
                NSString *contentType = @"text/plain; charset=utf-8";

                if ([request containsString:@"GET /clear"]) {
                    [_lock lock];
                    [_logBuffer removeAllObjects];
                    [_lock unlock];
                    body = @"cleared";
                } else if ([request containsString:@"GET /logs"]) {
                    NSInteger since = 0;
                    NSRange r = [request rangeOfString:@"since="];
                    if (r.location != NSNotFound) {
                        NSString *sub = [request substringFromIndex:r.location + r.length];
                        NSRange space = [sub rangeOfString:@" "];
                        if (space.location != NSNotFound) sub = [sub substringToIndex:space.location];
                        NSRange amp = [sub rangeOfString:@"&"];
                        if (amp.location != NSNotFound) sub = [sub substringToIndex:amp.location];
                        since = [sub integerValue];
                    }
                    [_lock lock];
                    NSArray *logs = _logBuffer.copy;
                    [_lock unlock];
                    if (since > 0 && since < (NSInteger)logs.count) {
                        logs = [logs subarrayWithRange:NSMakeRange(since, logs.count - since)];
                    }
                    // filter 参数过滤
                    NSRange fr = [request rangeOfString:@"filter="];
                    if (fr.location != NSNotFound) {
                        NSString *filterStr = [request substringFromIndex:fr.location + fr.length];
                        NSRange sp = [filterStr rangeOfString:@" "];
                        if (sp.location != NSNotFound) filterStr = [filterStr substringToIndex:sp.location];
                        NSRange am = [filterStr rangeOfString:@"&"];
                        if (am.location != NSNotFound) filterStr = [filterStr substringToIndex:am.location];
                        filterStr = [filterStr stringByRemovingPercentEncoding];
                        if (filterStr.length > 0) {
                            NSPredicate *pred = [NSPredicate predicateWithFormat:@"SELF CONTAINS[cd] %@", filterStr];
                            logs = [logs filteredArrayUsingPredicate:pred];
                        }
                    }
                    body = [NSString stringWithFormat:@"total:%lu\n%@", (unsigned long)logs.count + since, [logs componentsJoinedByString:@"\n"]];
                } else if ([request containsString:@"GET /screenshot"]) {
                    __block NSData *imgData = nil;
                    dispatch_sync(dispatch_get_main_queue(), ^{
                        UIWindow *window = [UIApplication sharedApplication].keyWindow;
                        UIGraphicsBeginImageContextWithOptions(window.bounds.size, NO, 0);
                        [window.layer renderInContext:UIGraphicsGetCurrentContext()];
                        UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
                        UIGraphicsEndImageContext();
                        imgData = UIImagePNGRepresentation(image);
                    });
                    if (imgData) {
                        NSString *header = [NSString stringWithFormat:
                            @"HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
                            (unsigned long)imgData.length];
                        NSData *headerData = [header dataUsingEncoding:NSUTF8StringEncoding];
                        send(client_fd, headerData.bytes, headerData.length, 0);
                        send(client_fd, imgData.bytes, imgData.length, 0);
                        close(client_fd);
                        return;
                    }
                    body = @"screenshot failed";
                } else if ([request containsString:@"GET /views"]) {
                    __block NSString *viewTree = nil;
                    dispatch_sync(dispatch_get_main_queue(), ^{
                        UIWindow *window = [UIApplication sharedApplication].keyWindow;
                        viewTree = [BGDebugLogger viewHierarchy:window depth:0];
                    });
                    body = viewTree ?: @"no window";
                } else {
                    body = @"endpoints: /logs /logs?since=N&filter=X /clear /screenshot /views";
                }

                NSString *response = [NSString stringWithFormat:
                    @"HTTP/1.1 200 OK\r\nContent-Type: %@\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n%@",
                    contentType, (unsigned long)[body dataUsingEncoding:NSUTF8StringEncoding].length, body];
                NSData *data = [response dataUsingEncoding:NSUTF8StringEncoding];
                send(client_fd, data.bytes, data.length, 0);
                close(client_fd);
            });
        }
    });
}

+ (NSString *)viewHierarchy:(UIView *)view depth:(int)depth {
    NSMutableString *result = [NSMutableString string];
    NSString *indent = [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0];
    NSString *hidden = view.hidden ? @" [HIDDEN]" : @"";
    NSString *alpha = view.alpha < 1.0 ? [NSString stringWithFormat:@" alpha=%.1f", view.alpha] : @"";
    [result appendFormat:@"%@%@ frame=(%.0f,%.0f,%.0f,%.0f)%@%@\n",
        indent, NSStringFromClass([view class]),
        view.frame.origin.x, view.frame.origin.y,
        view.frame.size.width, view.frame.size.height,
        hidden, alpha];
    for (UIView *sub in view.subviews) {
        [result appendString:[self viewHierarchy:sub depth:depth + 1]];
    }
    return result;
}

@end

void BGDebugLog(const char *file, int line, NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);

    const char *fileName = strrchr(file, '/');
    fileName = fileName ? fileName + 1 : file;

    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss.SSS";
    NSString *ts = [df stringFromDate:[NSDate date]];

    NSString *logLine = [NSString stringWithFormat:@"[%@] %s:%d %@", ts, fileName, line, msg];
    NSLog(@"%@", logLine);

    [_lock lock];
    [_logBuffer addObject:logLine];
    if (_logBuffer.count > kMaxLogs) {
        [_logBuffer removeObjectsInRange:NSMakeRange(0, _logBuffer.count - kMaxLogs)];
    }
    [_lock unlock];
}

#endif
