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
#import <stdatomic.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <Metal/Metal.h>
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
static atomic_int gLibDataOk, gLibDataRetried, gLibDataFail, gBufOk, gBufFail, gBufBprOk, gBufBprFail;
static atomic_long gDrawPrim, gDrawIdx, gDrawIdxInst, gDrawIdxBaseV, gDrawIndir, gDispatchTG, gDispatchThr;
static NSMutableDictionary<NSString *, NSNumber *> *gTexViewHist;

static void ShimRecordTexView(MTLPixelFormat src, MTLPixelFormat req, MTLPixelFormat fin, BOOL ok) {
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

    // Depth / Stencil views: Depth32Float_Stencil8 (260) can be viewed as X32_Stencil8 (261) or Depth32Float (252)
    if (a == 260 && (b == 261 || b == 252)) return YES;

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
    if (!desc) return;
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

static void ShimDumpTexMetrics(const char *tag) {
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
    if ([NSBundle.mainBundle.infoDictionary[@"SHIMCaptureFrames"] boolValue]) {
        fbOnly = NO;
    }
    ((void (*)(id, SEL, BOOL))gSetFBOnly)(self, _cmd, fbOnly);
}

static IMP gPresentDrawable, gPresentDrawableAtTime, gPresentDrawableMinDur, gDrawablePresent, gDrawablePresentAtTime, gDrawablePresentMinDur;
static id<MTLCommandQueue> gShotQueue;
static CFAbsoluteTime gAppLaunchTime = 0;
static atomic_int gNextShotIdx = 0;
static const double kShotTimes[] = {24.0, 40.0, 50.0, 62.0};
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

static void ShimMaybeCaptureDrawable(id<MTLCommandBuffer> cb, id<MTLDrawable> drawable, const char *via) {
    if (gAppLaunchTime <= 0 || ![NSBundle.mainBundle.infoDictionary[@"SHIMCaptureFrames"] boolValue]) return;
    static int sLoggedVia;
    if (sLoggedVia++ < 3) {
        NSLog(@"SHIM PRESENT seen via=%s cb=%p drawable=%p (%@)", via, cb, drawable, NSStringFromClass(object_getClass(drawable)));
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
    if (pso) atomic_fetch_add(&gRpsOk, 1);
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
    if (pso) atomic_fetch_add(&gRpsOk, 1);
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
        if (pso) atomic_fetch_add(&gRpsOk, 1);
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
        if (pso) atomic_fetch_add(&gRpsOk, 1);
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
    id pso = ((id (*)(id, SEL, id, NSError **))gNewCPS)(self, _cmd, fn, &e);
    if (pso) atomic_fetch_add(&gCpsOk, 1);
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
    id pso = ((id (*)(id, SEL, id, MTLPipelineOption, id *, NSError **))gNewCPSOpts)(self, _cmd, fn, opts, refl, &e);
    if (pso) atomic_fetch_add(&gCpsOk, 1);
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
    ((void (*)(id, SEL, id, MTLNewComputePipelineStateCompletionHandler))gNewCPSCB)(self, _cmd, fn, ^(id<MTLComputePipelineState> pso, NSError *e) {
        if (pso) atomic_fetch_add(&gCpsOk, 1);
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
    ((void (*)(id, SEL, id, MTLPipelineOption, MTLNewComputePipelineStateWithReflectionCompletionHandler))gNewCPSOptsCB)(self, _cmd, fn, opts, ^(id<MTLComputePipelineState> pso, MTLAutoreleasedComputePipelineReflection refl, NSError *e) {
        if (pso) atomic_fetch_add(&gCpsOk, 1);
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
    id pso = ((id (*)(id, SEL, id, MTLPipelineOption, id *, NSError **))gNewCPSDesc)(self, _cmd, desc, opts, refl, &e);
    if (pso) atomic_fetch_add(&gCpsOk, 1);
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
    ((void (*)(id, SEL, id, MTLPipelineOption, MTLNewComputePipelineStateWithReflectionCompletionHandler))gNewCPSDescCB)(self, _cmd, desc, opts, ^(id<MTLComputePipelineState> pso, MTLAutoreleasedComputePipelineReflection refl, NSError *e) {
        if (pso) atomic_fetch_add(&gCpsOk, 1);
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

static BOOL ShimFormatSupportsPixelFormatView(MTLPixelFormat fmt) {
    switch (fmt) {
        case MTLPixelFormatRGBA8Unorm:
        case MTLPixelFormatRGBA8Unorm_sRGB:
        case MTLPixelFormatBGRA8Unorm:
        case MTLPixelFormatBGRA8Unorm_sRGB:
        case MTLPixelFormatR8Unorm:
        case MTLPixelFormatR8Unorm_sRGB:
        case MTLPixelFormatRG8Unorm:
        case MTLPixelFormatRG8Unorm_sRGB:
        case 260: // Depth32Float_Stencil8
        case 130: case 131: // BC1
        case 132: case 133: // BC2
        case 134: case 135: // BC3
        case 152: case 153: // BC7
            return YES;
        default:
            return (fmt >= 186 && fmt <= 218); // ASTC sRGB/LDR pairs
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
    // Only request MTLTextureUsagePixelFormatView when the texture can legally be viewed
    // with a different pixel format (sRGB/linear or depth/stencil) and is NOT memoryless.
    // Avoids disabling Apple Silicon lossless compression on unrelated render targets & buffers.
    if (desc.storageMode != MTLStorageModeMemoryless &&
        (desc.usage & MTLTextureUsageShaderRead) &&
        !(desc.usage == (MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead) &&
          desc.pixelFormat != 260 &&
          desc.pixelFormat != MTLPixelFormatRGBA8Unorm &&
          desc.pixelFormat != MTLPixelFormatBGRA8Unorm) &&
        ShimFormatSupportsPixelFormatView(desc.pixelFormat)) {
        desc.usage |= MTLTextureUsagePixelFormatView;
    }
}

static IMP gTexSetMode, gTexSetOpts, gHeapSetMode, gHeapSetOpts;
static IMP gDevHeapTexSizeAlign, gDevNewTex, gDevNewTexIOSurface, gDevNewHeap;
static IMP gHeapNewBuf, gHeapNewBufOffset, gHeapNewTex, gHeapNewTexOffset;
static IMP gTexValidateWithDevice;

static IMP gBufLen, gBufBytes, gBufNoCopy, gHeapBufSizeAlign, gBufNewTexOffsetBPR;
static id ShimNewTexOffsetBPR(id self, SEL _cmd, MTLTextureDescriptor *desc, NSUInteger offset, NSUInteger bpr) {
    id<MTLBuffer> buf = (id<MTLBuffer>)self;
    ShimSanitizeTexDesc(desc, "buf newTextureWithDescriptor:offset:bytesPerRow:");
    // Enforce linear texture rules on iOS Metal
    NSUInteger align = [buf.device minimumLinearTextureAlignmentForPixelFormat:desc.pixelFormat];
    if (align == 0) align = 16;
    static atomic_int sAlignWarn, sOddH;
    if ((offset % align) != 0 || (bpr % align) != 0 || (offset + bpr * desc.height) > buf.length) {
        int n = atomic_fetch_add(&sAlignWarn, 1);
        if (n < 20) {
            NSLog(@"SHIM TEX [buf_bpr] ALIGN/BOUNDS ISSUE #%d: fmt=%lu %lux%lu off=%lu bpr=%lu align=%lu bufLen=%lu",
                  n, (unsigned long)desc.pixelFormat, (unsigned long)desc.width, (unsigned long)desc.height,
                  (unsigned long)offset, (unsigned long)bpr, (unsigned long)align, (unsigned long)buf.length);
        }
    }
    if (desc.height > 1 && desc.width < 16) {
        int n = atomic_fetch_add(&sOddH, 1);
        if (n < 10) {
            NSLog(@"SHIM TEX [buf_bpr] WEIRD ASPECT #%d: fmt=%lu %lux%lu off=%lu bpr=%lu bufLen=%lu",
                  n, (unsigned long)desc.pixelFormat, (unsigned long)desc.width, (unsigned long)desc.height,
                  (unsigned long)offset, (unsigned long)bpr, (unsigned long)buf.length);
        }
    }
    if (desc.textureType == MTLTextureType2D) {
        desc.allowGPUOptimizedContents = NO;
    }
    id tex = ((id (*)(id, SEL, MTLTextureDescriptor *, NSUInteger, NSUInteger))gBufNewTexOffsetBPR)(self, _cmd, desc, offset, bpr);
    if (tex) atomic_fetch_add(&gBufBprOk, 1); else atomic_fetch_add(&gBufBprFail, 1);
    ShimRecordTexMetric(desc, tex);
    static int sBprLog;
    if (!tex || sBprLog < 10) {
        sBprLog++;
        NSLog(@"SHIM TEX [buf_bpr] %@ type=%lu fmt=%lu %lux%lu offset=%lu bpr=%lu align=%lu bufLen=%lu bufMode=%lu descMode=%lu usage=0x%lx",
              tex ? @"OK" : @"FAILED(nil)",
              (unsigned long)desc.textureType, (unsigned long)desc.pixelFormat,
              (unsigned long)desc.width, (unsigned long)desc.height,
              (unsigned long)offset, (unsigned long)bpr, (unsigned long)align,
              (unsigned long)buf.length, (unsigned long)buf.storageMode,
              (unsigned long)desc.storageMode, (unsigned long)desc.usage);
    }
    return tex;
}

static IMP gRE_DrawPrim, gRE_DrawPrimInst, gRE_DrawPrimInstBase, gRE_DrawPrimIndir;
static IMP gRE_DrawIdx, gRE_DrawIdxInst, gRE_DrawIdxInstBase, gRE_DrawIdxIndir;
static IMP gCE_DispatchTG, gCE_DispatchThr;

static void ShimRE_DrawPrim(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger s, NSUInteger c) {
    atomic_fetch_add(&gDrawPrim, 1);
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, NSUInteger))gRE_DrawPrim)(self, _cmd, t, s, c);
}
static void ShimRE_DrawPrimInst(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger s, NSUInteger c, NSUInteger ic) {
    atomic_fetch_add(&gDrawPrim, 1);
    if (ic > 1) atomic_fetch_add(&gDrawIdxInst, 1);
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, NSUInteger, NSUInteger))gRE_DrawPrimInst)(self, _cmd, t, s, c, ic);
}
static void ShimRE_DrawPrimInstBase(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger s, NSUInteger c, NSUInteger ic, NSUInteger bi) {
    atomic_fetch_add(&gDrawPrim, 1);
    if (ic > 1) atomic_fetch_add(&gDrawIdxInst, 1);
    if (bi != 0) atomic_fetch_add(&gDrawIdxBaseV, 1);
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, NSUInteger, NSUInteger, NSUInteger))gRE_DrawPrimInstBase)(self, _cmd, t, s, c, ic, bi);
}
static void ShimRE_DrawPrimIndir(id self, SEL _cmd, MTLPrimitiveType t, id<MTLBuffer> b, NSUInteger o) {
    atomic_fetch_add(&gDrawIndir, 1);
    ((void (*)(id, SEL, MTLPrimitiveType, id, NSUInteger))gRE_DrawPrimIndir)(self, _cmd, t, b, o);
}
static void ShimRE_DrawIdx(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger ic, MTLIndexType it, id<MTLBuffer> ib, NSUInteger io) {
    atomic_fetch_add(&gDrawIdx, 1);
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, MTLIndexType, id, NSUInteger))gRE_DrawIdx)(self, _cmd, t, ic, it, ib, io);
}
static void ShimRE_DrawIdxInst(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger ic, MTLIndexType it, id<MTLBuffer> ib, NSUInteger io, NSUInteger inst) {
    atomic_fetch_add(&gDrawIdx, 1);
    if (inst > 1) atomic_fetch_add(&gDrawIdxInst, 1);
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, MTLIndexType, id, NSUInteger, NSUInteger))gRE_DrawIdxInst)(self, _cmd, t, ic, it, ib, io, inst);
}
static void ShimRE_DrawIdxInstBase(id self, SEL _cmd, MTLPrimitiveType t, NSUInteger ic, MTLIndexType it, id<MTLBuffer> ib, NSUInteger io, NSUInteger inst, NSInteger bv, NSUInteger bi) {
    atomic_fetch_add(&gDrawIdx, 1);
    if (inst > 1) atomic_fetch_add(&gDrawIdxInst, 1);
    if (bv != 0 || bi != 0) atomic_fetch_add(&gDrawIdxBaseV, 1);
    ((void (*)(id, SEL, MTLPrimitiveType, NSUInteger, MTLIndexType, id, NSUInteger, NSUInteger, NSInteger, NSUInteger))gRE_DrawIdxInstBase)(self, _cmd, t, ic, it, ib, io, inst, bv, bi);
}
static void ShimRE_DrawIdxIndir(id self, SEL _cmd, MTLPrimitiveType t, MTLIndexType it, id<MTLBuffer> ib, NSUInteger io, id<MTLBuffer> ind, NSUInteger indo) {
    atomic_fetch_add(&gDrawIndir, 1);
    ((void (*)(id, SEL, MTLPrimitiveType, MTLIndexType, id, NSUInteger, id, NSUInteger))gRE_DrawIdxIndir)(self, _cmd, t, it, ib, io, ind, indo);
}
static void ShimCE_DispatchTG(id self, SEL _cmd, MTLSize g, MTLSize t) {
    atomic_fetch_add(&gDispatchTG, 1);
    ((void (*)(id, SEL, MTLSize, MTLSize))gCE_DispatchTG)(self, _cmd, g, t);
}
static void ShimCE_DispatchThr(id self, SEL _cmd, MTLSize g, MTLSize t) {
    atomic_fetch_add(&gDispatchThr, 1);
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

static BOOL ShimMFXSupportsDevice(id self, SEL _cmd, id device) {
    return NO;
}

__attribute__((constructor)) static void ShimAbsorbInit(void) {
    // Disable MetalFX Temporal/Spatial upscaler so Stray uses native BuiltIn AA instead of
    // MTLFXTemporalScaler (which cost 70-150 ms/frame and caused black disocclusion boxes on birds/cat ears).
    for (NSString *mfxClsName in @[@"MTLFXTemporalScalerDescriptor", @"MTLFXSpatialScalerDescriptor"]) {
        Class mc = NSClassFromString(mfxClsName);
        if (mc) {
            Class meta = object_getClass(mc);
            Method m = class_getClassMethod(mc, @selector(supportsDevice:));
            if (m) {
                method_setImplementation(m, (IMP)ShimMFXSupportsDevice);
            } else {
                class_addMethod(meta, @selector(supportsDevice:), (IMP)ShimMFXSupportsDevice, "B@:@");
            }
            NSLog(@"SHIM disabled %@.supportsDevice: -> NO (using native BuiltIn AA)", mfxClsName);
        }
    }
    if ([NSBundle.mainBundle.infoDictionary[@"SHIMNoEarlyMetal"] boolValue]) { NSLog(@"SHIM early Metal setup skipped"); return; }
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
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
    // Log any GPU command buffer error immediately only when diagnostics/capture are enabled.
    if (probeCB && infoCap) {
        Class cbCls = object_getClass(probeCB);
        static IMP gOrigCommit;
        static atomic_int gCBErrLog;
        IMP shimCommit = imp_implementationWithBlock(^(id selfCB) {
            [(id<MTLCommandBuffer>)selfCB addCompletedHandler:^(id<MTLCommandBuffer> done) {
                if (done.status == MTLCommandBufferStatusError || done.error) {
                    int n = atomic_fetch_add(&gCBErrLog, 1);
                    if (n < 30) {
                        NSLog(@"SHIM GPU CB ERROR #%d status=%lu err=%@", n, (unsigned long)done.status, done.error);
                    }
                }
            }];
            ((void (*)(id, SEL))gOrigCommit)(selfCB, @selector(commit));
        });
        gOrigCommit = Swap(cbCls, @selector(commit), shimCommit);
        Class superCB = class_getSuperclass(cbCls);
        if (!gOrigCommit && superCB) gOrigCommit = Swap(superCB, @selector(commit), shimCommit);
        NSLog(@"SHIM GPU CB error monitor installed on %@ (orig=%p)", NSStringFromClass(cbCls), gOrigCommit);
    }
    if ([NSBundle.mainBundle.infoDictionary[@"SHIMCaptureFrames"] boolValue]) {
        gSetFBOnly = Swap(CAMetalLayer.class, @selector(setFramebufferOnly:), (IMP)ShimSetFBOnly);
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
    for (NSNumber *t in @[@20.0, @45.0, @64.0]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t.doubleValue * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            char tag[16]; snprintf(tag, sizeof tag, "t=%.0fs", t.doubleValue);
            ShimDumpTexMetrics(tag);
        });
    }
    id<MTLBlitCommandEncoder> probeBlit = [probeCB blitCommandEncoder];
    if (probeBlit) {
        Class blitCls = object_getClass(probeBlit);
        ShimAbsorbMissing(blitCls);
        class_replaceMethod(blitCls, @selector(synchronizeResource:), (IMP)ShimBlitSyncResource, "v@:@");
        class_replaceMethod(blitCls, @selector(synchronizeTexture:slice:level:), (IMP)ShimBlitSyncTexture, "v@:@QQ");
        [probeBlit endEncoding];
    }
    if (infoCap) {
        id<MTLComputeCommandEncoder> probeCE = [probeCB computeCommandEncoder];
        if (probeCE) {
            Class ceCls = object_getClass(probeCE);
            gCE_DispatchTG = Swap(ceCls, @selector(dispatchThreadgroups:threadsPerThreadgroup:), (IMP)ShimCE_DispatchTG);
            gCE_DispatchThr = Swap(ceCls, @selector(dispatchThreads:threadsPerThreadgroup:), (IMP)ShimCE_DispatchThr);
            [probeCE endEncoding];
        }
        MTLRenderPassDescriptor *probeRPD = [MTLRenderPassDescriptor renderPassDescriptor];
        if (probeTex) {
            probeRPD.colorAttachments[0].texture = probeTex;
            probeRPD.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            probeRPD.colorAttachments[0].storeAction = MTLStoreActionDontCare;
            id<MTLRenderCommandEncoder> probeRE = [probeCB renderCommandEncoderWithDescriptor:probeRPD];
            if (probeRE) {
                Class reCls = object_getClass(probeRE);
                gRE_DrawPrim = Swap(reCls, @selector(drawPrimitives:vertexStart:vertexCount:), (IMP)ShimRE_DrawPrim);
                gRE_DrawPrimInst = Swap(reCls, @selector(drawPrimitives:vertexStart:vertexCount:instanceCount:), (IMP)ShimRE_DrawPrimInst);
                gRE_DrawPrimInstBase = Swap(reCls, @selector(drawPrimitives:vertexStart:vertexCount:instanceCount:baseInstance:), (IMP)ShimRE_DrawPrimInstBase);
                gRE_DrawPrimIndir = Swap(reCls, @selector(drawPrimitives:indirectBuffer:indirectBufferOffset:), (IMP)ShimRE_DrawPrimIndir);
                gRE_DrawIdx = Swap(reCls, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:), (IMP)ShimRE_DrawIdx);
                gRE_DrawIdxInst = Swap(reCls, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:), (IMP)ShimRE_DrawIdxInst);
                gRE_DrawIdxInstBase = Swap(reCls, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:baseVertex:baseInstance:), (IMP)ShimRE_DrawIdxInstBase);
                gRE_DrawIdxIndir = Swap(reCls, @selector(drawIndexedPrimitives:indexType:indexBuffer:indexBufferOffset:indirectBuffer:indirectBufferOffset:), (IMP)ShimRE_DrawIdxIndir);
                [probeRE endEncoding];
                NSLog(@"SHIM DRAW hooks: re=%@ ce=%@ idx=%p inst=%p baseV=%p indir=%p tg=%p",
                      NSStringFromClass(reCls), probeCE ? NSStringFromClass(object_getClass(probeCE)) : @"nil",
                      gRE_DrawIdx, gRE_DrawIdxInst, gRE_DrawIdxInstBase, gRE_DrawIdxIndir, gCE_DispatchTG);
            }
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
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    id<MTLCommandBuffer> cb = [[dev newCommandQueue] commandBuffer];
    Method pm = cb ? class_getInstanceMethod(object_getClass(cb), @selector(presentDrawable:afterMinimumDuration:)) : NULL;
    if (pm) gPresentMin = method_setImplementation(pm, (IMP)ShimPresentMin);
    CAMetalLayer *layer = [CAMetalLayer layer];
    layer.device = dev; layer.drawableSize = CGSizeMake(16, 16);
    id<CAMetalDrawable> d = [layer nextDrawable];
    Method dm = d ? class_getInstanceMethod(object_getClass(d), @selector(presentAfterMinimumDuration:)) : NULL;
    if (dm) gDrawablePresentMin = method_setImplementation(dm, (IMP)ShimDrawablePresentMin);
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
