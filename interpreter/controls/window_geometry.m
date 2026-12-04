// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. App-local adapter for the pinned MIT AppKit shim.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <TargetConditionals.h>
#include <math.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#endif
@interface NSObject (TCGeometryAccess)
+ (id)sharedApplication;
- (NSArray *)windows;
- (id)contentView;
- (id)hostView;
- (id)window;
- (id)delegate;
- (CGRect)bounds;
- (CGRect)frame;
- (void)setFrame:(CGRect)value;
- (CGFloat)backingScaleFactor;
@end
static CGFloat TCGeometryScale(id view) {
    CGFloat scale=1;
    id window=[view window];
    if(window && [window respondsToSelector:@selector(backingScaleFactor)])scale=[window backingScaleFactor];
#if TARGET_OS_IPHONE
    UIView *host=[view hostView];
    if(host.window)scale=host.traitCollection.displayScale;
#endif
    return isfinite(scale)&&scale>0?scale:1;
}
static CGRect TCToBacking(id view,SEL selector,CGRect rect) {
    (void)selector;CGFloat scale=TCGeometryScale(view);
    return CGRectMake(rect.origin.x*scale,rect.origin.y*scale,rect.size.width*scale,rect.size.height*scale);
}
static CGRect TCFromBacking(id view,SEL selector,CGRect rect) {
    (void)selector;CGFloat scale=TCGeometryScale(view);
    return CGRectMake(rect.origin.x/scale,rect.origin.y/scale,rect.size.width/scale,rect.size.height/scale);
}
static BOOL TCRealMethod(Class cls,SEL selector) {
    for(Class c=cls;c;c=class_getSuperclass(c)) {
        unsigned count=0;Method *methods=class_copyMethodList(c,&count);BOOL found=NO;
        for(unsigned i=0;i<count;i++)if(method_getName(methods[i])==selector){found=YES;break;}
        free(methods);if(found)return YES;
    }
    return NO;
}
@interface TCWindowGeometryState : NSObject
@property CGSize size;
@property CGFloat scale;
@property BOOL pending;
@end
@implementation TCWindowGeometryState @end
static char tcGeometryKey;
void TCRefreshGameGeometry(void) {
    if(!NSThread.isMainThread)return;
    Class cls=objc_getClass("NSApplication");
    if(!cls||!TCRealMethod(object_getClass(cls),@selector(sharedApplication)))return;
    id app=[cls sharedApplication];if(![app respondsToSelector:@selector(windows)])return;
    for(id window in [app windows]) {
        id view=[window contentView];
        if(![view respondsToSelector:@selector(hostView)])continue;
        id host=[view hostView];if(!host)continue;
        CGSize size=[host bounds].size;
        if(!isfinite(size.width)||!isfinite(size.height)||size.width<1||size.height<1)continue;
        CGFloat scale=TCGeometryScale(view);
        TCWindowGeometryState *state=objc_getAssociatedObject(window,&tcGeometryKey);
        if(!state){state=[TCWindowGeometryState new];objc_setAssociatedObject(window,&tcGeometryKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
        BOOL changed=!CGSizeEqualToSize(size,state.size)||scale!=state.scale||
            !CGSizeEqualToSize([window frame].size,size)||!CGSizeEqualToSize([view bounds].size,size);
        if(!changed)continue;
        CGFloat oldScale=state.scale;
        state.size=size;state.scale=scale;
        // UIKit owns the real host size. Update only the compatibility layer's
        // separate logical rectangles; never force a device orientation.
        [window setFrame:CGRectMake(0,0,size.width,size.height)];
        [view setFrame:CGRectMake(0,0,size.width,size.height)];
        if(state.pending)continue;state.pending=YES;
        __weak id weakWindow=window;
        dispatch_async(dispatch_get_main_queue(),^{
            state.pending=NO;id target=weakWindow;
            if(!target||![[app windows] containsObject:target])return;
            NSArray *names=oldScale!=state.scale?@[@"DidResize",@"DidChangeBackingProperties"]:@[@"DidResize"];
            for(NSString *suffix in names) {
                NSString *name=[NSString stringWithFormat:@"NSWindow%@Notification",suffix];
                NSNotification *note=[NSNotification notificationWithName:name object:target
                    userInfo:@{@"NSBackingPropertyOldScaleFactorKey":@(oldScale>0?oldScale:state.scale)}];
                SEL selector=NSSelectorFromString([NSString stringWithFormat:@"window%@:",suffix]);id delegate=[target delegate];
                if([delegate respondsToSelector:selector])((void(*)(id,SEL,id))objc_msgSend)(delegate,selector,note);
                [NSNotificationCenter.defaultCenter postNotification:note];
            }
        });
    }
}
void TCWindowGeometryWriteStatus(void) {
#if TARGET_OS_IPHONE
    if(!NSThread.isMainThread)return;
    TCRefreshGameGeometry();
    Class cls=objc_getClass("NSApplication");if(!cls)return;
    id app=[cls sharedApplication];NSMutableArray *windows=[NSMutableArray new];
    for(id window in [app windows]) {
        id view=[window contentView];UIView *host=[view hostView];if(!host)continue;
        CGRect logical=[window frame],content=[view bounds],actual=host.bounds;
        UIView *root=host.window.rootViewController.view;
        [windows addObject:@{@"window_width":@(logical.size.width),@"window_height":@(logical.size.height),
            @"content_width":@(content.size.width),@"content_height":@(content.size.height),
            @"host_width":@(actual.size.width),@"host_height":@(actual.size.height),
            @"root_width":@(root.bounds.size.width),@"root_height":@(root.bounds.size.height),
            @"scale":@(TCGeometryScale(view)),@"orientation":@(host.window.windowScene.interfaceOrientation)}];
        if(windows.count>=16)break;
    }
    NSDictionary *record=@{@"schema":@1,@"windows":windows};
    NSData *data=[NSJSONSerialization dataWithJSONObject:record options:NSJSONWritingSortedKeys error:NULL];
    NSURL *documents=[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    if(data&&documents)[data writeToURL:[documents URLByAppendingPathComponent:@"TCI-window-geometry.json"] options:NSDataWritingAtomic error:NULL];
#endif
}
#if TARGET_OS_IPHONE
static void (*previousLayout)(id,SEL);
static void TCGeometryLayout(id controller,SEL selector) {
    if(previousLayout)previousLayout(controller,selector);
    TCRefreshGameGeometry();
}
#endif
@interface TCGeometryInstaller : NSObject @end
@implementation TCGeometryInstaller
+ (void)load {
    Class view=objc_getClass("NSView");if(!view)return;
    NSString *encoding=[NSString stringWithFormat:@"%s@:%s",@encode(CGRect),@encode(CGRect)];
    if(!TCRealMethod(view,@selector(convertRectToBacking:)))class_addMethod(view,@selector(convertRectToBacking:),(IMP)TCToBacking,encoding.UTF8String);
    if(!TCRealMethod(view,@selector(convertRectFromBacking:)))class_addMethod(view,@selector(convertRectFromBacking:),(IMP)TCFromBacking,encoding.UTF8String);
#if TARGET_OS_IPHONE
    // Override only the pinned shim controller. Do not replace UIKit's base
    // implementation when viewDidLayoutSubviews is inherited.
    Class controller=objc_getClass("ShimViewController");
    Method layout=controller?class_getInstanceMethod(controller,@selector(viewDidLayoutSubviews)):NULL;
    if(layout) {
        previousLayout=(void *)method_getImplementation(layout);
        if(!class_addMethod(controller,@selector(viewDidLayoutSubviews),(IMP)TCGeometryLayout,method_getTypeEncoding(layout)))
            method_setImplementation(class_getInstanceMethod(controller,@selector(viewDidLayoutSubviews)),(IMP)TCGeometryLayout);
    }
#endif
}
@end
