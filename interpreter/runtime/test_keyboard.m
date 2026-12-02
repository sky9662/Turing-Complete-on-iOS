#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdint.h>
#include <stdio.h>

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES];
        CFBundleRef bundle = CFBundleCreate(kCFAllocatorDefault, (__bridge CFURLRef)url);
        assert(bundle && CFBundleLoadExecutable(bundle));
        CFStringRef *property = CFBundleGetDataPointerForName(bundle, CFSTR("kTISPropertyUnicodeKeyLayoutData"));
        CFTypeRef (*copySource)(void) = CFBundleGetFunctionPointerForName(bundle, CFSTR("TISCopyCurrentKeyboardLayoutInputSource"));
        const void *(*getProperty)(CFTypeRef, CFStringRef) = CFBundleGetFunctionPointerForName(bundle, CFSTR("TISGetInputSourceProperty"));
        uint8_t (*getType)(void) = CFBundleGetFunctionPointerForName(bundle, CFSTR("LMGetKbdType"));
        int32_t (*translate)(const void *, uint16_t, uint16_t, uint32_t, uint32_t, uint32_t, uint32_t *, uint32_t, uint32_t *, uint16_t *) =
            CFBundleGetFunctionPointerForName(bundle, CFSTR("TCTestUCKeyTranslate"));
        assert(property && copySource && getProperty && getType && translate);
        assert(getType() == 40);
        CFTypeRef source = copySource();
        CFDataRef data = getProperty(source, *property);
        assert(data && CFGetTypeID(data) == CFDataGetTypeID());
        uint32_t dead = 0, length = 0;
        uint16_t character = 0;
        assert(translate(CFDataGetBytePtr(data), 0, 0, 0, getType(), 0, &dead, 1, &length, &character) == 0);
        assert(length == 1 && character == 'a');
        assert(translate(CFDataGetBytePtr(data), 0, 0, 2, getType(), 0, &dead, 1, &length, &character) == 0);
        assert(length == 1 && character == 'A');
        CFRelease(source);
        CFRelease(bundle);
        puts("PASS: GLFW-style TIS bundle lookup and virtual ANSI translation");
    }
    return 0;
}
