// Independent host classes exercise the extension without loading AppKit or a game.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <stdio.h>
@interface NSEvent : NSObject
@property NSUInteger type, modifierFlags;
@property CGPoint locationInWindow;
@property double timestamp;
@property(weak) id window;
@property NSInteger buttonNumber, clickCount;
@property(copy) NSString *characters;
+ (CGPoint)mouseLocation;
@end
@implementation NSEvent
+ (CGPoint)mouseLocation { return (CGPoint){40,50}; }
@end
@interface NSWindow : NSObject
- (CGRect)contentLayoutRect;
- (CGPoint)convertPointFromScreen:(CGPoint)point;
- (id)contentView;
- (void)sendEvent:(NSEvent *)event;
@end
static id contentView;
static NSUInteger originalDeliveries, rightDeliveries, middleDeliveries;
@implementation NSWindow
- (CGRect)contentLayoutRect { return (CGRect){{0,0},{800,600}}; }
- (CGPoint)convertPointFromScreen:(CGPoint)point { return point; }
- (id)contentView { return contentView; }
- (void)sendEvent:(NSEvent *)event { (void)event; ++originalDeliveries; }
@end
@interface NSApplication : NSObject
- (id)keyWindow;
- (void)postEvent:(NSEvent *)event atStart:(BOOL)start;
- (NSEvent *)nextEventMatchingMask:(unsigned long long)mask untilDate:(id)date inMode:(id)mode dequeue:(BOOL)dequeue;
@end
static NSEvent *queued;
static NSWindow *window;
@implementation NSApplication
- (id)keyWindow { return window; }
- (void)postEvent:(NSEvent *)event atStart:(BOOL)start { (void)start; queued=event; }
- (NSEvent *)nextEventMatchingMask:(unsigned long long)mask untilDate:(id)date inMode:(id)mode dequeue:(BOOL)dequeue {
    (void)mask;(void)date;(void)mode;
    NSEvent *event=queued;if(dequeue)queued=nil;return event;
}
@end
@interface NSRunningApplication : NSObject @end
@implementation NSRunningApplication @end
@interface NSScreen : NSObject @end
@implementation NSScreen @end
static NSMutableString *insertedText;
@interface NSResponder : NSObject
- (void)insertText:(id)text replacementRange:(NSRange)range;
@end
@interface NSResponder (TCTestText)
- (void)interpretKeyEvents:(NSArray *)events;
@end
@implementation NSResponder
- (void)insertText:(id)text replacementRange:(NSRange)range {
    if(range.location!=NSNotFound || range.length!=0)abort();
    [insertedText appendString:text];
}
@end
@interface NSView : NSResponder
- (id)hitTest:(CGPoint)point;
- (void)rightMouseDown:(NSEvent *)event;
- (void)rightMouseUp:(NSEvent *)event;
- (void)rightMouseDragged:(NSEvent *)event;
- (void)otherMouseDown:(NSEvent *)event;
- (void)otherMouseUp:(NSEvent *)event;
- (void)otherMouseDragged:(NSEvent *)event;
@end
@implementation NSView
- (id)hitTest:(CGPoint)point { (void)point;return self; }
- (void)rightMouseDown:(NSEvent *)event { if(event.type==3 && event.buttonNumber==1)++rightDeliveries; }
- (void)rightMouseUp:(NSEvent *)event { if(event.type==4 && event.buttonNumber==1)++rightDeliveries; }
- (void)rightMouseDragged:(NSEvent *)event { if(event.type==7 && event.buttonNumber==1)++rightDeliveries; }
- (void)otherMouseDown:(NSEvent *)event { if(event.type==25 && event.buttonNumber==2)++middleDeliveries; }
- (void)otherMouseUp:(NSEvent *)event { if(event.type==26 && event.buttonNumber==2)++middleDeliveries; }
- (void)otherMouseDragged:(NSEvent *)event { if(event.type==27 && event.buttonNumber==2)++middleDeliveries; }
@end
@interface UIApplication : NSObject
@property BOOL idleTimerDisabled;
+ (instancetype)sharedApplication;
@end
@implementation UIApplication
+ (instancetype)sharedApplication { static UIApplication *app;if(!app)app=[self new];return app; }
@end
@interface UIScreen : NSObject
+ (instancetype)mainScreen;
- (double)scale;
@end
@implementation UIScreen
+ (instancetype)mainScreen { static UIScreen *screen; if(!screen)screen=[self new];return screen; }
- (double)scale { return 2; }
@end

static void check(BOOL condition) { if(!condition) abort(); }
@interface NSOpenGLContext : NSObject
@property NSUInteger submittedFrames;
@property BOOL reenterOnce;
- (void)flushBuffer;
@end
@implementation NSOpenGLContext
- (void)flushBuffer { self.submittedFrames++;if(self.reenterOnce){self.reenterOnce=NO;[self flushBuffer];} }
@end
int main(int argc,char **argv) { @autoreleasepool {
    check(argc==2);
    NSString *directory=[NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    NSFileManager *files=NSFileManager.defaultManager;
    [files createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *input=[directory stringByAppendingPathComponent:@"TCI-control.in"];
    NSString *output=[directory stringByAppendingPathComponent:@"TCI-control.out"];
    check(![files fileExistsAtPath:input] && ![files fileExistsAtPath:output]);
    check(setenv("TCI_LOCAL_CONTROL","1",1)==0);
    void *extension=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);check(extension!=NULL);
    window=[NSWindow new];contentView=[NSView new];NSApplication *app=[NSApplication new];
    NSArray *commands=@[@"1 move 0.25 0.75\n",@"2 down 0.25 0.75\n",@"3 move 0.25 0.75\n",@"4 up 0.25 0.75\n",@"5 right_down 0.25 0.75\n",@"6 move 0.25 0.75\n",@"7 right_up 0.25 0.75\n"];
    NSUInteger expected[]={5,1,6,2,3,7,4};
    for(NSUInteger i=0;i<commands.count;i++) {
        [commands[i] writeToFile:input atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [NSThread sleepForTimeInterval:.06];
        NSEvent *event=[app nextEventMatchingMask:~0ULL untilDate:nil inMode:nil dequeue:YES];
        check(event.type==expected[i] && event.window==window);
        [window sendEvent:event];
        check(event.locationInWindow.x==200 && event.locationInWindow.y==150);
        CGPoint point=[NSEvent mouseLocation];check(point.x==200 && point.y==150);
        NSString *reply=[NSString stringWithContentsOfFile:output encoding:NSUTF8StringEncoding error:NULL];
        check([reply hasPrefix:[NSString stringWithFormat:@"%lu queued ",(unsigned long)i+1]]);
    }
    check(originalDeliveries==4 && rightDeliveries==3 && UIApplication.sharedApplication.idleTimerDisabled);
    for(NSUInteger type=25;type<=27;++type) {
        NSEvent *middle=[NSEvent new];middle.type=type;middle.buttonNumber=2;
        [window sendEvent:middle];
    }
    check(middleDeliveries==3 && originalDeliveries==4);
    void (*middleStats)(NSUInteger *,NSUInteger *,NSUInteger *)=dlsym(extension,"TCMiddleEventStats");
    check(middleStats!=NULL);NSUInteger middleDown=0,middleUp=0,middleDrag=0;
    middleStats(&middleDown,&middleUp,&middleDrag);check(middleDown==1 && middleUp==1 && middleDrag==1);
    NSEvent *physical=[NSEvent new];physical.type=5;physical.locationInWindow=(CGPoint){70,80};
    [app postEvent:physical atStart:NO];
    check([app nextEventMatchingMask:~0ULL untilDate:nil inMode:nil dequeue:YES]==physical);
    CGPoint delivered=[NSEvent mouseLocation];check(delivered.x==70 && delivered.y==80);
    CGPoint (*releasePointer)(void)=dlsym(extension,"TCIReleaseAutomationPointer");
    check(releasePointer!=NULL);CGPoint handedOff=releasePointer();
    check(handedOff.x==70 && handedOff.y==80);
    CGPoint real=[NSEvent mouseLocation];check(real.x==40 && real.y==50);
    insertedText=[NSMutableString new];NSResponder *responder=[NSResponder new];
    for(NSString *text in @[@"2", @"中", @"🙂"]) {
        NSEvent *key=[NSEvent new];key.type=10;key.characters=text;
        [responder interpretKeyEvents:@[key]];
    }
    check([insertedText isEqualToString:@"2中🙂"]);
    for(NSString *text in @[@"\r", @"\t", @"\x7f", @"\uf704"]) {
        NSEvent *key=[NSEvent new];key.type=10;key.characters=text;
        [responder interpretKeyEvents:@[key]];
    }
    for(NSNumber *flags in @[@(1u<<18), @(1u<<20)]) {
        NSEvent *key=[NSEvent new];key.type=10;key.characters=@"c";key.modifierFlags=flags.unsignedLongValue;
        [responder interpretKeyEvents:@[key]];
    }
    check([insertedText isEqualToString:@"2中🙂"]);
    for(NSString *command in @[@"8 move nan 0\n",@"9 execute 0 0\n"]) {
        [command writeToFile:input atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [NSThread sleepForTimeInterval:.06];
        check(![app nextEventMatchingMask:~0ULL untilDate:nil inMode:nil dequeue:YES]);
        NSString *reply=[NSString stringWithContentsOfFile:output encoding:NSUTF8StringEncoding error:NULL];
        check([reply containsString:@"invalid_"]);
    }
    NSString *last=[NSString stringWithContentsOfFile:output encoding:NSUTF8StringEncoding error:NULL];
    for(NSString *command in @[@"3 down 0 0\n",@"10 down 0 0 trailing\n",[@"11 move 0 0 " stringByPaddingToLength:200 withString:@"x" startingAtIndex:0]]) {
        [command writeToFile:input atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [NSThread sleepForTimeInterval:.06];
        check(![app nextEventMatchingMask:~0ULL untilDate:nil inMode:nil dequeue:YES]);
        check([last isEqualToString:[NSString stringWithContentsOfFile:output encoding:NSUTF8StringEncoding error:NULL]]);
    }
    void (*beginPerf)(void)=dlsym(extension,"TCPerformanceBegin");
    void (*endPerf)(void)=dlsym(extension,"TCPerformanceEnd");
    check(beginPerf && endPerf);
    NSString *perfPath=[directory stringByAppendingPathComponent:@"TCI-performance.json"];
    check(![files fileExistsAtPath:perfPath]);
    beginPerf();NSOpenGLContext *context=[NSOpenGLContext new];
    for(int i=0;i<4;i++)[context flushBuffer];
    NSEvent *measured=[NSEvent new];measured.type=5;measured.timestamp=NSProcessInfo.processInfo.systemUptime;
    [app postEvent:measured atStart:NO];
    check([app nextEventMatchingMask:~0ULL untilDate:nil inMode:nil dequeue:YES]==measured);
    endPerf();
    NSDictionary *perf=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:perfPath] options:0 error:NULL];
    check([perf[@"game_submitted_frames"] unsignedLongValue]==4 && [perf[@"flush_calls"] unsignedLongValue]==4);
    check([perf[@"motion_events"] unsignedLongValue]==1 && context.submittedFrames==4);
    beginPerf();context.reenterOnce=YES;[context flushBuffer];endPerf();
    perf=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:perfPath] options:0 error:NULL];
    check(context.submittedFrames==6 && [perf[@"game_submitted_frames"] unsignedLongValue]==2);
    [files removeItemAtPath:perfPath error:NULL];
    [files removeItemAtPath:input error:NULL];[files removeItemAtPath:output error:NULL];
    puts("PASS: actual event queue, pointer coordinates, down/up, invalid/replayed/oversized controls");
    return 0;
} }
