// Independent asynchronous launch/lifecycle fixture; no game or account.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
static void (*resumeCloud)(void *);
static void *resumeContext;
static NSUInteger begins, launches, activations, otherLifecycle;
@interface TCLaunchWindow : NSObject
@property(nonatomic,strong) id rootViewController;
@end
@implementation TCLaunchWindow @end
@interface ShimSceneDelegate : NSObject
@property(nonatomic,strong) TCLaunchWindow *window;
- (void)finishMacLaunch;
- (void)sceneDidBecomeActive:(id)scene;
- (void)sceneWillResignActive:(id)scene;
- (void)sceneDidEnterBackground:(id)scene;
- (void)sceneWillEnterForeground:(id)scene;
@end
static ShimSceneDelegate *earlyScene;
static NSUInteger earlyPolls,policyCalls;
@interface NSApplication : NSObject
+ (id)sharedApplication;
- (BOOL)setActivationPolicy:(NSInteger)policy;
- (void)finishLaunching;
- (id)nextEventMatchingMask:(unsigned long long)mask untilDate:(id)date inMode:(id)mode dequeue:(BOOL)dequeue;
@end
@implementation NSApplication
+ (id)sharedApplication { static id app;if(!app)app=[self new];return app; }
- (BOOL)setActivationPolicy:(NSInteger)policy { (void)policy;policyCalls++;return YES; }
- (void)finishLaunching {}
- (id)nextEventMatchingMask:(unsigned long long)mask untilDate:(id)date inMode:(id)mode dequeue:(BOOL)dequeue {
    (void)mask;(void)date;(void)mode;if(dequeue)abort();earlyPolls++;
    [earlyScene finishMacLaunch];
    double deadline=NSProcessInfo.processInfo.systemUptime+1;
    while(!launches && NSProcessInfo.processInfo.systemUptime<deadline)CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.01,false);
    if(!launches)abort();return nil;
}
@end
@implementation ShimSceneDelegate
- (void)finishMacLaunch { launches++;[self sceneDidBecomeActive:nil]; }
- (void)sceneDidBecomeActive:(id)scene { (void)scene;activations++; }
- (void)sceneWillResignActive:(id)scene { (void)scene;otherLifecycle++; }
- (void)sceneDidEnterBackground:(id)scene { (void)scene;otherLifecycle++; }
- (void)sceneWillEnterForeground:(id)scene { (void)scene;otherLifecycle++; }
@end
void TCBeginCloudStartup(void *controller,void (*completion)(void *),void *context) {
    if(!controller||!completion)abort();begins++;resumeCloud=completion;resumeContext=context;
}
static unsigned checks;
static void check(BOOL value) { if(!value)abort();checks++; }
static void lifecycle(ShimSceneDelegate *scene) {
    [scene sceneDidBecomeActive:nil];[scene sceneWillResignActive:nil];
    [scene sceneDidEnterBackground:nil];[scene sceneWillEnterForeground:nil];
}
int main(int argc,char **argv) {
    @autoreleasepool {
        if(argc!=2&&argc!=3)abort();
        void *library=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);if(!library){fprintf(stderr,"%s\n",dlerror());abort();}
        int (*loaderGuard)(void)=dlsym(library,"TCCloudTestLoaderGuard");check(loaderGuard&&loaderGuard()==0);
        BOOL (*setupInfo)(NSDictionary *)=dlsym(library,"TCCloudTestSetupInfo");check(setupInfo != NULL);
        check(setupInfo(@{@"TCBootstrapOnly":@YES}));check(!setupInfo(@{}));
        check(!setupInfo(@{@"TCBootstrapOnly":@NO}));check(!setupInfo(@{@"TCBootstrapOnly":@"true"}));
        check(earlyPolls==0);policyCalls=0;
        ShimSceneDelegate *scene=[ShimSceneDelegate new];scene.window=[TCLaunchWindow new];scene.window.rootViewController=[NSObject new];
        if(argc==3) {
            earlyScene=scene;
            CFRunLoopTimerRef timer=CFRunLoopTimerCreateWithHandler(NULL,CFAbsoluteTimeGetCurrent()+0.01,0,0,0,^(CFRunLoopTimerRef t){(void)t;if(!resumeCloud)abort();resumeCloud(resumeContext);});
            CFRunLoopAddTimer(CFRunLoopGetMain(),timer,kCFRunLoopCommonModes);CFRelease(timer);
            BOOL shared=!strcmp(argv[2],"shared");
            BOOL bootstrap=!strcmp(argv[2],"bootstrap");
            int (*boot)(void)=dlsym(library,"TCCloudBootstrap");
            NSApplication *app;
            if(bootstrap){check(boot && boot()==0);check(boot()!=0);app=[NSApplication sharedApplication];}
            else app=shared?[NSApplication sharedApplication]:[NSApplication new];
            if(!shared&&!bootstrap)check([app setActivationPolicy:0]);
            check(launches==1&&begins==1&&earlyPolls==1&&policyCalls==((shared||bootstrap)?0:1));
            [app finishLaunching];check([app setActivationPolicy:0]);check(earlyPolls==1&&launches==1);
            printf("Cloud early setup: %u synchronous startup ordering and once-only event-peek checks PASS\n",checks);
            return 0;
        }
        lifecycle(scene);check(activations==0&&otherLifecycle==0);
        [scene finishMacLaunch];check(begins==1&&launches==0&&resumeCloud!=NULL);
        [scene finishMacLaunch];check(begins==1&&launches==0);
        // A slow/failed network operation does not invoke completion: UIKit
        // remains alive, but all game launch/activation callbacks stay parked.
        CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.01,false);lifecycle(scene);
        check(launches==0&&activations==0&&otherLifecycle==0);
        resumeCloud(resumeContext);check(launches==1&&activations==1);
        resumeCloud(resumeContext);[scene finishMacLaunch];check(launches==1&&begins==1);
        lifecycle(scene);check(activations==2&&otherLifecycle==3);
        printf("Cloud launch: %u asynchronous barrier, lifecycle and once-only continuation checks PASS\n",checks);
    }
    return 0;
}
