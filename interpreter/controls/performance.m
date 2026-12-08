// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
// Cooperative UIKit scheduling around the pinned main-thread GL presenter;
// opt-in app-local measurements. No network or game-data access.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <TargetConditionals.h>
#include <stdlib.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#endif
@interface NSObject (TCMeasuredFrame)
- (NSUInteger)submittedFrames;
- (void)flushBuffer;
- (id)nextEventMatchingMask:(unsigned long long)mask untilDate:(id)date inMode:(id)mode dequeue:(BOOL)dequeue;
@end
@interface NSEvent : NSObject
@property NSUInteger type;
@property double timestamp;
@end
static BOOL measuring;
static double started, flushTotal, flushMax, ageTotal, ageMax;
static uint64_t flushes, frames, events, motions;
static BOOL pumpingFrame;
static BOOL cooperativeFrames = YES;
extern void TCRefreshGameGeometry(void);
static void serviceUIKit(double seconds) {
#if TARGET_OS_IPHONE
    // Inactive/background transitions still need their UIKit callbacks to be
    // serviced. Gating this pump on Active can prevent its own resume event.
    // The pinned presenter independently refuses background GPU presentation.
    if(cooperativeFrames)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false);
#else
    (void)seconds;
#endif
}
static void (*previousFlush)(id,SEL);
static id (*previousPoll)(id,SEL,unsigned long long,id,id,BOOL);
void TCPerformanceBegin(void) {
    if(!NSThread.isMainThread)return;
    started=NSProcessInfo.processInfo.systemUptime;
    flushTotal=flushMax=ageTotal=ageMax=0;flushes=frames=events=motions=0;measuring=YES;
}
void TCPerformanceEnd(void) {
    if(!NSThread.isMainThread||!measuring)return;
    double seconds=NSProcessInfo.processInfo.systemUptime-started;measuring=NO;
    NSDictionary *report=@{@"seconds":@(seconds),@"game_submitted_frames":@(frames),@"game_fps":@(seconds>0?frames/seconds:0),
        @"flush_calls":@(flushes),@"flush_mean_ms":@(flushes?1000*flushTotal/flushes:0),@"flush_max_ms":@(1000*flushMax),
        @"delivered_events":@(events),@"motion_events":@(motions),@"input_age_mean_ms":@(events?1000*ageTotal/events:0),@"input_age_max_ms":@(1000*ageMax),
        @"low_power_mode":@(NSProcessInfo.processInfo.lowPowerModeEnabled),@"cooperative_frames":@(cooperativeFrames)};
    NSString *home=NSProcessInfo.processInfo.environment[@"HOME"] ?: NSHomeDirectory();if(!home.length)return;
    NSData *raw=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:NULL];
    [raw writeToFile:[home stringByAppendingPathComponent:@"Documents/TCI-performance.json"] options:NSDataWritingAtomic error:NULL];
}
static void measuredFlush(id object,SEL selector) {
    if(!NSThread.isMainThread||pumpingFrame){previousFlush(object,selector);return;}
    pumpingFrame=YES;
    // Drain UIKit before the presenter's drawable wait and once it finishes.
    // The polling shim queues input until GLFW's normal poll; it does not
    // directly re-enter game callbacks. Nested flushes retain their original.
    serviceUIKit(0.001);
    TCRefreshGameGeometry();
    if(!measuring){previousFlush(object,selector);serviceUIKit(0);pumpingFrame=NO;return;}
    BOOL counted=[object respondsToSelector:@selector(submittedFrames)];
    NSUInteger before=counted?[object submittedFrames]:0;
    double begin=NSProcessInfo.processInfo.systemUptime;
    previousFlush(object,selector);
    double elapsed=NSProcessInfo.processInfo.systemUptime-begin;
    flushes++;flushTotal+=elapsed;flushMax=MAX(flushMax,elapsed);
    if(counted){NSUInteger after=[object submittedFrames];if(after>=before)frames+=after-before;}
    serviceUIKit(0);pumpingFrame=NO;
}
static id measuredPoll(id object,SEL selector,unsigned long long mask,id date,id mode,BOOL dequeue) {
    // Also service lifecycle work when queued game input makes the original
    // poll return immediately without running UIKit's loop.
    if(!pumpingFrame){pumpingFrame=YES;serviceUIKit(0);pumpingFrame=NO;}
    NSEvent *event=previousPoll(object,selector,mask,date,mode,dequeue);
    TCRefreshGameGeometry();
    if(measuring&&dequeue&&event&&NSThread.isMainThread){
        double age=NSProcessInfo.processInfo.systemUptime-event.timestamp;
        if(age>=0&&age<60){events++;ageTotal+=age;ageMax=MAX(ageMax,age);if(event.type>=5&&event.type<=7)motions++;}
    }
    return event;
}
@interface TCFrameMeasurement : NSObject @end
@implementation TCFrameMeasurement
+(void)load {
    const char *mode=getenv("TCI_FRAME_PUMP");
    cooperativeFrames=!(mode && mode[0]=='0' && mode[1]=='\0');
    Class context=objc_getClass("NSOpenGLContext"),app=objc_getClass("NSApplication");
    Method flush=context?class_getInstanceMethod(context,@selector(flushBuffer)):NULL;
    Method poll=app?class_getInstanceMethod(app,@selector(nextEventMatchingMask:untilDate:inMode:dequeue:)):NULL;
    if(flush)previousFlush=(void *)method_setImplementation(flush,(IMP)measuredFlush);
    if(poll)previousPoll=(void *)method_setImplementation(poll,(IMP)measuredPoll);
}
@end
