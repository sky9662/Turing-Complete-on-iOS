// SPDX-License-Identifier: GPL-3.0-only
// Actual cooperative pump, controlled lifecycle and native CFRunLoop timers.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
NSString *const UIApplicationWillResignActiveNotification=@"TCFixtureWillResign";
@interface UIApplication : NSObject
+ (instancetype)sharedApplication;
@property NSInteger applicationState;
@end
@implementation UIApplication
+ (instancetype)sharedApplication { static id app;if(!app)app=[self new];return app; }
@end
void TCRefreshGameGeometry(void) {}
static unsigned callbacks,checks;
static void check(BOOL value) { if(!value)abort();checks++; }
static void later(double delay,void (^body)(void)) {
    CFRunLoopTimerRef t=CFRunLoopTimerCreateWithHandler(NULL,CFAbsoluteTimeGetCurrent()+delay,0,0,0,
        ^(CFRunLoopTimerRef timer){(void)timer;body();});
    CFRunLoopAddTimer(CFRunLoopGetMain(),t,kCFRunLoopDefaultMode);CFRelease(t);
}
int main(int argc,char **argv) { @autoreleasepool {
    check(argc==2);void *lib=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);
    if(!lib){fprintf(stderr,"%s\n",dlerror());abort();}
    void (*pump)(double)=dlsym(lib,"TCPerformancePumpForTest");check(pump!=NULL);
    UIApplication *app=UIApplication.sharedApplication;
    app.applicationState=2;
    later(0.01,^{ callbacks++;check(app.applicationState==2); });
    later(0.02,^{ app.applicationState=1;callbacks++; });
    later(0.04,^{ app.applicationState=0;callbacks++; });
    double start=CFAbsoluteTimeGetCurrent();pump(0);
    check(app.applicationState==0);check(callbacks==3);
    check(CFAbsoluteTimeGetCurrent()-start>=0.03);
    start=CFAbsoluteTimeGetCurrent();pump(0);
    check(CFAbsoluteTimeGetCurrent()-start<0.1);
    // A further interruption must park again; no once-only resume shortcut.
    app.applicationState=1;later(0.02,^{app.applicationState=0;callbacks++;});pump(0);
    check(app.applicationState==0&&callbacks==4);
    printf("Activity pump: %u native lifecycle/Cloud-callback and repeated-resume checks PASS\n",checks);
}return 0;}
