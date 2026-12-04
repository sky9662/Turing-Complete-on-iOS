// Independent geometry fixtures; no AppKit, UIKit, renderer or game content.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
@interface TCHostGeometry : NSObject
@property CGRect bounds;
@end
@implementation TCHostGeometry @end
@interface NSView : NSObject
@property CGRect frame;
@property(weak) id window;
@property(nonatomic,strong) TCHostGeometry *hostView;
- (CGRect)bounds;
@end
@implementation NSView
- (CGRect)bounds { return CGRectMake(0,0,self.frame.size.width,self.frame.size.height); }
@end
@interface NSView (TCBackingTest)
- (CGRect)convertRectToBacking:(CGRect)rect;
- (CGRect)convertRectFromBacking:(CGRect)rect;
@end
@interface NSWindow : NSObject
@property CGRect frame;
@property(nonatomic,strong) NSView *contentView;
@property(nonatomic,strong) id delegate;
@property CGFloat backingScaleFactor;
@end
@implementation NSWindow @end
static NSArray *testWindows;
@interface NSApplication : NSObject
+ (id)sharedApplication;
- (NSArray *)windows;
@end
@implementation NSApplication
+ (id)sharedApplication { static id app;if(!app)app=[self new];return app; }
- (NSArray *)windows { return testWindows; }
@end
@interface TCGeometryDelegate : NSObject
@property NSUInteger resizes, backingChanges;
@property CGFloat oldScale;
- (void)windowDidResize:(NSNotification *)note;
- (void)windowDidChangeBackingProperties:(NSNotification *)note;
@end
@implementation TCGeometryDelegate
- (void)windowDidResize:(NSNotification *)note { (void)note;self.resizes++; }
- (void)windowDidChangeBackingProperties:(NSNotification *)note {
    self.backingChanges++;self.oldScale=[note.userInfo[@"NSBackingPropertyOldScaleFactorKey"] doubleValue];
}
@end
static unsigned checks;
static void check(BOOL value) { if(!value)abort();checks++; }
static void drain(void) { CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.01,false); }
int main(int argc,char **argv) {
    @autoreleasepool {
        if(argc!=2)abort();
        void *library=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);if(!library){fprintf(stderr,"%s\n",dlerror());abort();}
        void (*refresh)(void)=dlsym(library,"TCRefreshGameGeometry");check(refresh!=NULL);
        NSWindow *window=[NSWindow new];NSView *view=[NSView new];TCHostGeometry *host=[TCHostGeometry new];
        TCGeometryDelegate *delegate=[TCGeometryDelegate new];
        window.contentView=view;window.delegate=delegate;window.backingScaleFactor=2;view.window=window;view.hostView=host;
        window.frame=view.frame=CGRectMake(0,0,1280,720);host.bounds=CGRectMake(0,0,1024,768);testWindows=@[window];
        refresh();
        check(CGSizeEqualToSize(window.frame.size,host.bounds.size));check(CGSizeEqualToSize(view.bounds.size,host.bounds.size));
        check(delegate.resizes==0);drain();check(delegate.resizes==1&&delegate.backingChanges==1);
        CGRect rect=CGRectMake(3,5,1024,768),pixels=[view convertRectToBacking:rect];
        check(CGRectEqualToRect(pixels,CGRectMake(6,10,2048,1536)));
        check(CGRectEqualToRect([view convertRectFromBacking:pixels],rect));
        for(unsigned i=0;i<100;i++)refresh();drain();check(delegate.resizes==1&&delegate.backingChanges==1);
        host.bounds=CGRectMake(0,0,768,1024);refresh();host.bounds=CGRectMake(0,0,820,1180);refresh();
        check(delegate.resizes==1);drain();check(delegate.resizes==2&&delegate.backingChanges==1);
        check(CGSizeEqualToSize(view.bounds.size,CGSizeMake(820,1180)));
        window.backingScaleFactor=3;refresh();drain();check(delegate.resizes==3&&delegate.backingChanges==2&&delegate.oldScale==2);
        check(CGRectEqualToRect([view convertRectFromBacking:[view convertRectToBacking:rect]],rect));
        host.bounds=CGRectZero;refresh();drain();check(delegate.resizes==3&&view.bounds.size.width==820);
        host.bounds=CGRectMake(0,0,1000,700);refresh();testWindows=@[];drain();check(delegate.resizes==3);
        printf("Window geometry: %u logical/backing, rotation, coalescing and detached-window checks PASS\n",checks);
    }
    return 0;
}
