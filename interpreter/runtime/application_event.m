// Independently authored app-local event factory. ABI declarations match the
// existing AppKit compatibility classes. Compiled as ordinary signed iOS code.
typedef unsigned long NSUInteger;
typedef long NSInteger;
typedef double NSTimeInterval;
typedef struct CGPoint { double x, y; } CGPoint;
typedef struct CGSize { double width, height; } CGSize;
typedef struct CGRect { CGPoint origin; CGSize size; } CGRect;
__attribute__((objc_root_class))
@interface NSObject
+ (instancetype)new;
+ (Class)class;
@end
@interface NSEvent : NSObject
+ (CGPoint)mouseLocation;
@property NSUInteger type;
@property CGPoint locationInWindow;
@property NSTimeInterval timestamp;
@property NSUInteger modifierFlags;
@end
@interface TCApplicationEvent : NSEvent
@property NSInteger windowNumber;
@property(strong) id context;
@property short subtype;
@property NSInteger data1;
@property NSInteger data2;
@end
@implementation TCApplicationEvent
@end
@interface NSEvent (TCApplicationEventFactory)
+ (instancetype)otherEventWithType:(NSUInteger)type location:(CGPoint)point
 modifierFlags:(NSUInteger)flags timestamp:(NSTimeInterval)time
 windowNumber:(NSInteger)number context:(id)context subtype:(short)subtype
 data1:(NSInteger)data1 data2:(NSInteger)data2;
@end
@implementation NSEvent (TCApplicationEventFactory)
+ (instancetype)otherEventWithType:(NSUInteger)type location:(CGPoint)point
 modifierFlags:(NSUInteger)flags timestamp:(NSTimeInterval)time
 windowNumber:(NSInteger)number context:(id)context subtype:(short)subtype
 data1:(NSInteger)data1 data2:(NSInteger)data2 {
    TCApplicationEvent *event = [TCApplicationEvent new];
    event.type = type;
    event.locationInWindow = point;
    event.modifierFlags = flags;
    event.timestamp = time;
    event.windowNumber = number;
    event.context = context;
    event.subtype = subtype;
    event.data1 = data1;
    event.data2 = data2;
    return event;
}
@end

typedef _Bool BOOL;
@interface NSDate : NSObject
+ (instancetype)dateWithTimeIntervalSinceNow:(double)seconds;
@end
@interface NSNotificationCenter : NSObject
+ (instancetype)defaultCenter;
- (void)addObserver:(id)observer selector:(SEL)selector name:(id)name object:(id)object;
@end
@interface NSApplication : NSObject
- (NSEvent *)nextEventMatchingMask:(unsigned long long)mask untilDate:(NSDate *)date
 inMode:(id)mode dequeue:(BOOL)dequeue;
- (void)sendEvent:(NSEvent *)event;
@end
@interface NSRunningApplication : NSObject
@end
@interface NSScreen : NSObject
+ (instancetype)mainScreen;
- (CGRect)frame;
- (id)localizedName;
@end
static BOOL tcRunStopped;
static BOOL tcFinishedLaunching;
static id tcLaunchObserver;
@interface TCLaunchObserver : NSObject
- (void)didFinishLaunch:(id)notification;
@end
@implementation TCLaunchObserver
+ (void)load {
    tcLaunchObserver = [self new];
    [[NSNotificationCenter defaultCenter] addObserver:tcLaunchObserver
        selector:@selector(didFinishLaunch:) name:@"NSApplicationDidFinishLaunchingNotification" object:0];
}
- (void)didFinishLaunch:(id)notification {
    (void)notification;
    tcFinishedLaunching = 1;
}
@end
@implementation NSApplication (TCStartupRunLoop)
- (void)run {
    tcRunStopped = 0;
    while (!tcRunStopped) {
        NSEvent *event = [self nextEventMatchingMask:~0ULL
            untilDate:[NSDate dateWithTimeIntervalSinceNow:0.01] inMode:0 dequeue:1];
        if (event) [self sendEvent:event];
    }
}
- (void)stop:(id)sender {
    (void)sender;
    tcRunStopped = 1;
}
@end
@implementation NSRunningApplication (TCStartupState)
- (BOOL)isFinishedLaunching { return tcFinishedLaunching; }
@end
@implementation NSScreen (TCDisplayName)
- (id)getLocalizedName { return [self localizedName]; }
@end

@interface NSWindow : NSObject
- (double)backingScaleFactor;
- (id)contentView;
- (CGRect)contentLayoutRect;
- (CGPoint)convertPointFromScreen:(CGPoint)point;
@end
@interface UIView : NSObject
- (CGRect)frame;
- (CGRect)bounds;
@end
@interface NSView : NSObject
- (NSWindow *)window;
- (UIView *)hostView;
@end
@interface UIScreen : NSObject
+ (instancetype)mainScreen;
- (double)scale;
@end
static double tcViewBackingScale(NSView *view) {
    const double scale = [[view window] backingScaleFactor];
    return scale > 0 ? scale : [[UIScreen mainScreen] scale];
}
static CGRect tcScaleRectangle(CGRect rect, double scale) {
    rect.origin.x *= scale;
    rect.origin.y *= scale;
    rect.size.width *= scale;
    rect.size.height *= scale;
    return rect;
}
@implementation NSView (TCBackingCoordinates)
- (BOOL)mouse:(CGPoint)point inRect:(CGRect)rect {
    return point.x >= rect.origin.x && point.y >= rect.origin.y &&
        point.x < rect.origin.x + rect.size.width && point.y < rect.origin.y + rect.size.height;
}
- (CGRect)frame {
    CGRect rect = [[self hostView] frame];
    NSWindow *window = [self window];
    if ((rect.size.width <= 0 || rect.size.height <= 0) && [window contentView] == self) {
        rect = [window contentLayoutRect];
        if (rect.size.width <= 0 || rect.size.height <= 0)
            rect = [[NSScreen mainScreen] frame];
    }
    return rect;
}
- (CGRect)bounds {
    CGRect rect = [[self hostView] bounds];
    if (rect.size.width <= 0 || rect.size.height <= 0) {
        rect = [self frame];
        rect.origin = (CGPoint){0, 0};
    }
    return rect;
}
- (CGRect)convertRectToBacking:(CGRect)rect {
    return tcScaleRectangle(rect, tcViewBackingScale(self));
}
- (CGRect)convertRectFromBacking:(CGRect)rect {
    return tcScaleRectangle(rect, 1.0 / tcViewBackingScale(self));
}
@end

@implementation NSWindow (TCMouseCoordinates)
- (CGPoint)mouseLocationOutsideOfEventStream {
    return [self convertPointFromScreen:[NSEvent mouseLocation]];
}
@end

typedef struct objc_method *TCMouseMethod;
extern TCMouseMethod class_getInstanceMethod(Class, SEL);
extern void method_exchangeImplementations(TCMouseMethod, TCMouseMethod);
@interface NSView (TCRightMouseTarget)
- (id)hitTest:(CGPoint)point;
- (void)rightMouseDown:(NSEvent *)event;
- (void)rightMouseUp:(NSEvent *)event;
- (void)rightMouseDragged:(NSEvent *)event;
- (void)otherMouseDown:(NSEvent *)event;
- (void)otherMouseUp:(NSEvent *)event;
- (void)otherMouseDragged:(NSEvent *)event;
- (BOOL)respondsToSelector:(SEL)selector;
@end
@interface NSWindow (TCRightMouseDispatch)
- (void)tc_routeMouseEvent:(NSEvent *)event;
@end
static NSUInteger tcMiddleDownRoutes,tcMiddleUpRoutes,tcMiddleDragRoutes;
void TCMiddleEventStats(NSUInteger *down,NSUInteger *up,NSUInteger *drag) {
    if(down)*down=tcMiddleDownRoutes;if(up)*up=tcMiddleUpRoutes;if(drag)*drag=tcMiddleDragRoutes;
}
@implementation NSWindow (TCRightMouseDispatch)
- (void)tc_routeMouseEvent:(NSEvent *)event {
    if (event.type == 25 || event.type == 26 || event.type == 27) {
        NSView *view=[self contentView];id target=[view hitTest:event.locationInWindow];
        if (!target) target=view;
        SEL action=event.type == 25 ? @selector(otherMouseDown:) : event.type == 26 ? @selector(otherMouseUp:) : @selector(otherMouseDragged:);
        if ([target respondsToSelector:action]) {
            if (event.type == 25) { ++tcMiddleDownRoutes;[target otherMouseDown:event]; }
            else if (event.type == 26) { ++tcMiddleUpRoutes;[target otherMouseUp:event]; }
            else { ++tcMiddleDragRoutes;[target otherMouseDragged:event]; }
            return;
        }
    }
    if (event.type == 3 || event.type == 4 || event.type == 7) {
        NSView *view = [self contentView];
        id target = [view hitTest:event.locationInWindow];
        if (!target) target = view;
        if (event.type == 3) [target rightMouseDown:event];
        else if (event.type == 4) [target rightMouseUp:event];
        else [target rightMouseDragged:event];
        return;
    }
    [self tc_routeMouseEvent:event];
}
@end
@interface TCRightMouseInstaller : NSObject @end
@implementation TCRightMouseInstaller
+ (void)load {
    TCMouseMethod original = class_getInstanceMethod([NSWindow class], @selector(sendEvent:));
    TCMouseMethod replacement = class_getInstanceMethod([NSWindow class], @selector(tc_routeMouseEvent:));
    if (original && replacement) method_exchangeImplementations(original, replacement);
}
@end

#if defined(TCI_LOCAL_CONTROL)
#include "local_control.m"
#endif
