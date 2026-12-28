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
// Once a second: "SHIM STATS fps=.. cpu=.. mem=.. avail=.. threads=.. thermal=.."
// (Info.plist SHIMStats). fps counts CAMetalLayer drawables handed out; cpu sums all threads
// (100 = one core); mem is the physical footprint iOS's memory limit is measured against;
// avail is what's left before that limit.
#import <Foundation/Foundation.h>
#import <GameController/GameController.h>
#import <QuartzCore/CAMetalLayer.h>
#import <mach/mach.h>
#import <objc/runtime.h>
#import <os/proc.h>
#import <stdatomic.h>

static atomic_uint gDrawables;
static atomic_uint gNativeDrawables;
static atomic_uint gFgDrawables;
static atomic_bool gStatsHudEnabled;
static IMP gNextDrawable;
static __thread BOOL gTlsInFgNextDrawable = NO;

extern void ShimFgOnEngineNextDrawable(CAMetalLayer *layer, id<CAMetalDrawable> drawable);

__attribute__((visibility("default"))) void ShimSetStatsMetalHudEnabled(BOOL on) {
    atomic_store(&gStatsHudEnabled, on);
}

__attribute__((visibility("default"))) id<CAMetalDrawable> ShimAcquireFgInterpDrawable(CAMetalLayer *layer) {
    if (!layer || !gNextDrawable) return nil;
    gTlsInFgNextDrawable = YES;
    id<CAMetalDrawable> d = ((id (*)(id, SEL))gNextDrawable)(layer, @selector(nextDrawable));
    gTlsInFgNextDrawable = NO;
    if (d) {
        atomic_fetch_add(&gDrawables, 1);
        atomic_fetch_add(&gFgDrawables, 1);
    }
    return d;
}

static id ShimNextDrawable(id self, SEL _cmd) {
    CAMetalLayer *ml = (CAMetalLayer *)self;
    BOOL hud = atomic_load(&gStatsHudEnabled);
    static NSDictionary *sDefaultHudProps = nil;
    static BOOL sLastAppliedHud = NO;
    static BOOL sAppliedOnce = NO;
    if (!sDefaultHudProps) sDefaultHudProps = @{@"mode": @"default"};
    if (!sAppliedOnce || hud != sLastAppliedHud || (hud && !ml.developerHUDProperties) || (!hud && ml.developerHUDProperties)) {
        sAppliedOnce = YES;
        sLastAppliedHud = hud;
        ml.developerHUDProperties = hud ? sDefaultHudProps : nil;
    }
    id<CAMetalDrawable> d = ((id (*)(id, SEL))gNextDrawable)(self, _cmd);
    if (d) {
        atomic_fetch_add(&gDrawables, 1);
        if (gTlsInFgNextDrawable) {
            atomic_fetch_add(&gFgDrawables, 1);
        } else {
            atomic_fetch_add(&gNativeDrawables, 1);
            ShimFgOnEngineNextDrawable(ml, d);
        }
    }
    return d;
}

static double CPUPercent(int *threadCount) {
    thread_act_array_t threads;
    mach_msg_type_number_t count;
    if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS) return -1;
    double total = 0;
    for (mach_msg_type_number_t i = 0; i < count; i++) {
        thread_basic_info_data_t info;
        mach_msg_type_number_t n = THREAD_BASIC_INFO_COUNT;
        if (thread_info(threads[i], THREAD_BASIC_INFO, (thread_info_t)&info, &n) == KERN_SUCCESS && !(info.flags & TH_FLAGS_IDLE))
            total += info.cpu_usage * 100.0 / TH_USAGE_SCALE;
        mach_port_deallocate(mach_task_self(), threads[i]);
    }
    vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(thread_t));
    *threadCount = count;
    return total;
}

static _Atomic unsigned gLoops;

static double FootprintMB(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    return task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &n) == KERN_SUCCESS ? info.phys_footprint / 1048576.0 : -1;
}

__attribute__((constructor)) static void ShimStatsInit(void) {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    BOOL initHud = ([ud objectForKey:@"SHIMMetalHudEnabled"] != nil && [ud boolForKey:@"SHIMMetalHudResetV4"])
        ? [ud boolForKey:@"SHIMMetalHudEnabled"]
        : [NSBundle.mainBundle.infoDictionary[@"MetalHudEnabled"] boolValue];
    atomic_store(&gStatsHudEnabled, initHud);
    NSNumber *on = NSBundle.mainBundle.infoDictionary[@"SHIMStats"];
    if (on && !on.boolValue) return;
    gNextDrawable = method_setImplementation(class_getInstanceMethod(CAMetalLayer.class, @selector(nextDrawable)), (IMP)ShimNextDrawable);
    // main run-loop passes per second: ~0 means the main thread never returns to deliver input
    CFRunLoopAddObserver(CFRunLoopGetMain(), CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeSources, true, 0,
        ^(CFRunLoopObserverRef o, CFRunLoopActivity a) { atomic_fetch_add(&gLoops, 1); }), kCFRunLoopCommonModes);
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC, NSEC_PER_SEC / 10);
    dispatch_source_set_event_handler(timer, ^{
        static const char *thermal[] = {"nominal", "fair", "serious", "critical"};
        int threads = 0;
        double cpu = CPUPercent(&threads);
        NSLog(@"SHIM STATS fps=%u (native=%u fg=%u) cpu=%.0f mem=%.0f avail=%.0f threads=%d controllers=%lu loops=%u thermal=%s",
              atomic_exchange(&gDrawables, 0), atomic_exchange(&gNativeDrawables, 0), atomic_exchange(&gFgDrawables, 0),
              cpu, FootprintMB(), os_proc_available_memory() / 1048576.0, threads, (unsigned long)GCController.controllers.count, atomic_exchange(&gLoops, 0),
              thermal[MIN(3, (int)NSProcessInfo.processInfo.thermalState)]);
    });
    dispatch_resume(timer);
    static dispatch_source_t keep;
    keep = timer;
    (void)keep;
}

// MARK: game controllers as iOS reports them (main thread), to compare with what the game sees
__attribute__((constructor)) static void ShimControllerLogInit(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:GCControllerDidConnectNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        NSLog(@"SHIM GC controller connected: %@ (now %lu)", [n.object vendorName], (unsigned long)GCController.controllers.count);
    }];
    dispatch_async(dispatch_get_main_queue(), ^{
        NSLog(@"SHIM GC controllers at startup (main thread): %lu", (unsigned long)GCController.controllers.count);
    });
}
