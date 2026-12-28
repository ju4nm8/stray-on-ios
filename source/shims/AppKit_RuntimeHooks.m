/*
 * Part of the Stray on iOS Compatibility Research Project.
 * Based on / extending macos-on-ios-public (https://github.com/zorrobyte/macos-on-ios-public).
 *
 * Copyright (c) 2026 Ross Fisher
 * Copyright (c) 2026 Stray on iOS Research Contributors
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */
// Process-level fixes for Mac binaries on iOS, installed before main() runs.
// - Bundle path: Info.plist SHIMMacRoot = "Mac" means the Mac app tree lives in
//   <app>/Mac/Contents; -[NSBundle bundlePath]/executablePath/resourcePath on the main bundle
//   report <app>/Mac, <app>/Mac/Contents/MacOS/<exe> and <app>/Mac/Contents/Resources as on macOS.
// - Mono: iOS forbids JIT, so the moment libmonobdwgc loads we switch it to
//   interpreter-only (MONO_AOT_MODE_INTERP_ONLY). Override with SHIM_MONO_AOT_MODE.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <Metal/Metal.h>
#import <MetalFX/MetalFX.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

enum { MONO_AOT_MODE_INTERP_ONLY = 8 };

static void ImageAdded(const struct mach_header *mh, intptr_t slide) {
    Dl_info info;
    if (!dladdr(mh, &info) || !strstr(info.dli_fname, "libmonobdwgc")) return;
    void *h = dlopen(info.dli_fname, RTLD_NOLOAD | RTLD_LAZY);
    void (*setMode)(int) = h ? dlsym(h, "mono_jit_set_aot_mode") : NULL;
    const char *env = getenv("SHIM_MONO_AOT_MODE");
    int mode = env ? atoi(env) : MONO_AOT_MODE_INTERP_ONLY;
    NSLog(@"SHIM mono loaded (%s), aot mode -> %d (%s)", info.dli_fname, mode, setMode ? "set" : "NOT FOUND");
    if (setMode) setMode(mode);
}

static NSString *gMacRoot;
static IMP gBundlePath, gExecutablePath, gResourcePath;

static NSString *ShimResourcePath(NSBundle *self, SEL _cmd) {
    return self == NSBundle.mainBundle && gMacRoot ? [gMacRoot stringByAppendingPathComponent:@"Contents/Resources"]
                                                   : ((NSString *(*)(id, SEL))gResourcePath)(self, _cmd);
}

static NSString *ShimBundlePath(NSBundle *self, SEL _cmd) {
    return self == NSBundle.mainBundle && gMacRoot ? gMacRoot : ((NSString *(*)(id, SEL))gBundlePath)(self, _cmd);
}

static NSString *ShimExecutablePath(NSBundle *self, SEL _cmd) {
    NSString *real = ((NSString *(*)(id, SEL))gExecutablePath)(self, _cmd);
    if (self != NSBundle.mainBundle || !gMacRoot) return real;
    return [gMacRoot stringByAppendingFormat:@"/Contents/MacOS/%@", real.lastPathComponent];
}

// URL variants report the same Mac paths (No Man's Sky: resourceURL.path + "/GAMEDATA").
static IMP gBundleURL, gExecutableURL, gResourceURL;
static NSURL *ShimBundleURL(NSBundle *self, SEL _cmd) {
    return self == NSBundle.mainBundle && gMacRoot ? [NSURL fileURLWithPath:ShimBundlePath(self, @selector(bundlePath)) isDirectory:YES]
                                                   : ((NSURL *(*)(id, SEL))gBundleURL)(self, _cmd);
}
static NSURL *ShimResourceURL(NSBundle *self, SEL _cmd) {
    return self == NSBundle.mainBundle && gMacRoot ? [NSURL fileURLWithPath:ShimResourcePath(self, @selector(resourcePath)) isDirectory:YES]
                                                   : ((NSURL *(*)(id, SEL))gResourceURL)(self, _cmd);
}
static NSURL *ShimExecutableURL(NSBundle *self, SEL _cmd) {
    return self == NSBundle.mainBundle && gMacRoot ? [NSURL fileURLWithPath:ShimExecutablePath(self, @selector(executablePath))]
                                                   : ((NSURL *(*)(id, SEL))gExecutableURL)(self, _cmd);
}

// Main-bundle resource lookups fall back to the Mac tree's Contents/Resources.
static IMP gPathForResource, gURLForResource;
static NSString *ShimMacResource(NSString *name, NSString *ext) {
    NSString *file = ext.length ? [name stringByAppendingPathExtension:ext] : name;
    NSString *p = [gMacRoot stringByAppendingFormat:@"/Contents/Resources/%@", file];
    return [NSFileManager.defaultManager fileExistsAtPath:p] ? p : nil;
}
static NSString *ShimPathForResource(NSBundle *self, SEL _cmd, NSString *name, NSString *ext) {
    NSString *r = ((NSString *(*)(id, SEL, id, id))gPathForResource)(self, _cmd, name, ext);
    if (r || self != NSBundle.mainBundle || !name) return r;
    return ShimMacResource(name, ext);
}
static NSURL *ShimURLForResource(NSBundle *self, SEL _cmd, NSString *name, NSString *ext) {
    NSURL *r = ((NSURL *(*)(id, SEL, id, id))gURLForResource)(self, _cmd, name, ext);
    if (r || self != NSBundle.mainBundle || !name) return r;
    NSString *p = ShimMacResource(name, ext);
    return p ? [NSURL fileURLWithPath:p] : nil;
}

static IMP gURLGetResourceValue, gURLResourceValuesForKeys;

static BOOL ShimURLGetResourceValue(
    NSURL *self, SEL _cmd,
    id __autoreleasing *value,
    NSURLResourceKey key,
    NSError *__autoreleasing *error
) {
    if ([key isEqualToString:NSURLVolumeSupportsCaseSensitiveNamesKey]) {
        if (value) *value = @NO;
        if (error) *error = nil;
        static int logged;
        if (logged++ < 5) NSLog(@"SHIM: file URL %@ reported as case-insensitive", self.path);
        return YES;
    }

    return ((BOOL (*)(id, SEL, id __autoreleasing *,
                      NSURLResourceKey, NSError *__autoreleasing *))
            gURLGetResourceValue)(self, _cmd, value, key, error);
}

static NSDictionary *ShimURLResourceValuesForKeys(
    NSURL *self, SEL _cmd,
    NSArray<NSURLResourceKey> *keys,
    NSError *__autoreleasing *error
) {
    NSDictionary *dict = ((NSDictionary *(*)(id, SEL, id, NSError *__autoreleasing *))
                          gURLResourceValuesForKeys)(self, _cmd, keys, error);
    if ([keys containsObject:NSURLVolumeSupportsCaseSensitiveNamesKey]) {
        NSMutableDictionary *m = dict ? [dict mutableCopy] : [NSMutableDictionary dictionary];
        m[NSURLVolumeSupportsCaseSensitiveNamesKey] = @NO;
        static int logged2;
        if (logged2++ < 5) NSLog(@"SHIM: resourceValuesForKeys on %@ reported as case-insensitive", self.path);
        return m;
    }
    return dict;
}

__attribute__((constructor)) static void ShimRuntimeInit(void) {
    _dyld_register_func_for_add_image(ImageAdded);

    Method volumeMethod = class_getInstanceMethod(
        NSURL.class, @selector(getResourceValue:forKey:error:));
    if (volumeMethod) {
        gURLGetResourceValue = method_setImplementation(
            volumeMethod, (IMP)ShimURLGetResourceValue);
    }
    Method valuesMethod = class_getInstanceMethod(
        NSURL.class, @selector(resourceValuesForKeys:error:));
    if (valuesMethod) {
        gURLResourceValuesForKeys = method_setImplementation(
            valuesMethod, (IMP)ShimURLResourceValuesForKeys);
    }
    NSLog(@"SHIM NSURL volume hooks: getResourceValue=%@ resourceValuesForKeys=%@",
          gURLGetResourceValue ? @"ok" : @"FAILED",
          gURLResourceValuesForKeys ? @"ok" : @"FAILED");

    NSBundle *main = NSBundle.mainBundle;
    NSString *root = main.infoDictionary[@"SHIMMacRoot"];
    if (root) {
        Method bp = class_getInstanceMethod(NSBundle.class, @selector(bundlePath));
        Method ep = class_getInstanceMethod(NSBundle.class, @selector(executablePath));
        gMacRoot = [main.bundlePath stringByAppendingPathComponent:root];
        gBundlePath = method_setImplementation(bp, (IMP)ShimBundlePath);
        gExecutablePath = method_setImplementation(ep, (IMP)ShimExecutablePath);
        gResourcePath = method_setImplementation(class_getInstanceMethod(NSBundle.class, @selector(resourcePath)), (IMP)ShimResourcePath);
        gBundleURL = method_setImplementation(class_getInstanceMethod(NSBundle.class, @selector(bundleURL)), (IMP)ShimBundleURL);
        gResourceURL = method_setImplementation(class_getInstanceMethod(NSBundle.class, @selector(resourceURL)), (IMP)ShimResourceURL);
        gExecutableURL = method_setImplementation(class_getInstanceMethod(NSBundle.class, @selector(executableURL)), (IMP)ShimExecutableURL);
        gPathForResource = method_setImplementation(class_getInstanceMethod(NSBundle.class, @selector(pathForResource:ofType:)), (IMP)ShimPathForResource);
        gURLForResource = method_setImplementation(class_getInstanceMethod(NSBundle.class, @selector(URLForResource:withExtension:)), (IMP)ShimURLForResource);
        NSLog(@"SHIM bundle path -> %@", gMacRoot);
        // Diagnostic: games often dlopen their own libraries and hide the loader error.
        NSString *fw = [gMacRoot stringByAppendingPathComponent:@"Contents/Frameworks"];
        for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:fw error:nil]) {
            if (![f.pathExtension isEqualToString:@"dylib"]) continue;
            void *h = dlopen([fw stringByAppendingPathComponent:f].fileSystemRepresentation, RTLD_LAZY);
            NSLog(@"SHIM preload %@: %s", f, h ? "ok" : dlerror());
        }
    }
}

// MARK: Network block (Info.plist SHIMBlockNetwork) — test builds must not phone home
// (crash reporters like Sentry, telemetry). Fails every URL-loading request.

@interface ShimBlockProtocol : NSURLProtocol
@end
@implementation ShimBlockProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)r { NSLog(@"SHIM blocked %@", r.URL.host); return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r { return r; }
- (void)startLoading {
    [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
}
- (void)stopLoading {}
@end

static IMP gProtocolClasses;
static NSArray *ShimProtocolClasses(NSURLSessionConfiguration *self, SEL _cmd) {
    NSArray *real = ((NSArray *(*)(id, SEL))gProtocolClasses)(self, _cmd);
    return [@[ShimBlockProtocol.class] arrayByAddingObjectsFromArray:real ?: @[]];
}

__attribute__((constructor)) static void ShimNetworkInit(void) {
    if (![NSBundle.mainBundle.infoDictionary[@"SHIMBlockNetwork"] boolValue]) return;
    [NSURLProtocol registerClass:ShimBlockProtocol.class];
    Method m = class_getInstanceMethod(NSURLSessionConfiguration.class, @selector(protocolClasses));
    gProtocolClasses = method_setImplementation(m, (IMP)ShimProtocolClasses);
    NSLog(@"SHIM network blocked");
}

// MARK: Mac-only methods on real iOS objects (e.g. -[MTLDevice setShouldMaximizeConcurrentCompilation:])
// Unknown messages to these classes are forwarded to a sink that logs them once and returns 0.
// respondsToSelector: is unaffected, so a game's own availability checks stay truthful.

@interface ShimSink : NSProxy
@end
@implementation ShimSink
- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel {
    NSUInteger args = [[NSStringFromSelector(sel) componentsSeparatedByString:@":"] count] - 1;
    return [NSMethodSignature signatureWithObjCTypes:[@"Q@:" stringByPaddingToLength:3 + args withString:@"Q" startingAtIndex:0].UTF8String];
}
- (void)forwardInvocation:(NSInvocation *)inv {
    static NSMutableSet *seen;
    @synchronized (ShimSink.class) {
        if (!seen) seen = [NSMutableSet new];
        NSString *name = NSStringFromSelector(inv.selector);
        if (![seen containsObject:name]) { [seen addObject:name]; NSLog(@"SHIM absorbed Mac-only -%@", name); }
    }
    uint64_t zero = 0;
    [inv setReturnValue:&zero];
}
@end

static id ShimForwardToSink(id self, SEL _cmd, SEL sel) {
    static ShimSink *sink;
    if (!sink) sink = [ShimSink alloc];
    return sink;
}

static void ShimAbsorbMissing(Class c) {
    if (c) class_addMethod(c, @selector(forwardingTargetForSelector:), (IMP)ShimForwardToSink, "@@::");
}

// MARK: Metal default library lives in the Mac tree (Mac/Contents/Resources/default.metallib)

static id<MTLLibrary> ShimMacDefaultLibrary(id<MTLDevice> device) {
    NSString *path = [gMacRoot stringByAppendingPathComponent:@"Contents/Resources/default.metallib"];
    NSError *err = nil;
    id<MTLLibrary> lib = [device newLibraryWithURL:[NSURL fileURLWithPath:path] error:&err];
    NSLog(@"SHIM Metal default library %@ -> %@ %@", path.lastPathComponent, lib ? @"loaded" : @"FAILED", err ?: @"");
    return lib;
}
static id ShimNewDefaultLibrary(id self, SEL _cmd) { return ShimMacDefaultLibrary(self); }
static id ShimNewDefaultLibraryWithBundle(id self, SEL _cmd, NSBundle *bundle, NSError **error) { return ShimMacDefaultLibrary(self); }

static IMP gNewFunction;
static id ShimNewFunctionWithName(id self, SEL _cmd, NSString *name) {
    id f = ((id (*)(id, SEL, id))gNewFunction)(self, _cmd, name);
    if (!f) NSLog(@"SHIM Metal function not found: %@ in %@", name, [self label] ?: self);
    return f;
}

// Log Metal shader-library and function creation failures (Mac-built shaders on iOS).
static IMP gLibData, gLibURL, gFnConst, gFnDesc;
static BOOL gDiagEnabled = NO;
static atomic_int gLibDataOk, gLibDataRetried, gLibDataFail, gBufOk, gBufFail, gBufBprOk, gBufBprFail;
static atomic_long gDrawPrim, gDrawIdx, gDrawIdxInst, gDrawIdxBaseV, gDrawIndir, gDispatchTG, gDispatchThr;
static NSMutableDictionary<NSString *, NSNumber *> *gTexViewHist;

static void ShimRecordTexView(MTLPixelFormat src, MTLPixelFormat req, MTLPixelFormat fin, BOOL ok) {
    if (!gDiagEnabled && ok) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gTexViewHist = [NSMutableDictionary new]; });
    NSString *key = [NSString stringWithFormat:@"%lu->%lu->%lu_%s",
                     (unsigned long)src, (unsigned long)req, (unsigned long)fin, ok ? "ok" : "nil"];
    @synchronized (gTexViewHist) {
        gTexViewHist[key] = @(gTexViewHist[key].intValue + 1);
    }
}

static id ShimLibData(id self, SEL _cmd, dispatch_data_t data, NSError **error) {
    NSError *e = nil;
    id lib = ((id (*)(id, SEL, id, NSError **))gLibData)(self, _cmd, data, &e);
    // Older Mac metallibs (format v4, e.g. No Man's Sky) are refused on iOS while newer ones load.
    // Header byte 5 bit 0x80 marks macOS; retry once with it cleared.
    NSData *bytes = (NSData *)data;
    if (!lib && bytes.length > 8 && !memcmp(bytes.bytes, "MTLB", 4) && (((uint8_t *)bytes.bytes)[5] & 0x80)) {
        NSMutableData *ios = [bytes mutableCopy];
        ((uint8_t *)ios.mutableBytes)[5] &= 0x7f;
        dispatch_data_t d = dispatch_data_create(ios.bytes, ios.length, NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
        NSError *e2 = nil;
        lib = ((id (*)(id, SEL, id, NSError **))gLibData)(self, _cmd, d, &e2);
        if (lib) {
            atomic_fetch_add(&gLibDataRetried, 1);
            static int retried;
            if (!retried++) NSLog(@"SHIM Metal Mac metallib retried as iOS -> ok");
            e = nil;
        } else {
            static int retriedFail;
            if (retriedFail++ < 5) NSLog(@"SHIM Metal Mac metallib retried as iOS -> FAILED %@", e2 ?: @"");
        }
    }
    if (!lib) {
        int failed = atomic_fetch_add(&gLibDataFail, 1);
        NSLog(@"SHIM Metal newLibraryWithData (%zu bytes) FAILED: %@", dispatch_data_get_size(data), e);
        if (failed < 3) {  // keep a few for inspection: Documents/shimdump/lib<N>.bin
            NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/shimdump"];
            [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
            [(NSData *)data writeToFile:[dir stringByAppendingFormat:@"/lib%d.bin", failed + 1] atomically:NO];
        }
    } else {
        int ok = atomic_fetch_add(&gLibDataOk, 1);
        if (ok == 0) NSLog(@"SHIM Metal newLibraryWithData ok (first), functions: %@", [[lib functionNames] subarrayWithRange:NSMakeRange(0, MIN(3, [lib functionNames].count))]);
    }
    if (error) *error = e;
    return lib;
}
static id ShimLibURL(id self, SEL _cmd, NSURL *url, NSError **error) {
    NSError *e = nil;
    id lib = ((id (*)(id, SEL, id, NSError **))gLibURL)(self, _cmd, url, &e);
    NSLog(@"SHIM Metal newLibraryWithURL %@ -> %@ %@", url.lastPathComponent, lib ? @"ok" : @"FAILED", e ?: @"");
    if (error) *error = e;
    return lib;
}
static id ShimFnConst(id self, SEL _cmd, NSString *name, id values, NSError **error) {
    NSError *e = nil;
    id f = ((id (*)(id, SEL, id, id, NSError **))gFnConst)(self, _cmd, name, values, &e);
    if (!f) NSLog(@"SHIM Metal newFunctionWithName:%@ constantValues FAILED: %@", name, e);
    if (error) *error = e;
    return f;
}
static id ShimFnDesc(id self, SEL _cmd, id desc, NSError **error) {
    NSError *e = nil;
    id f = ((id (*)(id, SEL, id, NSError **))gFnDesc)(self, _cmd, desc, &e);
    if (!f) NSLog(@"SHIM Metal newFunctionWithDescriptor:%@ FAILED: %@", [desc name], e);
    if (error) *error = e;
    return f;
}

// Verified via disassembly of ToSRGBFormat(mtlpp::PixelFormat) at 0x1012306ac..0x101230914:
// - There are exactly two supportsFamily: call sites in Stray-Mac-Shipping:
//     0x10123071c: MTLGPUFamilyApple1 (1001)
//     0x10123079c: MTLGPUFamilyMac1   (2001)
// - The Apple1 jump table (0x103e4d5ce) ALREADY maps BC1(130)->131, BC2(132)->133,
//   BC3(134)->135, BC7(152)->153, ASTC, and R8Unorm(10)->R8Unorm_sRGB(11).
// - Returning NO for Apple1 would fall into Mac1 which turns R8Unorm(10) into RGBA8Unorm(70).
// - Claiming Mac2 (2002) enables Apple Silicon Metal feature paths while keeping Apple1 truthful.
static IMP gSupportsFamily, gSupportsFeatureSet;
static BOOL ShimIsDepth24Stencil8Supported(id self, SEL _cmd) { return NO; }
static BOOL ShimIsLowPower(id self, SEL _cmd) { return NO; }
static BOOL ShimIsHeadless(id self, SEL _cmd) { return NO; }
static BOOL ShimIsRemovable(id self, SEL _cmd) { return NO; }
static BOOL ShimHasUnifiedMemory(id self, SEL _cmd) { return YES; }
static unsigned long long ShimRecMaxWorkingSet(id self, SEL _cmd) {
    unsigned long long m = NSProcessInfo.processInfo.physicalMemory;
    return m > 0 ? m : (8ULL * 1024ULL * 1024ULL * 1024ULL);
}
static BOOL ShimSupportsFeatureSet(id self, SEL _cmd, NSUInteger fs) {
    // Log every query (small bounded set) and report true Apple Silicon macOS GPUFamily support
    static NSMutableSet *seen;
    @synchronized (NSNull.null) {
        if (!seen) seen = [NSMutableSet new];
        NSNumber *k = @(fs);
        if (![seen containsObject:k]) {
            [seen addObject:k];
            BOOL orig = gSupportsFeatureSet ? ((BOOL (*)(id, SEL, NSUInteger))gSupportsFeatureSet)(self, _cmd, fs) : NO;
            // macOS_GPUFamily1_v1..v4 = 10000,10001,10003,10004; macOS_GPUFamily2_v1 = 10005
            // macOS_ReadWriteTextureTier2 = 10002
            BOOL ret = (fs >= 10000 && fs <= 10005) ? YES : orig;
            NSLog(@"SHIM MTLDevice supportsFeatureSet:(%lu) orig=%d -> ret=%d", (unsigned long)fs, orig, ret);
        }
    }
    if (fs >= 10000 && fs <= 10005) return YES;
    return gSupportsFeatureSet ? ((BOOL (*)(id, SEL, NSUInteger))gSupportsFeatureSet)(self, _cmd, fs) : NO;
}
static IMP gSupportsFamily_UNUSED; // removed duplicate
static BOOL ShimSupportsFamily(id self, SEL _cmd, MTLGPUFamily family) {
    BOOL orig = ((BOOL (*)(id, SEL, MTLGPUFamily))gSupportsFamily)(self, _cmd, family);
    BOOL ret = (family == MTLGPUFamilyMac2 || family == MTLGPUFamilyMac1) ? YES : orig;
    static NSMutableSet *seen;
    @synchronized (NSNull.null) {
        if (!seen) seen = [NSMutableSet new];
        NSNumber *k = @(family);
        if (![seen containsObject:k]) {
            [seen addObject:k];
            NSLog(@"SHIM MTLDevice supportsFamily:(%ld) orig=%d -> ret=%d", (long)family, orig, ret);
        }
    }
    return ret;
}

static IMP gTexNewView1, gTexNewView2;
static BOOL ShimIsPixelFormatViewCompatible(MTLPixelFormat a, MTLPixelFormat b) {
    if (a == b) return YES;
    // 8-bit color sRGB / linear
    if ((a == MTLPixelFormatRGBA8Unorm && b == MTLPixelFormatRGBA8Unorm_sRGB) ||
        (a == MTLPixelFormatRGBA8Unorm_sRGB && b == MTLPixelFormatRGBA8Unorm)) return YES;
    if ((a == MTLPixelFormatBGRA8Unorm && b == MTLPixelFormatBGRA8Unorm_sRGB) ||
        (a == MTLPixelFormatBGRA8Unorm_sRGB && b == MTLPixelFormatBGRA8Unorm)) return YES;
    if ((a == MTLPixelFormatR8Unorm && b == MTLPixelFormatR8Unorm_sRGB) ||
        (a == MTLPixelFormatR8Unorm_sRGB && b == MTLPixelFormatR8Unorm)) return YES;
    if ((a == MTLPixelFormatRG8Unorm && b == MTLPixelFormatRG8Unorm_sRGB) ||
        (a == MTLPixelFormatRG8Unorm_sRGB && b == MTLPixelFormatRG8Unorm)) return YES;

    // Depth / Stencil views: Depth32Float_Stencil8 (260) can ONLY be viewed as X32_Stencil8 (261) on iOS Metal
    if (a == 260 && b == 261) return YES;

    // Block-Compressed (BC) formats sRGB / linear
    if ((a == 130 && b == 131) || (a == 131 && b == 130)) return YES; // BC1
    if ((a == 132 && b == 133) || (a == 133 && b == 132)) return YES; // BC2
    if ((a == 134 && b == 135) || (a == 135 && b == 134)) return YES; // BC3
    if ((a == 152 && b == 153) || (a == 153 && b == 152)) return YES; // BC7

    // ASTC formats: sRGB (186..200) vs LDR (204..218), offset is 18
    if ((a >= 186 && a <= 200 && b == a + 18) ||
        (b >= 186 && b <= 200 && a == b + 18)) return YES;

    return NO;
}

static id ShimTexNewView1(id self, SEL _cmd, MTLPixelFormat format) {
    id<MTLTexture> tex = (id<MTLTexture>)self;
    MTLPixelFormat srcFmt = tex.pixelFormat;
    MTLPixelFormat reqFmt = format;
    if (!ShimIsPixelFormatViewCompatible(srcFmt, format)) {
        NSLog(@"SHIM TextureView format mismatch guarded: src=%lu requested=%lu -> fallback to src format", (unsigned long)srcFmt, (unsigned long)format);
        format = srcFmt;
    }
    id view = ((id (*)(id, SEL, MTLPixelFormat))gTexNewView1)(self, _cmd, format);
    ShimRecordTexView(srcFmt, reqFmt, format, view != nil);
    static int sViewCount = 0;
    if (sViewCount++ < 15 || view == nil) {
        NSLog(@"SHIM TextureView: src=%lu req=%lu final=%lu -> %@", (unsigned long)srcFmt, (unsigned long)reqFmt, (unsigned long)format, view ? @"OK" : @"FAILED(nil)");
    }
    return view;
}

static id ShimTexNewView2(id self, SEL _cmd, MTLPixelFormat format, MTLTextureType type, NSRange levels, NSRange slices) {
    id<MTLTexture> tex = (id<MTLTexture>)self;
    MTLPixelFormat srcFmt = tex.pixelFormat;
    MTLPixelFormat reqFmt = format;
    if (!ShimIsPixelFormatViewCompatible(srcFmt, format)) {
        NSLog(@"SHIM TextureView (ext) format mismatch guarded: src=%lu requested=%lu -> fallback to src format", (unsigned long)srcFmt, (unsigned long)format);
        format = srcFmt;
    }
    id view = ((id (*)(id, SEL, MTLPixelFormat, MTLTextureType, NSRange, NSRange))gTexNewView2)(self, _cmd, format, type, levels, slices);
    ShimRecordTexView(srcFmt, reqFmt, format, view != nil);
    static int sView2Count = 0;
    if (sView2Count++ < 15 || view == nil) {
        NSLog(@"SHIM TextureView (ext): src=%lu req=%lu final=%lu type=%lu -> %@", (unsigned long)srcFmt, (unsigned long)reqFmt, (unsigned long)format, (unsigned long)type, view ? @"OK" : @"FAILED(nil)");
    }
    return view;
}

static atomic_int gRpsOk, gRpsFail, gCpsOk, gCpsFail, gTexTotal, gTexFail;
static NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *gTexHist; // key="fmt_type" -> [count, maxW, maxH, maxD, maxMips]

static void ShimRecordTexMetric(MTLTextureDescriptor *desc, id<MTLTexture> tex) {
    atomic_fetch_add(&gTexTotal, 1);
    if (!tex) { atomic_fetch_add(&gTexFail, 1); return; }
    if (!gDiagEnabled || !desc) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gTexHist = [NSMutableDictionary new]; });
    NSString *key = [NSString stringWithFormat:@"%lu_t%lu_m%lu",
                     (unsigned long)desc.pixelFormat,
                     (unsigned long)desc.textureType,
                     (unsigned long)desc.storageMode];
    @synchronized (gTexHist) {
        NSMutableArray<NSNumber *> *e = gTexHist[key];
        if (!e) {
            e = [@[@0, @0, @0, @0, @0] mutableCopy];
            gTexHist[key] = e;
        }
        e[0] = @(e[0].intValue + 1);
        if ((int)desc.width > e[1].intValue) e[1] = @((int)desc.width);
        if ((int)desc.height > e[2].intValue) e[2] = @((int)desc.height);
        if ((int)desc.depth > e[3].intValue) e[3] = @((int)desc.depth);
        if ((int)desc.mipmapLevelCount > e[4].intValue) e[4] = @((int)desc.mipmapLevelCount);
    }
}

static id<MTLBuffer> gNanCountBuf = nil;
static _Atomic uint64_t gNanTaaPasses = 0;

static void ShimDumpTexMetrics(const char *tag) {
    if (gNanCountBuf) {
        const uint32_t *nc = (const uint32_t *)gNanCountBuf.contents;
        NSLog(@"SHIM NAN SANITIZER [%s]: taaPasses=%llu preNaNs=%u postNaNs=%u zeroBlocksHealed=%u",
              tag, atomic_load(&gNanTaaPasses), nc ? nc[0] : 0, nc ? nc[1] : 0, nc ? nc[2] : 0);
    }
    NSLog(@"SHIM METRICS [%s]: tex=%d (fail=%d) buf=%d (fail=%d) bufBpr=%d (fail=%d) lib=%d (retried=%d fail=%d) rpsOk=%d rpsFail=%d cpsOk=%d cpsFail=%d",
          tag, atomic_load(&gTexTotal), atomic_load(&gTexFail),
          atomic_load(&gBufOk), atomic_load(&gBufFail),
          atomic_load(&gBufBprOk), atomic_load(&gBufBprFail),
          atomic_load(&gLibDataOk), atomic_load(&gLibDataRetried), atomic_load(&gLibDataFail),
          atomic_load(&gRpsOk), atomic_load(&gRpsFail),
          atomic_load(&gCpsOk), atomic_load(&gCpsFail));
    NSLog(@"SHIM DRAW [%s]: drawPrim=%ld drawIdx=%ld drawIdxInst=%ld drawIdxBaseV=%ld drawIndir=%ld dispatchTG=%ld dispatchThr=%ld",
          tag, atomic_load(&gDrawPrim), atomic_load(&gDrawIdx), atomic_load(&gDrawIdxInst),
          atomic_load(&gDrawIdxBaseV), atomic_load(&gDrawIndir),
          atomic_load(&gDispatchTG), atomic_load(&gDispatchThr));
    if (gTexViewHist) {
        NSDictionary *vsnap;
        @synchronized (gTexViewHist) { vsnap = [gTexViewHist copy]; }
        NSArray *vkeys = [[vsnap allKeys] sortedArrayUsingSelector:@selector(compare:)];
        NSMutableString *vs = [NSMutableString new];
        for (NSString *k in vkeys) [vs appendFormat:@"%@:%@ ", k, vsnap[k]];
        NSLog(@"SHIM TEXVIEW [%s] %@", tag, vs);
    }
    if (!gTexHist) return;
    NSDictionary *snap;
    @synchronized (gTexHist) { snap = [gTexHist copy]; }
    NSArray *keys = [[snap allKeys] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *k in keys) {
        NSArray<NSNumber *> *e = snap[k];
        NSLog(@"SHIM TEXHIST [%s] %@ count=%d max=%dx%dx%d mips=%d",
              tag, k, e[0].intValue, e[1].intValue, e[2].intValue, e[3].intValue, e[4].intValue);
    }
}

static IMP gSetFBOnly;
static void ShimSetFBOnly(CAMetalLayer *self, SEL _cmd, BOOL fbOnly) {
    static int sLog;
    if (sLog++ < 5) NSLog(@"SHIM CAMetalLayer setFramebufferOnly:%d (cap=%d)", fbOnly, gDiagEnabled);
    if (gDiagEnabled) {
        fbOnly = NO;
    }
    ((void (*)(id, SEL, BOOL))gSetFBOnly)(self, _cmd, fbOnly);
}

static IMP gSetDevHUD;
static void ShimSetDevHUD(CAMetalLayer *self, SEL _cmd, NSDictionary *props) {
    static int sHudLog;
    if (sHudLog++ < 25) {
        NSLog(@"SHIM CAMetalLayer setDeveloperHUDProperties: layer=%p props=%@ prev=%@ env=%s",
              self, props, self.developerHUDProperties, getenv("MTL_HUD_ENABLED") ?: "(null)");
    }
    ((void (*)(id, SEL, id))gSetDevHUD)(self, _cmd, props);
}

static IMP gPresentDrawable, gPresentDrawableAtTime, gPresentDrawableMinDur, gDrawablePresent, gDrawablePresentAtTime, gDrawablePresentMinDur;
static id<MTLCommandQueue> gShotQueue;
static CFAbsoluteTime gAppLaunchTime = 0;
static atomic_int gNextShotIdx = 0;
static const double kShotTimes[] = {13.5, 41.0, 49.0, 56.0};
static const int kShotCount = 4;

static void ShimSaveBGRA8ToPNG(const uint8_t *bytes, size_t width, size_t height, size_t bpr, NSString *path) {
    size_t outLen = width * height * 4;
    uint8_t *rgba = (uint8_t *)malloc(outLen);
    if (!rgba) return;
    for (size_t y = 0; y < height; y++) {
        const uint8_t *src = bytes + y * bpr;
        uint8_t *dst = rgba + y * width * 4;
        for (size_t x = 0; x < width; x++) {
            dst[x * 4 + 0] = src[x * 4 + 2]; // R <- B
            dst[x * 4 + 1] = src[x * 4 + 1]; // G
            dst[x * 4 + 2] = src[x * 4 + 0]; // B <- R
            dst[x * 4 + 3] = 255;            // A
        }
    }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(rgba, width, height, 8, width * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrderDefault);
    if (ctx) {
        CGImageRef img = CGBitmapContextCreateImage(ctx);
        if (img) {
            NSURL *url = [NSURL fileURLWithPath:path];
            CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
                                                                         (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL);
            if (dest) {
                CGImageDestinationAddImage(dest, img, NULL);
                BOOL ok = CGImageDestinationFinalize(dest);
                NSLog(@"SHIM SHOT saved %@ (%zux%zu) -> %d", path.lastPathComponent, width, height, ok);
                CFRelease(dest);
            }
            CGImageRelease(img);
        }
        CGContextRelease(ctx);
    }
    CGColorSpaceRelease(cs);
    free(rgba);
}

static atomic_int gProfState = 0; // 0=waiting, 1=capturing frame, 2=done
static atomic_int gProfPassIdx = 0;
static atomic_int gProfTotalDraws = 0;
static atomic_int gProfTotalDispatches = 0;
static atomic_llong gProfTotalIndices = 0;
static _Atomic uint64_t gProfActiveDraws = 0;
static _Atomic uint64_t gProfActiveIndices = 0;
static _Atomic uint64_t gProfActiveDispatches = 0;
static _Atomic uint64_t gProfActiveInst = 0;
static _Atomic uint64_t gProfActiveVerts = 0;
static _Atomic uint64_t gProfCBCount = 0;
static double gProfGpuMsSum = 0;
static NSString *gProfActiveDesc = nil;
static NSMapTable *gPsoNameMap = nil;
static NSMutableDictionary<NSString *, NSNumber *> *gProfCurPassShaders = nil;
static NSMutableDictionary<NSString *, NSNumber *> *gProfCurComputeShaders = nil;
static NSString *gProfCurFrag = @"?";
static NSString *gProfCurComp = @"?";
static IMP gOrigCB_RCE, gOrigCB_PRCE, gOrigCB_BCE, gOrigCB_CE, gOrigCB_Commit, gOrigCB_AddSched, gOrigRE_End, gOrigCE_End, gOrigRE_SetPSO, gOrigCE_SetPSO;
static IMP gOrigCE_SetTex, gOrigCE_SetTexs, gOrigRE_SetVP, gOrigBlit_CopyTex;
static __unsafe_unretained id<MTLTexture> gLastRenderedHDRColorTex = nil;
static __thread BOOL gTlsRCEIsHDRColor = NO;
static atomic_uint gLastHDRViewportW = 0;
static atomic_uint gLastHDRViewportH = 0;

// MARK: Rockstar-grade HDR NaN/Inf GPU Sanitizer for TemporalAA
// Fixes 8x8 render-pixel (16x16 screen-pixel) black NaN tiles on skeletal cat/bird silhouettes
// while preserving full UE4 TemporalAA (zero fur/foliage dither grain) and AGX lossless RT compression.
static NSMapTable *gCpsMaskMap = nil;
static os_unfair_lock gCpsMaskLock = OS_UNFAIR_LOCK_INIT;
static id<MTLComputePipelineState> gNanSanitizePrePSO = nil;
static id<MTLComputePipelineState> gNanSanitizePostPSO = nil;
static id<MTLComputePipelineState> gNanCopyPSO = nil;
static id<MTLTexture> gNanScratchTex[6];
static os_unfair_lock gNanScratchLock = OS_UNFAIR_LOCK_INIT;

typedef struct {
    __unsafe_unretained id enc;
    __unsafe_unretained id pso;
    __unsafe_unretained id<MTLTexture> tex[16];
} ShimTlsCEState;
static __thread ShimTlsCEState gTlsCE;

static void ShimRecordCpsReflection(id pso, MTLComputePipelineReflection *refl) {
    if (!pso || !refl) return;
    uint32_t roMask = 0, woMask = 0;
    for (MTLArgument *arg in refl.arguments) {
        if (!arg.active) continue;
        if (arg.type == MTLArgumentTypeTexture && arg.index < 16) {
            if (arg.access == MTLArgumentAccessReadOnly) roMask |= (1u << arg.index);
            else woMask |= (1u << arg.index);
        }
    }
    if (roMask == 0 || woMask == 0) return;
    uint64_t packed = ((uint64_t)woMask << 32) | (uint64_t)roMask;
    os_unfair_lock_lock(&gCpsMaskLock);
    if (!gCpsMaskMap) gCpsMaskMap = [NSMapTable weakToStrongObjectsMapTable];
    [gCpsMaskMap setObject:@(packed) forKey:pso];
    os_unfair_lock_unlock(&gCpsMaskLock);
}

static uint64_t ShimLookupCpsMasks(id pso) {
    if (!pso) return 0;
    uint64_t val = 0;
    os_unfair_lock_lock(&gCpsMaskLock);
    if (gCpsMaskMap) {
        NSNumber *n = [gCpsMaskMap objectForKey:pso];
        if (n) val = n.unsignedLongLongValue;
    }
    os_unfair_lock_unlock(&gCpsMaskLock);
    return val;
}

static id<MTLTexture> ShimAcquireNanScratch(id<MTLDevice> dev, MTLPixelFormat fmt, NSUInteger w, NSUInteger h, int slot) {
    if (slot < 0 || slot >= 6 || !dev) return nil;
    os_unfair_lock_lock(&gNanScratchLock);
    id<MTLTexture> cur = gNanScratchTex[slot];
    if (!cur || cur.pixelFormat != fmt || cur.width != w || cur.height != h) {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:w height:h mipmapped:NO];
        td.storageMode = MTLStorageModePrivate;
        td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        cur = [dev newTextureWithDescriptor:td];
        gNanScratchTex[slot] = cur;
    }
    os_unfair_lock_unlock(&gNanScratchLock);
    return cur;
}

static void ShimInitNanSanitizer(id<MTLDevice> device) {
    if (!device) return;
    NSString *msl =
        @"#include <metal_stdlib>\n"
        @"using namespace metal;\n"
        @"struct ShimPostParams {\n"
        @"    float2 uvScale;\n"
        @"    float2 pad;\n"
        @"};\n"
        @"kernel void shim_sanitize_hdr_pre(texture2d<float, access::read> src [[texture(0)]],\n"
        @"                                  texture2d<float, access::write> dst [[texture(1)]],\n"
        @"                                  device atomic_uint *counts [[buffer(30)]],\n"
        @"                                  uint2 gid [[thread_position_in_grid]]) {\n"
        @"    uint w = dst.get_width(), h = dst.get_height();\n"
        @"    if (gid.x >= w || gid.y >= h) return;\n"
        @"    float4 c = src.read(gid);\n"
        @"    uint4 bits = as_type<uint4>(c);\n"
        @"    bool3 nanInf = ((bits.xyz & 0x7f800000u) == 0x7f800000u);\n"
        @"    bool3 neg = ((bits.xyz & 0x80000000u) != 0u);\n"
        @"    if (any(nanInf)) {\n"
        @"        atomic_fetch_add_explicit(&counts[0], 1u, memory_order_relaxed);\n"
        @"        float3 acc = float3(0.0f);\n"
        @"        float wt = 0.0f;\n"
        @"        const int2 offs[4] = { int2(-1,0), int2(1,0), int2(0,-1), int2(0,1) };\n"
        @"        for (int k = 0; k < 4; k++) {\n"
        @"            int2 p = clamp(int2(gid) + offs[k], int2(0), int2(int(w) - 1, int(h) - 1));\n"
        @"            float3 nb = src.read(uint2(p)).xyz;\n"
        @"            uint3 nbits = as_type<uint3>(nb);\n"
        @"            if (all(((nbits & 0x7f800000u) != 0x7f800000u) && ((nbits & 0x80000000u) == 0u))) {\n"
        @"                acc += min(nb, float3(32768.0f));\n"
        @"                wt += 1.0f;\n"
        @"            }\n"
        @"        }\n"
        @"        c.xyz = (wt > 0.0f) ? (acc / wt) : select(clamp(c.xyz, float3(0.0f), float3(32768.0f)), float3(0.0f), nanInf);\n"
        @"    } else if (any(neg)) {\n"
        @"        c.xyz = max(c.xyz, float3(0.0f));\n"
        @"    } else {\n"
        @"        c.xyz = min(c.xyz, float3(32768.0f));\n"
        @"    }\n"
        @"    bool badA = ((bits.w & 0x7f800000u) == 0x7f800000u);\n"
        @"    c.w = badA ? 0.0f : clamp(c.w, 0.0f, 65504.0f);\n"
        @"    dst.write(c, gid);\n"
        @"}\n"
        @"kernel void shim_sanitize_hdr_post(texture2d<float, access::read> taaOut [[texture(0)]],\n"
        @"                                   texture2d<float, access::write> dst [[texture(1)]],\n"
        @"                                   texture2d<float, access::sample> cleanScene [[texture(2)]],\n"
        @"                                   constant ShimPostParams &pp [[buffer(29)]],\n"
        @"                                   device atomic_uint *counts [[buffer(30)]],\n"
        @"                                   uint2 gid [[thread_position_in_grid]]) {\n"
        @"    uint w = dst.get_width(), h = dst.get_height();\n"
        @"    if (gid.x >= w || gid.y >= h) return;\n"
        @"    float4 c = taaOut.read(gid);\n"
        @"    uint4 bits = as_type<uint4>(c);\n"
        @"    bool3 nanInf = ((bits.xyz & 0x7f800000u) == 0x7f800000u);\n"
        @"    constexpr sampler sLin(coord::normalized, address::clamp_to_edge, filter::linear);\n"
        @"    float2 normUV = (float2(gid) + 0.5f) / float2(float(w), float(h));\n"
        @"    float2 sceneUV = normUV * pp.uvScale;\n"
        @"    if (any(nanInf)) {\n"
        @"        atomic_fetch_add_explicit(&counts[1], 1u, memory_order_relaxed);\n"
        @"        float3 sc = cleanScene.sample(sLin, sceneUV).xyz;\n"
        @"        c.xyz = clamp(sc, float3(0.0f), float3(32768.0f));\n"
        @"    } else {\n"
        @"        c.xyz = max(c.xyz, float3(0.0f));\n"
        @"        float outMax = max(c.x, max(c.y, c.z));\n"
        @"        if (outMax <= 1e-6f) {\n"
        @"            int zeroNeighbors = 0;\n"
        @"            const int2 ioffs[4] = { int2(-1,0), int2(1,0), int2(0,-1), int2(0,1) };\n"
        @"            for (int k = 0; k < 4; k++) {\n"
        @"                int2 np = clamp(int2(gid) + ioffs[k], int2(0), int2(int(w) - 1, int(h) - 1));\n"
        @"                float3 nc = taaOut.read(uint2(np)).xyz;\n"
        @"                uint3 nbits = as_type<uint3>(nc);\n"
        @"                bool3 nNan = ((nbits & 0x7f800000u) == 0x7f800000u);\n"
        @"                if (any(nNan) || max(nc.x, max(nc.y, nc.z)) <= 1e-6f) zeroNeighbors++;\n"
        @"            }\n"
        @"            if (zeroNeighbors >= 3) {\n"
        @"                float2 dUV = pp.uvScale / float2(float(w), float(h));\n"
        @"                float3 sCenter = cleanScene.sample(sLin, sceneUV).xyz;\n"
        @"                float sMin = max(sCenter.x, max(sCenter.y, sCenter.z));\n"
        @"                const float2 offs[4] = { float2(-1.25f, 0.0f), float2(1.25f, 0.0f), float2(0.0f, -1.25f), float2(0.0f, 1.25f) };\n"
        @"                for (int k = 0; k < 4; k++) {\n"
        @"                    float3 sn = cleanScene.sample(sLin, clamp(sceneUV + offs[k] * dUV, float2(0.0f), pp.uvScale)).xyz;\n"
        @"                    sMin = min(sMin, max(sn.x, max(sn.y, sn.z)));\n"
        @"                }\n"
        @"                if (sMin > 5e-3f) {\n"
        @"                    atomic_fetch_add_explicit(&counts[2], 1u, memory_order_relaxed);\n"
        @"                    c.xyz = clamp(sCenter, float3(0.0f), float3(32768.0f));\n"
        @"                }\n"
        @"            }\n"
        @"        } else {\n"
        @"            c.xyz = min(c.xyz, float3(32768.0f));\n"
        @"        }\n"
        @"    }\n"
        @"    bool badA = ((bits.w & 0x7f800000u) == 0x7f800000u);\n"
        @"    c.w = badA ? 0.0f : clamp(c.w, 0.0f, 65504.0f);\n"
        @"    dst.write(c, gid);\n"
        @"}\n"
        @"kernel void shim_copy_hdr(texture2d<float, access::read> src [[texture(0)]],\n"
        @"                          texture2d<float, access::write> dst [[texture(1)]],\n"
        @"                          uint2 gid [[thread_position_in_grid]]) {\n"
        @"    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;\n"
        @"    dst.write(src.read(gid), gid);\n"
        @"}\n";
    MTLCompileOptions *copts = [MTLCompileOptions new];
    copts.fastMathEnabled = NO;
    NSError *err = nil;
    id<MTLLibrary> lib = [device newLibraryWithSource:msl options:copts error:&err];
    if (!lib) {
        NSLog(@"SHIM NAN SANITIZER compile FAILED: %@", err);
        return;
    }
    id<MTLFunction> fnPre = [lib newFunctionWithName:@"shim_sanitize_hdr_pre"];
    id<MTLFunction> fnPost = [lib newFunctionWithName:@"shim_sanitize_hdr_post"];
    id<MTLFunction> fnCopy = [lib newFunctionWithName:@"shim_copy_hdr"];
    gNanSanitizePrePSO = fnPre ? [device newComputePipelineStateWithFunction:fnPre error:&err] : nil;
    gNanSanitizePostPSO = fnPost ? [device newComputePipelineStateWithFunction:fnPost error:&err] : nil;
    gNanCopyPSO = fnCopy ? [device newComputePipelineStateWithFunction:fnCopy error:&err] : nil;
    gNanCountBuf = [device newBufferWithLength:64 options:MTLResourceStorageModeShared];
    if (gNanCountBuf && gNanCountBuf.contents) memset(gNanCountBuf.contents, 0, 64);
    NSLog(@"SHIM NAN SANITIZER initialized: pre=%p post=%p copy=%p (fastMath=NO)",
          gNanSanitizePrePSO, gNanSanitizePostPSO, gNanCopyPSO);
}

static void ShimProfRecordPSO(id pso, NSString *name) {
    if (!gDiagEnabled || !pso || !name) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gPsoNameMap = [NSMapTable weakToStrongObjectsMapTable]; });
    @synchronized (gPsoNameMap) {
        [gPsoNameMap setObject:name forKey:pso];
    }
}

static void ShimMaybeCaptureDrawable(id<MTLCommandBuffer> cb, id<MTLDrawable> drawable, const char *via) {
    if (gAppLaunchTime <= 0 || ![NSBundle.mainBundle.infoDictionary[@"SHIMCaptureFrames"] boolValue]) return;
    static int sLoggedVia;
    if (sLoggedVia++ < 3) {
        NSLog(@"SHIM PRESENT seen via=%s cb=%p drawable=%p (%@)", via, cb, drawable, NSStringFromClass(object_getClass(drawable)));
    }
    // Also run 1-frame GPU profiler between present #A and present #B once t >= 48s
    if (gDiagEnabled) {
        double el = CFAbsoluteTimeGetCurrent() - gAppLaunchTime;
        int ps = atomic_load(&gProfState);
        if (ps == 0 && el >= 54.0) {
            if (atomic_compare_exchange_strong(&gProfState, &ps, 1)) {
                atomic_store(&gProfPassIdx, 0);
                atomic_store(&gProfTotalDraws, 0);
                atomic_store(&gProfTotalDispatches, 0);
                atomic_store(&gProfTotalIndices, 0);
                atomic_store(&gProfCBCount, 0);
                gProfGpuMsSum = 0;
                NSLog(@"SHIM PROF === START FRAME CAPTURE at t=%.1fs ===", el);
            }
        } else if (ps == 1) {
            if (atomic_compare_exchange_strong(&gProfState, &ps, 2)) {
                NSLog(@"SHIM PROF === END FRAME: passes=%d draws=%d dispatches=%d idx=%lldK cbs=%llu ===",
                      atomic_load(&gProfPassIdx), atomic_load(&gProfTotalDraws),
                      atomic_load(&gProfTotalDispatches), atomic_load(&gProfTotalIndices) / 1000,
                      atomic_load(&gProfCBCount));
            }
        }
    }
    int cur = atomic_load(&gNextShotIdx);
    if (cur >= kShotCount) return;
    double elapsed = CFAbsoluteTimeGetCurrent() - gAppLaunchTime;
    if (elapsed < kShotTimes[cur]) return;
    if (!atomic_compare_exchange_strong(&gNextShotIdx, &cur, cur + 1)) return;
    int shotNum = cur + 1;
    if (![(id)drawable respondsToSelector:@selector(texture)]) {
        NSLog(@"SHIM SHOT #%d skipped: no texture selector", shotNum);
        return;
    }
    id<MTLTexture> tex = [(id<CAMetalDrawable>)drawable texture];
    if (!tex || tex.pixelFormat != MTLPixelFormatBGRA8Unorm || tex.framebufferOnly) {
        NSLog(@"SHIM SHOT #%d skipped: tex=%p fmt=%lu fbOnly=%d", shotNum, tex, tex ? (unsigned long)tex.pixelFormat : 0, tex ? tex.framebufferOnly : -1);
        return;
    }
    size_t w = tex.width, h = tex.height;
    size_t bpr = ((w * 4) + 255) & ~(size_t)255;
    id<MTLBuffer> readBuf = [tex.device newBufferWithLength:bpr * h options:MTLResourceStorageModeShared];
    if (!readBuf) return;
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/stray"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *outPath = [dir stringByAppendingFormat:@"/shot_%d.png", shotNum];
    id<MTLCommandBuffer> useCB = cb;
    BOOL commitOwn = NO;
    if (!useCB && gShotQueue) {
        useCB = [gShotQueue commandBuffer];
        commitOwn = YES;
    }
    if (!useCB) return;
    id<MTLBlitCommandEncoder> blit = [useCB blitCommandEncoder];
    if (!blit) return;
    [blit copyFromTexture:tex sourceSlice:0 sourceLevel:0
             sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1)
                 toBuffer:readBuf destinationOffset:0 destinationBytesPerRow:bpr destinationBytesPerImage:bpr * h];
    [blit endEncoding];
    [useCB addCompletedHandler:^(id<MTLCommandBuffer> finished) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            ShimSaveBGRA8ToPNG((const uint8_t *)readBuf.contents, w, h, bpr, outPath);
        });
    }];
    if (commitOwn) {
        [useCB commit];
    }
}

static void ShimPresentDrawable(id<MTLCommandBuffer> self, SEL _cmd, id<MTLDrawable> drawable) {
    ShimMaybeCaptureDrawable(self, drawable, "cb:presentDrawable:");
    ((void (*)(id, SEL, id))gPresentDrawable)(self, _cmd, drawable);
}
static void ShimPresentDrawableAtTime(id<MTLCommandBuffer> self, SEL _cmd, id<MTLDrawable> drawable, CFTimeInterval t) {
    ShimMaybeCaptureDrawable(self, drawable, "cb:presentDrawable:atTime:");
    ((void (*)(id, SEL, id, CFTimeInterval))gPresentDrawableAtTime)(self, _cmd, drawable, t);
}
static void ShimPresentDrawableMinDur(id<MTLCommandBuffer> self, SEL _cmd, id<MTLDrawable> drawable, CFTimeInterval d) {
    ShimMaybeCaptureDrawable(self, drawable, "cb:presentDrawable:afterMinimumDuration:");
    ((void (*)(id, SEL, id, CFTimeInterval))gPresentDrawableMinDur)(self, _cmd, drawable, d);
}
static void ShimDrawablePresent(id<MTLDrawable> self, SEL _cmd) {
    ShimMaybeCaptureDrawable(nil, self, "drawable:present");
    ((void (*)(id, SEL))gDrawablePresent)(self, _cmd);
}
static void ShimDrawablePresentAtTime(id<MTLDrawable> self, SEL _cmd, CFTimeInterval t) {
    ShimMaybeCaptureDrawable(nil, self, "drawable:presentAtTime:");
    ((void (*)(id, SEL, CFTimeInterval))gDrawablePresentAtTime)(self, _cmd, t);
}
static void ShimDrawablePresentMinDur(id<MTLDrawable> self, SEL _cmd, CFTimeInterval d) {
    ShimMaybeCaptureDrawable(nil, self, "drawable:presentAfterMinimumDuration:");
    ((void (*)(id, SEL, CFTimeInterval))gDrawablePresentMinDur)(self, _cmd, d);
}

static IMP gLibFile, gLibSource, gC4Lib, gNewRPS, gNewRPSOpts, gNewRPSCB, gNewRPSOptsCB, gNewCPS, gNewCPSOpts, gNewCPSCB, gNewCPSOptsCB, gNewCPSDesc, gNewCPSDescCB;
static id ShimNewRPS(id self, SEL _cmd, MTLRenderPipelineDescriptor *desc, NSError **error) {
    NSError *e = nil;
    id pso = ((id (*)(id, SEL, id, NSError **))gNewRPS)(self, _cmd, desc, &e);
    if (pso) { atomic_fetch_add(&gRpsOk, 1); ShimProfRecordPSO(pso, desc.fragmentFunction.name ?: desc.vertexFunction.name ?: desc.label); }
    else {
        atomic_fetch_add(&gRpsFail, 1);
        static int n;
        if (n++ < 40) {
            NSLog(@"SHIM Metal RenderPSO FAILED (#%d) label='%@' vs='%@' fs='%@' err=%@",
                  n, desc.label, desc.vertexFunction.name, desc.fragmentFunction.name, e);
        }
    }
    if (error) *error = e;
    return pso;
}
static id ShimNewRPSOpts(id self, SEL _cmd, MTLRenderPipelineDescriptor *desc, MTLPipelineOption opts, id *refl, NSError **error) {
    NSError *e = nil;
    id pso = ((id (*)(id, SEL, id, MTLPipelineOption, id *, NSError **))gNewRPSOpts)(self, _cmd, desc, opts, refl, &e);
    if (pso) { atomic_fetch_add(&gRpsOk, 1); ShimProfRecordPSO(pso, desc.fragmentFunction.name ?: desc.vertexFunction.name ?: desc.label); }
    else {
        atomic_fetch_add(&gRpsFail, 1);
        static int n;
        if (n++ < 40) {
            NSLog(@"SHIM Metal RenderPSO(opts) FAILED (#%d) label='%@' vs='%@' fs='%@' err=%@",
                  n, desc.label, desc.vertexFunction.name, desc.fragmentFunction.name, e);
        }
    }
    if (error) *error = e;
    return pso;
}
static void ShimNewRPSCB(id self, SEL _cmd, MTLRenderPipelineDescriptor *desc, MTLNewRenderPipelineStateCompletionHandler cb) {
    NSString *lbl = desc.label, *vs = desc.vertexFunction.name, *fs = desc.fragmentFunction.name;
    ((void (*)(id, SEL, id, MTLNewRenderPipelineStateCompletionHandler))gNewRPSCB)(self, _cmd, desc, ^(id<MTLRenderPipelineState> pso, NSError *e) {
        if (pso) { atomic_fetch_add(&gRpsOk, 1); ShimProfRecordPSO(pso, fs ?: vs ?: lbl); }
        else {
            atomic_fetch_add(&gRpsFail, 1);
            static atomic_int n;
            int idx = atomic_fetch_add(&n, 1) + 1;
            if (idx <= 40) {
                NSLog(@"SHIM Metal RenderPSO(async) FAILED (#%d) label='%@' vs='%@' fs='%@' err=%@", idx, lbl, vs, fs, e);
            }
        }
        if (cb) cb(pso, e);
    });
}
static void ShimNewRPSOptsCB(id self, SEL _cmd, MTLRenderPipelineDescriptor *desc, MTLPipelineOption opts, MTLNewRenderPipelineStateWithReflectionCompletionHandler cb) {
    NSString *lbl = desc.label, *vs = desc.vertexFunction.name, *fs = desc.fragmentFunction.name;
    ((void (*)(id, SEL, id, MTLPipelineOption, MTLNewRenderPipelineStateWithReflectionCompletionHandler))gNewRPSOptsCB)(self, _cmd, desc, opts, ^(id<MTLRenderPipelineState> pso, MTLAutoreleasedRenderPipelineReflection refl, NSError *e) {
        if (pso) { atomic_fetch_add(&gRpsOk, 1); ShimProfRecordPSO(pso, fs ?: vs ?: lbl); }
        else {
            atomic_fetch_add(&gRpsFail, 1);
            static atomic_int n;
            int idx = atomic_fetch_add(&n, 1) + 1;
            if (idx <= 40) {
                NSLog(@"SHIM Metal RenderPSO(async,opts) FAILED (#%d) label='%@' vs='%@' fs='%@' err=%@", idx, lbl, vs, fs, e);
            }
        }
        if (cb) cb(pso, refl, e);
    });
}
static id ShimNewCPS(id self, SEL _cmd, id<MTLFunction> fn, NSError **error) {
    NSError *e = nil;
    id pso = nil;
    if (gNewCPSOpts) {
        MTLAutoreleasedComputePipelineReflection refl = nil;
        pso = ((id (*)(id, SEL, id, MTLPipelineOption, MTLAutoreleasedComputePipelineReflection *, NSError **))gNewCPSOpts)(
            self, @selector(newComputePipelineStateWithFunction:options:reflection:error:), fn, MTLPipelineOptionArgumentInfo, &refl, &e);
        if (pso) ShimRecordCpsReflection(pso, refl);
    } else {
        pso = ((id (*)(id, SEL, id, NSError **))gNewCPS)(self, _cmd, fn, &e);
    }
    if (pso) { atomic_fetch_add(&gCpsOk, 1); ShimProfRecordPSO(pso, fn.name); }
    else {
        atomic_fetch_add(&gCpsFail, 1);
        static int n;
        if (n++ < 40) {
            NSLog(@"SHIM Metal ComputePSO FAILED (#%d) fn='%@' err=%@", n, fn.name, e);
        }
    }
    if (error) *error = e;
    return pso;
}
static id ShimNewCPSOpts(id self, SEL _cmd, id<MTLFunction> fn, MTLPipelineOption opts, id *refl, NSError **error) {
    NSError *e = nil;
    MTLAutoreleasedComputePipelineReflection localRefl = nil;
    id pso = ((id (*)(id, SEL, id, MTLPipelineOption, MTLAutoreleasedComputePipelineReflection *, NSError **))gNewCPSOpts)(
        self, _cmd, fn, opts | MTLPipelineOptionArgumentInfo, &localRefl, &e);
    if (refl) *refl = localRefl;
    if (pso) { atomic_fetch_add(&gCpsOk, 1); ShimProfRecordPSO(pso, fn.name); ShimRecordCpsReflection(pso, localRefl); }
    else {
        atomic_fetch_add(&gCpsFail, 1);
        static int n;
        if (n++ < 40) {
            NSLog(@"SHIM Metal ComputePSO(opts) FAILED (#%d) fn='%@' err=%@", n, fn.name, e);
        }
    }
    if (error) *error = e;
    return pso;
}
static void ShimNewCPSCB(id self, SEL _cmd, id<MTLFunction> fn, MTLNewComputePipelineStateCompletionHandler cb) {
    NSString *fnName = fn.name;
    if (gNewCPSOptsCB) {
        ((void (*)(id, SEL, id, MTLPipelineOption, MTLNewComputePipelineStateWithReflectionCompletionHandler))gNewCPSOptsCB)(
            self, @selector(newComputePipelineStateWithFunction:options:completionHandler:), fn, MTLPipelineOptionArgumentInfo,
            ^(id<MTLComputePipelineState> pso, MTLAutoreleasedComputePipelineReflection refl, NSError *e) {
                if (pso) { atomic_fetch_add(&gCpsOk, 1); ShimProfRecordPSO(pso, fnName); ShimRecordCpsReflection(pso, refl); }
                else {
                    atomic_fetch_add(&gCpsFail, 1);
                    static atomic_int n;
                    int idx = atomic_fetch_add(&n, 1) + 1;
                    if (idx <= 40) NSLog(@"SHIM Metal ComputePSO(async) FAILED (#%d) fn='%@' err=%@", idx, fnName, e);
                }
                if (cb) cb(pso, e);
            });
        return;
    }
    ((void (*)(id, SEL, id, MTLNewComputePipelineStateCompletionHandler))gNewCPSCB)(self, _cmd, fn, ^(id<MTLComputePipelineState> pso, NSError *e) {
        if (pso) { atomic_fetch_add(&gCpsOk, 1); ShimProfRecordPSO(pso, fnName); }
        else {
            atomic_fetch_add(&gCpsFail, 1);
            static atomic_int n;
            int idx = atomic_fetch_add(&n, 1) + 1;
            if (idx <= 40) {
                NSLog(@"SHIM Metal ComputePSO(async) FAILED (#%d) fn='%@' err=%@", idx, fnName, e);
            }
        }
        if (cb) cb(pso, e);
    });
}
static void ShimNewCPSOptsCB(id self, SEL _cmd, id<MTLFunction> fn, MTLPipelineOption opts, MTLNewComputePipelineStateWithReflectionCompletionHandler cb) {
    NSString *fnName = fn.name;
    ((void (*)(id, SEL, id, MTLPipelineOption, MTLNewComputePipelineStateWithReflectionCompletionHandler))gNewCPSOptsCB)(self, _cmd, fn, opts | MTLPipelineOptionArgumentInfo, ^(id<MTLComputePipelineState> pso, MTLAutoreleasedComputePipelineReflection refl, NSError *e) {
        if (pso) { atomic_fetch_add(&gCpsOk, 1); ShimProfRecordPSO(pso, fnName); ShimRecordCpsReflection(pso, refl); }
        else {
            atomic_fetch_add(&gCpsFail, 1);
            static atomic_int n;
            int idx = atomic_fetch_add(&n, 1) + 1;
            if (idx <= 40) {
                NSLog(@"SHIM Metal ComputePSO(async,opts) FAILED (#%d) fn='%@' err=%@", idx, fnName, e);
            }
        }
        if (cb) cb(pso, refl, e);
    });
}
static id ShimNewCPSDesc(id self, SEL _cmd, MTLComputePipelineDescriptor *desc, MTLPipelineOption opts, id *refl, NSError **error) {
    NSError *e = nil;
    MTLAutoreleasedComputePipelineReflection localRefl = nil;
    id pso = ((id (*)(id, SEL, id, MTLPipelineOption, MTLAutoreleasedComputePipelineReflection *, NSError **))gNewCPSDesc)(
        self, _cmd, desc, opts | MTLPipelineOptionArgumentInfo, &localRefl, &e);
    if (refl) *refl = localRefl;
    if (pso) { atomic_fetch_add(&gCpsOk, 1); ShimProfRecordPSO(pso, desc.computeFunction.name ?: desc.label); ShimRecordCpsReflection(pso, localRefl); }
    else {
        atomic_fetch_add(&gCpsFail, 1);
        static int n;
        if (n++ < 40) {
            NSLog(@"SHIM Metal ComputePSO(desc) FAILED (#%d) label='%@' fn='%@' err=%@", n, desc.label, desc.computeFunction.name, e);
        }
    }
    if (error) *error = e;
    return pso;
}
static void ShimNewCPSDescCB(id self, SEL _cmd, MTLComputePipelineDescriptor *desc, MTLPipelineOption opts, MTLNewComputePipelineStateWithReflectionCompletionHandler cb) {
    NSString *lbl = desc.label, *fnName = desc.computeFunction.name;
    ((void (*)(id, SEL, id, MTLPipelineOption, MTLNewComputePipelineStateWithReflectionCompletionHandler))gNewCPSDescCB)(self, _cmd, desc, opts | MTLPipelineOptionArgumentInfo, ^(id<MTLComputePipelineState> pso, MTLAutoreleasedComputePipelineReflection refl, NSError *e) {
        if (pso) { atomic_fetch_add(&gCpsOk, 1); ShimProfRecordPSO(pso, fnName ?: lbl); ShimRecordCpsReflection(pso, refl); }
        else {
            atomic_fetch_add(&gCpsFail, 1);
            static atomic_int n;
            int idx = atomic_fetch_add(&n, 1) + 1;
            if (idx <= 40) {
                NSLog(@"SHIM Metal ComputePSO(desc,async) FAILED (#%d) label='%@' fn='%@' err=%@", idx, lbl, fnName, e);
            }
        }
        if (cb) cb(pso, refl, e);
    });
}
static id ShimLibFile(id self, SEL _cmd, NSString *path, NSError **error) {
    NSError *e = nil;
    id lib = ((id (*)(id, SEL, id, NSError **))gLibFile)(self, _cmd, path, &e);
    NSLog(@"SHIM Metal newLibraryWithFile %@ -> %@ %@", path, lib ? @"ok" : @"FAILED", e ?: @"");
    if (error) *error = e;
    return lib;
}
static id ShimLibSource(id self, SEL _cmd, NSString *src, id opts, NSError **error) {
    NSError *e = nil;
    id lib = ((id (*)(id, SEL, id, id, NSError **))gLibSource)(self, _cmd, src, opts, &e);
    NSLog(@"SHIM Metal newLibraryWithSource (%lu chars) -> %@ %@", (unsigned long)src.length, lib ? @"ok" : @"FAILED", e ?: @"");
    if (error) *error = e;
    return lib;
}
static id ShimC4Lib(id self, SEL _cmd, id desc, NSError **error) {
    NSError *e = nil;
    id lib = ((id (*)(id, SEL, id, NSError **))gC4Lib)(self, _cmd, desc, &e);
    NSLog(@"SHIM Metal MTL4Compiler newLibraryWithDescriptor %@ -> %@ %@", [desc name], lib ? @"ok" : @"FAILED", e ?: @"");
    if (error) *error = e;
    return lib;
}

// MTLStorageModeManaged (macOS-only, value 1) is invalid on iOS; on Apple silicon it behaves
// like Shared, so convert it wherever resources are described.
// Note: MTLTextureDescriptor and MTLHeapDescriptor are abstract class clusters whose instances
// have private concrete classes (MTLTextureDescriptorInternal, etc.). We hook both.
typedef struct __IOSurface *IOSurfaceRef;

static const NSUInteger kManagedOption = 1 << MTLResourceStorageModeShift;  // MTLResourceStorageModeManaged
static atomic_int gManagedOptFixCount;
static atomic_int gManagedTexFixCount;
static atomic_int gManagedSyncNoOpCount;

static NSUInteger ShimFixOptions(NSUInteger options, const char *where) {
    if ((options & MTLResourceStorageModeMask) != kManagedOption) return options;
    NSUInteger fixed = (options & ~MTLResourceStorageModeMask) | MTLResourceStorageModeShared;
    int n = atomic_fetch_add(&gManagedOptFixCount, 1) + 1;
    if (n <= 16 || (n & (n - 1)) == 0) {
        NSLog(@"SHIM Metal managed resourceOptions -> shared (%s #%d): origOpts=0x%lx finalOpts=0x%lx",
              where, n, (unsigned long)options, (unsigned long)fixed);
    }
    return fixed;
}

static void ShimLogTexManagedFix(MTLTextureDescriptor *desc, const char *where, NSUInteger origMode, NSUInteger finalMode) {
    int n = atomic_fetch_add(&gManagedTexFixCount, 1) + 1;
    if (n <= 24 || (n & (n - 1)) == 0) {
        NSLog(@"SHIM Metal tex managed->shared (%s #%d): origMode=%lu finalMode=%lu type=%lu fmt=%lu %lux%lux%lu mips=%lu usage=0x%lx",
              where, n,
              (unsigned long)origMode,
              (unsigned long)finalMode,
              (unsigned long)[desc textureType],
              (unsigned long)[desc pixelFormat],
              (unsigned long)[desc width],
              (unsigned long)[desc height],
              (unsigned long)[desc depth],
              (unsigned long)[desc mipmapLevelCount],
              (unsigned long)[desc usage]);
    }
}

static void ShimLogTextureCreation(MTLTextureDescriptor *desc, id<MTLTexture> tex, const char *where) {
    if (!desc) return;
    ShimRecordTexMetric(desc, tex);
    static int sLoggedCount = 0;
    static NSMutableSet *sSeenFormats = nil;
    if (!sSeenFormats) sSeenFormats = [NSMutableSet new];

    MTLPixelFormat fmt = desc.pixelFormat;
    NSNumber *fmtNum = @(fmt);
    BOOL isNewFormat = ![sSeenFormats containsObject:fmtNum];
    if (isNewFormat) [sSeenFormats addObject:fmtNum];

    // Log first 30 textures, plus any newly encountered format, plus any failed creations
    if (sLoggedCount < 30 || isNewFormat || tex == nil) {
        sLoggedCount++;
        NSLog(@"SHIM TEX [%s] fmt=%lu %lux%lux%lu mips=%lu usage=0x%lx mode=%lu -> %@",
              where,
              (unsigned long)fmt,
              (unsigned long)desc.width,
              (unsigned long)desc.height,
              (unsigned long)desc.depth,
              (unsigned long)desc.mipmapLevelCount,
              (unsigned long)desc.usage,
              (unsigned long)desc.storageMode,
              tex ? [NSString stringWithFormat:@"OK(%p)", tex] : @"FAILED(nil)");
    }
}

static BOOL ShimFormatNeedsPixelFormatView(MTLPixelFormat fmt) {
    // Verified via SHIM TEXVIEW histogram across test55-test69:
    // ONLY R8(10/11), BC3(134/135), and Depth32Float_Stencil8(260->261) are ever viewed
    // with a different pixel format! Never add PixelFormatView to RGBA8/BGRA8 render targets,
    // BC1, BC7, RG8, or TextureBuffers — doing so disables Apple Silicon AGX lossless compression!
    switch (fmt) {
        case MTLPixelFormatR8Unorm:
        case MTLPixelFormatR8Unorm_sRGB:
        case 134: case 135: // BC3
        case 260:           // Depth32Float_Stencil8 -> X32_Stencil8
            return YES;
        default:
            return NO;
    }
}

static void ShimSanitizeTexDesc(MTLTextureDescriptor *desc, const char *where) {
    if (!desc) return;
    if ([desc storageMode] == 1) { // MTLStorageModeManaged
        ShimLogTexManagedFix(desc, where, 1, MTLStorageModeShared);
        [desc setStorageMode:MTLStorageModeShared];
    }
    NSUInteger opts = [desc resourceOptions];
    if ((opts & MTLResourceStorageModeMask) == kManagedOption) {
        [desc setResourceOptions:(opts & ~MTLResourceStorageModeMask) | MTLStorageModeShared];
    }
    if (desc.storageMode != MTLStorageModeMemoryless &&
        desc.textureType != MTLTextureTypeTextureBuffer &&
        (desc.usage & MTLTextureUsageShaderRead) &&
        !(desc.usage & MTLTextureUsageRenderTarget) &&
        ShimFormatNeedsPixelFormatView(desc.pixelFormat)) {
        desc.usage |= MTLTextureUsagePixelFormatView;
    } else if (desc.pixelFormat == 260 &&
               desc.storageMode != MTLStorageModeMemoryless &&
               (desc.usage & MTLTextureUsageShaderRead)) {
        // Depth32Float_Stencil8 render target needs PixelFormatView for X32_Stencil8 view (2881 hits in test69)
        desc.usage |= MTLTextureUsagePixelFormatView;
    }
}

static IMP gTexSetMode, gTexSetOpts, gHeapSetMode, gHeapSetOpts;
static IMP gDevHeapTexSizeAlign, gDevNewTex, gDevNewTexIOSurface, gDevNewHeap;
static IMP gHeapNewBuf, gHeapNewBufOffset, gHeapNewTex, gHeapNewTexOffset;
static IMP gTexValidateWithDevice;

static IMP gBufLen, gBufBytes, gBufNoCopy, gHeapBufSizeAlign, gBufNewTexOffsetBPR;
static id ShimNewTexOffsetBPR(id self, SEL _cmd, MTLTextureDescriptor *desc, NSUInteger offset, NSUInteger bpr) {
    ShimSanitizeTexDesc(desc, "buf newTextureWithDescriptor:offset:bytesPerRow:");
    if (gDiagEnabled) {
        id<MTLBuffer> buf = (id<MTLBuffer>)self;
        NSUInteger align = [buf.device minimumLinearTextureAlignmentForPixelFormat:desc.pixelFormat];
        if (align == 0) align = 16;
        static atomic_int sAlignWarn;
        if ((offset % align) != 0 || (bpr % align) != 0 || (offset + bpr * desc.height) > buf.length) {
            int n = atomic_fetch_add(&sAlignWarn, 1);
            if (n < 20) {
                NSLog(@"SHIM TEX [buf_bpr] ALIGN/BOUNDS ISSUE #%d: fmt=%lu %lux%lu off=%lu bpr=%lu align=%lu bufLen=%lu",
                      n, (unsigned long)desc.pixelFormat, (unsigned long)desc.width, (unsigned long)desc.height,
                      (unsigned long)offset, (unsigned long)bpr, (unsigned long)align, (unsigned long)buf.length);
            }
        }
    }
    if (desc.textureType == MTLTextureType2D) {
        desc.allowGPUOptimizedContents = NO;
    }
    id tex = ((id (*)(id, SEL, MTLTextureDescriptor *, NSUInteger, NSUInteger))gBufNewTexOffsetBPR)(self, _cmd, desc, offset, bpr);
    if (tex) atomic_fetch_add(&gBufBprOk, 1); else atomic_fetch_add(&gBufBprFail, 1);
    if (gDiagEnabled) {
        ShimRecordTexMetric(desc, tex);
        static int sBprLog;
        if (!tex || sBprLog < 10) {
            id<MTLBuffer> buf = (id<MTLBuffer>)self;
            sBprLog++;
            NSLog(@"SHIM TEX [buf_bpr] %@ type=%lu fmt=%lu %lux%lu offset=%lu bpr=%lu bufLen=%lu bufMode=%lu descMode=%lu usage=0x%lx",
                  tex ? @"OK" : @"FAILED(nil)",
                  (unsigned long)desc.textureType, (unsigned long)desc.pixelFormat,
                  (unsigned long)desc.width, (unsigned long)desc.height,
                  (unsigned long)offset, (unsigned long)bpr,
                  (unsigned long)buf.length, (unsigned long)buf.storageMode,
                  (unsigned long)desc.storageMode, (unsigned long)desc.usage);
        }
    }
    return tex;
}

// MARK: Rockstar-grade 1-frame GPU Pass Profiler helpers (globals declared above)
static NSString *ShimProfLookupPSO(id pso) {
    if (!pso || !gPsoNameMap) return @"?";
    @synchronized (gPsoNameMap) {
        return [gPsoNameMap objectForKey:pso] ?: @"?";
    }
}
static void ShimProfFlushPass(const char *kind) {
    if (atomic_load(&gProfState) != 1) return;
    int idx = atomic_fetch_add(&gProfPassIdx, 1);
    uint64_t dr = atomic_exchange(&gProfActiveDraws, 0);
    uint64_t ix = atomic_exchange(&gProfActiveIndices, 0);
    uint64_t ins = atomic_exchange(&gProfActiveInst, 0);
    uint64_t vr = atomic_exchange(&gProfActiveVerts, 0);
    uint64_t dp = atomic_exchange(&gProfActiveDispatches, 0);
    if (dr == 0 && dp == 0) return;
    if (idx < 120) {
        NSMutableString *top = [NSMutableString new];
        NSDictionary *snap = nil;
        @synchronized (NSNull.null) {
            snap = strcmp(kind, "COMP") == 0 ? [gProfCurComputeShaders copy] : [gProfCurPassShaders copy];
            if (strcmp(kind, "COMP") == 0) [gProfCurComputeShaders removeAllObjects];
            else [gProfCurPassShaders removeAllObjects];
        }
        NSArray *sorted = [[snap allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            return [snap[b] compare:snap[a]];
        }];
        for (NSUInteger i = 0; i < MIN(3, sorted.count); i++) {
            [top appendFormat:@"%@(%@) ", sorted[i], snap[sorted[i]]];
        }
        if (strcmp(kind, "COMP") == 0) {
            NSLog(@"SHIM PROF [%02d COMP] disp=%llu shaders=[%@]", idx, dp, top);
        } else {
            NSLog(@"SHIM PROF [%02d REND] %@ dr=%llu inst=%llu idx=%lluK vtx=%lluK top=[%@]",
                  idx, gProfActiveDesc ?: @"?", dr, ins, ix / 1000, vr / 1000, top);
        }
    }
}

static IMP gRE_DrawPrim, gRE_DrawPrimInst, gRE_DrawPrimInstBase, gRE_DrawPrimIndir;
static IMP gRE_DrawIdx, gRE_DrawIdxInst, gRE_DrawIdxInstBase, gRE_DrawIdxIndir;
static IMP gCE_DispatchTG, gCE_DispatchThr;

static void ShimRE_DrawPrim(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger s, NSUInteger c) {
    atomic_fetch_add(&gDrawPrim, 1);
    if (atomic_load(&gProfState) == 1) {
        atomic_fetch_add(&gProfActiveDraws, 1);
        atomic_fetch_add(&gProfActiveVerts, c);
        atomic_fetch_add(&gProfTotalDraws, 1);
        @synchronized (NSNull.null) { gProfCurPassShaders[gProfCurFrag] = @(gProfCurPassShaders[gProfCurFrag].intValue + 1); }
    }
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, NSUInteger))gRE_DrawPrim)(self, _cmd, t, s, c);
}
static void ShimRE_DrawPrimInst(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger s, NSUInteger c, NSUInteger ic) {
    atomic_fetch_add(&gDrawPrim, 1);
    if (ic > 1) atomic_fetch_add(&gDrawIdxInst, 1);
    if (atomic_load(&gProfState) == 1) {
        atomic_fetch_add(&gProfActiveDraws, 1);
        atomic_fetch_add(&gProfActiveInst, ic);
        atomic_fetch_add(&gProfActiveVerts, c * ic);
        atomic_fetch_add(&gProfTotalDraws, 1);
        @synchronized (NSNull.null) { gProfCurPassShaders[gProfCurFrag] = @(gProfCurPassShaders[gProfCurFrag].intValue + 1); }
    }
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, NSUInteger, NSUInteger))gRE_DrawPrimInst)(self, _cmd, t, s, c, ic);
}
static void ShimRE_DrawPrimInstBase(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger s, NSUInteger c, NSUInteger ic, NSUInteger bi) {
    atomic_fetch_add(&gDrawPrim, 1);
    if (ic > 1) atomic_fetch_add(&gDrawIdxInst, 1);
    if (bi != 0) atomic_fetch_add(&gDrawIdxBaseV, 1);
    if (atomic_load(&gProfState) == 1) {
        atomic_fetch_add(&gProfActiveDraws, 1);
        atomic_fetch_add(&gProfActiveInst, ic);
        atomic_fetch_add(&gProfActiveVerts, c * ic);
        atomic_fetch_add(&gProfTotalDraws, 1);
        @synchronized (NSNull.null) { gProfCurPassShaders[gProfCurFrag] = @(gProfCurPassShaders[gProfCurFrag].intValue + 1); }
    }
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, NSUInteger, NSUInteger, NSUInteger))gRE_DrawPrimInstBase)(self, _cmd, t, s, c, ic, bi);
}
static void ShimRE_DrawPrimIndir(id self, SEL _cmd, MTLPrimitiveType t, id<MTLBuffer> b, NSUInteger o) {
    atomic_fetch_add(&gDrawIndir, 1);
    if (atomic_load(&gProfState) == 1) {
        atomic_fetch_add(&gProfActiveDraws, 1);
        atomic_fetch_add(&gProfTotalDraws, 1);
    }
    ((void (*)(id, SEL, MTLPrimitiveType, id, NSUInteger))gRE_DrawPrimIndir)(self, _cmd, t, b, o);
}
static void ShimRE_DrawIdx(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger ic, MTLIndexType it, id<MTLBuffer> ib, NSUInteger io) {
    atomic_fetch_add(&gDrawIdx, 1);
    if (atomic_load(&gProfState) == 1) {
        atomic_fetch_add(&gProfActiveDraws, 1);
        atomic_fetch_add(&gProfActiveIndices, ic);
        atomic_fetch_add(&gProfTotalDraws, 1);
        atomic_fetch_add(&gProfTotalIndices, ic);
        @synchronized (NSNull.null) { gProfCurPassShaders[gProfCurFrag] = @(gProfCurPassShaders[gProfCurFrag].intValue + 1); }
    }
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, MTLIndexType, id, NSUInteger))gRE_DrawIdx)(self, _cmd, t, ic, it, ib, io);
}
static void ShimRE_DrawIdxInst(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger ic, MTLIndexType it, id<MTLBuffer> ib, NSUInteger io, NSUInteger inst) {
    atomic_fetch_add(&gDrawIdx, 1);
    if (inst > 1) atomic_fetch_add(&gDrawIdxInst, 1);
    if (atomic_load(&gProfState) == 1) {
        atomic_fetch_add(&gProfActiveDraws, 1);
        atomic_fetch_add(&gProfActiveInst, inst);
        atomic_fetch_add(&gProfActiveIndices, ic * inst);
        atomic_fetch_add(&gProfTotalDraws, 1);
        atomic_fetch_add(&gProfTotalIndices, ic * inst);
        @synchronized (NSNull.null) { gProfCurPassShaders[gProfCurFrag] = @(gProfCurPassShaders[gProfCurFrag].intValue + 1); }
    }
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, MTLIndexType, id, NSUInteger, NSUInteger))gRE_DrawIdxInst)(self, _cmd, t, ic, it, ib, io, inst);
}
static void ShimRE_DrawIdxInstBase(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger ic, MTLIndexType it, id<MTLBuffer> ib, NSUInteger io, NSUInteger inst, NSInteger bv, NSUInteger bi) {
    atomic_fetch_add(&gDrawIdx, 1);
    if (inst > 1) atomic_fetch_add(&gDrawIdxInst, 1);
    if (bv != 0 || bi != 0) atomic_fetch_add(&gDrawIdxBaseV, 1);
    if (atomic_load(&gProfState) == 1) {
        atomic_fetch_add(&gProfActiveDraws, 1);
        atomic_fetch_add(&gProfActiveInst, inst);
        atomic_fetch_add(&gProfActiveIndices, ic * inst);
        atomic_fetch_add(&gProfTotalDraws, 1);
        atomic_fetch_add(&gProfTotalIndices, ic * inst);
        @synchronized (NSNull.null) { gProfCurPassShaders[gProfCurFrag] = @(gProfCurPassShaders[gProfCurFrag].intValue + 1); }
    }
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, MTLIndexType, id, NSUInteger, NSUInteger, NSInteger, NSUInteger))gRE_DrawIdxInstBase)(self, _cmd, t, ic, it, ib, io, inst, bv, bi);
}
static void ShimRE_DrawIdxIndir(id self, SEL _cmd, MTLPrimitiveType t, MTLIndexType it, id<MTLBuffer> ib, NSUInteger io, id<MTLBuffer> ind, NSUInteger indo) {
    atomic_fetch_add(&gDrawIndir, 1);
    if (atomic_load(&gProfState) == 1) {
        atomic_fetch_add(&gProfActiveDraws, 1);
        atomic_fetch_add(&gProfTotalDraws, 1);
    }
    ((void (*)(id, SEL, MTLPrimitiveType, MTLIndexType, id, NSUInteger, id, NSUInteger))gRE_DrawIdxIndir)(self, _cmd, t, it, ib, io, ind, indo);
}
static __thread BOOL gTlsInMetalFXEncode = NO;
static __thread BOOL gTlsInFgCommit = NO;
static atomic_bool gMfxActive = false;

static BOOL ShimTrySanitizeFullScreenHDRDispatch(id<MTLComputeCommandEncoder> enc, NSUInteger totalW, NSUInteger totalH, NSUInteger depth, BOOL isTG, MTLSize g, MTLSize t) {
    // Once native Apple MetalFX Temporal (_MFXTemporalScalingEffectV4) is active, UE4 TemporalAA is replaced;
    // never intercept MetalFX's own multi-thread neural pyramid dispatches (which caused scratch texture thrashing in test83)!
    if (gTlsInMetalFXEncode || atomic_load(&gMfxActive)) return NO;
    if (depth != 1 || totalW < 800 || totalH < 400 || !gNanSanitizePrePSO || !gNanSanitizePostPSO || !gNanCopyPSO) return NO;
    if (gTlsCE.enc != enc || !gTlsCE.pso) return NO;
    uint64_t masks = ShimLookupCpsMasks(gTlsCE.pso);
    if (masks == 0) return NO;
    uint32_t roMask = (uint32_t)(masks & 0xffffu);
    uint32_t woMask = (uint32_t)((masks >> 32) & 0xffffu);

    // Verify at least one full-screen HDR float (RG11B10Float=92 or RGBA16Float=115) output AND input
    int outSlots[4], outCount = 0;
    for (int s = 0; s < 16 && outCount < 4; s++) {
        if (!(woMask & (1u << s))) continue;
        id<MTLTexture> tx = gTlsCE.tex[s];
        if (!tx || tx.textureType != MTLTextureType2D) continue;
        MTLPixelFormat pf = tx.pixelFormat;
        if ((pf == 92 || pf == 115) && tx.width >= 800 && tx.height >= 400) {
            outSlots[outCount++] = s;
        }
    }
    if (outCount == 0) return NO;

    int inSlots[6], inCount = 0;
    for (int s = 0; s < 16 && inCount < 6; s++) {
        if (!(roMask & (1u << s))) continue;
        id<MTLTexture> tx = gTlsCE.tex[s];
        if (!tx || tx.textureType != MTLTextureType2D) continue;
        MTLPixelFormat pf = tx.pixelFormat;
        if ((pf == 92 || pf == 115) && tx.width >= 600 && tx.height >= 300) {
            inSlots[inCount++] = s;
        }
    }
    if (inCount == 0) return NO;

    id origPSO = gTlsCE.pso;
    id<MTLTexture> origTex[16];
    id<MTLTexture> effTex[16];
    for (int i = 0; i < 16; i++) { origTex[i] = gTlsCE.tex[i]; effTex[i] = gTlsCE.tex[i]; }

    void (*setPSO)(id, SEL, id) = (void (*)(id, SEL, id))gOrigCE_SetPSO;
    void (*setTex)(id, SEL, id, NSUInteger) = (void (*)(id, SEL, id, NSUInteger))gOrigCE_SetTex;
    void (*dispTG)(id, SEL, MTLSize, MTLSize) = (void (*)(id, SEL, MTLSize, MTLSize))gCE_DispatchTG;

    // test78 proved preNaNs == 0 across 2,354 frames: SceneColor & TAAHistory_Prev are finite going INTO TemporalAA,
    // and 100% of the 8x8 black blocks are NaN->0.0 zeroed tiles produced INSIDE TemporalAA (zeroBlocksHealed=523,291)!
    // Skip pre-TAA copy passes completely (saving 2 full-screen dispatches + 15 MB/frame) and heal post-TAA directly from SceneColor!
    id<MTLTexture> lastRT = gLastRenderedHDRColorTex;
    int sceneSlot = -1;
    for (int k = 0; k < inCount; k++) {
        int slot = inSlots[k];
        id<MTLTexture> src = origTex[slot];
        if (lastRT && (src == lastRT || src.parentTexture == lastRT)) { sceneSlot = slot; break; }
    }
    if (sceneSlot < 0) {
        for (int k = 0; k < inCount; k++) {
            if (origTex[inSlots[k]].pixelFormat == 92) { sceneSlot = inSlots[k]; break; }
        }
        if (sceneSlot < 0) sceneSlot = inSlots[0];
    }
    id<MTLTexture> cleanSceneTex = origTex[sceneSlot];

    // 1. Run UE4's TemporalAA / TAAU directly on original bound textures
    if (isTG) {
        dispTG(enc, @selector(dispatchThreadgroups:threadsPerThreadgroup:), g, t);
    } else {
        ((void (*)(id, SEL, MTLSize, MTLSize))gCE_DispatchThr)(enc, @selector(dispatchThreads:threadsPerThreadgroup:), g, t);
    }
    [enc memoryBarrierWithScope:MTLBarrierScopeTextures];

    // 2. Post-TAA: heal both raw NaN/Inf AND NaN->0.0 black 8x8 tiles directly from SceneColor!
    if (gNanCountBuf) [enc setBuffer:gNanCountBuf offset:0 atIndex:30];
    MTLSize tg16 = MTLSizeMake(16, 16, 1);
    uint32_t vpW = atomic_load(&gLastHDRViewportW);
    uint32_t vpH = atomic_load(&gLastHDRViewportH);
    float uvScaleX = 1.0f, uvScaleY = 1.0f;
    if (cleanSceneTex && vpW >= 400 && vpW <= cleanSceneTex.width && vpH >= 200 && vpH <= cleanSceneTex.height) {
        uvScaleX = (float)vpW / (float)cleanSceneTex.width;
        uvScaleY = (float)vpH / (float)cleanSceneTex.height;
    }
    float postParams[4] = { uvScaleX, uvScaleY, 0.0f, 0.0f };
    [enc setBytes:postParams length:sizeof(postParams) atIndex:29];

    int postSanCount = 0;
    for (int k = 0; k < outCount && cleanSceneTex != nil; k++) {
        int slot = outSlots[k];
        id<MTLTexture> outTex = origTex[slot];
        if (!(outTex.usage & MTLTextureUsageShaderRead) || !(outTex.usage & MTLTextureUsageShaderWrite)) continue;
        id<MTLTexture> cleanOut = ShimAcquireNanScratch(outTex.device, outTex.pixelFormat, outTex.width, outTex.height, 4);
        if (!cleanOut) continue;
        MTLSize grid = MTLSizeMake((outTex.width + 15) / 16, (outTex.height + 15) / 16, 1);
        setPSO(enc, @selector(setComputePipelineState:), gNanSanitizePostPSO);
        setTex(enc, @selector(setTexture:atIndex:), outTex, 0);
        setTex(enc, @selector(setTexture:atIndex:), cleanOut, 1);
        setTex(enc, @selector(setTexture:atIndex:), cleanSceneTex, 2);
        dispTG(enc, @selector(dispatchThreadgroups:threadsPerThreadgroup:), grid, tg16);
        [enc memoryBarrierWithScope:MTLBarrierScopeTextures];

        setPSO(enc, @selector(setComputePipelineState:), gNanCopyPSO);
        setTex(enc, @selector(setTexture:atIndex:), cleanOut, 0);
        setTex(enc, @selector(setTexture:atIndex:), outTex, 1);
        dispTG(enc, @selector(dispatchThreadgroups:threadsPerThreadgroup:), grid, tg16);
        [enc memoryBarrierWithScope:MTLBarrierScopeTextures];
        postSanCount++;
    }

    // 4. Restore encoder state cleanly
    setPSO(enc, @selector(setComputePipelineState:), origPSO);
    for (int i = 0; i < 16; i++) {
        if (i == 0 || i == 1 || i == 2 || effTex[i] != origTex[i]) {
            setTex(enc, @selector(setTexture:atIndex:), origTex[i], (NSUInteger)i);
        }
    }
    uint64_t passNum = atomic_fetch_add(&gNanTaaPasses, 1) + 1;
    if (passNum <= 6) {
        NSLog(@"SHIM NAN TAA sanitized #%llu: grid=%lux%lu ro=0x%x wo=0x%x sceneSlot=%d(matchRT=%d) uvScale=(%.3f,%.3f) inCleaned=%d outCleaned=%d",
              passNum, (unsigned long)totalW, (unsigned long)totalH, roMask, woMask,
              sceneSlot, (lastRT && (origTex[sceneSlot] == lastRT || origTex[sceneSlot].parentTexture == lastRT)) ? 1 : 0,
              uvScaleX, uvScaleY, inCount, postSanCount);
    }
    return YES;
}

static void ShimCE_DispatchTG(id self, SEL _cmd, MTLSize g, MTLSize t) {
    if (gDiagEnabled) atomic_fetch_add(&gDispatchTG, 1);
    if (atomic_load(&gProfState) == 1) {
        atomic_fetch_add(&gProfActiveDispatches, 1);
        atomic_fetch_add(&gProfTotalDispatches, 1);
        NSString *k = [NSString stringWithFormat:@"%@[%lux%lux%lu]", gProfCurComp, (unsigned long)g.width, (unsigned long)g.height, (unsigned long)g.depth];
        @synchronized (NSNull.null) { gProfCurComputeShaders[k] = @(gProfCurComputeShaders[k].intValue + 1); }
    }
    if (ShimTrySanitizeFullScreenHDRDispatch((id<MTLComputeCommandEncoder>)self, g.width * t.width, g.height * t.height, g.depth, YES, g, t)) {
        return;
    }
    ((void (*)(id, SEL, MTLSize, MTLSize))gCE_DispatchTG)(self, _cmd, g, t);
}
static void ShimCE_DispatchThr(id self, SEL _cmd, MTLSize g, MTLSize t) {
    if (gDiagEnabled) atomic_fetch_add(&gDispatchThr, 1);
    if (atomic_load(&gProfState) == 1) {
        atomic_fetch_add(&gProfActiveDispatches, 1);
        atomic_fetch_add(&gProfTotalDispatches, 1);
        NSString *k = [NSString stringWithFormat:@"%@[%lux%lux%lu]", gProfCurComp, (unsigned long)g.width, (unsigned long)g.height, (unsigned long)g.depth];
        @synchronized (NSNull.null) { gProfCurComputeShaders[k] = @(gProfCurComputeShaders[k].intValue + 1); }
    }
    if (ShimTrySanitizeFullScreenHDRDispatch((id<MTLComputeCommandEncoder>)self, g.width, g.height, g.depth, NO, g, t)) {
        return;
    }
    ((void (*)(id, SEL, MTLSize, MTLSize))gCE_DispatchThr)(self, _cmd, g, t);
}
static id ShimBufLen(id self, SEL _cmd, NSUInteger len, NSUInteger opts) {
    id b = ((id (*)(id, SEL, NSUInteger, NSUInteger))gBufLen)(self, _cmd, len, ShimFixOptions(opts, "newBufferWithLength"));
    if (b) atomic_fetch_add(&gBufOk, 1); else atomic_fetch_add(&gBufFail, 1);
    return b;
}
static id ShimBufBytes(id self, SEL _cmd, const void *p, NSUInteger len, NSUInteger opts) {
    id b = ((id (*)(id, SEL, const void *, NSUInteger, NSUInteger))gBufBytes)(self, _cmd, p, len, ShimFixOptions(opts, "newBufferWithBytes"));
    if (b) atomic_fetch_add(&gBufOk, 1); else atomic_fetch_add(&gBufFail, 1);
    return b;
}
static id ShimBufNoCopy(id self, SEL _cmd, void *p, NSUInteger len, NSUInteger opts, id dealloc) {
    id b = ((id (*)(id, SEL, void *, NSUInteger, NSUInteger, id))gBufNoCopy)(self, _cmd, p, len, ShimFixOptions(opts, "newBufferWithBytesNoCopy"), dealloc);
    if (b) atomic_fetch_add(&gBufOk, 1); else atomic_fetch_add(&gBufFail, 1);
    return b;
}
static MTLSizeAndAlign ShimHeapBufSizeAlign(id self, SEL _cmd, NSUInteger len, NSUInteger opts) {
    return ((MTLSizeAndAlign (*)(id, SEL, NSUInteger, NSUInteger))gHeapBufSizeAlign)(
        self, _cmd, len, ShimFixOptions(opts, "heapBufferSizeAndAlign"));
}
static void ShimTexSetMode(id self, SEL _cmd, NSUInteger mode) {
    if (mode == 1) {
        ShimLogTexManagedFix((MTLTextureDescriptor *)self, "setStorageMode", mode, MTLStorageModeShared);
        mode = MTLStorageModeShared;
    }
    ((void (*)(id, SEL, NSUInteger))gTexSetMode)(self, _cmd, mode);
}
static void ShimTexSetOpts(id self, SEL _cmd, NSUInteger opts) {
    if ((opts & MTLResourceStorageModeMask) == kManagedOption) {
        ShimLogTexManagedFix((MTLTextureDescriptor *)self, "setResourceOptions", 1, MTLStorageModeShared);
        opts = (opts & ~MTLResourceStorageModeMask) | MTLResourceStorageModeShared;
    }
    ((void (*)(id, SEL, NSUInteger))gTexSetOpts)(self, _cmd, opts);
}
static MTLSizeAndAlign ShimDevHeapTexSizeAlign(id self, SEL _cmd, MTLTextureDescriptor *desc) {
    ShimSanitizeTexDesc(desc, "heapTextureSizeAndAlignWithDescriptor");
    return ((MTLSizeAndAlign (*)(id, SEL, MTLTextureDescriptor *))gDevHeapTexSizeAlign)(self, _cmd, desc);
}
static id ShimDevNewTex(id self, SEL _cmd, MTLTextureDescriptor *desc) {
    ShimSanitizeTexDesc(desc, "newTextureWithDescriptor");
    id tex = ((id (*)(id, SEL, MTLTextureDescriptor *))gDevNewTex)(self, _cmd, desc);
    ShimLogTextureCreation(desc, tex, "device");
    return tex;
}
static id ShimDevNewTexIOSurface(id self, SEL _cmd, MTLTextureDescriptor *desc, IOSurfaceRef surf, NSUInteger plane) {
    ShimSanitizeTexDesc(desc, "newTextureWithDescriptor:iosurface:plane:");
    id tex = ((id (*)(id, SEL, MTLTextureDescriptor *, IOSurfaceRef, NSUInteger))gDevNewTexIOSurface)(self, _cmd, desc, surf, plane);
    ShimLogTextureCreation(desc, tex, "iosurface");
    return tex;
}
static void ShimHeapSetMode(id self, SEL _cmd, NSUInteger mode) {
    if (mode == 1) { ShimFixOptions(kManagedOption, "heap setStorageMode"); mode = MTLStorageModeShared; }
    ((void (*)(id, SEL, NSUInteger))gHeapSetMode)(self, _cmd, mode);
}
static void ShimHeapSetOpts(id self, SEL _cmd, NSUInteger opts) {
    ((void (*)(id, SEL, NSUInteger))gHeapSetOpts)(self, _cmd, ShimFixOptions(opts, "heap setResourceOptions"));
}
static id ShimDevNewHeap(id self, SEL _cmd, MTLHeapDescriptor *desc) {
    if (desc && [desc storageMode] == 1) {
        ShimFixOptions(kManagedOption, "newHeapWithDescriptor");
        [desc setStorageMode:MTLStorageModeShared];
    }
    return ((id (*)(id, SEL, MTLHeapDescriptor *))gDevNewHeap)(self, _cmd, desc);
}
static id ShimHeapNewBuf(id self, SEL _cmd, NSUInteger len, NSUInteger opts) {
    return ((id (*)(id, SEL, NSUInteger, NSUInteger))gHeapNewBuf)(self, _cmd, len, ShimFixOptions(opts, "heap newBufferWithLength"));
}
static id ShimHeapNewBufOffset(id self, SEL _cmd, NSUInteger len, NSUInteger opts, NSUInteger offset) {
    return ((id (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger))gHeapNewBufOffset)(self, _cmd, len, ShimFixOptions(opts, "heap newBufferWithLength:options:offset:"), offset);
}
static id ShimHeapNewTex(id self, SEL _cmd, MTLTextureDescriptor *desc) {
    ShimSanitizeTexDesc(desc, "heap newTextureWithDescriptor");
    id tex = ((id (*)(id, SEL, MTLTextureDescriptor *))gHeapNewTex)(self, _cmd, desc);
    ShimLogTextureCreation(desc, tex, "heap");
    return tex;
}
static id ShimHeapNewTexOffset(id self, SEL _cmd, MTLTextureDescriptor *desc, NSUInteger offset) {
    ShimSanitizeTexDesc(desc, "heap newTextureWithDescriptor:offset:");
    id tex = ((id (*)(id, SEL, MTLTextureDescriptor *, NSUInteger))gHeapNewTexOffset)(self, _cmd, desc, offset);
    ShimLogTextureCreation(desc, tex, "heap_offset");
    return tex;
}

static BOOL ShimTexValidateWithDevice(id self, SEL _cmd, id device) {
    ShimSanitizeTexDesc((MTLTextureDescriptor *)self, "validateWithDevice");
    if (gTexValidateWithDevice) {
        return ((BOOL (*)(id, SEL, id))gTexValidateWithDevice)(self, _cmd, device);
    }
    return YES;
}

// Apple Silicon unified memory coherency: Shared storage mode is hardware-coherent between CPU and GPU,
// so macOS Managed-mode explicit flush/sync calls (didModifyRange:, synchronizeResource:,
// synchronizeTexture:slice:level:) are safe no-ops on iOS.
static void ShimBufDidModifyRange(id self, SEL _cmd, NSRange range) {
    int n = atomic_fetch_add(&gManagedSyncNoOpCount, 1) + 1;
    if (n <= 5) NSLog(@"SHIM Metal no-op -[MTLBuffer didModifyRange:(%lu,%lu)] (#%d)", (unsigned long)range.location, (unsigned long)range.length, n);
}
static void ShimBlitSyncResource(id self, SEL _cmd, id resource) {
    int n = atomic_fetch_add(&gManagedSyncNoOpCount, 1) + 1;
    if (n <= 5) NSLog(@"SHIM Metal no-op -[MTLBlitCommandEncoder synchronizeResource:] (#%d)", n);
}
static void ShimBlitSyncTexture(id self, SEL _cmd, id texture, NSUInteger slice, NSUInteger level) {
    int n = atomic_fetch_add(&gManagedSyncNoOpCount, 1) + 1;
    if (n <= 5) NSLog(@"SHIM Metal no-op -[MTLBlitCommandEncoder synchronizeTexture:slice:%lu level:%lu] (#%d)", (unsigned long)slice, (unsigned long)level, n);
}

static IMP Swap(Class c, SEL s, IMP imp) {
    Method m = class_getInstanceMethod(c, s);
    return m ? method_setImplementation(m, imp) : NULL;
}

// ============================================================================
// MARK: Apple A19 Pro MetalFX Temporal Super-Resolution + Hardware Frame Generation
// ============================================================================
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability-new"

extern id<CAMetalDrawable> ShimAcquireFgInterpDrawable(CAMetalLayer *layer);

static atomic_bool gShimFrameGenEnabled = false;
static BOOL gFgDeviceSupported = NO;
static os_unfair_lock gFgLock = OS_UNFAIR_LOCK_INIT;
static IMP gOrigMFXNewTemporal = NULL;
static IMP gOrigMFXTemporalEncode = NULL;
static atomic_int gFgInFlightCBs = 0;
static atomic_int gFgPacerInFlight = 0;
static _Atomic uint64_t gMfxEncodeCount = 0;
static _Atomic uint64_t gFgInterpCount = 0;
static _Atomic uint64_t gFgPresentSeq = 0;

// Per-frame state captured from FMFXTemporalUpscaler + FMetalViewport::Present BackBuffer->Drawable blit
static __unsafe_unretained CAMetalLayer *gFgActiveLayer = nil;
static id<CAMetalDrawable> gFgActiveDrawable = nil;
static __unsafe_unretained id<MTLTexture> gFgActiveDrawableTex = nil;
static __unsafe_unretained id<MTLCommandBuffer> gFgActiveDrawableCB = nil;
static __unsafe_unretained id<MTLTexture> gFgPresentBackBufferTex = nil;
static __unsafe_unretained id<MTLTexture> gFgLastTonemapRT = nil;
static BOOL gFgSawTonemapPass = NO;
static BOOL gFgCapturedPreUI = NO;
static NSMapTable<id, id> *gBlitToCBMap = nil;
static os_unfair_lock gBlitMapLock = OS_UNFAIR_LOCK_INIT;
static NSMapTable<id, NSNumber *> *gCBHasPassMap = nil;
static os_unfair_lock gCBPassLock = OS_UNFAIR_LOCK_INIT;
// Strong refs (cleared on each frame boundary) so drawable/tonemap textures can never dangle!
static id<MTLTexture> gFgActiveDrawableTexStrong = nil;
static id<MTLTexture> gFgPresentBackBufferTexStrong = nil;
static id<MTLTexture> gFgLastTonemapRTStrong = nil;

static void ShimMarkCBHasRenderPass(id cb) {
    if (!cb) return;
    os_unfair_lock_lock(&gCBPassLock);
    if (!gCBHasPassMap) gCBHasPassMap = [NSMapTable weakToStrongObjectsMapTable];
    [gCBHasPassMap setObject:@YES forKey:cb];
    os_unfair_lock_unlock(&gCBPassLock);
}

static BOOL ShimCBHasRenderPass(id cb) {
    if (!cb) return NO;
    os_unfair_lock_lock(&gCBPassLock);
    BOOL has = gCBHasPassMap && [gCBHasPassMap objectForKey:cb] != nil;
    os_unfair_lock_unlock(&gCBPassLock);
    return has;
}

static id<MTLTexture> gFgDepthSnapTex[3];
static id<MTLTexture> gFgDepth252Tex[3];
static id<MTLRenderPipelineState> gFgDepthCopyRPS = nil;
static id<MTLTexture> gFgMotionSnapTex[3];
static int gFgSnapWriteSlot = 0;
static int gFgSnapReadSlot = 0;
static NSUInteger gFgInW = 0, gFgInH = 0;
static float gFgJitterX = 0.0f, gFgJitterY = 0.0f;
static BOOL gFgReset = YES;
static BOOL gFgInputsValid = NO;

static id gFgInterpolator = nil;
static NSUInteger gFgCfgInW = 0, gFgCfgInH = 0, gFgCfgOutW = 0, gFgCfgOutH = 0;
static MTLPixelFormat gFgCfgColorFmt = MTLPixelFormatInvalid, gFgCfgMotionFmt = MTLPixelFormatInvalid;
static BOOL gFgUseDepth252View = NO;
static BOOL gFgInternalPrevColor = NO;
static BOOL gFgNeedHistoryReset = YES;
static id<MTLTexture> gFgCleanColorTex[3];
static id<MTLTexture> gFgRealHoldTex[3];
static int gFgColorSlot = 0;
static int gFgHoldSlot = 0;
static BOOL gFgHasPrevColor = NO;
static id<MTLTexture> gFgUiCompTex[3];
static id<MTLTexture> gFgOutputTex[3];
static int gFgOutSlot = 0;
static CFTimeInterval gFgLastCommitTime = 0;
static id<MTLCommandQueue> gFgPresentCmdQueue = nil;
static __weak id<MTLCommandQueue> gFgActiveQueue = nil;
static id<MTLEvent> gFgSyncEvent = nil;
static uint64_t gFgSyncEventVal = 0;
static dispatch_queue_t gFgPacerQueue = nil;

__attribute__((visibility("default"))) void ShimSetFrameGenEnabled(BOOL on) {
    atomic_store(&gShimFrameGenEnabled, on);
    atomic_fetch_add(&gFgPresentSeq, 1);
    os_unfair_lock_lock(&gFgLock);
    gFgHasPrevColor = NO;
    gFgInputsValid = NO;
    gFgActiveDrawable = nil;
    gFgActiveDrawableCB = nil;
    gFgActiveDrawableTex = nil;
    gFgActiveDrawableTexStrong = nil;
    gFgPresentBackBufferTex = nil;
    gFgPresentBackBufferTexStrong = nil;
    gFgLastTonemapRT = nil;
    gFgLastTonemapRTStrong = nil;
    gFgSawTonemapPass = NO;
    gFgCapturedPreUI = NO;
    gFgNeedHistoryReset = YES;
    gFgLastCommitTime = 0;
    os_unfair_lock_unlock(&gFgLock);
    NSLog(@"SHIM A19 MetalFX Frame Generation -> %@ (hwSupported=%d)", on ? @"ON" : @"OFF", gFgDeviceSupported);
}

__attribute__((visibility("default"))) BOOL ShimIsFrameGenEnabled(void) {
    return atomic_load(&gShimFrameGenEnabled) && gFgDeviceSupported;
}

static id<MTLTexture> ShimEnsurePrivateTex(id<MTLTexture> cur, id<MTLDevice> dev, MTLPixelFormat fmt, NSUInteger w, NSUInteger h, MTLTextureUsage usage) {
    if (cur && cur.pixelFormat == fmt && cur.width == w && cur.height == h && (cur.usage & usage) == usage) {
        return cur;
    }
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:w height:h mipmapped:NO];
    td.storageMode = MTLStorageModePrivate;
    td.usage = usage;
    return [dev newTextureWithDescriptor:td];
}

__attribute__((visibility("default"))) void ShimFgOnEngineNextDrawable(CAMetalLayer *layer, id<CAMetalDrawable> drawable) {
    if (!layer || !drawable) return;
    if (layer.maximumDrawableCount < 3) {
        layer.maximumDrawableCount = 3;
    }
    atomic_fetch_add(&gFgPresentSeq, 1);
    id<MTLTexture> dTex = drawable.texture;
    os_unfair_lock_lock(&gFgLock);
    gFgActiveLayer = layer;
    gFgActiveDrawable = drawable;
    gFgActiveDrawableTex = dTex;
    gFgActiveDrawableTexStrong = dTex;
    gFgActiveDrawableCB = nil;
    gFgPresentBackBufferTex = nil;
    gFgPresentBackBufferTexStrong = nil;
    gFgSawTonemapPass = NO;
    gFgCapturedPreUI = NO;
    os_unfair_lock_unlock(&gFgLock);
}

static void ShimFgNoteBackBufferRenderPass(id<MTLCommandBuffer> selfCB, MTLRenderPassDescriptor *rpd) {
    if (gTlsInFgCommit || gTlsInMetalFXEncode || !gFgDeviceSupported || !selfCB || !rpd || !atomic_load(&gShimFrameGenEnabled)) return;
    if (gFgActiveQueue && selfCB.commandQueue != gFgActiveQueue) return;
    double uptime = (gAppLaunchTime > 0) ? (CFAbsoluteTimeGetCurrent() - gAppLaunchTime) : 0.0;
    if (uptime < 20.0) return; // Never touch boot/splash/menu CBs!
    if (selfCB.status != MTLCommandBufferStatusNotEnqueued) return;
    id<MTLTexture> c0 = rpd.colorAttachments[0].texture;
    if (!c0 || c0.framebufferOnly || c0.pixelFormat != MTLPixelFormatBGRA8Unorm || c0.width < 1200 || c0.height < 500) return;
    // When rhi.Metal.SupportsIntermediateBackBuffer=0, UE4 renders ToneMapper and Slate UI directly onto
    // gFgActiveDrawableTex using storeAction=MTLStoreActionUnknown(4) (libMTLHud uses S1=Store -> skip HUD!).
    if (c0 == gFgActiveDrawableTexStrong && rpd.colorAttachments[0].storeAction != 4) return;
    MTLLoadAction la = rpd.colorAttachments[0].loadAction;
    os_unfair_lock_lock(&gFgLock);
    if (la != MTLLoadActionLoad) {
        gFgLastTonemapRT = c0;
        gFgLastTonemapRTStrong = c0;
        gFgSawTonemapPass = YES;
        gFgCapturedPreUI = NO;
    } else if (gFgSawTonemapPass && c0 == gFgLastTonemapRTStrong && !gFgCapturedPreUI) {
        id<MTLDevice> dev = [selfCB device];
        MTLTextureUsage cu = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
        gFgCleanColorTex[gFgColorSlot] = ShimEnsurePrivateTex(gFgCleanColorTex[gFgColorSlot], dev, c0.pixelFormat, c0.width, c0.height, cu);
        id<MTLTexture> dstClean = gFgCleanColorTex[gFgColorSlot];
        if (dstClean) {
            id<MTLBlitCommandEncoder> blit = gOrigCB_BCE
                ? ((id (*)(id, SEL))gOrigCB_BCE)(selfCB, @selector(blitCommandEncoder))
                : [selfCB blitCommandEncoder];
            if (blit) {
                [blit copyFromTexture:c0 sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                           sourceSize:MTLSizeMake(c0.width, c0.height, 1)
                            toTexture:dstClean destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
                [blit endEncoding];
                gFgCapturedPreUI = YES;
            }
        }
    }
    os_unfair_lock_unlock(&gFgLock);
}

static void ShimMFXTemporalEncode(id<MTLFXTemporalScaler> self, SEL _cmd, id<MTLCommandBuffer> cb) {
    @autoreleasepool {
    atomic_store(&gMfxActive, true);
    id<MTLTexture> colorTex = self.colorTexture;
    id<MTLTexture> depthTex = self.depthTexture;
    id<MTLTexture> motionTex = self.motionTexture;
    id<MTLTexture> outTex = self.outputTexture;
    NSUInteger inW = self.inputContentWidth > 0 ? self.inputContentWidth : self.inputWidth;
    NSUInteger inH = self.inputContentHeight > 0 ? self.inputContentHeight : self.inputHeight;
    float jitX = self.jitterOffsetX;
    float jitY = self.jitterOffsetY;
    BOOL rst = self.reset;

    gTlsInMetalFXEncode = YES;
    ((void (*)(id, SEL, id))gOrigMFXTemporalEncode)(self, _cmd, cb);
    gTlsInMetalFXEncode = NO;

    uint64_t n = atomic_fetch_add(&gMfxEncodeCount, 1) + 1;
    if (n <= 6) {
        NSLog(@"SHIM A19 MetalFX Temporal encode #%llu: in=%lux%lu (tex=%lux%lu fmt=%lu) -> out=%lux%lu (fmt=%lu) depthFmt=%lu motionFmt=%lu jit=(%.3f,%.3f) reset=%d",
              n, (unsigned long)inW, (unsigned long)inH,
              colorTex ? (unsigned long)colorTex.width : 0, colorTex ? (unsigned long)colorTex.height : 0,
              colorTex ? (unsigned long)colorTex.pixelFormat : 0,
              outTex ? (unsigned long)outTex.width : 0, outTex ? (unsigned long)outTex.height : 0,
              outTex ? (unsigned long)outTex.pixelFormat : 0,
              depthTex ? (unsigned long)depthTex.pixelFormat : 0,
              motionTex ? (unsigned long)motionTex.pixelFormat : 0,
              jitX, jitY, rst);
    }

    // test84 verified _MFXTemporalScalingEffectV4 (BRNetV3 Metal4FX) produces zero NaNs and zero 8x8 black tiles (zeroBlocksHealed=0 across 645 frames)!
    // Skip redundant post-MetalFX HDR compute dispatches to save ~1ms + 13.5MB/frame bandwidth.

    // Snapshot depth & decoded pixel-space velocity before UE4 FRDGBuilder aliases transient textures (only after boot!)
    if (cb && cb.commandQueue && !gFgActiveQueue) gFgActiveQueue = cb.commandQueue;
    double mfxUptime = (gAppLaunchTime > 0) ? (CFAbsoluteTimeGetCurrent() - gAppLaunchTime) : 0.0;
    if (mfxUptime >= 20.0 && gFgDeviceSupported && atomic_load(&gShimFrameGenEnabled) && cb && depthTex && motionTex && inW >= 320 && inH >= 180) {
        // Copy full aligned texture dimensions (avoids partial-subrect Depth32Float_Stencil8 blit hazards on AGX)
        // and triple-buffer snapshots so Frame N never overwrites textures still read by Frame N-1/N-2 on GPU.
        NSUInteger fullW = MIN(depthTex.width, motionTex.width);
        NSUInteger fullH = MIN(depthTex.height, motionTex.height);
        NSUInteger contentW = MIN(inW, fullW);
        NSUInteger contentH = MIN(inH, fullH);
        id<MTLDevice> dev = cb.device;
        os_unfair_lock_lock(&gFgLock);
        int ws = gFgSnapWriteSlot;
        MTLTextureUsage dUsage = MTLTextureUsageShaderRead;
        MTLTextureUsage mUsage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        gFgDepthSnapTex[ws] = ShimEnsurePrivateTex(gFgDepthSnapTex[ws], dev, depthTex.pixelFormat, fullW, fullH, dUsage);
        gFgMotionSnapTex[ws] = ShimEnsurePrivateTex(gFgMotionSnapTex[ws], dev, motionTex.pixelFormat, fullW, fullH, mUsage);
        id<MTLTexture> dstD = gFgDepthSnapTex[ws];
        id<MTLTexture> dstM = gFgMotionSnapTex[ws];
        if (dstD && dstM) {
            id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
            if (blit) {
                [blit copyFromTexture:depthTex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                           sourceSize:MTLSizeMake(fullW, fullH, 1) toTexture:dstD destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
                [blit copyFromTexture:motionTex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                           sourceSize:MTLSizeMake(fullW, fullH, 1) toTexture:dstM destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
                [blit endEncoding];
                gFgSnapReadSlot = ws;
                gFgSnapWriteSlot = (ws + 1) % 3;
                gFgInW = contentW;
                gFgInH = contentH;
                gFgJitterX = jitX;
                gFgJitterY = jitY;
                gFgReset = rst;
                gFgInputsValid = YES;
            }
        }
        os_unfair_lock_unlock(&gFgLock);
    }
    } // @autoreleasepool
}

static id ShimMFXNewTemporalScaler(MTLFXTemporalScalerDescriptor *self, SEL _cmd, id<MTLDevice> device) {
    // Fix Stray's FMFXTemporalUpscaler bug (0x100813ec8): it left autoExposureEnabled=NO without binding exposureTexture,
    // and left requiresSynchronousInitialization=NO (causing slow interim software fallback during background compile).
    self.autoExposureEnabled = YES;
    self.requiresSynchronousInitialization = YES;
    id<MTLFXTemporalScaler> scaler = ((id (*)(id, SEL, id))gOrigMFXNewTemporal)(self, _cmd, device);
    NSLog(@"SHIM A19 MetalFX newTemporalScalerWithDevice: in=%lux%lu -> out=%lux%lu fmt=(c:%lu d:%lu m:%lu o:%lu) autoExp=1 syncInit=1 -> %@",
          (unsigned long)self.inputWidth, (unsigned long)self.inputHeight,
          (unsigned long)self.outputWidth, (unsigned long)self.outputHeight,
          (unsigned long)self.colorTextureFormat, (unsigned long)self.depthTextureFormat,
          (unsigned long)self.motionTextureFormat, (unsigned long)self.outputTextureFormat,
          scaler);
    if (scaler) {
        atomic_store(&gMfxActive, true);
        static os_unfair_lock sHookLock = OS_UNFAIR_LOCK_INIT;
        os_unfair_lock_lock(&sHookLock);
        if (!gOrigMFXTemporalEncode) {
            Class scCls = object_getClass(scaler);
            Method em = class_getInstanceMethod(scCls, @selector(encodeToCommandBuffer:));
            if (em) {
                gOrigMFXTemporalEncode = method_setImplementation(em, (IMP)ShimMFXTemporalEncode);
                NSLog(@"SHIM A19 MetalFX hooked -[%@ encodeToCommandBuffer:] (orig=%p)", NSStringFromClass(scCls), gOrigMFXTemporalEncode);
            }
        }
        os_unfair_lock_unlock(&sHookLock);
    }
    return scaler;
}

static void ShimFgMaybeEncodeOnFinalCommit(id<MTLCommandBuffer> cb) {
    if (!gFgDeviceSupported || !cb) return;
    double uptime = (gAppLaunchTime > 0) ? (CFAbsoluteTimeGetCurrent() - gAppLaunchTime) : 0.0;
    if (gTlsInFgCommit || gTlsInMetalFXEncode || uptime < 20.0 || !atomic_load(&gShimFrameGenEnabled) || cb.status != MTLCommandBufferStatusNotEnqueued) return;
    gTlsInFgCommit = YES;
    @autoreleasepool {
    os_unfair_lock_lock(&gFgLock);
    if (cb != gFgActiveDrawableCB || !gFgActiveDrawable || !gFgActiveDrawableTexStrong || !gFgActiveLayer) {
        os_unfair_lock_unlock(&gFgLock);
        gTlsInFgCommit = NO;
        return;
    }
    CAMetalLayer *layer = gFgActiveLayer;
    id<MTLTexture> drawableTex = gFgActiveDrawableTexStrong;
    id<MTLTexture> srcFullTex = gFgPresentBackBufferTexStrong ?: drawableTex;
    BOOL capturedPreUI = gFgCapturedPreUI;
    BOOL inputsValid = gFgInputsValid;
    int snapSlot = gFgSnapReadSlot;
    id<MTLTexture> depthSnap = gFgDepthSnapTex[snapSlot];
    id<MTLTexture> motionSnap = gFgMotionSnapTex[snapSlot];
    NSUInteger inW = gFgInW, inH = gFgInH;
    float jitX = gFgJitterX, jitY = gFgJitterY;
    BOOL rst = gFgReset;

    gFgActiveDrawableCB = nil;
    gFgActiveDrawable = nil;
    gFgActiveDrawableTex = nil;
    gFgActiveDrawableTexStrong = nil;
    gFgPresentBackBufferTex = nil;
    gFgPresentBackBufferTexStrong = nil;
    gFgSawTonemapPass = NO;
    gFgCapturedPreUI = NO;
    gFgInputsValid = NO;

    if (!atomic_load(&gShimFrameGenEnabled) || !inputsValid || !depthSnap || !motionSnap ||
        srcFullTex.framebufferOnly || drawableTex.framebufferOnly ||
        drawableTex.width < 640 || drawableTex.height < 360) {
        if (!inputsValid) gFgHasPrevColor = NO;
        os_unfair_lock_unlock(&gFgLock);
        gTlsInFgCommit = NO;
        return;
    }

    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval dt = (gFgLastCommitTime > 0.0) ? (now - gFgLastCommitTime) : (1.0 / 60.0);
    gFgLastCommitTime = now;
    if (dt > 0.065) {
        gFgHasPrevColor = NO;
        gFgNeedHistoryReset = YES;
        os_unfair_lock_unlock(&gFgLock);
        gTlsInFgCommit = NO;
        return;
    }
    if (dt < 0.002) dt = 1.0 / 60.0;

    NSUInteger outW = drawableTex.width, outH = drawableTex.height;
    MTLPixelFormat colorFmt = drawableTex.pixelFormat;
    MTLPixelFormat motionFmt = motionSnap.pixelFormat;
    id<MTLDevice> dev = cb.device;

    if (!gFgPresentCmdQueue) gFgPresentCmdQueue = [dev newCommandQueue];
    if (!gFgSyncEvent) gFgSyncEvent = [dev newEvent];
    if (!gFgPacerQueue) {
        dispatch_queue_attr_t qa = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
        gFgPacerQueue = dispatch_queue_create("com.strayios.a19.fgpacer", qa);
    }

    // Lazily create or recreate MTLFXFrameInterpolator when resolution/format changes
    NSUInteger snapW = depthSnap.width, snapH = depthSnap.height;
    if (!gFgInterpolator || gFgCfgInW != snapW || gFgCfgInH != snapH || gFgCfgOutW != outW || gFgCfgOutH != outH ||
        gFgCfgColorFmt != colorFmt || gFgCfgMotionFmt != motionFmt) {
        Class fgDescCls = NSClassFromString(@"MTLFXFrameInterpolatorDescriptor");
        if (!fgDescCls) {
            gFgDeviceSupported = NO;
            os_unfair_lock_unlock(&gFgLock);
            gTlsInFgCommit = NO;
            return;
        }
        MTLFXFrameInterpolatorDescriptor *fd = [fgDescCls new];
        fd.colorTextureFormat = colorFmt;
        fd.outputTextureFormat = colorFmt;
        fd.uiTextureFormat = colorFmt;
        fd.motionTextureFormat = motionFmt;
        fd.inputWidth = snapW;
        fd.inputHeight = snapH;
        fd.outputWidth = outW;
        fd.outputHeight = outH;
        // Let iOS 27+ MetalFX manage previous color history internally when supported (safer across scene cuts/loads!)
        gFgInternalPrevColor = NO;
        SEL reqPrevSel = @selector(setRequiresPrevColorTexture:);
        if ([fd respondsToSelector:reqPrevSel]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(fd, reqPrevSel, NO);
            gFgInternalPrevColor = YES;
        }

        gFgUseDepth252View = NO;
        fd.depthTextureFormat = depthSnap.pixelFormat;
        id<MTLFXFrameInterpolator> interp = [fd newFrameInterpolatorWithDevice:dev];
        if (!interp && depthSnap.pixelFormat == 260) {
            fd.depthTextureFormat = MTLPixelFormatDepth32Float;
            interp = [fd newFrameInterpolatorWithDevice:dev];
            if (interp) {
                gFgUseDepth252View = YES;
                if (!gFgDepthCopyRPS) {
                    NSString *dmsl =
                        @"#include <metal_stdlib>\nusing namespace metal;\n"
                        @"vertex float4 shim_dcopy_vs(uint vid [[vertex_id]]) {\n"
                        @"    float2 p = float2((vid << 1) & 2, vid & 2);\n"
                        @"    return float4(p * float2(2.0f, -2.0f) + float2(-1.0f, 1.0f), 0.0f, 1.0f);\n"
                        @"}\n"
                        @"struct DOut { float d [[depth(any)]]; };\n"
                        @"fragment DOut shim_dcopy_fs(float4 pos [[position]], depth2d<float> src [[texture(0)]]) {\n"
                        @"    DOut o; o.d = src.read(uint2(pos.xy)); return o;\n"
                        @"}\n";
                    id<MTLLibrary> dlib = [dev newLibraryWithSource:dmsl options:nil error:nil];
                    if (dlib) {
                        MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
                        rpd.vertexFunction = [dlib newFunctionWithName:@"shim_dcopy_vs"];
                        rpd.fragmentFunction = [dlib newFunctionWithName:@"shim_dcopy_fs"];
                        rpd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
                        gFgDepthCopyRPS = [dev newRenderPipelineStateWithDescriptor:rpd error:nil];
                    }
                }
            }
        }
        if (!interp) {
            NSLog(@"SHIM A19 MetalFX FrameInterpolator creation FAILED -> disabling FG");
            gFgDeviceSupported = NO;
            gFgInterpolator = nil;
            os_unfair_lock_unlock(&gFgLock);
            gTlsInFgCommit = NO;
            return;
        }
        gFgInterpolator = interp;
        gFgCfgInW = snapW; gFgCfgInH = snapH;
        gFgCfgOutW = outW; gFgCfgOutH = outH;
        gFgCfgColorFmt = colorFmt; gFgCfgMotionFmt = motionFmt;
        gFgHasPrevColor = NO;
        gFgNeedHistoryReset = YES;
        NSLog(@"SHIM A19 MetalFX FrameInterpolator READY: in=%lux%lu (content=%lux%lu) -> out=%lux%lu (cFmt=%lu dFmt=%lu[view252=%d] mFmt=%lu)",
              (unsigned long)snapW, (unsigned long)snapH, (unsigned long)inW, (unsigned long)inH,
              (unsigned long)outW, (unsigned long)outH,
              (unsigned long)colorFmt, (unsigned long)fd.depthTextureFormat, gFgUseDepth252View, (unsigned long)motionFmt);
    }

    id<MTLFXFrameInterpolator> fg = (id<MTLFXFrameInterpolator>)gFgInterpolator;
    MTLTextureUsage cUsage = fg.colorTextureUsage | fg.uiTextureUsage | MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    MTLTextureUsage oUsage = fg.outputTextureUsage | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
    int curSlot = gFgColorSlot;
    int holdSlot = gFgHoldSlot;
    int outSlot = gFgOutSlot;
    gFgCleanColorTex[0] = ShimEnsurePrivateTex(gFgCleanColorTex[0], dev, colorFmt, outW, outH, cUsage);
    gFgCleanColorTex[1] = ShimEnsurePrivateTex(gFgCleanColorTex[1], dev, colorFmt, outW, outH, cUsage);
    gFgCleanColorTex[2] = ShimEnsurePrivateTex(gFgCleanColorTex[2], dev, colorFmt, outW, outH, cUsage);
    gFgRealHoldTex[0]   = ShimEnsurePrivateTex(gFgRealHoldTex[0],   dev, colorFmt, outW, outH, MTLTextureUsageShaderRead);
    gFgRealHoldTex[1]   = ShimEnsurePrivateTex(gFgRealHoldTex[1],   dev, colorFmt, outW, outH, MTLTextureUsageShaderRead);
    gFgRealHoldTex[2]   = ShimEnsurePrivateTex(gFgRealHoldTex[2],   dev, colorFmt, outW, outH, MTLTextureUsageShaderRead);
    gFgUiCompTex[0]     = ShimEnsurePrivateTex(gFgUiCompTex[0],     dev, colorFmt, outW, outH, cUsage);
    gFgUiCompTex[1]     = ShimEnsurePrivateTex(gFgUiCompTex[1],     dev, colorFmt, outW, outH, cUsage);
    gFgUiCompTex[2]     = ShimEnsurePrivateTex(gFgUiCompTex[2],     dev, colorFmt, outW, outH, cUsage);
    gFgOutputTex[0]     = ShimEnsurePrivateTex(gFgOutputTex[0],     dev, colorFmt, outW, outH, oUsage);
    gFgOutputTex[1]     = ShimEnsurePrivateTex(gFgOutputTex[1],     dev, colorFmt, outW, outH, oUsage);
    gFgOutputTex[2]     = ShimEnsurePrivateTex(gFgOutputTex[2],     dev, colorFmt, outW, outH, oUsage);

    NSUInteger copyW = MIN(outW, srcFullTex.width), copyH = MIN(outH, srcFullTex.height);
    id<MTLBlitCommandEncoder> preBlit = gOrigCB_BCE
        ? ((id (*)(id, SEL))gOrigCB_BCE)(cb, @selector(blitCommandEncoder))
        : [cb blitCommandEncoder];
    if (preBlit) {
        id<MTLTexture> snapDst = capturedPreUI ? gFgUiCompTex[outSlot] : gFgCleanColorTex[curSlot];
        if (snapDst) {
            [preBlit copyFromTexture:srcFullTex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                          sourceSize:MTLSizeMake(copyW, copyH, 1) toTexture:snapDst destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        }
        if (gFgRealHoldTex[holdSlot]) {
            [preBlit copyFromTexture:srcFullTex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                          sourceSize:MTLSizeMake(copyW, copyH, 1) toTexture:gFgRealHoldTex[holdSlot] destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        }
        [preBlit endEncoding];
    }

    // Only engage FG when native interval is 20ms..65ms (15..50 FPS), skipping loading-screen stutters (>65ms)
    // and 50-60+ FPS pure-native scenes. Triple-buffered rings + gFgPacerInFlight prevent concurrent GPU races.
    int prevSlot = (curSlot + 2) % 3;
    BOOL prevOk = gFgInternalPrevColor || (gFgCleanColorTex[prevSlot] != nil);
    BOOL canGenerate = (uptime >= 25.0) && gFgHasPrevColor && !rst && (dt >= 0.020) && (dt <= 0.065) &&
                       (atomic_load(&gFgInFlightCBs) < 2) && (atomic_load(&gFgPacerInFlight) < 2) &&
                       gFgCleanColorTex[curSlot] && prevOk &&
                       gFgRealHoldTex[holdSlot] && gFgOutputTex[outSlot] &&
                       depthSnap && motionSnap && gFgPresentCmdQueue && gFgSyncEvent && gFgPacerQueue;
    if (canGenerate) {
        id<MTLTexture> depthArg = depthSnap;
        if (gFgUseDepth252View) {
            MTLTextureUsage d252Usage = fg.depthTextureUsage | MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
            gFgDepth252Tex[outSlot] = ShimEnsurePrivateTex(gFgDepth252Tex[outSlot], dev, MTLPixelFormatDepth32Float, snapW, snapH, d252Usage);
            if (gFgDepth252Tex[outSlot] && gFgDepthCopyRPS) {
                MTLRenderPassDescriptor *drpd = [MTLRenderPassDescriptor renderPassDescriptor];
                drpd.depthAttachment.texture = gFgDepth252Tex[outSlot];
                drpd.depthAttachment.loadAction = MTLLoadActionDontCare;
                drpd.depthAttachment.storeAction = MTLStoreActionStore;
                id<MTLRenderCommandEncoder> dre = gOrigCB_RCE
                    ? ((id (*)(id, SEL, id))gOrigCB_RCE)(cb, @selector(renderCommandEncoderWithDescriptor:), drpd)
                    : [cb renderCommandEncoderWithDescriptor:drpd];
                if (dre) {
                    [dre setRenderPipelineState:gFgDepthCopyRPS];
                    MTLDepthStencilDescriptor *dsd = [MTLDepthStencilDescriptor new];
                    dsd.depthCompareFunction = MTLCompareFunctionAlways;
                    dsd.depthWriteEnabled = YES;
                    static id<MTLDepthStencilState> sAlwaysDSS = nil;
                    if (!sAlwaysDSS) sAlwaysDSS = [dev newDepthStencilStateWithDescriptor:dsd];
                    if (sAlwaysDSS) [dre setDepthStencilState:sAlwaysDSS];
                    [dre setFragmentTexture:depthSnap atIndex:0];
                    [dre drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                    [dre endEncoding];
                    depthArg = gFgDepth252Tex[outSlot];
                }
            }
        }
        fg.colorTexture = gFgCleanColorTex[curSlot];
        fg.prevColorTexture = gFgInternalPrevColor ? nil : gFgCleanColorTex[prevSlot];
        fg.depthTexture = depthArg;
        fg.motionTexture = motionSnap;
        if (!fg.colorTexture || (!gFgInternalPrevColor && !fg.prevColorTexture) || !fg.depthTexture || !fg.motionTexture) {
            gFgHasPrevColor = NO;
            os_unfair_lock_unlock(&gFgLock);
            gTlsInFgCommit = NO;
            return;
        }
        fg.motionVectorScaleX = (float)outW / (float)inW;
        fg.motionVectorScaleY = (float)outH / (float)inH;
        fg.jitterOffsetX = jitX;
        fg.jitterOffsetY = jitY;
        fg.deltaTime = (float)dt;
        fg.nearPlane = 10.0f;
        fg.farPlane = 100000.0f;
        fg.fieldOfView = 70.0f;
        fg.aspectRatio = (float)outW / (float)outH;
        fg.depthReversed = YES;
        SEL setCWSel = @selector(setContentWidth:);
        SEL setCHSel = @selector(setContentHeight:);
        if ([fg respondsToSelector:setCWSel] && [fg respondsToSelector:setCHSel]) {
            ((void (*)(id, SEL, NSUInteger))objc_msgSend)(fg, setCWSel, inW);
            ((void (*)(id, SEL, NSUInteger))objc_msgSend)(fg, setCHSel, inH);
        }
        if (capturedPreUI && gFgUiCompTex[outSlot]) {
            [fg setUITexture:gFgUiCompTex[outSlot]];
            [fg setIsUITextureComposited:YES];
        } else {
            [fg setUITexture:nil];
            [fg setIsUITextureComposited:NO];
        }
        fg.shouldResetHistory = gFgNeedHistoryReset || rst;
        gFgNeedHistoryReset = NO;
        fg.outputTexture = gFgOutputTex[outSlot];

        gTlsInMetalFXEncode = YES;
        [fg encodeToCommandBuffer:cb];
        gTlsInMetalFXEncode = NO;

        // Write interpolated frame N-0.5 directly into UE4's already-acquired drawableTex (1 drawable held, 0 pool stall!)
        id<MTLBlitCommandEncoder> outBlit = gOrigCB_BCE
            ? ((id (*)(id, SEL))gOrigCB_BCE)(cb, @selector(blitCommandEncoder))
            : [cb blitCommandEncoder];
        if (outBlit) {
            [outBlit copyFromTexture:gFgOutputTex[outSlot] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                          sourceSize:MTLSizeMake(outW, outH, 1) toTexture:drawableTex destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
            [outBlit endEncoding];
            gFgOutSlot = (outSlot + 1) % 3;

            uint64_t evVal = ++gFgSyncEventVal;
            [cb encodeSignalEvent:gFgSyncEvent value:evVal];

            id<MTLTexture> holdTex = gFgRealHoldTex[holdSlot];
            id<MTLEvent> syncEv = gFgSyncEvent;
            id<MTLCommandQueue> pQueue = gFgPresentCmdQueue;
            dispatch_queue_t dQueue = gFgPacerQueue;
            uint64_t expectedSeq = atomic_load(&gFgPresentSeq);
            CFTimeInterval halfDt = fmin(fmax(0.46 * dt, 1.0 / 120.0), 0.018);

            gFgHoldSlot = (holdSlot + 1) % 3;
            atomic_fetch_add(&gFgInFlightCBs, 1);
            [cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
                atomic_fetch_sub(&gFgInFlightCBs, 1);
                if (done.status == MTLCommandBufferStatusError || done.error) {
                    NSLog(@"SHIM A19 FG TRIPWIRE: CB error %@ -> auto-disabling FG for stability", done.error);
                    ShimSetFrameGenEnabled(NO);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"SHIMFrameGenEnabled"];
                        [NSUserDefaults.standardUserDefaults synchronize];
                    });
                }
            }];

            [cb addScheduledHandler:^(id<MTLCommandBuffer> sched) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(halfDt * NSEC_PER_SEC)), dQueue, ^{
                    if (atomic_load(&gFgPresentSeq) != expectedSeq || !atomic_load(&gShimFrameGenEnabled)) return;
                    @autoreleasepool {
                        id<CAMetalDrawable> d1 = ShimAcquireFgInterpDrawable(layer);
                        if (!d1 || !d1.texture) return;
                        if (atomic_load(&gFgPresentSeq) != expectedSeq) return;
                        id<MTLCommandBuffer> pcb = [pQueue commandBuffer];
                        if (!pcb) return;
                        [pcb encodeWaitForEvent:syncEv value:evVal];
                        id<MTLBlitCommandEncoder> b = gOrigCB_BCE
                            ? ((id (*)(id, SEL))gOrigCB_BCE)(pcb, @selector(blitCommandEncoder))
                            : [pcb blitCommandEncoder];
                        if (b) {
                            NSUInteger bw = MIN(outW, d1.texture.width), bh = MIN(outH, d1.texture.height);
                            [b copyFromTexture:holdTex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                                    sourceSize:MTLSizeMake(bw, bh, 1)
                                     toTexture:d1.texture destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
                            [b endEncoding];
                        }
                        [pcb presentDrawable:d1];
                        atomic_fetch_add(&gFgPacerInFlight, 1);
                        [pcb addCompletedHandler:^(id<MTLCommandBuffer> doneP) {
                            atomic_fetch_sub(&gFgPacerInFlight, 1);
                        }];
                        if (gOrigCB_Commit) {
                            ((void (*)(id, SEL))gOrigCB_Commit)(pcb, @selector(commit));
                        } else {
                            [pcb commit];
                        }
                    }
                });
            }];

            uint64_t fgN = atomic_fetch_add(&gFgInterpCount, 1) + 1;
            if (fgN <= 6 || (fgN % 300) == 0) {
                NSLog(@"SHIM A19 MetalFX FG generated frame #%llu: %lux%lu -> %lux%lu dt=%.2fms halfDt=%.2fms preUI=%d",
                      fgN, (unsigned long)inW, (unsigned long)inH, (unsigned long)outW, (unsigned long)outH,
                      dt * 1000.0, halfDt * 1000.0, capturedPreUI);
            }
        }
    }

    gFgColorSlot = (curSlot + 1) % 3;
    gFgHasPrevColor = YES;
    os_unfair_lock_unlock(&gFgLock);
    } // @autoreleasepool
    gTlsInFgCommit = NO;
}
#pragma clang diagnostic pop

__attribute__((constructor)) static void ShimAbsorbInit(void) {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    // Reset to OFF (SHIMFrameGenResetV2) because iOS 27.4 beta AGXMetalG18P + MTLFXFrameInterpolator
    // still triggers intermittent BIF0 page faults before loading screens; user can toggle 2X manually in ⚙.
    if (![ud boolForKey:@"SHIMFrameGenResetV2"]) {
        atomic_store(&gShimFrameGenEnabled, false);
        [ud setBool:false forKey:@"SHIMFrameGenEnabled"];
        [ud setBool:true forKey:@"SHIMFrameGenResetV1"];
        [ud setBool:true forKey:@"SHIMFrameGenResetV2"];
        [ud synchronize];
    } else if ([ud objectForKey:@"SHIMFrameGenEnabled"] != nil) {
        atomic_store(&gShimFrameGenEnabled, [ud boolForKey:@"SHIMFrameGenEnabled"]);
    } else {
        atomic_store(&gShimFrameGenEnabled, false);
    }
    if ([NSBundle.mainBundle.infoDictionary[@"SHIMCaptureFrames"] boolValue]) {
        gDiagEnabled = YES;
        gProfCurPassShaders = [NSMutableDictionary new];
        gProfCurComputeShaders = [NSMutableDictionary new];
        NSLog(@"SHIM DIAGNOSTICS ENABLED (env MTL_HUD_ENABLED=%s)", getenv("MTL_HUD_ENABLED") ?: "(null)");
    } else {
        NSLog(@"SHIM PRODUCTION MODE (zero per-draw/tex lock overhead, env MTL_HUD_ENABLED=%s)", getenv("MTL_HUD_ENABLED") ?: "(null)");
    }
    // Always hook CAMetalLayer.setFramebufferOnly: and setDeveloperHUDProperties: for logging/control
    gSetFBOnly = Swap(CAMetalLayer.class, @selector(setFramebufferOnly:), (IMP)ShimSetFBOnly);
    gSetDevHUD = Swap(CAMetalLayer.class, @selector(setDeveloperHUDProperties:), (IMP)ShimSetDevHUD);

    if ([NSBundle.mainBundle.infoDictionary[@"SHIMNoEarlyMetal"] boolValue]) { NSLog(@"SHIM early Metal setup skipped"); return; }
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();

    // Enable & instrument native Apple A19 Pro MetalFX Temporal Scaler + MetalFX Frame Interpolator!
    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Wunguarded-availability-new"
    Class mfxTempCls = NSClassFromString(@"MTLFXTemporalScalerDescriptor");
    Class mfxSpatCls = NSClassFromString(@"MTLFXSpatialScalerDescriptor");
    Class mfxFgCls   = NSClassFromString(@"MTLFXFrameInterpolatorDescriptor");
    BOOL supTemp = mfxTempCls ? [mfxTempCls supportsDevice:device] : NO;
    BOOL supSpat = mfxSpatCls ? [mfxSpatCls supportsDevice:device] : NO;
    BOOL supM4T  = (mfxTempCls && [mfxTempCls respondsToSelector:@selector(supportsMetal4FX:)]) ? [mfxTempCls supportsMetal4FX:device] : NO;
    BOOL supFG   = (mfxFgCls && [mfxFgCls respondsToSelector:@selector(supportsDevice:)]) ? [mfxFgCls supportsDevice:device] : NO;
    BOOL supM4FG = (mfxFgCls && [mfxFgCls respondsToSelector:@selector(supportsMetal4FX:)]) ? [mfxFgCls supportsMetal4FX:device] : NO;
    gFgDeviceSupported = supFG;
    NSLog(@"SHIM A19 MetalFX Hardware Caps on %@: Temporal=%d(Metal4FX=%d) Spatial=%d FrameInterpolator=%d(Metal4FX=%d) fgEnabled=%d",
          device.name, supTemp, supM4T, supSpat, supFG, supM4FG, atomic_load(&gShimFrameGenEnabled));
    if (mfxTempCls && supTemp) {
        Method nm = class_getInstanceMethod(mfxTempCls, @selector(newTemporalScalerWithDevice:));
        if (nm) {
            gOrigMFXNewTemporal = method_setImplementation(nm, (IMP)ShimMFXNewTemporalScaler);
        }
    }
    #pragma clang diagnostic pop
    Class dc = object_getClass(device);
    ShimAbsorbMissing(dc);
    // Under MTL_DEBUG_LAYER=1, MTLDebugDevice wraps the underlying AGX device (e.g. AGXG18PDevice).
    // Hook BOTH classes so Mac-only selectors like isDepth24Stencil8PixelFormatSupported never throw!
    NSMutableArray<Class> *devClasses = [NSMutableArray arrayWithObject:dc];
    Class dbgCls = NSClassFromString(@"MTLDebugDevice");
    if (dbgCls && dbgCls != dc) [devClasses addObject:dbgCls];
    Class agxCls = NSClassFromString(@"AGXG18PDevice");
    if (agxCls && ![devClasses containsObject:agxCls]) [devClasses addObject:agxCls];
    SEL baseSel = @selector(baseObject);
    if ([device respondsToSelector:baseSel]) {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        id baseObj = [device performSelector:baseSel];
        #pragma clang diagnostic pop
        Class baseCls = baseObj ? object_getClass(baseObj) : nil;
        if (baseCls && ![devClasses containsObject:baseCls]) [devClasses addObject:baseCls];
    }
    for (Class c in devClasses) {
        class_addMethod(c, @selector(isDepth24Stencil8PixelFormatSupported), (IMP)ShimIsDepth24Stencil8Supported, "B@:");
        class_addMethod(c, @selector(isLowPower), (IMP)ShimIsLowPower, "B@:");
        class_addMethod(c, @selector(isHeadless), (IMP)ShimIsHeadless, "B@:");
        class_addMethod(c, @selector(isRemovable), (IMP)ShimIsRemovable, "B@:");
        class_addMethod(c, @selector(hasUnifiedMemory), (IMP)ShimHasUnifiedMemory, "B@:");
        class_addMethod(c, @selector(recommendedMaxWorkingSetSize), (IMP)ShimRecMaxWorkingSet, "Q@:");
    }
    NSLog(@"SHIM MTLDevice caps: name=%@ devClasses=%@ argBufTier=%lu rwTexTier=%lu maxTGMem=%lu recMaxMB=%llu",
          device.name, devClasses,
          (unsigned long)device.argumentBuffersSupport,
          (unsigned long)device.readWriteTextureSupport,
          (unsigned long)device.maxThreadgroupMemoryLength,
          ShimRecMaxWorkingSet(device, @selector(recommendedMaxWorkingSetSize)) / (1024ULL * 1024ULL));
    ShimAbsorbMissing(CAMetalLayer.class);
    if (gMacRoot) {
        method_setImplementation(class_getInstanceMethod(dc, @selector(newDefaultLibrary)), (IMP)ShimNewDefaultLibrary);
        method_setImplementation(class_getInstanceMethod(dc, @selector(newDefaultLibraryWithBundle:error:)), (IMP)ShimNewDefaultLibraryWithBundle);
    }
    // library class: compile a trivial library to find it
    id<MTLLibrary> probe = [device newLibraryWithSource:@"kernel void k(){}" options:nil error:nil];
    Method nf = class_getInstanceMethod(object_getClass(probe), @selector(newFunctionWithName:));
    if (nf) gNewFunction = method_setImplementation(nf, (IMP)ShimNewFunctionWithName);
    gSupportsFamily = Swap(dc, @selector(supportsFamily:), (IMP)ShimSupportsFamily);
    gSupportsFeatureSet = Swap(dc, @selector(supportsFeatureSet:), (IMP)ShimSupportsFeatureSet);
    gLibFile = method_setImplementation(class_getInstanceMethod(dc, @selector(newLibraryWithFile:error:)), (IMP)ShimLibFile);
    gLibSource = method_setImplementation(class_getInstanceMethod(dc, @selector(newLibraryWithSource:options:error:)), (IMP)ShimLibSource);
    if (@available(iOS 26.0, *)) {
        id compiler = [device newCompilerWithDescriptor:[MTL4CompilerDescriptor new] error:nil];
        Method cm = compiler ? class_getInstanceMethod(object_getClass(compiler), @selector(newLibraryWithDescriptor:error:)) : NULL;
        if (cm) gC4Lib = method_setImplementation(cm, (IMP)ShimC4Lib);
    }
    gBufLen = Swap(dc, @selector(newBufferWithLength:options:), (IMP)ShimBufLen);
    gBufBytes = Swap(dc, @selector(newBufferWithBytes:length:options:), (IMP)ShimBufBytes);
    gBufNoCopy = Swap(dc, @selector(newBufferWithBytesNoCopy:length:options:deallocator:), (IMP)ShimBufNoCopy);
    gHeapBufSizeAlign = Swap(dc, @selector(heapBufferSizeAndAlignWithLength:options:), (IMP)ShimHeapBufSizeAlign);
    gDevHeapTexSizeAlign = Swap(dc, @selector(heapTextureSizeAndAlignWithDescriptor:), (IMP)ShimDevHeapTexSizeAlign);
    gDevNewTex = Swap(dc, @selector(newTextureWithDescriptor:), (IMP)ShimDevNewTex);
    gDevNewTexIOSurface = Swap(dc, @selector(newTextureWithDescriptor:iosurface:plane:), (IMP)ShimDevNewTexIOSurface);
    gDevNewHeap = Swap(dc, @selector(newHeapWithDescriptor:), (IMP)ShimDevNewHeap);

    MTLTextureDescriptor *probeTexDesc = [MTLTextureDescriptor new];
    Class texDescCls = object_getClass(probeTexDesc);
    gTexSetMode = Swap(texDescCls, @selector(setStorageMode:), (IMP)ShimTexSetMode);
    gTexSetOpts = Swap(texDescCls, @selector(setResourceOptions:), (IMP)ShimTexSetOpts);
    Swap(MTLTextureDescriptor.class, @selector(setStorageMode:), (IMP)ShimTexSetMode);
    Swap(MTLTextureDescriptor.class, @selector(setResourceOptions:), (IMP)ShimTexSetOpts);
    Method mVal = class_getInstanceMethod(texDescCls, @selector(validateWithDevice:));
    if (mVal) gTexValidateWithDevice = method_setImplementation(mVal, (IMP)ShimTexValidateWithDevice);

    MTLTextureDescriptor *probeTexDesc2 = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:16 height:16 mipmapped:NO];
    probeTexDesc2.storageMode = MTLStorageModePrivate;
    id<MTLTexture> probeTex = [device newTextureWithDescriptor:probeTexDesc2];
    if (probeTex) {
        Class texCls = object_getClass(probeTex);
        ShimAbsorbMissing(texCls);
        Class cur = texCls;
        while (cur && cur != [NSObject class]) {
            Method m1 = class_getInstanceMethod(cur, @selector(newTextureViewWithPixelFormat:));
            if (m1) { gTexNewView1 = method_setImplementation(m1, (IMP)ShimTexNewView1); break; }
            cur = class_getSuperclass(cur);
        }
        cur = texCls;
        while (cur && cur != [NSObject class]) {
            Method m2 = class_getInstanceMethod(cur, @selector(newTextureViewWithPixelFormat:textureType:levels:slices:));
            if (m2) { gTexNewView2 = method_setImplementation(m2, (IMP)ShimTexNewView2); break; }
            cur = class_getSuperclass(cur);
        }
    }

    MTLHeapDescriptor *probeHeapDesc = [MTLHeapDescriptor new];
    Class heapDescCls = object_getClass(probeHeapDesc);
    gHeapSetMode = Swap(heapDescCls, @selector(setStorageMode:), (IMP)ShimHeapSetMode);
    gHeapSetOpts = Swap(heapDescCls, @selector(setResourceOptions:), (IMP)ShimHeapSetOpts);
    Swap(MTLHeapDescriptor.class, @selector(setStorageMode:), (IMP)ShimHeapSetMode);
    Swap(MTLHeapDescriptor.class, @selector(setResourceOptions:), (IMP)ShimHeapSetOpts);

    probeHeapDesc.size = 16384;
    probeHeapDesc.storageMode = MTLStorageModePrivate;
    id<MTLHeap> probeHeap = [device newHeapWithDescriptor:probeHeapDesc];
    if (probeHeap) {
        Class heapCls = object_getClass(probeHeap);
        ShimAbsorbMissing(heapCls);
        gHeapNewBuf = Swap(heapCls, @selector(newBufferWithLength:options:), (IMP)ShimHeapNewBuf);
        gHeapNewBufOffset = Swap(heapCls, @selector(newBufferWithLength:options:offset:), (IMP)ShimHeapNewBufOffset);
        gHeapNewTex = Swap(heapCls, @selector(newTextureWithDescriptor:), (IMP)ShimHeapNewTex);
        gHeapNewTexOffset = Swap(heapCls, @selector(newTextureWithDescriptor:offset:), (IMP)ShimHeapNewTexOffset);
    }

    id<MTLBuffer> probeBuf = [device newBufferWithLength:16 options:MTLResourceStorageModeShared];
    if (probeBuf) {
        Class bufCls = object_getClass(probeBuf);
        ShimAbsorbMissing(bufCls);
        class_replaceMethod(bufCls, @selector(didModifyRange:), (IMP)ShimBufDidModifyRange, "v@:{_NSRange=QQ}");
        gBufNewTexOffsetBPR = Swap(bufCls, @selector(newTextureWithDescriptor:offset:bytesPerRow:), (IMP)ShimNewTexOffsetBPR);
        Class bufSuper = class_getSuperclass(bufCls);
        if (bufSuper) {
            class_replaceMethod(bufSuper, @selector(didModifyRange:), (IMP)ShimBufDidModifyRange, "v@:{_NSRange=QQ}");
        }
    }

    id<MTLCommandQueue> probeQueue = [device newCommandQueue];
    gShotQueue = probeQueue;
    id<MTLCommandBuffer> probeCB = [probeQueue commandBuffer];
    gAppLaunchTime = CFAbsoluteTimeGetCurrent();
    NSString *infoCap = [NSBundle.mainBundle.infoDictionary[@"SHIMCaptureFrames"] boolValue] ? @"1" : nil;
    if (probeCB) {
        Class cbCls = object_getClass(probeCB);
        Class superCB = class_getSuperclass(cbCls);
        // Always track last rendered HDR SceneColor texture AND pre-UI SDR BackBuffer snapshot for A19 MetalFX FG
        IMP shimRCE = imp_implementationWithBlock(^id(id selfCB, MTLRenderPassDescriptor *rpd) {
            id<MTLTexture> c0 = rpd ? rpd.colorAttachments[0].texture : nil;
            if (!gTlsInMetalFXEncode) {
                ShimMarkCBHasRenderPass(selfCB);
                if (c0 && (c0.pixelFormat == 92 || c0.pixelFormat == 115) && c0.width >= 600 && c0.height >= 300) {
                    gLastRenderedHDRColorTex = c0;
                    gTlsRCEIsHDRColor = YES;
                } else {
                    gTlsRCEIsHDRColor = NO;
                }
                ShimFgNoteBackBufferRenderPass((id<MTLCommandBuffer>)selfCB, rpd);
            }
            if (atomic_load(&gProfState) == 1 && rpd) {
                id<MTLTexture> dp = rpd.depthAttachment.texture;
                int nc = 0;
                for (int i = 0; i < 8; i++) if (rpd.colorAttachments[i].texture) nc++;
                gProfActiveDesc = [NSString stringWithFormat:@"c(%d):f%lu %lux%lu L%lu/S%lu d:f%lu L%lu/S%lu",
                                   nc,
                                   c0 ? (unsigned long)c0.pixelFormat : 0,
                                   c0 ? (unsigned long)c0.width : (dp ? (unsigned long)dp.width : 0),
                                   c0 ? (unsigned long)c0.height : (dp ? (unsigned long)dp.height : 0),
                                   c0 ? (unsigned long)rpd.colorAttachments[0].loadAction : 0,
                                   c0 ? (unsigned long)rpd.colorAttachments[0].storeAction : 0,
                                   dp ? (unsigned long)dp.pixelFormat : 0,
                                   dp ? (unsigned long)rpd.depthAttachment.loadAction : 0,
                                   dp ? (unsigned long)rpd.depthAttachment.storeAction : 0];
                gProfCurFrag = @"?";
            }
            return ((id (*)(id, SEL, id))gOrigCB_RCE)(selfCB, @selector(renderCommandEncoderWithDescriptor:), rpd);
        });
        gOrigCB_RCE = Swap(cbCls, @selector(renderCommandEncoderWithDescriptor:), shimRCE);
        if (!gOrigCB_RCE && superCB) gOrigCB_RCE = Swap(superCB, @selector(renderCommandEncoderWithDescriptor:), shimRCE);

        // Also hook parallelRenderCommandEncoderWithDescriptor: so Slate UI's parallel pass onto BackBuffer triggers pre-UI snapshot!
        IMP shimPRCE = imp_implementationWithBlock(^id(id selfCB, MTLRenderPassDescriptor *rpd) {
            ShimMarkCBHasRenderPass(selfCB);
            ShimFgNoteBackBufferRenderPass((id<MTLCommandBuffer>)selfCB, rpd);
            return ((id (*)(id, SEL, id))gOrigCB_PRCE)(selfCB, @selector(parallelRenderCommandEncoderWithDescriptor:), rpd);
        });
        gOrigCB_PRCE = Swap(cbCls, @selector(parallelRenderCommandEncoderWithDescriptor:), shimPRCE);
        if (!gOrigCB_PRCE && superCB) gOrigCB_PRCE = Swap(superCB, @selector(parallelRenderCommandEncoderWithDescriptor:), shimPRCE);

        // When SupportsIntermediateBackBuffer=0, FMetalViewport::Present_block_invoke (0x10124179c..0x101241804)
        // creates an empty PresentCB (0 render passes) after ALL ToneMapper & Slate UI CBs, calls addScheduledHandler:
        // to invoke [drawable present], and commits PresentCB! Capture that exact CB for flicker-free A19 Frame Gen.
        IMP shimAddSched = imp_implementationWithBlock(^(id selfCB, void (^handler)(id<MTLCommandBuffer>)) {
            double up = (gAppLaunchTime > 0) ? (CFAbsoluteTimeGetCurrent() - gAppLaunchTime) : 0.0;
            if (!gTlsInFgCommit && !gTlsInMetalFXEncode && up >= 20.0 && gFgDeviceSupported && atomic_load(&gShimFrameGenEnabled) &&
                (!gFgActiveQueue || ((id<MTLCommandBuffer>)selfCB).commandQueue == gFgActiveQueue) &&
                ((id<MTLCommandBuffer>)selfCB).status == MTLCommandBufferStatusNotEnqueued && !ShimCBHasRenderPass(selfCB)) {
                os_unfair_lock_lock(&gFgLock);
                if (gFgActiveDrawable && gFgInputsValid && gFgSawTonemapPass && !gFgActiveDrawableCB) {
                    gFgActiveDrawableCB = selfCB;
                }
                os_unfair_lock_unlock(&gFgLock);
            }
            ((void (*)(id, SEL, id))gOrigCB_AddSched)(selfCB, @selector(addScheduledHandler:), handler);
        });
        gOrigCB_AddSched = Swap(cbCls, @selector(addScheduledHandler:), shimAddSched);
        if (!gOrigCB_AddSched && superCB) gOrigCB_AddSched = Swap(superCB, @selector(addScheduledHandler:), shimAddSched);

        // Track BlitCommandEncoder -> parent CommandBuffer so FMetalViewport::Present's BackBuffer->Drawable blit identifies PresentCB!
        IMP shimBCE = imp_implementationWithBlock(^id(id selfCB) {
            id blit = ((id (*)(id, SEL))gOrigCB_BCE)(selfCB, @selector(blitCommandEncoder));
            if (blit && gFgDeviceSupported && atomic_load(&gShimFrameGenEnabled)) {
                os_unfair_lock_lock(&gBlitMapLock);
                if (!gBlitToCBMap) gBlitToCBMap = [NSMapTable weakToWeakObjectsMapTable];
                [gBlitToCBMap setObject:selfCB forKey:blit];
                os_unfair_lock_unlock(&gBlitMapLock);
            }
            return blit;
        });
        gOrigCB_BCE = Swap(cbCls, @selector(blitCommandEncoder), shimBCE);
        if (!gOrigCB_BCE && superCB) gOrigCB_BCE = Swap(superCB, @selector(blitCommandEncoder), shimBCE);

        // Always hook commit (1 pointer check in production for A19 MetalFX Frame Generation; adds completedHandler only in diag mode)
        static atomic_int gCBErrLog;
        IMP shimCommit = imp_implementationWithBlock(^(id selfCB) {
            if (!gTlsInFgCommit && !gTlsInMetalFXEncode && selfCB == gFgActiveDrawableCB) {
                ShimFgMaybeEncodeOnFinalCommit((id<MTLCommandBuffer>)selfCB);
            }
            if (infoCap) {
                BOOL profCB = (atomic_load(&gProfState) == 1);
                if (profCB) atomic_fetch_add(&gProfCBCount, 1);
                [(id<MTLCommandBuffer>)selfCB addCompletedHandler:^(id<MTLCommandBuffer> done) {
                    if (profCB && done.GPUEndTime > done.GPUStartTime) {
                        double ms = (done.GPUEndTime - done.GPUStartTime) * 1000.0;
                        NSLog(@"SHIM PROF CB GPU=%.2fms status=%lu", ms, (unsigned long)done.status);
                    }
                    if (done.status == MTLCommandBufferStatusError || done.error) {
                        int n = atomic_fetch_add(&gCBErrLog, 1);
                        if (n < 30) {
                            NSLog(@"SHIM GPU CB ERROR #%d status=%lu err=%@", n, (unsigned long)done.status, done.error);
                        }
                    }
                }];
            }
            ((void (*)(id, SEL))gOrigCB_Commit)(selfCB, @selector(commit));
        });
        gOrigCB_Commit = Swap(cbCls, @selector(commit), shimCommit);
        if (!gOrigCB_Commit && superCB) gOrigCB_Commit = Swap(superCB, @selector(commit), shimCommit);

        IMP shimCE = imp_implementationWithBlock(^id(id selfCB) {
            if (atomic_load(&gProfState) == 1) gProfCurComp = @"?";
            return ((id (*)(id, SEL))gOrigCB_CE)(selfCB, @selector(computeCommandEncoder));
        });
        gOrigCB_CE = Swap(cbCls, @selector(computeCommandEncoder), shimCE);
        if (!gOrigCB_CE && superCB) gOrigCB_CE = Swap(superCB, @selector(computeCommandEncoder), shimCE);
        NSLog(@"SHIM CB hooks installed on %@ (commit=%p diag=%d)", NSStringFromClass(cbCls), gOrigCB_Commit, infoCap != nil);
    }
    // Always hook CAMetalDrawable present* (required for A19 MetalFX Frame Generation pacing in both prod & diag)
    {
        if (probeCB) {
            Class cur = object_getClass(probeCB);
            while (cur && cur != NSObject.class) {
                if (!gPresentDrawable) gPresentDrawable = Swap(cur, @selector(presentDrawable:), (IMP)ShimPresentDrawable);
                if (!gPresentDrawableAtTime) gPresentDrawableAtTime = Swap(cur, @selector(presentDrawable:atTime:), (IMP)ShimPresentDrawableAtTime);
                if (!gPresentDrawableMinDur) gPresentDrawableMinDur = Swap(cur, @selector(presentDrawable:afterMinimumDuration:), (IMP)ShimPresentDrawableMinDur);
                cur = class_getSuperclass(cur);
            }
        }
        Class dCls = NSClassFromString(@"CAMetalDrawable");
        if (dCls) {
            gDrawablePresent = Swap(dCls, @selector(present), (IMP)ShimDrawablePresent);
            gDrawablePresentAtTime = Swap(dCls, @selector(presentAtTime:), (IMP)ShimDrawablePresentAtTime);
            gDrawablePresentMinDur = Swap(dCls, @selector(presentAfterMinimumDuration:), (IMP)ShimDrawablePresentMinDur);
        }
        NSLog(@"SHIM PRESENT hooks: cb=(%p,%p,%p) drawable=(%p,%p,%p)",
              gPresentDrawable, gPresentDrawableAtTime, gPresentDrawableMinDur,
              gDrawablePresent, gDrawablePresentAtTime, gDrawablePresentMinDur);
    }
    if (infoCap) {
        for (NSNumber *t in @[@20.0, @45.0, @64.0]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t.doubleValue * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                char tag[16]; snprintf(tag, sizeof tag, "t=%.0fs", t.doubleValue);
                ShimDumpTexMetrics(tag);
            });
        }
    }
    id<MTLBlitCommandEncoder> probeBlit = [probeCB blitCommandEncoder];
    if (probeBlit) {
        Class blitCls = object_getClass(probeBlit);
        ShimAbsorbMissing(blitCls);
        class_replaceMethod(blitCls, @selector(synchronizeResource:), (IMP)ShimBlitSyncResource, "v@:@");
        class_replaceMethod(blitCls, @selector(synchronizeTexture:slice:level:), (IMP)ShimBlitSyncTexture, "v@:@QQ");
        SEL copySel = @selector(copyFromTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:toTexture:destinationSlice:destinationLevel:destinationOrigin:);
        gOrigBlit_CopyTex = Swap(blitCls, copySel, imp_implementationWithBlock(^(id selfBlit, id<MTLTexture> src, NSUInteger ss, NSUInteger sl, MTLOrigin so, MTLSize sz, id<MTLTexture> dst, NSUInteger ds, NSUInteger dl, MTLOrigin dorig) {
            if (dst && dst == gFgActiveDrawableTex && gFgDeviceSupported && atomic_load(&gShimFrameGenEnabled)) {
                id<MTLCommandBuffer> parentCB = nil;
                os_unfair_lock_lock(&gBlitMapLock);
                if (gBlitToCBMap) parentCB = [gBlitToCBMap objectForKey:selfBlit];
                os_unfair_lock_unlock(&gBlitMapLock);
                if (parentCB) {
                    os_unfair_lock_lock(&gFgLock);
                    if (dst == gFgActiveDrawableTexStrong) {
                        gFgActiveDrawableCB = parentCB;
                        gFgPresentBackBufferTex = src;
                        gFgPresentBackBufferTexStrong = src;
                    }
                    os_unfair_lock_unlock(&gFgLock);
                }
            }
            ((void (*)(id, SEL, id, NSUInteger, NSUInteger, MTLOrigin, MTLSize, id, NSUInteger, NSUInteger, MTLOrigin))gOrigBlit_CopyTex)(
                selfBlit, copySel, src, ss, sl, so, sz, dst, ds, dl, dorig);
        }));
        [probeBlit endEncoding];
    }
    ShimInitNanSanitizer(device);
    // Always hook MTLComputeCommandEncoder so TemporalAA HDR NaN/Inf sanitization works in both diagnostic & production modes!
    id<MTLComputeCommandEncoder> probeCE = [probeCB computeCommandEncoder];
    if (probeCE) {
        Class ceCls = object_getClass(probeCE);
        gCE_DispatchTG = Swap(ceCls, @selector(dispatchThreadgroups:threadsPerThreadgroup:), (IMP)ShimCE_DispatchTG);
        gCE_DispatchThr = Swap(ceCls, @selector(dispatchThreads:threadsPerThreadgroup:), (IMP)ShimCE_DispatchThr);
        gOrigCE_SetPSO = Swap(ceCls, @selector(setComputePipelineState:), imp_implementationWithBlock(^(id enc, id pso) {
            if (gTlsCE.enc != enc) { memset(&gTlsCE, 0, sizeof(gTlsCE)); gTlsCE.enc = enc; }
            gTlsCE.pso = pso;
            if (atomic_load(&gProfState) == 1) gProfCurComp = ShimProfLookupPSO(pso);
            ((void (*)(id, SEL, id))gOrigCE_SetPSO)(enc, @selector(setComputePipelineState:), pso);
        }));
        gOrigCE_SetTex = Swap(ceCls, @selector(setTexture:atIndex:), imp_implementationWithBlock(^(id enc, id<MTLTexture> tex, NSUInteger idx) {
            if (gTlsCE.enc != enc) { memset(&gTlsCE, 0, sizeof(gTlsCE)); gTlsCE.enc = enc; }
            if (idx < 16) gTlsCE.tex[idx] = tex;
            ((void (*)(id, SEL, id, NSUInteger))gOrigCE_SetTex)(enc, @selector(setTexture:atIndex:), tex, idx);
        }));
        gOrigCE_SetTexs = Swap(ceCls, @selector(setTextures:withRange:), imp_implementationWithBlock(^(id enc, const id<MTLTexture> __unsafe_unretained *texs, NSRange range) {
            if (gTlsCE.enc != enc) { memset(&gTlsCE, 0, sizeof(gTlsCE)); gTlsCE.enc = enc; }
            if (texs) {
                for (NSUInteger i = 0; i < range.length; i++) {
                    NSUInteger slot = range.location + i;
                    if (slot < 16) gTlsCE.tex[slot] = texs[i];
                }
            }
            ((void (*)(id, SEL, const id __unsafe_unretained *, NSRange))gOrigCE_SetTexs)(enc, @selector(setTextures:withRange:), texs, range);
        }));
        gOrigCE_End = Swap(ceCls, @selector(endEncoding), imp_implementationWithBlock(^(id enc) {
            if (gTlsCE.enc == enc) memset(&gTlsCE, 0, sizeof(gTlsCE));
            ShimProfFlushPass("COMP");
            ((void (*)(id, SEL))gOrigCE_End)(enc, @selector(endEncoding));
        }));
        [probeCE endEncoding];
    }
    if (probeTex) {
        MTLRenderPassDescriptor *probeRPD = [MTLRenderPassDescriptor renderPassDescriptor];
        probeRPD.colorAttachments[0].texture = probeTex;
        probeRPD.colorAttachments[0].loadAction = MTLLoadActionDontCare;
        probeRPD.colorAttachments[0].storeAction = MTLStoreActionDontCare;
        id<MTLRenderCommandEncoder> probeRE = [probeCB renderCommandEncoderWithDescriptor:probeRPD];
        if (probeRE) {
            Class reCls = object_getClass(probeRE);
            // Always track active HDR SceneColor viewport dimensions for TAAU ScreenPercentage scaling
            gOrigRE_SetVP = Swap(reCls, @selector(setViewport:), imp_implementationWithBlock(^(id enc, MTLViewport vp) {
                if (gTlsRCEIsHDRColor && vp.width >= 400.0 && vp.height >= 200.0) {
                    atomic_store(&gLastHDRViewportW, (uint32_t)(vp.width + 0.5));
                    atomic_store(&gLastHDRViewportH, (uint32_t)(vp.height + 0.5));
                }
                ((void (*)(id, SEL, MTLViewport))gOrigRE_SetVP)(enc, @selector(setViewport:), vp);
            }));
            // Always hook endEncoding so gTlsRCEIsHDRColor resets cleanly in BOTH production & diagnostic modes!
            gOrigRE_End = Swap(reCls, @selector(endEncoding), imp_implementationWithBlock(^(id enc) {
                gTlsRCEIsHDRColor = NO;
                if (infoCap) ShimProfFlushPass("REND");
                ((void (*)(id, SEL))gOrigRE_End)(enc, @selector(endEncoding));
            }));
            if (infoCap) {
                gRE_DrawPrim = Swap(reCls, @selector(drawPrimitives:vertexStart:vertexCount:), (IMP)ShimRE_DrawPrim);
                gRE_DrawPrimInst = Swap(reCls, @selector(drawPrimitives:vertexStart:vertexCount:instanceCount:), (IMP)ShimRE_DrawPrimInst);
                gRE_DrawPrimInstBase = Swap(reCls, @selector(drawPrimitives:vertexStart:vertexCount:instanceCount:baseInstance:), (IMP)ShimRE_DrawPrimInstBase);
                gRE_DrawPrimIndir = Swap(reCls, @selector(drawPrimitives:indirectBuffer:indirectBufferOffset:), (IMP)ShimRE_DrawPrimIndir);
                gRE_DrawIdx = Swap(reCls, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:), (IMP)ShimRE_DrawIdx);
                gRE_DrawIdxInst = Swap(reCls, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:), (IMP)ShimRE_DrawIdxInst);
                gRE_DrawIdxInstBase = Swap(reCls, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:baseVertex:baseInstance:), (IMP)ShimRE_DrawIdxInstBase);
                gRE_DrawIdxIndir = Swap(reCls, @selector(drawIndexedPrimitives:indexType:indexBuffer:indexBufferOffset:indirectBuffer:indirectBufferOffset:), (IMP)ShimRE_DrawIdxIndir);
                gOrigRE_SetPSO = Swap(reCls, @selector(setRenderPipelineState:), imp_implementationWithBlock(^(id enc, id pso) {
                    if (atomic_load(&gProfState) == 1) gProfCurFrag = ShimProfLookupPSO(pso);
                    ((void (*)(id, SEL, id))gOrigRE_SetPSO)(enc, @selector(setRenderPipelineState:), pso);
                }));
                NSLog(@"SHIM DRAW hooks: re=%@ ce=%@ idx=%p inst=%p baseV=%p indir=%p tg=%p",
                      NSStringFromClass(reCls), probeCE ? NSStringFromClass(object_getClass(probeCE)) : @"nil",
                      gRE_DrawIdx, gRE_DrawIdxInst, gRE_DrawIdxInstBase, gRE_DrawIdxIndir, gCE_DispatchTG);
            }
            [probeRE endEncoding];
        }
    }

    NSLog(@"SHIM Metal storage hooks installed: texDesc=%@ (setMode=%p setOpts=%p val=%p) heapDesc=%@ (setMode=%p setOpts=%p)",
          NSStringFromClass(texDescCls), gTexSetMode, gTexSetOpts, gTexValidateWithDevice,
          NSStringFromClass(heapDescCls), gHeapSetMode, gHeapSetOpts);

    Class lc = object_getClass(probe);
    gLibData = method_setImplementation(class_getInstanceMethod(dc, @selector(newLibraryWithData:error:)), (IMP)ShimLibData);
    gLibURL = method_setImplementation(class_getInstanceMethod(dc, @selector(newLibraryWithURL:error:)), (IMP)ShimLibURL);
    gFnConst = method_setImplementation(class_getInstanceMethod(lc, @selector(newFunctionWithName:constantValues:error:)), (IMP)ShimFnConst);
    gFnDesc = method_setImplementation(class_getInstanceMethod(lc, @selector(newFunctionWithDescriptor:error:)), (IMP)ShimFnDesc);
    gNewRPS = Swap(dc, @selector(newRenderPipelineStateWithDescriptor:error:), (IMP)ShimNewRPS);
    gNewRPSOpts = Swap(dc, @selector(newRenderPipelineStateWithDescriptor:options:reflection:error:), (IMP)ShimNewRPSOpts);
    gNewRPSCB = Swap(dc, @selector(newRenderPipelineStateWithDescriptor:completionHandler:), (IMP)ShimNewRPSCB);
    gNewRPSOptsCB = Swap(dc, @selector(newRenderPipelineStateWithDescriptor:options:completionHandler:), (IMP)ShimNewRPSOptsCB);
    gNewCPS = Swap(dc, @selector(newComputePipelineStateWithFunction:error:), (IMP)ShimNewCPS);
    gNewCPSOpts = Swap(dc, @selector(newComputePipelineStateWithFunction:options:reflection:error:), (IMP)ShimNewCPSOpts);
    gNewCPSCB = Swap(dc, @selector(newComputePipelineStateWithFunction:completionHandler:), (IMP)ShimNewCPSCB);
    gNewCPSOptsCB = Swap(dc, @selector(newComputePipelineStateWithFunction:options:completionHandler:), (IMP)ShimNewCPSOptsCB);
    gNewCPSDesc = Swap(dc, @selector(newComputePipelineStateWithDescriptor:options:reflection:error:), (IMP)ShimNewCPSDesc);
    gNewCPSDescCB = Swap(dc, @selector(newComputePipelineStateWithDescriptor:options:completionHandler:), (IMP)ShimNewCPSDescCB);

    // Diagnostic 1-shot Bink Metal shader self-test (checks exact macOS metalfe-902.1.49 MTLB blobs on iOS 27.4)
    if (gDiagEnabled) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            const struct mach_header_64 *mh = (const struct mach_header_64 *)_dyld_get_image_header(0);
            if (!mh) return;
            const uint8_t *base = (const uint8_t *)mh;
            struct { const char *name; size_t off; size_t len; } blobs[] = {
                {"bink_vs", 0x3c995e0, 0xdf1},
                {"bink_ps", 0x3ca3bf1, 0x4000},
                {"bink_ictcp", 0x3c9a3d1, 0x9820},
            };
            id<MTLLibrary> vsLib = nil, psLib = nil;
            for (int i = 0; i < 3; i++) {
                dispatch_data_t dd = dispatch_data_create(base + blobs[i].off, blobs[i].len, NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
                NSError *err = nil;
                id<MTLLibrary> lib = [device newLibraryWithData:dd error:&err];
                NSLog(@"SHIM BINK SELFTEST %s (off=0x%zx sz=0x%zx): %@ fns=%@ err=%@",
                      blobs[i].name, blobs[i].off, blobs[i].len,
                      lib ? @"OK" : @"FAILED",
                      lib ? [lib functionNames] : nil, err);
                if (i == 0) vsLib = lib;
                if (i == 1) psLib = lib;
            }
            if (vsLib && psLib) {
                id<MTLFunction> vf = [vsLib newFunctionWithName:@"vshader_draw_vertex_metal_0"];
                id<MTLFunction> pf = [psLib newFunctionWithName:@"pshader_draw_pixel_metal_0"];
                MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
                rpd.label = @"BinkTexPipelineSelfTest";
                rpd.vertexFunction = vf;
                rpd.fragmentFunction = pf;
                rpd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
                NSError *perr = nil;
                id<MTLRenderPipelineState> pso = [device newRenderPipelineStateWithDescriptor:rpd error:&perr];
                NSLog(@"SHIM BINK SELFTEST pipeline(BGRA8Unorm): %@ err=%@", pso ? @"OK" : @"FAILED", perr);
            }
        });
    }
}

// MARK: reported RAM for NSProcessInfo (sysctl side is in libSystem.m)
static unsigned long long gReportedMemory;
static unsigned long long ShimPhysicalMemory(id self, SEL _cmd) { return gReportedMemory; }

__attribute__((constructor)) static void ShimMemoryInit(void) {
    NSNumber *gb = NSBundle.mainBundle.infoDictionary[@"SHIMReportedMemoryGB"];
    if (!gb) return;
    gReportedMemory = (unsigned long long)(gb.doubleValue * 1073741824.0);
    method_setImplementation(class_getInstanceMethod(NSProcessInfo.class, @selector(physicalMemory)), (IMP)ShimPhysicalMemory);
    NSLog(@"SHIM reporting %.0f GB of RAM", gb.doubleValue);
}

// MARK: run-loop modes. On macOS, AppKit's modes (NSEventTrackingRunLoopMode, NSModalPanelRunLoopMode)
// are common modes, so input sources keep firing while a game pumps in them. On iOS they are
// unknown custom modes and UIKit/GameController input never arrives. Any non-default mode a game
// runs gets added to the common modes (logged once per mode).
static IMP gRunModeIMP;
static BOOL ShimRunMode(NSRunLoop *self, SEL _cmd, NSRunLoopMode mode, NSDate *limit) {
    static NSMutableSet *seen;
    if (mode && ![mode isEqualToString:NSDefaultRunLoopMode] && ![mode isEqualToString:NSRunLoopCommonModes]) {
        @synchronized (NSRunLoop.class) {
            if (!seen) seen = [NSMutableSet new];
            if (![seen containsObject:mode]) {
                [seen addObject:mode];
                CFRunLoopAddCommonMode(self.getCFRunLoop, (__bridge CFStringRef)mode);
                NSLog(@"SHIM run loop mode %@ added to common modes", mode);
            }
        }
    }
    return ((BOOL (*)(id, SEL, id, id))gRunModeIMP)(self, _cmd, mode, limit);
}

__attribute__((constructor)) static void ShimRunLoopModesInit(void) {
    for (NSString *m in @[@"NSEventTrackingRunLoopMode", @"NSModalPanelRunLoopMode"])
        CFRunLoopAddCommonMode(CFRunLoopGetMain(), (__bridge CFStringRef)m);
    gRunModeIMP = method_setImplementation(class_getInstanceMethod(NSRunLoop.class, @selector(runMode:beforeDate:)), (IMP)ShimRunMode);
}

// MARK: method tracing (Info.plist SHIMTrace: ["Class.selector", ...]): logs the first 20 calls of
// each listed method, then calls the original. For void methods with up to 4 pointer-sized args.
static NSMutableDictionary<NSString *, NSValue *> *gTraced;
static void ShimTraceIMP(id self, SEL _cmd, void *a, void *b, void *c, void *d) {
    IMP orig = NULL; NSString *key = nil;
    for (Class k = object_getClass(self); k && !orig; k = class_getSuperclass(k)) {
        key = [NSString stringWithFormat:@"%s %s", class_getName(k), sel_getName(_cmd)];
        orig = gTraced[key].pointerValue;
    }
    static NSMutableDictionary *counts;
    @synchronized (NSNull.null) {
        if (!counts) counts = [NSMutableDictionary new];
        int n = [counts[key] intValue] + 1; counts[key] = @(n);
        if (n <= 20) NSLog(@"SHIM trace -[%@] #%d arg=%p", key, n, a);
    }
    if (orig) ((void (*)(id, SEL, void *, void *, void *, void *))orig)(self, _cmd, a, b, c, d);
}

static void ShimInstallTraces(void) {
    gTraced = [NSMutableDictionary new];
    for (NSString *entry in NSBundle.mainBundle.infoDictionary[@"SHIMTrace"]) {
        NSArray *p = [entry componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ."]];
        Class c = NSClassFromString(p.firstObject);
        Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(p.lastObject)) : NULL;
        if (!m) { NSLog(@"SHIM trace: %@ not found", entry); continue; }
        NSString *key = [NSString stringWithFormat:@"%@ %@", p.firstObject, p.lastObject];
        gTraced[key] = [NSValue valueWithPointer:method_setImplementation(m, (IMP)ShimTraceIMP)];
        NSLog(@"SHIM trace on %@", entry);
    }
}

__attribute__((constructor)) static void ShimTraceInit(void) {
    if (!NSBundle.mainBundle.infoDictionary[@"SHIMTrace"]) return;
    // game classes come from the main executable, which is initialized after this library
    dispatch_async(dispatch_get_main_queue(), ^{ ShimInstallTraces(); });
}

// MARK: frame pacing log: what the game asks the display for (logged when the value changes)
static IMP gSetRange, gPresentMin, gDrawablePresentMin;
static void ShimLogPacing(NSString *what, double a, double b, double c) {
    static NSMutableDictionary *last;
    @synchronized (NSNull.null) {
        if (!last) last = [NSMutableDictionary new];
        NSString *v = [NSString stringWithFormat:@"%.4f %.4f %.4f", a, b, c];
        if ([last[what] isEqualToString:v]) return;
        last[what] = v;
    }
    NSLog(@"SHIM pacing %@: %.4f %.4f %.4f", what, a, b, c);
}
static void ShimSetRange(id self, SEL _cmd, CAFrameRateRange r) {
    ShimLogPacing(@"displayLink preferredFrameRateRange min/max/preferred", r.minimum, r.maximum, r.preferred);
    ((void (*)(id, SEL, CAFrameRateRange))gSetRange)(self, _cmd, r);
}
static void ShimPresentMin(id self, SEL _cmd, id drawable, CFTimeInterval d) {
    ShimLogPacing(@"commandBuffer presentDrawable afterMinimumDuration (ms)", d * 1000, 0, 0);
    ((void (*)(id, SEL, id, CFTimeInterval))gPresentMin)(self, _cmd, drawable, d);
}
static void ShimDrawablePresentMin(id self, SEL _cmd, CFTimeInterval d) {
    ShimLogPacing(@"drawable presentAfterMinimumDuration (ms)", d * 1000, 0, 0);
    ((void (*)(id, SEL, CFTimeInterval))gDrawablePresentMin)(self, _cmd, d);
}

__attribute__((constructor)) static void ShimPacingLogInit(void) {
    if (@available(iOS 17.0, *)) {
        Method m = class_getInstanceMethod(CAMetalDisplayLink.class, @selector(setPreferredFrameRateRange:));
        if (m) gSetRange = method_setImplementation(m, (IMP)ShimSetRange);
    }
}

// MARK: GameController diagnostics: does the game install input handlers, and do they fire?
#import <GameController/GameController.h>
static IMP gSetButtonHandler, gSetDpadHandler, gSetPadHandler;
static _Atomic int gGCHandlersSet, gGCFired;
static void ShimSetButtonHandler(id self, SEL _cmd, GCControllerButtonValueChangedHandler h) {
    if (atomic_fetch_add(&gGCHandlersSet, 1) < 3) NSLog(@"SHIM GC game set button handler on %@", [self localizedName] ?: NSStringFromClass([self class]));
    GCControllerButtonValueChangedHandler w = h ? ^(GCControllerButtonInput *b, float v, BOOL p) {
        if (atomic_fetch_add(&gGCFired, 1) < 5) NSLog(@"SHIM GC button handler fired %@ %.2f", b.localizedName, v);
        h(b, v, p);
    } : nil;
    ((void (*)(id, SEL, id))gSetButtonHandler)(self, _cmd, w);
}
static void ShimSetDpadHandler(id self, SEL _cmd, GCControllerDirectionPadValueChangedHandler h) {
    if (atomic_fetch_add(&gGCHandlersSet, 1) < 3) NSLog(@"SHIM GC game set dpad handler");
    GCControllerDirectionPadValueChangedHandler w = h ? ^(GCControllerDirectionPad *d, float x, float y) {
        if (atomic_fetch_add(&gGCFired, 1) < 5) NSLog(@"SHIM GC dpad handler fired %.2f %.2f", x, y);
        h(d, x, y);
    } : nil;
    ((void (*)(id, SEL, id))gSetDpadHandler)(self, _cmd, w);
}
static void ShimSetPadHandler(id self, SEL _cmd, GCExtendedGamepadValueChangedHandler h) {
    NSLog(@"SHIM GC game set extendedGamepad handler");
    GCExtendedGamepadValueChangedHandler w = h ? ^(GCExtendedGamepad *g, GCControllerElement *e) {
        if (atomic_fetch_add(&gGCFired, 1) < 5) NSLog(@"SHIM GC gamepad handler fired");
        h(g, e);
    } : nil;
    ((void (*)(id, SEL, id))gSetPadHandler)(self, _cmd, w);
}
__attribute__((constructor)) static void HookGCHandlers(void) {
    gSetButtonHandler = method_setImplementation(class_getInstanceMethod(GCControllerButtonInput.class, @selector(setValueChangedHandler:)), (IMP)ShimSetButtonHandler);
    gSetDpadHandler = method_setImplementation(class_getInstanceMethod(GCControllerDirectionPad.class, @selector(setValueChangedHandler:)), (IMP)ShimSetDpadHandler);
    gSetPadHandler = method_setImplementation(class_getInstanceMethod(GCExtendedGamepad.class, @selector(setValueChangedHandler:)), (IMP)ShimSetPadHandler);
}
