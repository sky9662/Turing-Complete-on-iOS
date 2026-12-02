// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
// App-local Cocoa text delivery. Hardware/virtual key callbacks keep their key
// semantics; printable characters reach the existing NSTextInputClient once.
#import <Foundation/Foundation.h>
@interface NSEvent : NSObject
@property NSUInteger type, modifierFlags;
@property(copy) NSString *characters;
@end
@interface NSResponder : NSObject @end
@interface NSResponder (TCTextTarget)
- (void)insertText:(id)text replacementRange:(NSRange)range;
@end
@interface NSResponder (TCKeyInterpreter)
- (void)interpretKeyEvents:(NSArray<NSEvent *> *)events;
@end
@implementation NSResponder (TCKeyInterpreter)
- (void)interpretKeyEvents:(NSArray<NSEvent *> *)events {
    if (![self respondsToSelector:@selector(insertText:replacementRange:)]) return;
    for (NSEvent *event in events) {
        if (event.type != 10 || (event.modifierFlags & ((1u << 18) | (1u << 20)))) continue;
        NSString *text = event.characters;
        if (!text.length) continue;
        BOOL printable = YES;
        for (NSUInteger i = 0; i < text.length; ++i) {
            unichar ch = [text characterAtIndex:i];
            if (ch < 0x20 || ch == 0x7f || (ch >= 0xf700 && ch <= 0xf8ff)) { printable = NO; break; }
        }
        if (printable) [self insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
    }
}
@end
