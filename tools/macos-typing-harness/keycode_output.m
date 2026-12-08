// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// keycode_output.m: for each virtual key code, in how many installed keyboard layouts it gives any
// output (UCKeyTranslate, key down and autorepeat, no modifier / Shift / Option / Shift-Option /
// Control). VisKey sends its text with a key code that gives none (kVKUnicodeKeyCode).
//   clang -fobjc-arc -O2 keycode_output.m -framework Carbon -framework Foundation -o keycode_output
//   ./keycode_output [hex-keycode]     e.g. ./keycode_output 44
#import <Carbon/Carbon.h>
#import <Foundation/Foundation.h>

int main(int argc, char **argv) {
    @autoreleasepool {
        NSDictionary *filter = @{(id)kTISPropertyInputSourceType: (id)kTISTypeKeyboardLayout};
        NSArray *list = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)filter, true));
        const UInt32 mods[] = {0, shiftKey >> 8, optionKey >> 8, (shiftKey | optionKey) >> 8, controlKey >> 8};
        int layouts = 0, outputs[128] = {0};
        const int only = argc > 1 ? (int)strtol(argv[1], NULL, 16) : -1;
        for (id source in list) {
            CFDataRef data = TISGetInputSourceProperty((__bridge TISInputSourceRef)source, kTISPropertyUnicodeKeyLayoutData);
            if (!data) continue;
            layouts++;
            const UCKeyboardLayout *layout = (const UCKeyboardLayout *)CFDataGetBytePtr(data);
            for (int k = 0; k < 128; k++) {
                bool any = false;
                for (int m = 0; m < 5 && !any; m++) {
                    for (int a = 0; a < 2 && !any; a++) {
                        UInt32 dead = 0;
                        UniChar buf[8];
                        UniCharCount n = 0;
                        UCKeyTranslate(layout, k, a ? kUCKeyActionAutoKey : kUCKeyActionDown, mods[m], LMGetKbdType(), 0,
                                       &dead, 8, &n, buf);
                        if (n > 0 || dead) {
                            any = true;
                            if (k == only) {
                                NSString *sid = (__bridge NSString *)TISGetInputSourceProperty((__bridge TISInputSourceRef)source,
                                                                                            kTISPropertyInputSourceID);
                                printf("0x%02X in %s: U+%04X\n", k, sid.UTF8String, n ? buf[0] : 0);
                            }
                        }
                    }
                }
                if (any) outputs[k]++;
            }
        }
        printf("%d layouts\n", layouts);
        for (int k = 0; k < 128; k++) {
            if (only < 0 || k == only) printf("0x%02X: output in %d\n", k, outputs[k]);
        }
    }
    return 0;
}
