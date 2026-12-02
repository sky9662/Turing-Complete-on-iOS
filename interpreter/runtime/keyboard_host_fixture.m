// Foundation on macOS declares the system UCKeyTranslate with Carbon types.
// Give the independently implemented translation function a host-test name
// after those declarations, while keeping the four GLFW TIS lookups identical.
#import <Foundation/Foundation.h>
#define UCKeyTranslate TCTestUCKeyTranslate
#include "../../diagnostics/keyboard.m"
