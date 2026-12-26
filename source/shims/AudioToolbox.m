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
// AudioToolbox shim for iOS — adapts macOS AudioUnit / AUGraph calls in UE4's FCoreAudioDevice
// and BinkOpenCoreAudio to iOS RemoteIO + AVAudioSession.
//
// Disassembly of FCoreAudioDevice::InitializeHardware (0x103a43268) confirmed Stray requests:
//   - {'auou', 'def ', 'appl'}  (kAudioUnitSubType_DefaultOutput -> macOS-only!)
//   - {'aumx', '3dmx', 'appl'}  (3DMixer, 65 input elements)
//   - {'aumx', 'mxmx', 'appl'}  (MatrixMixer, 16 input elements, 1 output element)
//   - {'aufc', 'conv', 'appl'}  (AUConverter)
//   - {'aufx', 'lpas', 'appl'}  (LowPassFilter)
//
// On iOS:
//   - kAudioUnitSubType_DefaultOutput ('def ') and kAudioUnitSubType_HALOutput ('ahal') do NOT exist;
//     they must be mapped to kAudioUnitSubType_RemoteIO ('rioc').
//   - kAudioUnitSubType_MatrixMixer ('mxmx') may not exist; fall back to MultiChannelMixer ('mcmx').
//   - kAudioOutputUnitProperty_CurrentDevice (2000) is macOS-only and returns noErr on iOS RemoteIO.

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <dlfcn.h>

#define EXPORT __attribute__((visibility("default")))

enum {
    kShimSubTypeDefaultOutput = 'def ',
    kShimSubTypeHALOutput     = 'ahal',
    kShimSubTypeSystemOutput  = 'sys ',
    kShimSubTypeMatrixMixer   = 'mxmx',
    kShimPropCurrentDevice    = 2000, // kAudioOutputUnitProperty_CurrentDevice (macOS)
};

static void *RealAudioToolbox(const char *sym) {
    static void *h = NULL;
    if (!h) {
        h = dlopen("/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox", RTLD_LAZY);
    }
    return h ? dlsym(h, sym) : NULL;
}

static AudioComponentDescription ShimRemapComponentDesc(AudioComponentDescription desc) {
    if (desc.componentType == kAudioUnitType_Output) {
        if (desc.componentSubType == kShimSubTypeDefaultOutput ||
            desc.componentSubType == kShimSubTypeHALOutput ||
            desc.componentSubType == kShimSubTypeSystemOutput) {
            static BOOL logged;
            if (!logged) {
                logged = YES;
                NSLog(@"SHIM AudioToolbox: remapping macOS output AudioUnit (0x%08x) -> RemoteIO",
                      (unsigned)desc.componentSubType);
            }
            desc.componentSubType = kAudioUnitSubType_RemoteIO;
        }
    }
    return desc;
}

EXPORT AudioComponent AudioComponentFindNext(AudioComponent inComponent, const AudioComponentDescription *inDesc) {
    AudioComponent (*real)(AudioComponent, const AudioComponentDescription *) = RealAudioToolbox("AudioComponentFindNext");
    if (!real) return NULL;
    if (!inDesc) return real(inComponent, NULL);

    AudioComponentDescription mapped = ShimRemapComponentDesc(*inDesc);
    AudioComponent comp = real(inComponent, &mapped);
    if (!comp && mapped.componentType == kAudioUnitType_Mixer && mapped.componentSubType == kShimSubTypeMatrixMixer) {
        NSLog(@"SHIM AudioToolbox: MatrixMixer unavailable on iOS, falling back to MultiChannelMixer");
        mapped.componentSubType = kAudioUnitSubType_MultiChannelMixer;
        comp = real(inComponent, &mapped);
    }
    if (!comp) {
        NSLog(@"SHIM AudioToolbox: AudioComponentFindNext miss for type='%.4s' sub='%.4s' mfg='%.4s'",
              (const char *)&(uint32_t){OSSwapHostToBigInt32(inDesc->componentType)},
              (const char *)&(uint32_t){OSSwapHostToBigInt32(inDesc->componentSubType)},
              (const char *)&(uint32_t){OSSwapHostToBigInt32(inDesc->componentManufacturer)});
    }
    return comp;
}

EXPORT OSStatus AUGraphAddNode(AUGraph inGraph, const AudioComponentDescription *inDescription, AUNode *outNode) {
    OSStatus (*real)(AUGraph, const AudioComponentDescription *, AUNode *) = RealAudioToolbox("AUGraphAddNode");
    if (!real) return -1;
    if (!inDescription) return real(inGraph, NULL, outNode);

    AudioComponentDescription mapped = ShimRemapComponentDesc(*inDescription);
    OSStatus err = real(inGraph, &mapped, outNode);
    if (err != noErr && mapped.componentType == kAudioUnitType_Mixer && mapped.componentSubType == kShimSubTypeMatrixMixer) {
        NSLog(@"SHIM AudioToolbox: AUGraphAddNode(MatrixMixer) failed (%d), falling back to MultiChannelMixer", (int)err);
        mapped.componentSubType = kAudioUnitSubType_MultiChannelMixer;
        err = real(inGraph, &mapped, outNode);
    }
    if (err != noErr) {
        NSLog(@"SHIM AudioToolbox: AUGraphAddNode type='%.4s' sub='%.4s' failed: %d",
              (const char *)&(uint32_t){OSSwapHostToBigInt32(inDescription->componentType)},
              (const char *)&(uint32_t){OSSwapHostToBigInt32(inDescription->componentSubType)},
              (int)err);
    }
    return err;
}

EXPORT OSStatus AudioUnitSetProperty(
    AudioUnit inUnit,
    AudioUnitPropertyID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    const void *inData,
    UInt32 inDataSize)
{
    OSStatus (*real)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, const void *, UInt32) =
        RealAudioToolbox("AudioUnitSetProperty");
    if (!real) return -1;

    if (inID == kShimPropCurrentDevice) {
        // macOS-only output device selector; RemoteIO always binds to the active AVAudioSession route.
        return noErr;
    }

    OSStatus err = real(inUnit, inID, inScope, inElement, inData, inDataSize);
    if (err != noErr && inID == kAudioUnitProperty_StreamFormat && inData && inDataSize >= sizeof(AudioStreamBasicDescription)) {
        // On iOS RemoteIO / MultiChannelMixer, retry with 2-channel stereo if 6-channel surround is rejected.
        AudioStreamBasicDescription asbd = *(const AudioStreamBasicDescription *)inData;
        if (asbd.mChannelsPerFrame > 2) {
            asbd.mChannelsPerFrame = 2;
            if (!(asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved)) {
                asbd.mBytesPerFrame = asbd.mChannelsPerFrame * (asbd.mBitsPerChannel / 8);
                asbd.mBytesPerPacket = asbd.mBytesPerFrame * (asbd.mFramesPerPacket ? asbd.mFramesPerPacket : 1);
            }
            OSStatus retry = real(inUnit, inID, inScope, inElement, &asbd, sizeof(asbd));
            if (retry == noErr) {
                static BOOL logged;
                if (!logged) {
                    logged = YES;
                    NSLog(@"SHIM AudioToolbox: downmixed AudioUnit stream format (>2 ch -> 2 ch stereo)");
                }
                return noErr;
            }
        }
    }
    if (err != noErr && inID == kAudioUnitProperty_ElementCount && inData && inDataSize >= sizeof(UInt32)) {
        NSLog(@"SHIM AudioToolbox: AudioUnitSetProperty(ElementCount=%u, scope=%u) failed: %d",
              (unsigned)*(const UInt32 *)inData, (unsigned)inScope, (int)err);
    }
    if (err != noErr && (inID == 3006 /* kAudioUnitProperty_MatrixLevels */ ||
                         inID == 3000 /* kAudioUnitProperty_MatrixDimensions */)) {
        // MultiChannelMixer fallback does not implement MatrixMixer matrix-level properties.
        static BOOL loggedMatrix;
        if (!loggedMatrix) {
            loggedMatrix = YES;
            NSLog(@"SHIM AudioToolbox: ignoring unsupported MatrixMixer property %u (err=%d)", (unsigned)inID, (int)err);
        }
        return noErr;
    }
    return err;
}

EXPORT OSStatus AudioUnitGetProperty(
    AudioUnit inUnit,
    AudioUnitPropertyID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    void *outData,
    UInt32 *ioDataSize)
{
    OSStatus (*real)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, void *, UInt32 *) =
        RealAudioToolbox("AudioUnitGetProperty");
    if (!real) return -1;

    if (inID == kShimPropCurrentDevice && outData && ioDataSize && *ioDataSize >= sizeof(UInt32)) {
        // Match CoreAudio.m synthetic output device ID ('SHAD') on iOS RemoteIO.
        *(UInt32 *)outData = 0x53484144u;
        *ioDataSize = sizeof(UInt32);
        return noErr;
    }
    return real(inUnit, inID, inScope, inElement, outData, ioDataSize);
}

static void ShimEnsureAudioSessionActive(const char *caller) {
    NSError *err = nil;
    if (![[AVAudioSession sharedInstance] setActive:YES error:&err]) {
        NSLog(@"SHIM AudioToolbox (%s): AVAudioSession setActive error: %@", caller, err);
    }
}

EXPORT OSStatus AudioOutputUnitStart(AudioUnit ci) {
    OSStatus (*real)(AudioUnit) = RealAudioToolbox("AudioOutputUnitStart");
    if (!real) return -1;
    ShimEnsureAudioSessionActive("AudioOutputUnitStart");
    OSStatus err = real(ci);
    NSLog(@"SHIM AudioToolbox: AudioOutputUnitStart -> %d", (int)err);
    return err;
}

EXPORT OSStatus AUGraphStart(AUGraph inGraph) {
    OSStatus (*real)(AUGraph) = RealAudioToolbox("AUGraphStart");
    if (!real) return -1;
    ShimEnsureAudioSessionActive("AUGraphStart");
    OSStatus err = real(inGraph);
    NSLog(@"SHIM AudioToolbox: AUGraphStart -> %d", (int)err);
    return err;
}

EXPORT OSStatus AudioQueueStart(AudioQueueRef inAQ, const AudioTimeStamp *inStartTime) {
    OSStatus (*real)(AudioQueueRef, const AudioTimeStamp *) = RealAudioToolbox("AudioQueueStart");
    if (!real) return -1;
    ShimEnsureAudioSessionActive("AudioQueueStart");
    OSStatus err = real(inAQ, inStartTime);
    NSLog(@"SHIM AudioToolbox: AudioQueueStart -> %d", (int)err);
    return err;
}
