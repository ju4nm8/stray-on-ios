#import <Foundation/Foundation.h>
#import <objc/runtime.h>
static id ShimStubIMP(id self, SEL _cmd, ...) { return nil; }
static id ShimStubInit(id self, SEL _cmd, ...) { return self; }
static BOOL ShimStubResolve(Class c, SEL s, BOOL meta) {
    NSLog(@"SHIM MISSING %c[%@ %@]", meta ? '+' : '-', NSStringFromClass(c), NSStringFromSelector(s));
    BOOL init = !meta && [NSStringFromSelector(s) hasPrefix:@"init"];
    class_addMethod(meta ? object_getClass(c) : c, s, (IMP)(init ? ShimStubInit : ShimStubIMP), "@@:"); return YES; }
__attribute__((visibility("default"))) void *shim_f0(void) __asm__("_CGAcquireDisplayFadeReservation");
void *shim_f0(void) { static int n; if (!n++) NSLog(@"SHIM STUB CoreGraphics CGAcquireDisplayFadeReservation"); return 0; }
__attribute__((visibility("default"))) void *shim_f1(void) __asm__("_CGCursorIsVisible");
void *shim_f1(void) { static int n; if (!n++) NSLog(@"SHIM STUB CoreGraphics CGCursorIsVisible"); return 0; }
__attribute__((visibility("default"))) void *shim_f2(void) __asm__("_CGDisplayFade");
void *shim_f2(void) { static int n; if (!n++) NSLog(@"SHIM STUB CoreGraphics CGDisplayFade"); return 0; }
__attribute__((visibility("default"))) void *shim_f3(void) __asm__("_CGDisplayHideCursor");
void *shim_f3(void) { static int n; if (!n++) NSLog(@"SHIM STUB CoreGraphics CGDisplayHideCursor"); return 0; }
__attribute__((visibility("default"))) void *shim_f4(void) __asm__("_CGDisplayRegisterReconfigurationCallback");
void *shim_f4(void) { static int n; if (!n++) NSLog(@"SHIM STUB CoreGraphics CGDisplayRegisterReconfigurationCallback"); return 0; }
__attribute__((visibility("default"))) void *shim_f5(void) __asm__("_CGDisplayRemoveReconfigurationCallback");
void *shim_f5(void) { static int n; if (!n++) NSLog(@"SHIM STUB CoreGraphics CGDisplayRemoveReconfigurationCallback"); return 0; }
__attribute__((visibility("default"))) void *shim_f6(void) __asm__("_CGDisplaySetDisplayMode");
void *shim_f6(void) { static int n; if (!n++) NSLog(@"SHIM STUB CoreGraphics CGDisplaySetDisplayMode"); return 0; }
__attribute__((visibility("default"))) void *shim_f7(void) __asm__("_CGDisplayShowCursor");
void *shim_f7(void) { static int n; if (!n++) NSLog(@"SHIM STUB CoreGraphics CGDisplayShowCursor"); return 0; }
__attribute__((visibility("default"))) void *shim_f8(void) __asm__("_CGReleaseDisplayFadeReservation");
void *shim_f8(void) { static int n; if (!n++) NSLog(@"SHIM STUB CoreGraphics CGReleaseDisplayFadeReservation"); return 0; }
__attribute__((visibility("default"))) void *shim_f9(void) __asm__("_CGSessionCopyCurrentDictionary");
void *shim_f9(void) { static int n; if (!n++) NSLog(@"SHIM STUB CoreGraphics CGSessionCopyCurrentDictionary"); return 0; }
__attribute__((visibility("default"))) NSString *shim_d10 __asm__("_kCGDisplayShowDuplicateLowResolutionModes") = @"kCGDisplayShowDuplicateLowResolutionModes";
