#import <Foundation/Foundation.h>

#if DEBUG
#define DLog(fmt, ...) BGDebugLog(__FILE__, __LINE__, fmt, ##__VA_ARGS__)
void BGDebugLog(const char *file, int line, NSString *fmt, ...);
#else
#define DLog(fmt, ...)
#endif
