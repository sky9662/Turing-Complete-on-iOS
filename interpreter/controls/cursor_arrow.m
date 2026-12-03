// Ordinary application-local PC arrow. Existing shim owns position, visibility,
// custom game cursors and event routing; this replaces only its arrow factory.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

@interface NSBitmapImageRep : NSObject
- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes pixelsWide:(NSInteger)w
    pixelsHigh:(NSInteger)h bitsPerSample:(NSInteger)bits samplesPerPixel:(NSInteger)samples
    hasAlpha:(BOOL)alpha isPlanar:(BOOL)planar colorSpaceName:(NSString *)space
    bitmapFormat:(NSUInteger)format bytesPerRow:(NSInteger)row bitsPerPixel:(NSInteger)bpp;
@property(nonatomic,strong) NSMutableData *storage;
@end
@interface NSImage : NSObject
- (instancetype)initWithSize:(CGSize)size;
- (void)addRepresentation:(NSBitmapImageRep *)representation;
@end
@interface NSCursor : NSObject
- (instancetype)initWithImage:(NSImage *)image hotSpot:(CGPoint)hotSpot;
+ (instancetype)arrowCursor;
@end
@interface NSCursor (TCPCArrow)
+ (instancetype)tc_pcArrowCursor;
@end
@implementation NSCursor (TCPCArrow)
+ (void)load {
    Method original=class_getClassMethod(self,@selector(arrowCursor));
    Method replacement=class_getClassMethod(self,@selector(tc_pcArrowCursor));
    if(original&&replacement)method_exchangeImplementations(original,replacement);
}
+ (instancetype)tc_pcArrowCursor {
    static NSCursor *arrow;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:48 pixelsHigh:64 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
            isPlanar:NO colorSpaceName:@"NSDeviceRGBColorSpace" bitmapFormat:0
            bytesPerRow:192 bitsPerPixel:32];
        CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
        CGContextRef context=CGBitmapContextCreate(rep.storage.mutableBytes,48,64,8,192,
            space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space);
        if(!context)return;
        // Quartz's bitmap context uses a lower-left origin. Flip it so the
        // image provider and the (1,1) hotspot share the visible top-left tip.
        CGContextTranslateCTM(context,0,64);
        CGContextScaleCTM(context,2,-2);
        CGContextMoveToPoint(context,1,1);
        const CGPoint vertices[]={{1,25},{7,19},{12,30},{16,28},{11,18},{20,18}};
        for(unsigned i=0;i<sizeof(vertices)/sizeof(vertices[0]);i++)
            CGContextAddLineToPoint(context,vertices[i].x,vertices[i].y);
        CGContextClosePath(context);
        CGContextSetRGBFillColor(context,1,1,1,1);
        CGContextSetRGBStrokeColor(context,0,0,0,1);
        CGContextSetLineWidth(context,1.5);
        CGContextSetLineJoin(context,kCGLineJoinRound);
        CGContextDrawPath(context,kCGPathFillStroke);
        CGContextRelease(context);
        // The shim expects straight alpha. Preserve clean white edge pixels.
        unsigned char *pixels=rep.storage.mutableBytes;
        for(NSUInteger i=0;i<rep.storage.length;i+=4){
            unsigned a=pixels[i+3];
            if(a&&a<255)for(unsigned c=0;c<3;c++)pixels[i+c]=(unsigned char)MIN(255u,(pixels[i+c]*255u+a/2)/a);
        }
        NSImage *image=[[NSImage alloc]initWithSize:CGSizeMake(24,32)];
        [image addRepresentation:rep];
        arrow=[[NSCursor alloc]initWithImage:image hotSpot:CGPointMake(1,1)];
    });
    return arrow?:[self tc_pcArrowCursor]; // Original factory if bitmap creation failed.
}
@end
