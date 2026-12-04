// SPDX-License-Identifier: GPL-3.0-only
// App-local launch barrier for the pinned MIT ShimSceneDelegate. UIKit has
// already created its scene; the game's launch callbacks/fiber wait for sync.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
@interface NSObject (TCCloudLaunchAccess)
- (id)window;
- (id)rootViewController;
- (id)nextEventMatchingMask:(unsigned long long)mask untilDate:(id)date inMode:(id)mode dequeue:(BOOL)dequeue;
@end
extern void TCBeginCloudStartup(void *controller,void (*completion)(void *),void *context);
static void (*previousFinish)(id,SEL);
static void (*previousActive)(id,SEL,id),(*previousResign)(id,SEL,id);
static void (*previousBackground)(id,SEL,id),(*previousForeground)(id,SEL,id);
static BOOL waiting, finished;
static id launchScene;
static BOOL earlyEvents;
static BOOL (*previousPolicy)(id,SEL,NSInteger);
static void (*previousAppFinish)(id,SEL);
static double gateTime, releaseTime;
static BOOL originalReturned;
static void TCLaunchRecord(void) {
    if(![NSProcessInfo.processInfo.environment[@"TCI_LOCAL_CONTROL"] isEqualToString:@"1"])return;
    NSDictionary *record=@{@"schema":@1,@"waiting":@(waiting),@"release_requested":@(finished),
        @"original_returned":@(originalReturned),@"early_event_pump":@(earlyEvents),@"gate_uptime":@(gateTime),@"release_uptime":@(releaseTime)};
    NSData *data=[NSJSONSerialization dataWithJSONObject:record options:NSJSONWritingSortedKeys error:NULL];
    NSURL *documents=[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    if(data&&documents)[data writeToURL:[documents URLByAppendingPathComponent:@"TCI-launch-barrier.json"] options:NSDataWritingAtomic error:NULL];
}
static void TCResumeAfterCloud(void *context) {
    (void)context;
    if(!NSThread.isMainThread||!waiting||finished||!launchScene)return;
    finished=YES;waiting=NO;releaseTime=NSProcessInfo.processInfo.systemUptime;
    id scene=launchScene;launchScene=nil;TCLaunchRecord();
    // The pinned original uses a run-loop timer to yield to the game outside
    // a main-queue block. Keep that original scheduling/activation replay.
    previousFinish(scene,NSSelectorFromString(@"finishMacLaunch"));
    originalReturned=YES;TCLaunchRecord();
}
static void TCWaitForCloud(id scene,SEL selector) {
    (void)selector;
    if(finished||launchScene)return;
    launchScene=scene;gateTime=NSProcessInfo.processInfo.systemUptime;TCLaunchRecord();
    id controller=[[scene window] rootViewController];
    if(controller)TCBeginCloudStartup((__bridge void *)controller,TCResumeAfterCloud,NULL);
}
static void TCActive(id scene,SEL sel,id event) { if(!waiting&&previousActive)previousActive(scene,sel,event); }
static void TCResign(id scene,SEL sel,id event) { if(!waiting&&previousResign)previousResign(scene,sel,event); }
static void TCBackground(id scene,SEL sel,id event) { if(!waiting&&previousBackground)previousBackground(scene,sel,event); }
static void TCForeground(id scene,SEL sel,id event) { if(!waiting&&previousForeground)previousForeground(scene,sel,event); }
static void TCStartEarlyEvents(id app) {
    if(!NSThread.isMainThread||earlyEvents||finished||launchScene)return;
    earlyEvents=YES;
    // GLFW's application setup occurs before its first ordinary game-frame
    // poll. Start the existing UIKit fiber here so save sync can precede game
    // progress loading. Peek only; do not consume any queued input.
    [app nextEventMatchingMask:~0ull untilDate:NSDate.distantPast inMode:NSDefaultRunLoopMode dequeue:NO];
    if(waiting)abort(); // A changed shim must not silently run unsynchronized.
}
static BOOL TCSetPolicy(id app,SEL selector,NSInteger policy) {
    BOOL result=previousPolicy(app,selector,policy);TCStartEarlyEvents(app);return result;
}
static void TCAppFinish(id app,SEL selector) {
    previousAppFinish(app,selector);TCStartEarlyEvents(app);
}
static IMP TCReplace(Class cls,NSString *name,IMP replacement) {
    Method method=class_getInstanceMethod(cls,NSSelectorFromString(name));
    return method?method_setImplementation(method,replacement):NULL;
}
@interface TCCloudLaunchInstaller : NSObject @end
@implementation TCCloudLaunchInstaller
+ (void)load {
    Class cls=objc_getClass("ShimSceneDelegate");if(!cls)return;
    Method method=class_getInstanceMethod(cls,NSSelectorFromString(@"finishMacLaunch"));if(!method)return;
    waiting=YES;
    previousFinish=(void *)method_setImplementation(method,(IMP)TCWaitForCloud);
    previousActive=(void *)TCReplace(cls,@"sceneDidBecomeActive:",(IMP)TCActive);
    previousResign=(void *)TCReplace(cls,@"sceneWillResignActive:",(IMP)TCResign);
    previousBackground=(void *)TCReplace(cls,@"sceneDidEnterBackground:",(IMP)TCBackground);
    previousForeground=(void *)TCReplace(cls,@"sceneWillEnterForeground:",(IMP)TCForeground);
    Class app=objc_getClass("NSApplication");
    if(app) {
        previousPolicy=(void *)TCReplace(app,@"setActivationPolicy:",(IMP)TCSetPolicy);
        previousAppFinish=(void *)TCReplace(app,@"finishLaunching",(IMP)TCAppFinish);
    }
}
@end
