// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
// Signed app-local adapter for the pinned AppKit compatibility implementation.
// No OS input injection, listener, game patching, or runtime-generated code.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include "TCControlsBridge.h"
#include "input_state.h"
#include <math.h>
#include <stdatomic.h>

extern void TCApplyPendingCloudBeforeGame(void);
@interface TCCloudEarlyFiles : NSObject @end
@implementation TCCloudEarlyFiles
+ (void)load { TCApplyPendingCloudBeforeGame(); }
@end

@interface NSEvent : NSObject
+ (CGPoint)mouseLocation;
+ (NSUInteger)modifierFlags;
+ (NSUInteger)pressedMouseButtons;
@property NSUInteger type, modifierFlags;
@property CGPoint locationInWindow;
@property double timestamp;
@property(weak) id window;
@property unsigned short keyCode;
@property(copy) NSString *characters, *charactersIgnoringModifiers;
@property double scrollingDeltaX, scrollingDeltaY, deltaX, deltaY;
@property BOOL hasPreciseScrollingDeltas;
@end
@interface TCMiddleMouseEvent : NSEvent @end
@implementation TCMiddleMouseEvent
- (NSInteger)buttonNumber { return 2; }
- (NSInteger)clickCount { return 1; }
@end
@interface NSApplication : NSObject
+ (instancetype)sharedApplication;
- (id)keyWindow;
- (void)postEvent:(NSEvent *)event atStart:(BOOL)start;
@end
@interface NSObject (TCControlsWindow)
- (id)firstResponder;
- (void)insertText:(id)text replacementRange:(NSRange)range;
@end
@interface TCControlOverlay : NSObject
@property(nonatomic, strong) UIView *panel, *toggle, *floating;
@property double sensitivity, acceleration;
- (void)install:(UIView *)root;
- (void)mouseDown:(UIButton *)button;
- (void)mouseUp:(UIButton *)button;
- (void)pan:(UIPanGestureRecognizer *)recognizer;
@end
extern void TCInstallTouchControls(void *root);
extern CGPoint TCIReleaseAutomationPointer(void);
static TCControlOverlay *tcLegacyControls;
static void (*tcPreviousInstall)(id, SEL, UIView *);
static NSUInteger (*tcPreviousFlags)(id, SEL);
static void (*tcPreviousSetFlags)(id, SEL, NSUInteger);
static TCInputState tcInput;
#define tcHeldKeys tcInput.keys
#define tcHeldMouse tcInput.mouse
static _Atomic(unsigned int) tcMiddlePressed;
static NSUInteger (*tcPreviousPressed)(id, SEL);
static NSUInteger tcPressed(id object, SEL selector) {
    return (tcPreviousPressed ? tcPreviousPressed(object,selector) : 0) |
        (atomic_load_explicit(&tcMiddlePressed,memory_order_relaxed) ? 4u : 0u);
}
static void tcPost(NSEvent *event);

// A gesture value delivered to our own known AppKit overlay method. The method
// remains the owner of gMouse, its cursor, button state, and local monitors.
@interface TCRelativePan : UIPanGestureRecognizer
@property CGPoint relative;
@end
@implementation TCRelativePan
- (UIGestureRecognizerState)state { return UIGestureRecognizerStateChanged; }
- (CGPoint)translationInView:(UIView *)view { (void)view; return self.relative; }
- (CGPoint)velocityInView:(UIView *)view { (void)view; return CGPointZero; }
- (void)setTranslation:(CGPoint)point inView:(UIView *)view { (void)view; self.relative = point; }
@end
static NSUInteger tcVirtualFlags(void) {
    return tcInputModifiers(&tcInput);
}
static NSUInteger tcFlags(id object, SEL selector) { return tcPreviousFlags(object, selector) | tcVirtualFlags(); }
static void tcSetFlags(id object, SEL selector, NSUInteger flags) {
    // Snapshot when the event is created. A modifier lifted before dequeue must
    // not disappear from its click, or be added to an older queued event.
    tcPreviousSetFlags(object, selector, flags | tcVirtualFlags());
}
static void tcRelative(double x, double y) {
    TCRelativePan *pan = [TCRelativePan new]; pan.relative = CGPointMake(x, y);
    [tcLegacyControls pan:pan];
}
void TCControlMove(double x, double y) {
    if (!NSThread.isMainThread || !tcLegacyControls || !isfinite(x) || !isfinite(y)) return;
    // Hand off from test pointer coordinates without jumping back to stale gMouse.
    CGPoint target = TCIReleaseAutomationPointer(), current = [NSEvent mouseLocation];
    double dx=target.x-current.x+x,dy=current.y-target.y+y;
    tcRelative(dx,dy);
    if (tcHeldMouse[2] && (dx != 0 || dy != 0)) {
        NSEvent *event=[TCMiddleMouseEvent new];event.type=27;
        event.deltaX=dx;event.deltaY=dy;tcPost(event);
    }
}
void TCControlMouse(int button, int down) {
    if (!NSThread.isMainThread || !tcLegacyControls || button < 0 || button > 2) return;
    if (!tcInputChange(tcHeldMouse, 3, button, down)) return;
    TCControlMove(0, 0); // GLFW needs the motion before a button event.
    if (button == 2) {
        atomic_store_explicit(&tcMiddlePressed,down != 0,memory_order_relaxed);
        NSEvent *event=[TCMiddleMouseEvent new];event.type=down ? 25 : 26;
        tcPost(event);return;
    }
    UIButton *sender = [UIButton new]; sender.tag = button;
    if (down) [tcLegacyControls mouseDown:sender]; else [tcLegacyControls mouseUp:sender];
}
static int tcMacCode(int vk) {
    static const short letters[26] = {0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6};
    static const short digits[10] = {29,18,19,20,21,23,22,26,28,25};
    static const short functions[12] = {122,120,99,118,96,97,98,100,101,109,103,111};
    static const short numpad[10] = {82,83,84,85,86,87,88,89,91,92};
    if (vk >= 0x41 && vk <= 0x5a) return letters[vk - 0x41];
    if (vk >= 0x30 && vk <= 0x39) return digits[vk - 0x30];
    if (vk >= 0x70 && vk <= 0x7b) return functions[vk - 0x70];
    if (vk >= 0x60 && vk <= 0x69) return numpad[vk - 0x60];
    switch (vk) {
        case 0x08: return 51; case 0x09: return 48; case 0x0d: return 36;
        case 0x10: case 0xa0: return 56; case 0xa1: return 60;
        case 0x11: case 0xa2: return 59; case 0xa3: return 62;
        case 0x12: case 0xa4: return 58; case 0xa5: return 61;
        case 0x14: return 57; case 0x1b: return 53; case 0x20: return 49;
        case 0x21: return 116; case 0x22: return 121; case 0x23: return 119;
        case 0x24: return 115; case 0x25: return 123; case 0x26: return 126;
        case 0x27: return 124; case 0x28: return 125; case 0x2d: return 114;
        case 0x2e: return 117; case 0x5b: return 55; case 0x5c: return 54;
        case 0x6a: return 67; case 0x6b: return 69; case 0x6d: return 78;
        case 0x6e: return 65; case 0x6f: return 75; case 0x90: return 71;
        case 0xba: return 41; case 0xbb: return 24; case 0xbc: return 43;
        case 0xbd: return 27; case 0xbe: return 47; case 0xbf: return 44;
        case 0xc0: return 50; case 0xdb: return 33; case 0xdc: return 42;
        case 0xdd: return 30; case 0xde: return 39;
    }
    return -1;
}
static NSString *tcChars(int key) {
    if (key >= 0x41 && key <= 0x5a) return [NSString stringWithFormat:@"%c", key + 32];
    if (key >= 0x30 && key <= 0x39) return [NSString stringWithFormat:@"%c", key];
    if (key >= 0x60 && key <= 0x69) return [NSString stringWithFormat:@"%c", '0' + key - 0x60];
    unichar ch = 0;
    if (key >= 0x70 && key <= 0x7b) ch = (unichar)(0xf704 + key - 0x70);
    switch (key) {
        case 0x08: ch=127; break; case 0x09: ch=9; break; case 0x0d: ch=13; break;
        case 0x1b: ch=27; break; case 0x20: ch=32; break;
        case 0x25: ch=0xf702; break; case 0x26: ch=0xf700; break;
        case 0x27: ch=0xf703; break; case 0x28: ch=0xf701; break;
        case 0x21: ch=0xf72c; break; case 0x22: ch=0xf72d; break;
        case 0x23: ch=0xf72b; break; case 0x24: ch=0xf729; break;
        case 0x2d: ch=0xf727; break; case 0x2e: ch=0xf728; break;
        case 0x6a: ch='*'; break; case 0x6b: ch='+'; break; case 0x6d: ch='-'; break;
        case 0x6e: ch='.'; break; case 0x6f: ch='/'; break;
        case 0xba: ch=';'; break; case 0xbb: ch='='; break; case 0xbc: ch=','; break;
        case 0xbd: ch='-'; break; case 0xbe: ch='.'; break; case 0xbf: ch='/'; break;
        case 0xc0: ch='`'; break; case 0xdb: ch='['; break; case 0xdc: ch='\\'; break;
        case 0xdd: ch=']'; break; case 0xde: ch='\''; break;
    }
    return ch ? [NSString stringWithCharacters:&ch length:1] : @"";
}
static void tcPost(NSEvent *event) {
    NSApplication *app = [NSApplication sharedApplication];
    event.window = [app keyWindow];
    if (!event.window) return;
    event.locationInWindow = [NSEvent mouseLocation];
    event.timestamp = NSProcessInfo.processInfo.systemUptime;
    event.modifierFlags = [NSEvent modifierFlags];
    [app postEvent:event atStart:NO];
}
void TCControlKey(int key, int down) {
    if (!NSThread.isMainThread || key < 0 || key > 255) return;
    int code = tcMacCode(key); if (code < 0) return;
    if (!tcInputChange(tcHeldKeys, 256, key, down)) return;
    NSEvent *event = [NSEvent new];
    BOOL modifier = key == 0x10 || key == 0x11 || key == 0x12 || key == 0x5b || key == 0x5c || (key >= 0xa0 && key <= 0xa5);
    event.type = modifier ? 12 : (down ? 10 : 11); event.keyCode = (unsigned short)code;
    event.charactersIgnoringModifiers = tcChars(key);
    NSString *text = event.charactersIgnoringModifiers;
    if ([NSEvent modifierFlags] & (1u << 17)) {
        if (key >= 0x41 && key <= 0x5a) text = text.uppercaseString;
        else if (text.length == 1 && !(key >= 0x60 && key <= 0x6f)) {
            NSString *plain = @"1234567890-=[]\\;',./`";
            NSString *shifted = @"!@#$%^&*()_+{}|:\"<>?~";
            NSRange match = [plain rangeOfString:text];
            if (match.location != NSNotFound) text = [shifted substringWithRange:NSMakeRange(match.location, 1)];
        }
    }
    event.characters = text;
    tcPost(event);
}
void TCControlScroll(double x, double y) {
    if (!NSThread.isMainThread || !isfinite(x) || !isfinite(y)) return;
    TCControlMove(0, 0);
    NSEvent *event = [NSEvent new]; event.type = 22;
    event.scrollingDeltaX = event.deltaX = x / 4; event.scrollingDeltaY = event.deltaY = y / 4;
    event.hasPreciseScrollingDeltas = YES; tcPost(event);
}
void TCControlText(const char *utf8) {
    if (!NSThread.isMainThread || !utf8) return;
    NSString *text = [NSString stringWithUTF8String:utf8]; if (!text.length || text.length > 4096) return;
    id responder = [[[NSApplication sharedApplication] keyWindow] firstResponder];
    if ([responder respondsToSelector:@selector(insertText:replacementRange:)]) [responder insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
}
void TCControlReset(void) {
    if (!NSThread.isMainThread) return;
    for (int i=0; i<256; ++i) if (tcHeldKeys[i]) { tcHeldKeys[i]=1; TCControlKey(i,0); }
    for (int i=0; i<3; ++i) if (tcHeldMouse[i]) { tcHeldMouse[i]=1; TCControlMouse(i,0); }
}
extern void TCMiddleEventStats(NSUInteger *,NSUInteger *,NSUInteger *);
void TCControlMouseStatus(void) {
    if (!NSThread.isMainThread) return;
    NSUInteger down=0,up=0,drag=0;TCMiddleEventStats(&down,&up,&drag);
    NSDictionary *status=@{@"held_middle":@(tcHeldMouse[2]),@"pressed_middle":@(([NSEvent pressedMouseButtons]&4)!=0),
        @"routed_down":@(down),@"routed_up":@(up),@"routed_drag":@(drag)};
    NSData *bytes=[NSJSONSerialization dataWithJSONObject:status options:0 error:NULL];
    NSString *path=[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/TCMouse-status.json"];
    [bytes writeToFile:path atomically:YES];
}
static void tcInstall(id object, SEL selector, UIView *root) {
    tcPreviousInstall(object, selector, root);
    if (!NSThread.isMainThread || !root) return;
    tcLegacyControls = object;
    tcLegacyControls.sensitivity = 1; tcLegacyControls.acceleration = 0;
    tcLegacyControls.panel.hidden = YES; tcLegacyControls.toggle.hidden = YES; tcLegacyControls.floating.hidden = YES;
    TCInstallTouchControls((__bridge void *)root);
}
@interface TCControlsBridgeLoader : NSObject @end
@implementation TCControlsBridgeLoader
+ (void)load {
    Method install = class_getInstanceMethod(TCControlOverlay.class, @selector(install:));
    Method flags = class_getClassMethod(NSEvent.class, @selector(modifierFlags));
    Method setter = class_getInstanceMethod(NSEvent.class, @selector(setModifierFlags:));
    if (!install || !flags || !setter) return; // Keep the original controls if the pinned ABI differs.
    Method pressed=class_getClassMethod(NSEvent.class,@selector(pressedMouseButtons));
    if (pressed) tcPreviousPressed=(void *)method_setImplementation(pressed,(IMP)tcPressed);
    else class_addMethod(object_getClass(NSEvent.class),@selector(pressedMouseButtons),(IMP)tcPressed,"Q@:");
    tcPreviousFlags = (void *)method_setImplementation(flags, (IMP)tcFlags);
    tcPreviousSetFlags = (void *)method_setImplementation(setter, (IMP)tcSetFlags);
    tcPreviousInstall = (void *)method_setImplementation(install, (IMP)tcInstall);
}
@end
