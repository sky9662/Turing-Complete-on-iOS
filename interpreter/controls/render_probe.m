// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Opt-in observation of our pinned signed renderer.
// No update/refresh/resize/make-current/flush, GL setters or error-state reads.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

@interface NSObject (TCRenderObservation)
+ (id)currentContext;
- (id)view;
- (id)hostView;
- (id)window;
- (id)rootViewController;
- (id)windowScene;
- (id)traitCollection;
- (id)layer;
- (CGRect)frame;
- (CGRect)bounds;
- (CGSize)drawableSize;
- (CGFloat)contentsScale;
- (CGFloat)displayScale;
- (CGFloat)backingScaleFactor;
- (BOOL)wantsBestResolutionOpenGLSurface;
- (NSInteger)interfaceOrientation;
@end

static id TCNumber(double value) { return isfinite(value)?@(value):NSNull.null; }
static NSDictionary *TCRect(CGRect value) {
    return @{@"x":TCNumber(value.origin.x),@"y":TCNumber(value.origin.y),
             @"width":TCNumber(value.size.width),@"height":TCNumber(value.size.height)};
}
static NSDictionary *TCSize(CGSize value) {
    return @{@"width":TCNumber(value.width),@"height":TCNumber(value.height)};
}
static void *TCLoadedRenderer(BOOL mesa) {
#if defined(TCI_RENDER_TEST) && TCI_RENDER_TEST
    (void)mesa;const char *path=getenv("TCI_RENDER_TEST_LIBRARY");
    return path?dlopen(path,RTLD_LAZY|RTLD_LOCAL|RTLD_NOLOAD):NULL;
#else
    NSURL *frameworks=NSBundle.mainBundle.privateFrameworksURL;
    NSString *name=mesa?@"MesaCore.framework/MesaCore":@"AppKitShim.framework/AppKitShim";
    NSURL *url=[frameworks URLByAppendingPathComponent:name];
    return url?dlopen(url.fileSystemRepresentation,RTLD_LAZY|RTLD_LOCAL|RTLD_NOLOAD):NULL;
#endif
}
static NSDictionary *TCCollectRenderObservation(void) {
    NSMutableDictionary *result=[@{@"schema":@1,@"sample_id":NSUUID.UUID.UUIDString,
        @"geometry_mutated":@NO,@"context_available":@NO,@"provider_supported":@NO,
        @"viewport_available":@NO} mutableCopy];
    if(!NSThread.isMainThread)return result;
    void *appkit=TCLoadedRenderer(NO);if(!appkit)return result;
#if defined(TCI_RENDER_TEST) && TCI_RENDER_TEST
    const char *className="TCFixtureRenderContext";
#else
    const char *className="NSOpenGLContext";
#endif
    Class cls=objc_lookUpClass(className);
    NSString *symbol=[@"OBJC_CLASS_$_" stringByAppendingString:[NSString stringWithUTF8String:className]];
    void *exported=dlsym(appkit,symbol.UTF8String);
    typedef void (*Drawable)(id,int *,int *);
    Drawable drawable=(Drawable)dlsym(appkit,"TCMesaDrawableSize");
    if(!cls||(__bridge void *)cls!=exported||!drawable||!class_getClassMethod(cls,@selector(currentContext))) {
        dlclose(appkit);return result;
    }
    result[@"provider_supported"]=@YES;
    id context=[cls currentContext];
    if(!context||![context isKindOfClass:cls]){dlclose(appkit);return result;}
    result[@"context_available"]=@YES;
    int width=0,height=0;drawable(context,&width,&height);
    result[@"mesa_drawable"]=@{@"width":@(width),@"height":@(height)};
    id view=[context view],host=[view hostView],shimWindow=[view window];
    if(host) {
        CGRect bounds=[host bounds];CGFloat hostScale=[[host traitCollection] displayScale];
        BOOL best=[view wantsBestResolutionOpenGLSurface];CGFloat scale=best?hostScale:1;
        id window=[host window],root=[[window rootViewController] view],layer=[context layer];
        result[@"host_bounds"]=TCRect(bounds);result[@"shim_view_bounds"]=TCRect([view bounds]);
        result[@"shim_window_frame"]=shimWindow?TCRect([shimWindow frame]):NSNull.null;
        result[@"root_bounds"]=root?TCRect([root bounds]):NSNull.null;
        result[@"host_display_scale"]=TCNumber(hostScale);
        result[@"shim_backing_scale"]=shimWindow?TCNumber([shimWindow backingScaleFactor]):NSNull.null;
        result[@"best_resolution"]=@(best);result[@"orientation"]=@([[window windowScene] interfaceOrientation]);
        const double w=ceil(bounds.size.width*scale),h=ceil(bounds.size.height*scale);
        const BOOL valid=isfinite(w)&&isfinite(h)&&isfinite(scale)&&scale>0&&w>0&&h>0&&w<=65536&&h<=65536;
        result[@"expected_drawable"]=@{@"width":valid?@(w):NSNull.null,@"height":valid?@(h):NSNull.null};
        result[@"mesa_matches_host"]=valid?@(width==w&&height==h):NSNull.null;
        if(layer&&[layer respondsToSelector:@selector(drawableSize)]&&[layer respondsToSelector:@selector(contentsScale)]) {
            CGSize actual=[layer drawableSize];
            result[@"layer_drawable"]=TCSize(actual);result[@"layer_frame"]=TCRect([layer frame]);
            result[@"layer_scale"]=TCNumber([layer contentsScale]);
            result[@"layer_matches_host"]=valid?@(actual.width==w&&actual.height==h):NSNull.null;
        }
    }
    void *mesa=TCLoadedRenderer(YES);
    typedef void (*GetInteger)(unsigned,int *);
    GetInteger get=mesa?(GetInteger)dlsym(mesa,"glGetIntegerv"):NULL;
    if(get) {
        int viewport[4]={0},framebuffer=0;
        get(0x0ba2,viewport);get(0x8ca6,&framebuffer);
        result[@"viewport_available"]=@YES;
        result[@"gl_viewport"]=@[@(viewport[0]),@(viewport[1]),@(viewport[2]),@(viewport[3])];
        result[@"draw_framebuffer"]=@(framebuffer);
        // A viewport may intentionally describe a subrectangle/offscreen pass.
        // Record it; do not diagnose a game camera or force a full viewport.
    }
    if(mesa)dlclose(mesa);dlclose(appkit);
    return result;
}
#if defined(TCI_RENDER_TEST) && TCI_RENDER_TEST
__attribute__((visibility("default"))) NSData *TCRenderObservationForTest(void) {
    return [NSJSONSerialization dataWithJSONObject:TCCollectRenderObservation() options:0 error:NULL];
}
#endif
void TCRenderWriteStatus(void) {
    const char *option=getenv("TCI_LOCAL_CONTROL");
    if(!option||strcmp(option,"1")||!NSThread.isMainThread)return;
    NSDictionary *record=TCCollectRenderObservation();
    NSData *data=[NSJSONSerialization dataWithJSONObject:record options:NSJSONWritingSortedKeys error:NULL];
    NSURL *documents=[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    if(data&&data.length<=32768&&documents)
        [data writeToURL:[documents URLByAppendingPathComponent:@"TCI-render-geometry.json"] options:NSDataWritingAtomic error:NULL];
}
