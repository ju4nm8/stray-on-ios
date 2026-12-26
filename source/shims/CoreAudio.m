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
// CoreAudio HAL shim for iOS backed by AVAudioSession + AudioUnit RemoteIO.
//
// Stray (UE4 4.27 macOS ARM64) initializes audio through FCoreAudioDevice
// (Module.CoreAudio.cpp), which imports 10 macOS CoreAudio HAL symbols:
//   AudioObjectHasProperty, AudioObjectGetPropertyDataSize, AudioObjectGetPropertyData,
//   AudioObjectSetPropertyData, AudioObjectAddPropertyListener, AudioObjectRemovePropertyListener,
//   AudioDeviceCreateIOProcID, AudioDeviceDestroyIOProcID, AudioDeviceStart, AudioDeviceStop.
//
// On iOS those macOS HAL queries fail (no HAL output devices), so FCoreAudioDevice::InitializeHardware
// aborts immediately and Stray runs completely silent. This shim exposes a synthetic default stereo
// output device at 48 kHz and bridges AudioDeviceCreateIOProcID/Start/Stop directly onto an iOS
// RemoteIO AudioUnit so live PCM audio plays through iPhone speakers and Bluetooth headphones.

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudioTypes.h>
#import <os/lock.h>
#include <stddef.h>
#include <string.h>
#include <math.h>

// macOS CoreAudio HAL types & constants (not declared in iOS SDK headers)
typedef UInt32 AudioObjectID;
typedef UInt32 AudioObjectPropertySelector;
typedef UInt32 AudioObjectPropertyScope;
typedef UInt32 AudioObjectPropertyElement;
typedef AudioObjectID AudioDeviceID;
typedef AudioObjectID AudioStreamID;
typedef OSStatus (*AudioObjectPropertyListenerProc)(
    AudioObjectID inObjectID,
    UInt32 inNumberAddresses,
    const void *inAddresses,
    void *inClientData);
typedef OSStatus (*AudioDeviceIOProc)(
    AudioDeviceID inDevice,
    const AudioTimeStamp *inNow,
    const AudioBufferList *inInputData,
    const AudioTimeStamp *inInputTime,
    AudioBufferList *outOutputData,
    const AudioTimeStamp *inOutputTime,
    void *inClientData);
typedef AudioDeviceIOProc AudioDeviceIOProcID;

typedef struct AudioObjectPropertyAddress {
    AudioObjectPropertySelector mSelector;
    AudioObjectPropertyScope    mScope;
    AudioObjectPropertyElement  mElement;
} AudioObjectPropertyAddress;

// AudioValueRange is already declared by CoreAudioTypes/CoreAudioBaseTypes.h on iOS & macOS.

enum {
    kShimAudioSystemObject     = 1,
    kShimAudioOutputDeviceID   = 0x53484144u, // 'SHAD'
    kShimAudioOutputStreamID   = 0x53484153u, // 'SHAS'

    // Scopes
    kShimScopeGlobal           = 'glob',
    kShimScopeInput            = 'inpt',
    kShimScopeOutput           = 'outp',
    kShimScopePlayThrough      = 'ptru',

    // Common object properties
    kShimPropName              = 'lnam',
    kShimPropManufacturer      = 'lmak',
    kShimPropOwnedObjects      = 'ownd',

    // Hardware properties
    kShimPropDevices           = 'dev#',
    kShimPropDefaultInput      = 'dIn ',
    kShimPropDefaultOutput     = 'dOut',
    kShimPropDefaultSysOutput  = 'sOut',
    kShimPropTranslateUID      = 'uidd',
    kShimPropProcessIsMaster   = 'pmas',
    kShimPropSleepingIsAllowed = 'slep',
    kShimPropRunLoop           = 'rnlp',

    // Device properties
    kShimPropDeviceName        = 'name',
    kShimPropDeviceNameCF      = 'lnam',
    kShimPropDeviceUID         = 'uid ',
    kShimPropModelUID          = 'muid',
    kShimPropTransportType     = 'tran',
    kShimPropDeviceIsAlive     = 'livn',
    kShimPropDeviceIsRunning   = 'goin',
    kShimPropDeviceIsRunningSW = 'gone',
    kShimPropHogMode           = 'oink',
    kShimPropBufferFrameSize   = 'fsiz',
    kShimPropBufferSizeRange   = 'fsz#',
    kShimPropNominalSampleRate = 'nsrt',
    kShimPropAvailSampleRates  = 'nsr#',
    kShimPropStreamConfig      = 'slay',
    kShimPropStreams           = 'stm#',
    kShimPropLatency           = 'ltnc',
    kShimPropSafetyOffset      = 'saft',
    kShimPropVolumeScalar      = 'volm',
    kShimPropMute              = 'mute',
    kShimPropPreferredStereo   = 'dch2',

    // Stream properties
    kShimPropStreamDir         = 'sdir',
    kShimPropStreamVirtualFmt  = 'sfmt',
    kShimPropStreamPhysFmt     = 'pft ',
    kShimPropStreamTerminal    = 'term',
    kShimPropStreamIsActive    = 'sact',

    // Errors
    kShimHardwareNoError       = 0,
    kShimHardwareUnknownProp   = 'who?',
    kShimHardwareBadObject     = '!obj',
    kShimHardwareBadSize       = '!siz',
    kShimHardwareUnsupported   = 'what',

    // Transport type
    kShimTransportBuiltIn      = 'bltn',
};

#define EXPORT __attribute__((visibility("default")))

static os_unfair_lock gAudioLock = OS_UNFAIR_LOCK_INIT;
static Float64 gSampleRate = 48000.0;
static UInt32 gBufferFrames = 512;
static UInt32 gChannelCount = 2;
static Float32 gVolume = 1.0f;
static UInt32 gMuted = 0;
static _Atomic BOOL gSessionActive = NO;

typedef struct ShimIOProcEntry {
    AudioDeviceIOProc proc;
    void *clientData;
    AudioUnit unit;
    BOOL running;
    BOOL active;
    Float64 sampleTime;
} ShimIOProcEntry;

#define kMaxIOProcs 8
static ShimIOProcEntry gIOProcs[kMaxIOProcs];

static void ShimActivateAVAudioSession(BOOL force) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        AVAudioSession *session = [AVAudioSession sharedInstance];
        NSError *err = nil;
        [session setCategory:AVAudioSessionCategoryPlayback
                        mode:AVAudioSessionModeDefault
                     options:AVAudioSessionCategoryOptionMixWithOthers
                       error:&err];
        if (err) {
            NSLog(@"SHIM CoreAudio: AVAudioSession setCategory error: %@", err);
            err = nil;
        }
        double sr = gSampleRate > 0 ? gSampleRate : 48000.0;
        [session setPreferredSampleRate:sr error:&err];
        err = nil;
        NSTimeInterval dur = (double)gBufferFrames / sr;
        [session setPreferredIOBufferDuration:dur error:&err];

        [[NSNotificationCenter defaultCenter] addObserverForName:AVAudioSessionInterruptionNotification
                                                          object:session
                                                           queue:nil
                                                      usingBlock:^(NSNotification *note) {
            NSNumber *type = note.userInfo[AVAudioSessionInterruptionTypeKey];
            if (type && type.unsignedIntegerValue == AVAudioSessionInterruptionTypeEnded) {
                NSError *e = nil;
                BOOL ok = [[AVAudioSession sharedInstance] setActive:YES error:&e];
                gSessionActive = ok;
                NSLog(@"SHIM CoreAudio: resumed AVAudioSession after interruption (ok=%d err=%@)", ok, e ?: @"none");
            }
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:AVAudioSessionRouteChangeNotification
                                                          object:session
                                                           queue:nil
                                                      usingBlock:^(NSNotification *note) {
            double actualSR = [AVAudioSession sharedInstance].sampleRate;
            if (actualSR >= 8000.0 && actualSR <= 192000.0) {
                gSampleRate = actualSR;
            }
            NSLog(@"SHIM CoreAudio: route changed (sampleRate=%.0f Hz, outChannels=%ld)",
                  gSampleRate, (long)[AVAudioSession sharedInstance].outputNumberOfChannels);
        }];
    });

    if (!force && gSessionActive) return;

    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *err = nil;
    if (![session setActive:YES error:&err]) {
        NSLog(@"SHIM CoreAudio: AVAudioSession setActive error: %@", err);
    } else {
        gSessionActive = YES;
        double actualSR = session.sampleRate;
        if (actualSR >= 8000.0 && actualSR <= 192000.0) {
            gSampleRate = actualSR;
        }
        static BOOL logged;
        if (!logged) {
            logged = YES;
            NSLog(@"SHIM CoreAudio: AVAudioSession active (sampleRate=%.0f Hz, ioBufDur=%.4f s, outChannels=%ld)",
                  gSampleRate, session.IOBufferDuration, (long)session.outputNumberOfChannels);
        }
    }
}

__attribute__((constructor)) static void ShimCoreAudioInit(void) {
    // Configure AVAudioSession early on startup so both FCoreAudioDevice and Bink AudioQueue can output sound.
    dispatch_async(dispatch_get_main_queue(), ^{
        ShimActivateAVAudioSession(YES);
    });
}

static AudioStreamBasicDescription ShimBuildStreamDesc(BOOL interleaved) {
    AudioStreamBasicDescription asbd;
    memset(&asbd, 0, sizeof(asbd));
    asbd.mSampleRate       = gSampleRate;
    asbd.mFormatID         = kAudioFormatLinearPCM;
    asbd.mChannelsPerFrame = gChannelCount;
    asbd.mBitsPerChannel   = 32;
    asbd.mFramesPerPacket  = 1;
    if (interleaved) {
        asbd.mFormatFlags    = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
        asbd.mBytesPerFrame  = gChannelCount * sizeof(Float32);
        asbd.mBytesPerPacket = asbd.mBytesPerFrame;
    } else {
        asbd.mFormatFlags    = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved;
        asbd.mBytesPerFrame  = sizeof(Float32);
        asbd.mBytesPerPacket = sizeof(Float32);
    }
    return asbd;
}

static OSStatus ShimRemoteIORenderCallback(
    void *inRefCon,
    AudioUnitRenderActionFlags *ioActionFlags,
    const AudioTimeStamp *inTimeStamp,
    UInt32 inBusNumber,
    UInt32 inNumberFrames,
    AudioBufferList *ioData)
{
    ShimIOProcEntry *entry = (ShimIOProcEntry *)inRefCon;
    if (!entry || !entry->running || !entry->proc || !ioData) {
        if (ioData) {
            for (UInt32 i = 0; i < ioData->mNumberBuffers; i++) {
                if (ioData->mBuffers[i].mData) {
                    memset(ioData->mBuffers[i].mData, 0, ioData->mBuffers[i].mDataByteSize);
                }
            }
        }
        return noErr;
    }

    AudioTimeStamp ts = inTimeStamp ? *inTimeStamp : (AudioTimeStamp){0};
    ts.mSampleTime = entry->sampleTime;
    ts.mFlags |= kAudioTimeStampSampleTimeValid;
    entry->sampleTime += inNumberFrames;

    // Clear output buffer before invoking game's IOProc
    for (UInt32 i = 0; i < ioData->mNumberBuffers; i++) {
        if (ioData->mBuffers[i].mData) {
            memset(ioData->mBuffers[i].mData, 0, ioData->mBuffers[i].mDataByteSize);
        }
    }

    OSStatus err = entry->proc(kShimAudioOutputDeviceID, &ts, NULL, &ts, ioData, &ts, entry->clientData);

    // Apply mute / scalar volume cleanly
    if (gMuted || fabsf(gVolume - 1.0f) > 0.001f) {
        float gain = gMuted ? 0.0f : gVolume;
        for (UInt32 i = 0; i < ioData->mNumberBuffers; i++) {
            float *samples = (float *)ioData->mBuffers[i].mData;
            UInt32 count = ioData->mBuffers[i].mDataByteSize / sizeof(float);
            if (!samples) continue;
            if (gain == 0.0f) memset(samples, 0, ioData->mBuffers[i].mDataByteSize);
            else for (UInt32 s = 0; s < count; s++) samples[s] *= gain;
        }
    }
    return err;
}

static BOOL ShimIsKnownObject(AudioObjectID obj) {
    return obj == kShimAudioSystemObject ||
           obj == kShimAudioOutputDeviceID ||
           obj == kShimAudioOutputStreamID;
}

static BOOL ShimIsOutputScope(AudioObjectPropertyScope scope) {
    return scope == kShimScopeOutput || scope == kShimScopeGlobal;
}

static BOOL ShimIsInputOnlyScope(AudioObjectPropertyScope scope) {
    return scope == kShimScopeInput;
}

static OSStatus ShimCopyCFString(CFStringRef str, UInt32 *ioDataSize, void *outData) {
    if (!ioDataSize || !outData) return kShimHardwareBadSize;
    if (*ioDataSize < sizeof(CFStringRef)) return kShimHardwareBadSize;
    CFRetain(str);
    *(CFStringRef *)outData = str;
    *ioDataSize = sizeof(CFStringRef);
    return kShimHardwareNoError;
}

EXPORT Boolean AudioObjectHasProperty(AudioObjectID inObjectID, const AudioObjectPropertyAddress *inAddress) {
    if (!inAddress || !ShimIsKnownObject(inObjectID)) return false;
    AudioObjectPropertySelector sel = inAddress->mSelector;
    AudioObjectPropertyScope scope = inAddress->mScope;

    if (inObjectID == kShimAudioSystemObject) {
        switch (sel) {
            case kShimPropDevices:
            case kShimPropDefaultOutput:
            case kShimPropDefaultSysOutput:
            case kShimPropDefaultInput:
            case kShimPropProcessIsMaster:
            case kShimPropSleepingIsAllowed:
            case kShimPropRunLoop:
            case kShimPropOwnedObjects:
                return true;
            default:
                return false;
        }
    }
    if (inObjectID == kShimAudioOutputDeviceID) {
        switch (sel) {
            case kShimPropDeviceName:
            case kShimPropManufacturer:
            case kShimPropDeviceUID:
            case kShimPropModelUID:
            case kShimPropTransportType:
            case kShimPropDeviceIsAlive:
            case kShimPropDeviceIsRunning:
            case kShimPropDeviceIsRunningSW:
            case kShimPropHogMode:
            case kShimPropBufferFrameSize:
            case kShimPropBufferSizeRange:
            case kShimPropNominalSampleRate:
            case kShimPropAvailSampleRates:
            case kShimPropStreamConfig:
            case kShimPropStreams:
            case kShimPropLatency:
            case kShimPropSafetyOffset:
            case kShimPropVolumeScalar:
            case kShimPropMute:
            case kShimPropPreferredStereo:
            case kShimPropStreamVirtualFmt:
                return true;
            default:
                return false;
        }
    }
    if (inObjectID == kShimAudioOutputStreamID) {
        switch (sel) {
            case kShimPropStreamDir:
            case kShimPropStreamVirtualFmt:
            case kShimPropStreamPhysFmt:
            case kShimPropStreamTerminal:
            case kShimPropStreamIsActive:
            case kShimPropLatency:
                return ShimIsOutputScope(scope) || scope == kShimScopeGlobal;
            default:
                return false;
        }
    }
    return false;
}

EXPORT OSStatus AudioObjectGetPropertyDataSize(
    AudioObjectID inObjectID,
    const AudioObjectPropertyAddress *inAddress,
    UInt32 inQualifierDataSize,
    const void *inQualifierData,
    UInt32 *outDataSize)
{
    if (!inAddress || !outDataSize) return kShimHardwareBadObject;
    if (!ShimIsKnownObject(inObjectID)) return kShimHardwareBadObject;

    AudioObjectPropertySelector sel = inAddress->mSelector;
    AudioObjectPropertyScope scope = inAddress->mScope;

    if (inObjectID == kShimAudioSystemObject) {
        switch (sel) {
            case kShimPropDevices:
            case kShimPropOwnedObjects:
            case kShimPropDefaultOutput:
            case kShimPropDefaultSysOutput:
            case kShimPropDefaultInput:
            case kShimPropProcessIsMaster:
            case kShimPropSleepingIsAllowed:
                *outDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropRunLoop:
                *outDataSize = sizeof(CFRunLoopRef);
                return kShimHardwareNoError;
            default:
                return kShimHardwareUnknownProp;
        }
    }

    if (inObjectID == kShimAudioOutputDeviceID) {
        switch (sel) {
            case kShimPropDeviceName:
                // macOS kAudioDevicePropertyDeviceName ('name') is a NUL-terminated C string, NOT CFStringRef.
                *outDataSize = (UInt32)(strlen("iPhone Audio Output") + 1);
                return kShimHardwareNoError;
            case kShimPropDeviceNameCF:
            case kShimPropManufacturer:
            case kShimPropDeviceUID:
            case kShimPropModelUID:
                *outDataSize = sizeof(CFStringRef);
                return kShimHardwareNoError;
            case kShimPropTransportType:
            case kShimPropDeviceIsAlive:
            case kShimPropDeviceIsRunning:
            case kShimPropDeviceIsRunningSW:
            case kShimPropHogMode:
            case kShimPropBufferFrameSize:
            case kShimPropLatency:
            case kShimPropSafetyOffset:
            case kShimPropMute:
                *outDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropVolumeScalar:
                *outDataSize = sizeof(Float32);
                return kShimHardwareNoError;
            case kShimPropPreferredStereo:
                *outDataSize = sizeof(UInt32) * 2;
                return kShimHardwareNoError;
            case kShimPropBufferSizeRange:
            case kShimPropAvailSampleRates:
                *outDataSize = sizeof(AudioValueRange) * (sel == kShimPropAvailSampleRates ? 2 : 1);
                return kShimHardwareNoError;
            case kShimPropNominalSampleRate:
                *outDataSize = sizeof(Float64);
                return kShimHardwareNoError;
            case kShimPropStreams:
                *outDataSize = ShimIsInputOnlyScope(scope) ? 0 : sizeof(AudioStreamID);
                return kShimHardwareNoError;
            case kShimPropStreamConfig:
                if (ShimIsInputOnlyScope(scope)) {
                    *outDataSize = sizeof(UInt32); // mNumberBuffers = 0
                } else {
                    *outDataSize = (UInt32)offsetof(AudioBufferList, mBuffers[1]);
                }
                return kShimHardwareNoError;
            case kShimPropStreamVirtualFmt:
                *outDataSize = sizeof(AudioStreamBasicDescription);
                return kShimHardwareNoError;
            default:
                return kShimHardwareUnknownProp;
        }
    }

    if (inObjectID == kShimAudioOutputStreamID) {
        switch (sel) {
            case kShimPropStreamDir:
            case kShimPropStreamTerminal:
            case kShimPropStreamIsActive:
            case kShimPropLatency:
                *outDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropStreamVirtualFmt:
            case kShimPropStreamPhysFmt:
                *outDataSize = sizeof(AudioStreamBasicDescription);
                return kShimHardwareNoError;
            default:
                return kShimHardwareUnknownProp;
        }
    }
    return kShimHardwareUnknownProp;
}

EXPORT OSStatus AudioObjectGetPropertyData(
    AudioObjectID inObjectID,
    const AudioObjectPropertyAddress *inAddress,
    UInt32 inQualifierDataSize,
    const void *inQualifierData,
    UInt32 *ioDataSize,
    void *outData)
{
    if (!inAddress || !ioDataSize || !outData) return kShimHardwareBadObject;
    if (!ShimIsKnownObject(inObjectID)) return kShimHardwareBadObject;

    ShimActivateAVAudioSession(NO);

    AudioObjectPropertySelector sel = inAddress->mSelector;
    AudioObjectPropertyScope scope = inAddress->mScope;

    if (inObjectID == kShimAudioSystemObject) {
        switch (sel) {
            case kShimPropDevices:
            case kShimPropOwnedObjects:
                if (*ioDataSize < sizeof(AudioDeviceID)) return kShimHardwareBadSize;
                *(AudioDeviceID *)outData = kShimAudioOutputDeviceID;
                *ioDataSize = sizeof(AudioDeviceID);
                return kShimHardwareNoError;
            case kShimPropDefaultOutput:
            case kShimPropDefaultSysOutput: {
                if (*ioDataSize < sizeof(AudioDeviceID)) return kShimHardwareBadSize;
                *(AudioDeviceID *)outData = kShimAudioOutputDeviceID;
                *ioDataSize = sizeof(AudioDeviceID);
                static BOOL logged;
                if (!logged) {
                    logged = YES;
                    NSLog(@"SHIM CoreAudio: reported default output device 0x%x (48kHz stereo)", kShimAudioOutputDeviceID);
                }
                return kShimHardwareNoError;
            }
            case kShimPropDefaultInput:
                if (*ioDataSize < sizeof(AudioDeviceID)) return kShimHardwareBadSize;
                *(AudioDeviceID *)outData = 0; // no input device
                *ioDataSize = sizeof(AudioDeviceID);
                return kShimHardwareNoError;
            case kShimPropProcessIsMaster:
            case kShimPropSleepingIsAllowed:
                if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                *(UInt32 *)outData = 1;
                *ioDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropRunLoop:
                if (*ioDataSize < sizeof(CFRunLoopRef)) return kShimHardwareBadSize;
                *(CFRunLoopRef *)outData = NULL;
                *ioDataSize = sizeof(CFRunLoopRef);
                return kShimHardwareNoError;
            default:
                return kShimHardwareUnknownProp;
        }
    }

    if (inObjectID == kShimAudioOutputDeviceID) {
        switch (sel) {
            case kShimPropDeviceName: {
                static const char kDevName[] = "iPhone Audio Output";
                UInt32 needed = (UInt32)sizeof(kDevName);
                if (*ioDataSize == 0) return kShimHardwareBadSize;
                UInt32 n = (*ioDataSize < needed) ? *ioDataSize : needed;
                memcpy(outData, kDevName, n);
                if (n == *ioDataSize && n < needed) ((char *)outData)[n - 1] = '\0';
                *ioDataSize = n;
                return kShimHardwareNoError;
            }
            case kShimPropDeviceNameCF:
                return ShimCopyCFString(CFSTR("iPhone Audio Output"), ioDataSize, outData);
            case kShimPropManufacturer:
                return ShimCopyCFString(CFSTR("Apple Inc."), ioDataSize, outData);
            case kShimPropDeviceUID:
                return ShimCopyCFString(CFSTR("com.ju4nm8.strayios.output"), ioDataSize, outData);
            case kShimPropModelUID:
                return ShimCopyCFString(CFSTR("iPhoneSpeaker"), ioDataSize, outData);
            case kShimPropTransportType:
                if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                *(UInt32 *)outData = kShimTransportBuiltIn;
                *ioDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropDeviceIsAlive:
                if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                *(UInt32 *)outData = 1;
                *ioDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropDeviceIsRunning:
            case kShimPropDeviceIsRunningSW: {
                if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                UInt32 running = 0;
                os_unfair_lock_lock(&gAudioLock);
                for (int i = 0; i < kMaxIOProcs; i++) {
                    if (gIOProcs[i].active && gIOProcs[i].running) { running = 1; break; }
                }
                os_unfair_lock_unlock(&gAudioLock);
                *(UInt32 *)outData = running;
                *ioDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            }
            case kShimPropHogMode:
                if (*ioDataSize < sizeof(pid_t)) return kShimHardwareBadSize;
                *(pid_t *)outData = -1;
                *ioDataSize = sizeof(pid_t);
                return kShimHardwareNoError;
            case kShimPropBufferFrameSize:
                if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                *(UInt32 *)outData = gBufferFrames;
                *ioDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropBufferSizeRange: {
                if (*ioDataSize < sizeof(AudioValueRange)) return kShimHardwareBadSize;
                AudioValueRange *r = (AudioValueRange *)outData;
                r->mMinimum = 64.0;
                r->mMaximum = 4096.0;
                *ioDataSize = sizeof(AudioValueRange);
                return kShimHardwareNoError;
            }
            case kShimPropNominalSampleRate:
                if (*ioDataSize < sizeof(Float64)) return kShimHardwareBadSize;
                *(Float64 *)outData = gSampleRate;
                *ioDataSize = sizeof(Float64);
                return kShimHardwareNoError;
            case kShimPropAvailSampleRates: {
                if (*ioDataSize < sizeof(AudioValueRange)) return kShimHardwareBadSize;
                AudioValueRange *r = (AudioValueRange *)outData;
                r[0].mMinimum = r[0].mMaximum = 48000.0;
                if (*ioDataSize >= sizeof(AudioValueRange) * 2) {
                    r[1].mMinimum = r[1].mMaximum = 44100.0;
                    *ioDataSize = sizeof(AudioValueRange) * 2;
                } else {
                    *ioDataSize = sizeof(AudioValueRange);
                }
                return kShimHardwareNoError;
            }
            case kShimPropStreams:
                if (ShimIsInputOnlyScope(scope)) { *ioDataSize = 0; return kShimHardwareNoError; }
                if (*ioDataSize < sizeof(AudioStreamID)) return kShimHardwareBadSize;
                *(AudioStreamID *)outData = kShimAudioOutputStreamID;
                *ioDataSize = sizeof(AudioStreamID);
                return kShimHardwareNoError;
            case kShimPropStreamConfig: {
                AudioBufferList *abl = (AudioBufferList *)outData;
                if (ShimIsInputOnlyScope(scope)) {
                    if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                    abl->mNumberBuffers = 0;
                    *ioDataSize = sizeof(UInt32);
                } else {
                    UInt32 needed = (UInt32)offsetof(AudioBufferList, mBuffers[1]);
                    if (*ioDataSize < needed) return kShimHardwareBadSize;
                    abl->mNumberBuffers = 1;
                    abl->mBuffers[0].mNumberChannels = gChannelCount;
                    abl->mBuffers[0].mDataByteSize = gBufferFrames * gChannelCount * sizeof(Float32);
                    abl->mBuffers[0].mData = NULL;
                    *ioDataSize = needed;
                }
                return kShimHardwareNoError;
            }
            case kShimPropStreamVirtualFmt:
                if (*ioDataSize < sizeof(AudioStreamBasicDescription)) return kShimHardwareBadSize;
                *(AudioStreamBasicDescription *)outData = ShimBuildStreamDesc(YES);
                *ioDataSize = sizeof(AudioStreamBasicDescription);
                return kShimHardwareNoError;
            case kShimPropLatency:
            case kShimPropSafetyOffset:
                if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                *(UInt32 *)outData = (sel == kShimPropLatency) ? 128 : 64;
                *ioDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropVolumeScalar:
                if (*ioDataSize < sizeof(Float32)) return kShimHardwareBadSize;
                *(Float32 *)outData = gVolume;
                *ioDataSize = sizeof(Float32);
                return kShimHardwareNoError;
            case kShimPropMute:
                if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                *(UInt32 *)outData = gMuted;
                *ioDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropPreferredStereo:
                if (*ioDataSize < sizeof(UInt32) * 2) return kShimHardwareBadSize;
                ((UInt32 *)outData)[0] = 1;
                ((UInt32 *)outData)[1] = 2;
                *ioDataSize = sizeof(UInt32) * 2;
                return kShimHardwareNoError;
            default:
                return kShimHardwareUnknownProp;
        }
    }

    if (inObjectID == kShimAudioOutputStreamID) {
        switch (sel) {
            case kShimPropStreamDir:
                if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                *(UInt32 *)outData = 0; // 0 = output
                *ioDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropStreamTerminal:
                if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                *(UInt32 *)outData = 'spkr';
                *ioDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropStreamIsActive:
                if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                *(UInt32 *)outData = 1;
                *ioDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropLatency:
                if (*ioDataSize < sizeof(UInt32)) return kShimHardwareBadSize;
                *(UInt32 *)outData = 128;
                *ioDataSize = sizeof(UInt32);
                return kShimHardwareNoError;
            case kShimPropStreamVirtualFmt:
            case kShimPropStreamPhysFmt:
                if (*ioDataSize < sizeof(AudioStreamBasicDescription)) return kShimHardwareBadSize;
                *(AudioStreamBasicDescription *)outData = ShimBuildStreamDesc(YES);
                *ioDataSize = sizeof(AudioStreamBasicDescription);
                return kShimHardwareNoError;
            default:
                return kShimHardwareUnknownProp;
        }
    }
    return kShimHardwareUnknownProp;
}

EXPORT OSStatus AudioObjectSetPropertyData(
    AudioObjectID inObjectID,
    const AudioObjectPropertyAddress *inAddress,
    UInt32 inQualifierDataSize,
    const void *inQualifierData,
    UInt32 inDataSize,
    const void *inData)
{
    if (!inAddress || !inData) return kShimHardwareBadObject;
    if (!ShimIsKnownObject(inObjectID)) return kShimHardwareBadObject;

    switch (inAddress->mSelector) {
        case kShimPropBufferFrameSize:
            if (inDataSize >= sizeof(UInt32)) {
                UInt32 f = *(const UInt32 *)inData;
                if (f >= 64 && f <= 4096) gBufferFrames = f;
            }
            return kShimHardwareNoError;
        case kShimPropNominalSampleRate:
            if (inDataSize >= sizeof(Float64)) {
                Float64 sr = *(const Float64 *)inData;
                if (sr >= 8000.0 && sr <= 192000.0) gSampleRate = sr;
            }
            return kShimHardwareNoError;
        case kShimPropVolumeScalar:
            if (inDataSize >= sizeof(Float32)) {
                gVolume = fmaxf(0.0f, fminf(1.0f, *(const Float32 *)inData));
            }
            return kShimHardwareNoError;
        case kShimPropMute:
            if (inDataSize >= sizeof(UInt32)) {
                gMuted = (*(const UInt32 *)inData) ? 1 : 0;
            }
            return kShimHardwareNoError;
        case kShimPropRunLoop:
        case kShimPropHogMode:
        case kShimPropStreamVirtualFmt:
        case kShimPropStreamPhysFmt:
            return kShimHardwareNoError;
        default:
            return kShimHardwareNoError;
    }
}

EXPORT OSStatus AudioObjectAddPropertyListener(
    AudioObjectID inObjectID,
    const AudioObjectPropertyAddress *inAddress,
    AudioObjectPropertyListenerProc inListener,
    void *inClientData)
{
    return kShimHardwareNoError;
}

EXPORT OSStatus AudioObjectRemovePropertyListener(
    AudioObjectID inObjectID,
    const AudioObjectPropertyAddress *inAddress,
    AudioObjectPropertyListenerProc inListener,
    void *inClientData)
{
    return kShimHardwareNoError;
}

EXPORT OSStatus AudioDeviceCreateIOProcID(
    AudioDeviceID inDevice,
    AudioDeviceIOProc inProc,
    void *inClientData,
    AudioDeviceIOProcID *outIOProcID)
{
    if (!inProc || !outIOProcID) return kShimHardwareBadObject;
    ShimActivateAVAudioSession(YES);

    os_unfair_lock_lock(&gAudioLock);
    ShimIOProcEntry *entry = NULL;
    for (int i = 0; i < kMaxIOProcs; i++) {
        if (!gIOProcs[i].active) {
            entry = &gIOProcs[i];
            memset(entry, 0, sizeof(*entry));
            entry->active = YES;
            entry->proc = inProc;
            entry->clientData = inClientData;
            break;
        }
    }
    os_unfair_lock_unlock(&gAudioLock);

    if (!entry) return kShimHardwareUnsupported;

    AudioComponentDescription desc = {0};
    desc.componentType         = kAudioUnitType_Output;
    desc.componentSubType      = kAudioUnitSubType_RemoteIO;
    desc.componentManufacturer = kAudioUnitManufacturer_Apple;
    AudioComponent comp = AudioComponentFindNext(NULL, &desc);
    if (!comp) {
        NSLog(@"SHIM CoreAudio: RemoteIO AudioComponent not found!");
        os_unfair_lock_lock(&gAudioLock);
        entry->active = NO;
        os_unfair_lock_unlock(&gAudioLock);
        return kShimHardwareUnsupported;
    }

    AudioUnit unit = NULL;
    OSStatus err = AudioComponentInstanceNew(comp, &unit);
    if (err != noErr || !unit) {
        NSLog(@"SHIM CoreAudio: AudioComponentInstanceNew(RemoteIO) failed: %d", (int)err);
        os_unfair_lock_lock(&gAudioLock);
        entry->active = NO;
        os_unfair_lock_unlock(&gAudioLock);
        return err;
    }

    UInt32 enableOutput = 1;
    AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &enableOutput, sizeof(enableOutput));

    AudioStreamBasicDescription fmt = ShimBuildStreamDesc(YES);
    AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fmt, sizeof(fmt));

    AURenderCallbackStruct cb = {0};
    cb.inputProc = ShimRemoteIORenderCallback;
    cb.inputProcRefCon = entry;
    AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof(cb));

    err = AudioUnitInitialize(unit);
    if (err != noErr) {
        NSLog(@"SHIM CoreAudio: AudioUnitInitialize(RemoteIO) failed: %d", (int)err);
        AudioComponentInstanceDispose(unit);
        os_unfair_lock_lock(&gAudioLock);
        entry->active = NO;
        os_unfair_lock_unlock(&gAudioLock);
        return err;
    }

    entry->unit = unit;
    *outIOProcID = (AudioDeviceIOProcID)entry;
    NSLog(@"SHIM CoreAudio: created RemoteIO IOProc %p (%.0f Hz, %u ch)", entry, gSampleRate, (unsigned)gChannelCount);
    return kShimHardwareNoError;
}

EXPORT OSStatus AudioDeviceDestroyIOProcID(AudioDeviceID inDevice, AudioDeviceIOProcID inIOProcID) {
    if (!inIOProcID) return kShimHardwareNoError;
    os_unfair_lock_lock(&gAudioLock);
    ShimIOProcEntry *entry = NULL;
    for (int i = 0; i < kMaxIOProcs; i++) {
        if (&gIOProcs[i] == (ShimIOProcEntry *)inIOProcID && gIOProcs[i].active) {
            entry = &gIOProcs[i];
            break;
        }
    }
    AudioUnit unit = entry ? entry->unit : NULL;
    if (entry) {
        entry->running = NO;
        entry->active = NO;
        entry->unit = NULL;
    }
    os_unfair_lock_unlock(&gAudioLock);

    if (unit) {
        AudioOutputUnitStop(unit);
        AudioUnitUninitialize(unit);
        AudioComponentInstanceDispose(unit);
    }
    return kShimHardwareNoError;
}

EXPORT OSStatus AudioDeviceStart(AudioDeviceID inDevice, AudioDeviceIOProcID inProcID) {
    if (!inProcID) return kShimHardwareNoError;
    ShimActivateAVAudioSession(YES);
    os_unfair_lock_lock(&gAudioLock);
    ShimIOProcEntry *entry = NULL;
    for (int i = 0; i < kMaxIOProcs; i++) {
        if (&gIOProcs[i] == (ShimIOProcEntry *)inProcID && gIOProcs[i].active) {
            entry = &gIOProcs[i];
            break;
        }
    }
    AudioUnit unit = entry ? entry->unit : NULL;
    os_unfair_lock_unlock(&gAudioLock);

    if (!unit) return kShimHardwareBadObject;
    OSStatus err = AudioOutputUnitStart(unit);
    if (err == noErr) {
        os_unfair_lock_lock(&gAudioLock);
        if (entry->active && entry->unit == unit) entry->running = YES;
        os_unfair_lock_unlock(&gAudioLock);
    }
    NSLog(@"SHIM CoreAudio: AudioDeviceStart -> %d", (int)err);
    return err;
}

EXPORT OSStatus AudioDeviceStop(AudioDeviceID inDevice, AudioDeviceIOProcID inProcID) {
    if (!inProcID) return kShimHardwareNoError;
    os_unfair_lock_lock(&gAudioLock);
    ShimIOProcEntry *entry = NULL;
    for (int i = 0; i < kMaxIOProcs; i++) {
        if (&gIOProcs[i] == (ShimIOProcEntry *)inProcID && gIOProcs[i].active) {
            entry = &gIOProcs[i];
            break;
        }
    }
    AudioUnit unit = entry ? entry->unit : NULL;
    if (entry) entry->running = NO;
    os_unfair_lock_unlock(&gAudioLock);

    return unit ? AudioOutputUnitStop(unit) : kShimHardwareNoError;
}
