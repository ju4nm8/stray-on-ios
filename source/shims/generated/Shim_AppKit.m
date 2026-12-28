#import <Foundation/Foundation.h>
#import <objc/runtime.h>
static id ShimStubIMP(id self, SEL _cmd, ...) { return nil; }
static id ShimStubInit(id self, SEL _cmd, ...) { return self; }
static BOOL ShimStubResolve(Class c, SEL s, BOOL meta) {
    NSLog(@"SHIM MISSING %c[%@ %@]", meta ? '+' : '-', NSStringFromClass(c), NSStringFromSelector(s));
    BOOL init = !meta && [NSStringFromSelector(s) hasPrefix:@"init"];
    class_addMethod(meta ? object_getClass(c) : c, s, (IMP)(init ? ShimStubInit : ShimStubIMP), "@@:"); return YES; }
__attribute__((visibility("default"))) NSString *shim_d0 __asm__("_NSAccessibilityAnnouncementKey") = @"NSAccessibilityAnnouncementKey";
__attribute__((visibility("default"))) NSString *shim_d1 __asm__("_NSAccessibilityAnnouncementRequestedNotification") = @"NSAccessibilityAnnouncementRequestedNotification";
__attribute__((visibility("default"))) void *shim_f2(void) __asm__("_NSAccessibilityButtonRole");
void *shim_f2(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityButtonRole"); return 0; }
__attribute__((visibility("default"))) void *shim_f3(void) __asm__("_NSAccessibilityCheckBoxRole");
void *shim_f3(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityCheckBoxRole"); return 0; }
__attribute__((visibility("default"))) void *shim_f4(void) __asm__("_NSAccessibilityComboBoxRole");
void *shim_f4(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityComboBoxRole"); return 0; }
__attribute__((visibility("default"))) void *shim_f5(void) __asm__("_NSAccessibilityImageRole");
void *shim_f5(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityImageRole"); return 0; }
__attribute__((visibility("default"))) void *shim_f6(void) __asm__("_NSAccessibilityLayoutAreaRole");
void *shim_f6(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityLayoutAreaRole"); return 0; }
__attribute__((visibility("default"))) void *shim_f7(void) __asm__("_NSAccessibilityLinkRole");
void *shim_f7(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityLinkRole"); return 0; }
__attribute__((visibility("default"))) NSString *shim_d8 __asm__("_NSAccessibilityPostNotification") = @"NSAccessibilityPostNotification";
__attribute__((visibility("default"))) void *shim_f9(void) __asm__("_NSAccessibilityPostNotificationWithUserInfo");
void *shim_f9(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityPostNotificationWithUserInfo"); return 0; }
__attribute__((visibility("default"))) NSString *shim_d10 __asm__("_NSAccessibilityPriorityKey") = @"NSAccessibilityPriorityKey";
__attribute__((visibility("default"))) void *shim_f11(void) __asm__("_NSAccessibilityRoleDescription");
void *shim_f11(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityRoleDescription"); return 0; }
__attribute__((visibility("default"))) void *shim_f12(void) __asm__("_NSAccessibilitySecureTextFieldSubrole");
void *shim_f12(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilitySecureTextFieldSubrole"); return 0; }
__attribute__((visibility("default"))) void *shim_f13(void) __asm__("_NSAccessibilitySliderRole");
void *shim_f13(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilitySliderRole"); return 0; }
__attribute__((visibility("default"))) void *shim_f14(void) __asm__("_NSAccessibilityStaticTextRole");
void *shim_f14(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityStaticTextRole"); return 0; }
__attribute__((visibility("default"))) void *shim_f15(void) __asm__("_NSAccessibilityTextFieldRole");
void *shim_f15(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityTextFieldRole"); return 0; }
__attribute__((visibility("default"))) void *shim_f16(void) __asm__("_NSAccessibilityTextLinkSubrole");
void *shim_f16(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityTextLinkSubrole"); return 0; }
__attribute__((visibility("default"))) NSString *shim_d17 __asm__("_NSAccessibilityUIElementDestroyedNotification") = @"NSAccessibilityUIElementDestroyedNotification";
__attribute__((visibility("default"))) void *shim_f18(void) __asm__("_NSAccessibilityUnknownRole");
void *shim_f18(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityUnknownRole"); return 0; }
__attribute__((visibility("default"))) NSString *shim_d19 __asm__("_NSAccessibilityValueChangedNotification") = @"NSAccessibilityValueChangedNotification";
__attribute__((visibility("default"))) void *shim_f20(void) __asm__("_NSAccessibilityWindowRole");
void *shim_f20(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSAccessibilityWindowRole"); return 0; }
__attribute__((visibility("default"))) NSString *shim_d21 __asm__("_NSApplicationDidBecomeActiveNotification") = @"NSApplicationDidBecomeActiveNotification";
__attribute__((visibility("default"))) NSString *shim_d22 __asm__("_NSApplicationWillResignActiveNotification") = @"NSApplicationWillResignActiveNotification";
__attribute__((visibility("default"))) NSString *shim_d23 __asm__("_NSCalibratedRGBColorSpace") = @"NSCalibratedRGBColorSpace";
__attribute__((visibility("default"))) NSString *shim_d24 __asm__("_NSEventTrackingRunLoopMode") = @"NSEventTrackingRunLoopMode";
__attribute__((visibility("default"))) NSString *shim_d25 __asm__("_NSModalPanelRunLoopMode") = @"NSModalPanelRunLoopMode";
__attribute__((visibility("default"))) NSString *shim_d26 __asm__("_NSPasteboardTypeFileURL") = @"NSPasteboardTypeFileURL";
__attribute__((visibility("default"))) NSString *shim_d27 __asm__("_NSPasteboardTypeString") = @"NSPasteboardTypeString";
__attribute__((visibility("default"))) void *shim_f28(void) __asm__("_NSRunInformationalAlertPanel");
void *shim_f28(void) { static int n; if (!n++) NSLog(@"SHIM STUB AppKit NSRunInformationalAlertPanel"); return 0; }
__attribute__((visibility("default"))) NSString *shim_d29 __asm__("_NSViewBoundsDidChangeNotification") = @"NSViewBoundsDidChangeNotification";
__attribute__((visibility("default"))) NSString *shim_d30 __asm__("_NSViewFrameDidChangeNotification") = @"NSViewFrameDidChangeNotification";
__attribute__((visibility("default"))) NSString *shim_d31 __asm__("_NSWindowDidEndLiveResizeNotification") = @"NSWindowDidEndLiveResizeNotification";
__attribute__((visibility("default"))) NSString *shim_d32 __asm__("_NSWindowDidEnterFullScreenNotification") = @"NSWindowDidEnterFullScreenNotification";
__attribute__((visibility("default"))) NSString *shim_d33 __asm__("_NSWindowDidExitFullScreenNotification") = @"NSWindowDidExitFullScreenNotification";
__attribute__((visibility("default"))) NSString *shim_d34 __asm__("_NSWindowDidMoveNotification") = @"NSWindowDidMoveNotification";
__attribute__((visibility("default"))) NSString *shim_d35 __asm__("_NSWindowDidResizeNotification") = @"NSWindowDidResizeNotification";
__attribute__((visibility("default"))) NSString *shim_d36 __asm__("_NSWindowWillMoveNotification") = @"NSWindowWillMoveNotification";
__attribute__((visibility("default"))) NSString *shim_d37 __asm__("_NSWindowWillStartLiveResizeNotification") = @"NSWindowWillStartLiveResizeNotification";
__attribute__((visibility("default"))) NSString *shim_d38 __asm__("_NSWorkspaceActiveSpaceDidChangeNotification") = @"NSWorkspaceActiveSpaceDidChangeNotification";
__attribute__((visibility("default"))) NSString *shim_d39 __asm__("_NSWorkspaceSessionDidBecomeActiveNotification") = @"NSWorkspaceSessionDidBecomeActiveNotification";
__attribute__((visibility("default"))) NSString *shim_d40 __asm__("_NSWorkspaceSessionDidResignActiveNotification") = @"NSWorkspaceSessionDidResignActiveNotification";
@interface NSEvent : NSObject @end
@interface NSRunningApplication : NSObject @end
@interface NSWorkspace : NSObject @end
@interface NSResponder : NSObject @end
@interface NSView : NSResponder @end
@interface NSViewController : NSResponder @end
@interface NSScreen : NSObject @end
@interface NSWindow : NSResponder @end
@interface NSWindowController : NSResponder @end
@interface NSApplication : NSResponder @end
@interface NSAlert : NSObject @end
__attribute__((visibility("default"))) @interface NSAccessibilityElement : NSObject @end
@implementation NSAccessibilityElement
+ (BOOL)resolveInstanceMethod:(SEL)s { return [super resolveInstanceMethod:s] || ShimStubResolve(self, s, NO); }
+ (BOOL)resolveClassMethod:(SEL)s { return [super resolveClassMethod:s] || ShimStubResolve(self, s, YES); }
@end
__attribute__((visibility("default"))) @interface NSBitmapImageRep : NSObject @end
@implementation NSBitmapImageRep
+ (BOOL)resolveInstanceMethod:(SEL)s { return [super resolveInstanceMethod:s] || ShimStubResolve(self, s, NO); }
+ (BOOL)resolveClassMethod:(SEL)s { return [super resolveClassMethod:s] || ShimStubResolve(self, s, YES); }
@end
__attribute__((visibility("default"))) @interface NSCursor : NSObject @end
@implementation NSCursor
+ (BOOL)resolveInstanceMethod:(SEL)s { return [super resolveInstanceMethod:s] || ShimStubResolve(self, s, NO); }
+ (BOOL)resolveClassMethod:(SEL)s { return [super resolveClassMethod:s] || ShimStubResolve(self, s, YES); }
@end
__attribute__((visibility("default"))) @interface NSImage : NSObject @end
@implementation NSImage
+ (BOOL)resolveInstanceMethod:(SEL)s { return [super resolveInstanceMethod:s] || ShimStubResolve(self, s, NO); }
+ (BOOL)resolveClassMethod:(SEL)s { return [super resolveClassMethod:s] || ShimStubResolve(self, s, YES); }
@end
__attribute__((visibility("default"))) @interface NSMenu : NSObject @end
@implementation NSMenu
+ (BOOL)resolveInstanceMethod:(SEL)s { return [super resolveInstanceMethod:s] || ShimStubResolve(self, s, NO); }
+ (BOOL)resolveClassMethod:(SEL)s { return [super resolveClassMethod:s] || ShimStubResolve(self, s, YES); }
@end
__attribute__((visibility("default"))) @interface NSMenuItem : NSObject @end
@implementation NSMenuItem
+ (BOOL)resolveInstanceMethod:(SEL)s { return [super resolveInstanceMethod:s] || ShimStubResolve(self, s, NO); }
+ (BOOL)resolveClassMethod:(SEL)s { return [super resolveClassMethod:s] || ShimStubResolve(self, s, YES); }
@end
__attribute__((visibility("default"))) @interface NSPasteboard : NSObject @end
@implementation NSPasteboard
+ (BOOL)resolveInstanceMethod:(SEL)s { return [super resolveInstanceMethod:s] || ShimStubResolve(self, s, NO); }
+ (BOOL)resolveClassMethod:(SEL)s { return [super resolveClassMethod:s] || ShimStubResolve(self, s, YES); }
@end
__attribute__((visibility("default"))) @interface NSPasteboardItem : NSObject @end
@implementation NSPasteboardItem
+ (BOOL)resolveInstanceMethod:(SEL)s { return [super resolveInstanceMethod:s] || ShimStubResolve(self, s, NO); }
+ (BOOL)resolveClassMethod:(SEL)s { return [super resolveClassMethod:s] || ShimStubResolve(self, s, YES); }
@end
__attribute__((visibility("default"))) @interface NSScrollView : NSView @end
@implementation NSScrollView
+ (BOOL)resolveInstanceMethod:(SEL)s { return [super resolveInstanceMethod:s] || ShimStubResolve(self, s, NO); }
+ (BOOL)resolveClassMethod:(SEL)s { return [super resolveClassMethod:s] || ShimStubResolve(self, s, YES); }
@end
__attribute__((visibility("default"))) @interface NSTextView : NSObject @end
@implementation NSTextView
+ (BOOL)resolveInstanceMethod:(SEL)s { return [super resolveInstanceMethod:s] || ShimStubResolve(self, s, NO); }
+ (BOOL)resolveClassMethod:(SEL)s { return [super resolveClassMethod:s] || ShimStubResolve(self, s, YES); }
@end
