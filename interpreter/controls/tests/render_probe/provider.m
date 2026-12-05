// Independent synthetic provider. No UIKit, Metal, game content or rendering.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
@interface TCFixtureGeometry : NSObject
@property CGRect bounds,frame;
@property CGSize drawableSize;
@property CGFloat contentsScale,displayScale,backingScaleFactor;
@property BOOL wantsBestResolutionOpenGLSurface;
@property NSInteger interfaceOrientation;
@property(strong) id hostView,window,traitCollection,windowScene,rootViewController,view,layer;
@end
@implementation TCFixtureGeometry @end
static id current;
static int pixels[2],viewport[4],framebuffer,queries;
@interface TCFixtureRenderContext : TCFixtureGeometry
+ (id)currentContext;
- (void)update;
- (void)makeCurrentContext;
- (void)flushBuffer;
@end
@implementation TCFixtureRenderContext
+ (id)currentContext {return current;}
- (void)update {abort();}
- (void)makeCurrentContext {abort();}
- (void)flushBuffer {abort();}
@end
void TCMesaDrawableSize(id ctx,int *w,int *h) {if(ctx!=current)abort();*w=pixels[0];*h=pixels[1];}
void glGetIntegerv(unsigned key,int *value) {
    if(!current)abort();queries++;
    if(key==0x0ba2)memcpy(value,viewport,sizeof(viewport));
    else if(key==0x8ca6)*value=framebuffer;
    else abort();
}
void glViewport(int x,int y,int w,int h) {(void)x;(void)y;(void)w;(void)h;abort();}
void glFlush(void) {abort();}
void TCFixtureRenderCase(int which) {
    queries=0;framebuffer=0;
    if(which==6){current=nil;return;}
    TCFixtureRenderContext *ctx=[TCFixtureRenderContext new];
    TCFixtureGeometry *view=[TCFixtureGeometry new],*host=[TCFixtureGeometry new],*shim=[TCFixtureGeometry new],
      *window=[TCFixtureGeometry new],*scene=[TCFixtureGeometry new],*vc=[TCFixtureGeometry new],*root=[TCFixtureGeometry new],
      *trait=[TCFixtureGeometry new],*layer=[TCFixtureGeometry new];
    ctx.view=view;ctx.layer=layer;view.hostView=host;view.window=shim;view.wantsBestResolutionOpenGLSurface=YES;
    host.traitCollection=trait;host.window=window;window.windowScene=scene;window.rootViewController=vc;vc.view=root;
    double w=1024,h=768,s=2;
    if(which>=2){w=428;h=926;s=3;}
    if(which==3){w=926;h=428;}
    if(which==5)s=NAN;
    if(which==7)view.wantsBestResolutionOpenGLSurface=NO;
    const double actualScale=which==5?3:(view.wantsBestResolutionOpenGLSurface?s:1);
    pixels[0]=(int)ceil(w*actualScale);pixels[1]=(int)ceil(h*actualScale);
    if(which==3){pixels[0]=1284;pixels[1]=2778;}
    viewport[0]=viewport[1]=0;viewport[2]=pixels[0];viewport[3]=pixels[1];
    if(which==4){viewport[0]=25;viewport[1]=50;viewport[2]=400;viewport[3]=300;framebuffer=7;}
    host.bounds=root.bounds=view.bounds=shim.frame=CGRectMake(0,0,w,h);
    trait.displayScale=shim.backingScaleFactor=s;scene.interfaceOrientation=which==3?4:1;
    layer.drawableSize=CGSizeMake(pixels[0],pixels[1]);layer.contentsScale=actualScale;layer.frame=host.bounds;
    if(which==8){host.window=nil;view.window=nil;}
    if(which==9)shim.backingScaleFactor=2;
    current=ctx;
}
int TCFixtureRenderQueries(void) {return queries;}
NSString *TCFixtureRenderFingerprint(void) {
    if(!current)return @"none";
    TCFixtureRenderContext *c=current;TCFixtureGeometry *v=c.view,*h=v.hostView,*l=c.layer;
    TCFixtureGeometry *s=v.window,*w=h.window,*vc=w.rootViewController,*r=vc.view,*t=h.traitCollection;
    return [NSString stringWithFormat:@"%d,%d;%d,%d,%d,%d;%d;%@;%@;%@;%@;%@;%@;%g;%g;%d",pixels[0],pixels[1],viewport[0],viewport[1],viewport[2],viewport[3],framebuffer,
        NSStringFromRect(NSRectFromCGRect(h.bounds)),NSStringFromRect(NSRectFromCGRect(v.bounds)),s?NSStringFromRect(NSRectFromCGRect(s.frame)):@"nil",
        r?NSStringFromRect(NSRectFromCGRect(r.bounds)):@"nil",NSStringFromSize(NSSizeFromCGSize(l.drawableSize)),NSStringFromRect(NSRectFromCGRect(l.frame)),
        (double)t.displayScale,(double)l.contentsScale,(int)v.wantsBestResolutionOpenGLSurface];
}
