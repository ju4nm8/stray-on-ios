#import <Foundation/Foundation.h>
#import <objc/runtime.h>
static id ShimStubIMP(id self, SEL _cmd, ...) { return nil; }
static id ShimStubInit(id self, SEL _cmd, ...) { return self; }
static BOOL ShimStubResolve(Class c, SEL s, BOOL meta) {
    NSLog(@"SHIM MISSING %c[%@ %@]", meta ? '+' : '-', NSStringFromClass(c), NSStringFromSelector(s));
    BOOL init = !meta && [NSStringFromSelector(s) hasPrefix:@"init"];
    class_addMethod(meta ? object_getClass(c) : c, s, (IMP)(init ? ShimStubInit : ShimStubIMP), "@@:"); return YES; }
