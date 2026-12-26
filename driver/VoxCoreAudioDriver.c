// VoxCoreAudioDriver.c
// Ultra-low-latency macOS CoreAudio AudioServerPlugIn HAL Virtual Audio Driver
// Exposes two full-duplex 48/44.1/96 kHz stereo loopback devices inside coreaudiod:
//   1. "PowerWave MicFX"  (io.kitze.powerwave.driver.micfx)
//   2. "PowerWave Stream" (io.kitze.powerwave.driver.stream)
// Zero IPC overhead, zero coreaudiod sandbox friction, ~2.7ms latency at 128 frames.

#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// Plug-in Factory UUID: 8B5D3A02-9F4C-4E26-8B71-3A8F5D2C9E12
#define kVoxCorePlugInFactoryUUID CFUUIDGetConstantUUIDWithBytes(NULL, \
    0x8B, 0x5D, 0x3A, 0x02, 0x9F, 0x4C, 0x4E, 0x26, \
    0x8B, 0x71, 0x3A, 0x8F, 0x5D, 0x2C, 0x9E, 0x12)

#define kRingFrames 16384u // Power-of-2 (~341ms @ 48kHz)
#define kRingMask   (kRingFrames - 1u)
#define kChannels   2u
#define kDeviceCount 2

// Object ID layout:
//  1  : PlugIn
//  10 : Device 0 ("VoxCore MicFX")
//  11 : Device 0 Input Stream
//  12 : Device 0 Output Stream
//  20 : Device 1 ("VoxCore Stream")
//  21 : Device 1 Input Stream
//  22 : Device 1 Output Stream
enum {
    kObj_PlugIn = kAudioObjectPlugInObject, // 1

    kObj_Dev0        = 10,
    kObj_Dev0_InStr  = 11,
    kObj_Dev0_OutStr = 12,

    kObj_Dev1        = 20,
    kObj_Dev1_InStr  = 21,
    kObj_Dev1_OutStr = 22
};

typedef struct {
    AudioObjectID device_id;
    AudioObjectID in_stream_id;
    AudioObjectID out_stream_id;
    const char *name;
    const char *uid;
    const char *model_uid;

    pthread_mutex_t lock;
    Float64 sample_rate;
    UInt32 io_running_count;
    UInt64 anchor_host_time;
    UInt64 number_time_stamps;
    Float64 host_ticks_per_frame;

    // Sample-time-indexed loopback buffer (2ch interleaved float32)
    float ring[kRingFrames * kChannels];
    _Atomic UInt64 last_write_end_sample;
} VoxVirtualDevice;

static VoxVirtualDevice gDevices[kDeviceCount] = {
    {
        .device_id = kObj_Dev0,
        .in_stream_id = kObj_Dev0_InStr,
        .out_stream_id = kObj_Dev0_OutStr,
        .name = "PowerWave MicFX",
        .uid = "io.kitze.powerwave.driver.micfx",
        .model_uid = "io.kitze.powerwave.model.micfx",
        .sample_rate = 48000.0
    },
    {
        .device_id = kObj_Dev1,
        .in_stream_id = kObj_Dev1_InStr,
        .out_stream_id = kObj_Dev1_OutStr,
        .name = "PowerWave Stream",
        .uid = "io.kitze.powerwave.driver.stream",
        .model_uid = "io.kitze.powerwave.model.stream",
        .sample_rate = 48000.0
    }
};

static AudioServerPlugInHostRef gHost = NULL;
static _Atomic UInt32 gRefCount = 1;
static struct mach_timebase_info gTimebase = { 1, 1 };

static void update_host_ticks(VoxVirtualDevice *dev) {
    Float64 nanos_per_sec = 1000000000.0;
    Float64 host_freq = nanos_per_sec * ((Float64)gTimebase.denom / (Float64)gTimebase.numer);
    dev->host_ticks_per_frame = host_freq / dev->sample_rate;
}

static VoxVirtualDevice *device_for_id(AudioObjectID obj_id) {
    for (int i = 0; i < kDeviceCount; i++) {
        if (gDevices[i].device_id == obj_id ||
            gDevices[i].in_stream_id == obj_id ||
            gDevices[i].out_stream_id == obj_id) {
            return &gDevices[i];
        }
    }
    return NULL;
}

static bool is_stream_id(AudioObjectID obj_id, bool *out_is_input) {
    for (int i = 0; i < kDeviceCount; i++) {
        if (gDevices[i].in_stream_id == obj_id)  { if (out_is_input) *out_is_input = true;  return true; }
        if (gDevices[i].out_stream_id == obj_id) { if (out_is_input) *out_is_input = false; return true; }
    }
    return false;
}

static AudioStreamBasicDescription make_asbd(Float64 sr) {
    AudioStreamBasicDescription fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.mSampleRate = sr;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    fmt.mBytesPerPacket = sizeof(float) * kChannels;
    fmt.mFramesPerPacket = 1;
    fmt.mBytesPerFrame = sizeof(float) * kChannels;
    fmt.mChannelsPerFrame = kChannels;
    fmt.mBitsPerChannel = 32;
    return fmt;
}

static const Float64 kSupportedRates[] = { 44100.0, 48000.0, 96000.0 };
#define kSupportedRatesCount 3

// ---------------------------------------------------------------------------
// IUnknown
// ---------------------------------------------------------------------------
static HRESULT Vox_QueryInterface(void *inDriver, REFIID inUUID, LPVOID *outInterface) {
    CFUUIDRef req = CFUUIDCreateFromUUIDBytes(NULL, inUUID);
    HRESULT res = E_NOINTERFACE;
    if (CFEqual(req, IUnknownUUID) || CFEqual(req, kAudioServerPlugInDriverInterfaceUUID)) {
        atomic_fetch_add(&gRefCount, 1);
        *outInterface = inDriver;
        res = S_OK;
    } else {
        *outInterface = NULL;
    }
    CFRelease(req);
    return res;
}

static ULONG Vox_AddRef(void *inDriver) {
    (void)inDriver;
    return atomic_fetch_add(&gRefCount, 1) + 1;
}

static ULONG Vox_Release(void *inDriver) {
    (void)inDriver;
    UInt32 prev = atomic_fetch_sub(&gRefCount, 1);
    return prev > 0 ? prev - 1 : 0;
}

// ---------------------------------------------------------------------------
// Lifecycle
// ---------------------------------------------------------------------------
static OSStatus Vox_Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost) {
    (void)inDriver;
    gHost = inHost;
    mach_timebase_info(&gTimebase);
    for (int i = 0; i < kDeviceCount; i++) {
        pthread_mutex_init(&gDevices[i].lock, NULL);
        gDevices[i].sample_rate = 48000.0;
        gDevices[i].io_running_count = 0;
        memset(gDevices[i].ring, 0, sizeof(gDevices[i].ring));
        atomic_store(&gDevices[i].last_write_end_sample, 0);
        update_host_ticks(&gDevices[i]);
    }
    return kAudioHardwareNoError;
}

static OSStatus Vox_CreateDevice(AudioServerPlugInDriverRef d, CFDictionaryRef desc, const AudioServerPlugInClientInfo *ci, AudioObjectID *outID) {
    (void)d; (void)desc; (void)ci; (void)outID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus Vox_DestroyDevice(AudioServerPlugInDriverRef d, AudioObjectID devID) {
    (void)d; (void)devID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus Vox_AddDeviceClient(AudioServerPlugInDriverRef d, AudioObjectID devID, const AudioServerPlugInClientInfo *ci) {
    (void)d; (void)devID; (void)ci;
    return kAudioHardwareNoError;
}

static OSStatus Vox_RemoveDeviceClient(AudioServerPlugInDriverRef d, AudioObjectID devID, const AudioServerPlugInClientInfo *ci) {
    (void)d; (void)devID; (void)ci;
    return kAudioHardwareNoError;
}

static OSStatus Vox_PerformDeviceConfigurationChange(AudioServerPlugInDriverRef d, AudioObjectID devID, UInt64 action, void *info) {
    (void)d; (void)action; (void)info;
    VoxVirtualDevice *dev = device_for_id(devID);
    if (!dev) return kAudioHardwareBadObjectError;
    if (action == 1 && info != NULL) {
        Float64 new_sr = *(Float64 *)info;
        free(info);
        pthread_mutex_lock(&dev->lock);
        dev->sample_rate = new_sr;
        update_host_ticks(dev);
        memset(dev->ring, 0, sizeof(dev->ring));
        pthread_mutex_unlock(&dev->lock);
    }
    return kAudioHardwareNoError;
}

static OSStatus Vox_AbortDeviceConfigurationChange(AudioServerPlugInDriverRef d, AudioObjectID devID, UInt64 action, void *info) {
    (void)d; (void)devID; (void)action;
    if (info) free(info);
    return kAudioHardwareNoError;
}

// ---------------------------------------------------------------------------
// Properties
// ---------------------------------------------------------------------------
static Boolean Vox_HasProperty(AudioServerPlugInDriverRef d, AudioObjectID objID, pid_t clientPID, const AudioObjectPropertyAddress *addr) {
    (void)d; (void)clientPID;
    if (!addr) return false;

    if (objID == kObj_PlugIn) {
        switch (addr->mSelector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioObjectPropertyManufacturer:
            case kAudioObjectPropertyOwnedObjects:
            case kAudioPlugInPropertyDeviceList:
            case kAudioPlugInPropertyTranslateUIDToDevice:
            case kAudioPlugInPropertyResourceBundle:
                return true;
            default: return false;
        }
    }

    bool is_input = false;
    if (is_stream_id(objID, &is_input)) {
        switch (addr->mSelector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioStreamPropertyIsActive:
            case kAudioStreamPropertyDirection:
            case kAudioStreamPropertyTerminalType:
            case kAudioStreamPropertyStartingChannel:
            case kAudioStreamPropertyLatency:
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat:
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats:
                return true;
            default: return false;
        }
    }

    if (device_for_id(objID)) {
        switch (addr->mSelector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioObjectPropertyName:
            case kAudioObjectPropertyManufacturer:
            case kAudioObjectPropertyOwnedObjects:
            case kAudioDevicePropertyDeviceUID:
            case kAudioDevicePropertyModelUID:
            case kAudioDevicePropertyTransportType:
            case kAudioDevicePropertyRelatedDevices:
            case kAudioDevicePropertyClockDomain:
            case kAudioDevicePropertyDeviceIsAlive:
            case kAudioDevicePropertyDeviceIsRunning:
            case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
            case kAudioDevicePropertyLatency:
            case kAudioDevicePropertyStreams:
            case kAudioObjectPropertyControlList:
            case kAudioDevicePropertySafetyOffset:
            case kAudioDevicePropertyNominalSampleRate:
            case kAudioDevicePropertyAvailableNominalSampleRates:
            case kAudioDevicePropertyIsHidden:
            case kAudioDevicePropertyZeroTimeStampPeriod:
            case kAudioDevicePropertyPreferredChannelsForStereo:
            case kAudioDevicePropertyPreferredChannelLayout:
                return true;
            default: return false;
        }
    }
    return false;
}

static OSStatus Vox_IsPropertySettable(AudioServerPlugInDriverRef d, AudioObjectID objID, pid_t pid, const AudioObjectPropertyAddress *addr, Boolean *outSettable) {
    (void)d; (void)pid;
    if (!outSettable || !addr) return kAudioHardwareIllegalOperationError;
    *outSettable = false;
    if (device_for_id(objID) && !is_stream_id(objID, NULL)) {
        if (addr->mSelector == kAudioDevicePropertyNominalSampleRate) {
            *outSettable = true;
        }
    }
    return kAudioHardwareNoError;
}

static OSStatus Vox_GetPropertyDataSize(AudioServerPlugInDriverRef d, AudioObjectID objID, pid_t pid, const AudioObjectPropertyAddress *addr, UInt32 qSize, const void *qData, UInt32 *outSize) {
    (void)d; (void)pid; (void)qSize; (void)qData;
    if (!addr || !outSize) return kAudioHardwareIllegalOperationError;

    if (objID == kObj_PlugIn) {
        switch (addr->mSelector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
                *outSize = sizeof(AudioClassID); return kAudioHardwareNoError;
            case kAudioObjectPropertyManufacturer:
            case kAudioPlugInPropertyResourceBundle:
                *outSize = sizeof(CFStringRef); return kAudioHardwareNoError;
            case kAudioObjectPropertyOwnedObjects:
            case kAudioPlugInPropertyDeviceList:
                *outSize = kDeviceCount * sizeof(AudioObjectID); return kAudioHardwareNoError;
            case kAudioPlugInPropertyTranslateUIDToDevice:
                *outSize = sizeof(AudioObjectID); return kAudioHardwareNoError;
            default: return kAudioHardwareUnknownPropertyError;
        }
    }

    bool is_input = false;
    if (is_stream_id(objID, &is_input)) {
        switch (addr->mSelector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioStreamPropertyIsActive:
            case kAudioStreamPropertyDirection:
            case kAudioStreamPropertyTerminalType:
            case kAudioStreamPropertyStartingChannel:
            case kAudioStreamPropertyLatency:
                *outSize = sizeof(UInt32); return kAudioHardwareNoError;
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat:
                *outSize = sizeof(AudioStreamBasicDescription); return kAudioHardwareNoError;
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats:
                *outSize = kSupportedRatesCount * sizeof(AudioStreamRangedDescription); return kAudioHardwareNoError;
            default: return kAudioHardwareUnknownPropertyError;
        }
    }

    if (device_for_id(objID)) {
        switch (addr->mSelector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioDevicePropertyTransportType:
            case kAudioDevicePropertyClockDomain:
            case kAudioDevicePropertyDeviceIsAlive:
            case kAudioDevicePropertyDeviceIsRunning:
            case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
            case kAudioDevicePropertyLatency:
            case kAudioDevicePropertySafetyOffset:
            case kAudioDevicePropertyIsHidden:
            case kAudioDevicePropertyZeroTimeStampPeriod:
                *outSize = sizeof(UInt32); return kAudioHardwareNoError;
            case kAudioObjectPropertyName:
            case kAudioObjectPropertyManufacturer:
            case kAudioDevicePropertyDeviceUID:
            case kAudioDevicePropertyModelUID:
                *outSize = sizeof(CFStringRef); return kAudioHardwareNoError;
            case kAudioObjectPropertyOwnedObjects:
                *outSize = 2 * sizeof(AudioObjectID); return kAudioHardwareNoError;
            case kAudioDevicePropertyStreams:
                if (addr->mScope == kAudioObjectPropertyScopeInput || addr->mScope == kAudioObjectPropertyScopeOutput) {
                    *outSize = sizeof(AudioObjectID);
                } else {
                    *outSize = 2 * sizeof(AudioObjectID);
                }
                return kAudioHardwareNoError;
            case kAudioObjectPropertyControlList:
                *outSize = 0; return kAudioHardwareNoError;
            case kAudioDevicePropertyRelatedDevices:
                *outSize = sizeof(AudioObjectID); return kAudioHardwareNoError;
            case kAudioDevicePropertyNominalSampleRate:
                *outSize = sizeof(Float64); return kAudioHardwareNoError;
            case kAudioDevicePropertyAvailableNominalSampleRates:
                *outSize = kSupportedRatesCount * sizeof(AudioValueRange); return kAudioHardwareNoError;
            case kAudioDevicePropertyPreferredChannelsForStereo:
                *outSize = 2 * sizeof(UInt32); return kAudioHardwareNoError;
            case kAudioDevicePropertyPreferredChannelLayout:
                *outSize = offsetof(AudioChannelLayout, mChannelDescriptions) + kChannels * sizeof(AudioChannelDescription);
                return kAudioHardwareNoError;
            default: return kAudioHardwareUnknownPropertyError;
        }
    }
    return kAudioHardwareBadObjectError;
}

static OSStatus Vox_GetPropertyData(AudioServerPlugInDriverRef d, AudioObjectID objID, pid_t pid, const AudioObjectPropertyAddress *addr, UInt32 qSize, const void *qData, UInt32 inSize, UInt32 *outSize, void *outData) {
    (void)d; (void)pid;
    if (!addr || !outSize || !outData) return kAudioHardwareIllegalOperationError;

    if (objID == kObj_PlugIn) {
        switch (addr->mSelector) {
            case kAudioObjectPropertyBaseClass:
                *(AudioClassID *)outData = kAudioObjectClassID; *outSize = sizeof(AudioClassID); return kAudioHardwareNoError;
            case kAudioObjectPropertyClass:
                *(AudioClassID *)outData = kAudioPlugInClassID; *outSize = sizeof(AudioClassID); return kAudioHardwareNoError;
            case kAudioObjectPropertyOwner:
                *(AudioObjectID *)outData = kAudioObjectUnknown; *outSize = sizeof(AudioObjectID); return kAudioHardwareNoError;
            case kAudioObjectPropertyManufacturer:
                *(CFStringRef *)outData = CFSTR("PowerWave"); *outSize = sizeof(CFStringRef); return kAudioHardwareNoError;
            case kAudioPlugInPropertyResourceBundle:
                *(CFStringRef *)outData = CFSTR(""); *outSize = sizeof(CFStringRef); return kAudioHardwareNoError;
            case kAudioObjectPropertyOwnedObjects:
            case kAudioPlugInPropertyDeviceList: {
                AudioObjectID ids[kDeviceCount] = { kObj_Dev0, kObj_Dev1 };
                UInt32 n = inSize < sizeof(ids) ? inSize : (UInt32)sizeof(ids);
                memcpy(outData, ids, n);
                *outSize = n;
                return kAudioHardwareNoError;
            }
            case kAudioPlugInPropertyTranslateUIDToDevice: {
                AudioObjectID found = kAudioObjectUnknown;
                if (qSize >= sizeof(CFStringRef) && qData) {
                    CFStringRef q = *(CFStringRef *)qData;
                    for (int i = 0; i < kDeviceCount; i++) {
                        CFStringRef u = CFStringCreateWithCString(NULL, gDevices[i].uid, kCFStringEncodingUTF8);
                        if (CFEqual(q, u)) found = gDevices[i].device_id;
                        CFRelease(u);
                    }
                }
                *(AudioObjectID *)outData = found;
                *outSize = sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            }
            default: return kAudioHardwareUnknownPropertyError;
        }
    }

    VoxVirtualDevice *dev = device_for_id(objID);
    if (!dev) return kAudioHardwareBadObjectError;

    bool is_input = false;
    if (is_stream_id(objID, &is_input)) {
        switch (addr->mSelector) {
            case kAudioObjectPropertyBaseClass:
                *(AudioClassID *)outData = kAudioObjectClassID; *outSize = sizeof(AudioClassID); return kAudioHardwareNoError;
            case kAudioObjectPropertyClass:
                *(AudioClassID *)outData = kAudioStreamClassID; *outSize = sizeof(AudioClassID); return kAudioHardwareNoError;
            case kAudioObjectPropertyOwner:
                *(AudioObjectID *)outData = dev->device_id; *outSize = sizeof(AudioObjectID); return kAudioHardwareNoError;
            case kAudioStreamPropertyIsActive:
                *(UInt32 *)outData = 1; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
            case kAudioStreamPropertyDirection:
                *(UInt32 *)outData = is_input ? 1 : 0; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
            case kAudioStreamPropertyTerminalType:
                *(UInt32 *)outData = is_input ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeSpeaker;
                *outSize = sizeof(UInt32); return kAudioHardwareNoError;
            case kAudioStreamPropertyStartingChannel:
                *(UInt32 *)outData = 1; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
            case kAudioStreamPropertyLatency:
                *(UInt32 *)outData = 0; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat: {
                pthread_mutex_lock(&dev->lock);
                *(AudioStreamBasicDescription *)outData = make_asbd(dev->sample_rate);
                pthread_mutex_unlock(&dev->lock);
                *outSize = sizeof(AudioStreamBasicDescription);
                return kAudioHardwareNoError;
            }
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats: {
                AudioStreamRangedDescription *list = (AudioStreamRangedDescription *)outData;
                UInt32 maxCount = inSize / sizeof(AudioStreamRangedDescription);
                UInt32 count = maxCount < kSupportedRatesCount ? maxCount : kSupportedRatesCount;
                for (UInt32 i = 0; i < count; i++) {
                    list[i].mFormat = make_asbd(kSupportedRates[i]);
                    list[i].mSampleRateRange.mMinimum = kSupportedRates[i];
                    list[i].mSampleRateRange.mMaximum = kSupportedRates[i];
                }
                *outSize = count * sizeof(AudioStreamRangedDescription);
                return kAudioHardwareNoError;
            }
            default: return kAudioHardwareUnknownPropertyError;
        }
    }

    // Device properties
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
            *(AudioClassID *)outData = kAudioObjectClassID; *outSize = sizeof(AudioClassID); return kAudioHardwareNoError;
        case kAudioObjectPropertyClass:
            *(AudioClassID *)outData = kAudioDeviceClassID; *outSize = sizeof(AudioClassID); return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
            *(AudioObjectID *)outData = kObj_PlugIn; *outSize = sizeof(AudioObjectID); return kAudioHardwareNoError;
        case kAudioObjectPropertyName:
            *(CFStringRef *)outData = CFStringCreateWithCString(NULL, dev->name, kCFStringEncodingUTF8);
            *outSize = sizeof(CFStringRef); return kAudioHardwareNoError;
        case kAudioObjectPropertyManufacturer:
            *(CFStringRef *)outData = CFSTR("PowerWave"); *outSize = sizeof(CFStringRef); return kAudioHardwareNoError;
        case kAudioDevicePropertyDeviceUID:
            *(CFStringRef *)outData = CFStringCreateWithCString(NULL, dev->uid, kCFStringEncodingUTF8);
            *outSize = sizeof(CFStringRef); return kAudioHardwareNoError;
        case kAudioDevicePropertyModelUID:
            *(CFStringRef *)outData = CFStringCreateWithCString(NULL, dev->model_uid, kCFStringEncodingUTF8);
            *outSize = sizeof(CFStringRef); return kAudioHardwareNoError;
        case kAudioDevicePropertyTransportType:
            *(UInt32 *)outData = kAudioDeviceTransportTypeVirtual; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
        case kAudioDevicePropertyRelatedDevices:
            *(AudioObjectID *)outData = dev->device_id; *outSize = sizeof(AudioObjectID); return kAudioHardwareNoError;
        case kAudioDevicePropertyClockDomain:
            *(UInt32 *)outData = 0; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
        case kAudioDevicePropertyDeviceIsAlive:
            *(UInt32 *)outData = 1; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
        case kAudioDevicePropertyDeviceIsRunning:
            pthread_mutex_lock(&dev->lock);
            *(UInt32 *)outData = dev->io_running_count > 0 ? 1 : 0;
            pthread_mutex_unlock(&dev->lock);
            *outSize = sizeof(UInt32); return kAudioHardwareNoError;
        case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            *(UInt32 *)outData = 1; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
            *(UInt32 *)outData = 0; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
        case kAudioDevicePropertyLatency:
            *(UInt32 *)outData = 0; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
        case kAudioDevicePropertySafetyOffset:
            *(UInt32 *)outData = 0; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
        case kAudioDevicePropertyIsHidden:
            *(UInt32 *)outData = 0; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
        case kAudioDevicePropertyZeroTimeStampPeriod:
            *(UInt32 *)outData = kRingFrames; *outSize = sizeof(UInt32); return kAudioHardwareNoError;
        case kAudioObjectPropertyControlList:
            *outSize = 0; return kAudioHardwareNoError;
        case kAudioObjectPropertyOwnedObjects: {
            AudioObjectID ids[2] = { dev->in_stream_id, dev->out_stream_id };
            UInt32 n = inSize < sizeof(ids) ? inSize : (UInt32)sizeof(ids);
            memcpy(outData, ids, n); *outSize = n; return kAudioHardwareNoError;
        }
        case kAudioDevicePropertyStreams: {
            if (addr->mScope == kAudioObjectPropertyScopeInput) {
                *(AudioObjectID *)outData = dev->in_stream_id; *outSize = sizeof(AudioObjectID);
            } else if (addr->mScope == kAudioObjectPropertyScopeOutput) {
                *(AudioObjectID *)outData = dev->out_stream_id; *outSize = sizeof(AudioObjectID);
            } else {
                AudioObjectID ids[2] = { dev->in_stream_id, dev->out_stream_id };
                UInt32 n = inSize < sizeof(ids) ? inSize : (UInt32)sizeof(ids);
                memcpy(outData, ids, n); *outSize = n;
            }
            return kAudioHardwareNoError;
        }
        case kAudioDevicePropertyNominalSampleRate:
            pthread_mutex_lock(&dev->lock);
            *(Float64 *)outData = dev->sample_rate;
            pthread_mutex_unlock(&dev->lock);
            *outSize = sizeof(Float64); return kAudioHardwareNoError;
        case kAudioDevicePropertyAvailableNominalSampleRates: {
            AudioValueRange *r = (AudioValueRange *)outData;
            UInt32 maxC = inSize / sizeof(AudioValueRange);
            UInt32 c = maxC < kSupportedRatesCount ? maxC : kSupportedRatesCount;
            for (UInt32 i = 0; i < c; i++) {
                r[i].mMinimum = kSupportedRates[i];
                r[i].mMaximum = kSupportedRates[i];
            }
            *outSize = c * sizeof(AudioValueRange); return kAudioHardwareNoError;
        }
        case kAudioDevicePropertyPreferredChannelsForStereo: {
            UInt32 ch[2] = { 1, 2 };
            memcpy(outData, ch, sizeof(ch)); *outSize = sizeof(ch); return kAudioHardwareNoError;
        }
        case kAudioDevicePropertyPreferredChannelLayout: {
            AudioChannelLayout *l = (AudioChannelLayout *)outData;
            memset(l, 0, inSize);
            l->mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions;
            l->mNumberChannelDescriptions = kChannels;
            l->mChannelDescriptions[0].mChannelLabel = kAudioChannelLabel_Left;
            l->mChannelDescriptions[1].mChannelLabel = kAudioChannelLabel_Right;
            *outSize = offsetof(AudioChannelLayout, mChannelDescriptions) + kChannels * sizeof(AudioChannelDescription);
            return kAudioHardwareNoError;
        }
        default: return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus Vox_SetPropertyData(AudioServerPlugInDriverRef d, AudioObjectID objID, pid_t pid, const AudioObjectPropertyAddress *addr, UInt32 qSize, const void *qData, UInt32 inSize, const void *inData) {
    (void)d; (void)pid; (void)qSize; (void)qData;
    VoxVirtualDevice *dev = device_for_id(objID);
    if (!dev || !addr || !inData) return kAudioHardwareBadObjectError;
    if (addr->mSelector == kAudioDevicePropertyNominalSampleRate && inSize >= sizeof(Float64)) {
        Float64 req = *(const Float64 *)inData;
        bool valid = false;
        for (int i = 0; i < kSupportedRatesCount; i++) if (req == kSupportedRates[i]) valid = true;
        if (!valid) return kAudioHardwareIllegalOperationError;
        if (gHost) {
            Float64 *boxed = (Float64 *)malloc(sizeof(Float64));
            *boxed = req;
            gHost->RequestDeviceConfigurationChange(gHost, dev->device_id, 1, boxed);
        }
        return kAudioHardwareNoError;
    }
    return kAudioHardwareUnsupportedOperationError;
}

// ---------------------------------------------------------------------------
// Real-Time IO & Clock Synthesis
// ---------------------------------------------------------------------------
static OSStatus Vox_StartIO(AudioServerPlugInDriverRef d, AudioObjectID devID, UInt32 clientID) {
    (void)d; (void)clientID;
    VoxVirtualDevice *dev = device_for_id(devID);
    if (!dev) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&dev->lock);
    if (dev->io_running_count == 0) {
        dev->anchor_host_time = mach_absolute_time();
        dev->number_time_stamps = 0;
        memset(dev->ring, 0, sizeof(dev->ring));
        atomic_store(&dev->last_write_end_sample, 0);
    }
    dev->io_running_count++;
    pthread_mutex_unlock(&dev->lock);
    return kAudioHardwareNoError;
}

static OSStatus Vox_StopIO(AudioServerPlugInDriverRef d, AudioObjectID devID, UInt32 clientID) {
    (void)d; (void)clientID;
    VoxVirtualDevice *dev = device_for_id(devID);
    if (!dev) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&dev->lock);
    if (dev->io_running_count > 0) dev->io_running_count--;
    if (dev->io_running_count == 0) {
        memset(dev->ring, 0, sizeof(dev->ring));
    }
    pthread_mutex_unlock(&dev->lock);
    return kAudioHardwareNoError;
}

static OSStatus Vox_GetZeroTimeStamp(AudioServerPlugInDriverRef d, AudioObjectID devID, UInt32 clientID, Float64 *outSampleTime, UInt64 *outHostTime, UInt64 *outSeed) {
    (void)d; (void)clientID;
    VoxVirtualDevice *dev = device_for_id(devID);
    if (!dev) return kAudioHardwareBadObjectError;
    UInt64 now = mach_absolute_time();
    Float64 ticks_per_ring = dev->host_ticks_per_frame * (Float64)kRingFrames;
    UInt64 elapsed = now >= dev->anchor_host_time ? (now - dev->anchor_host_time) : 0;
    UInt64 periods = (UInt64)((Float64)elapsed / ticks_per_ring);
    *outSampleTime = (Float64)(periods * kRingFrames);
    *outHostTime = dev->anchor_host_time + (UInt64)((Float64)periods * ticks_per_ring);
    *outSeed = 1;
    return kAudioHardwareNoError;
}

static OSStatus Vox_WillDoIOOperation(AudioServerPlugInDriverRef d, AudioObjectID devID, UInt32 clientID, UInt32 opID, Boolean *outWillDo, Boolean *outWillDoInPlace) {
    (void)d; (void)devID; (void)clientID;
    bool will = (opID == kAudioServerPlugInIOOperationReadInput || opID == kAudioServerPlugInIOOperationWriteMix);
    if (outWillDo) *outWillDo = will;
    if (outWillDoInPlace) *outWillDoInPlace = true;
    return kAudioHardwareNoError;
}

static OSStatus Vox_BeginIOOperation(AudioServerPlugInDriverRef d, AudioObjectID devID, UInt32 clientID, UInt32 opID, UInt32 frames, const AudioServerPlugInIOCycleInfo *info) {
    (void)d; (void)devID; (void)clientID; (void)opID; (void)frames; (void)info;
    return kAudioHardwareNoError;
}

static OSStatus Vox_DoIOOperation(AudioServerPlugInDriverRef d, AudioObjectID devID, AudioObjectID streamID, UInt32 clientID, UInt32 opID, UInt32 frames, const AudioServerPlugInIOCycleInfo *info, void *mainBuf, void *secBuf) {
    (void)d; (void)streamID; (void)clientID; (void)secBuf;
    VoxVirtualDevice *dev = device_for_id(devID);
    if (!dev || !mainBuf || !info) return kAudioHardwareNoError;

    float *buf = (float *)mainBuf;
    if (opID == kAudioServerPlugInIOOperationWriteMix) {
        UInt64 start_sample = (UInt64)info->mOutputTime.mSampleTime;
        UInt32 idx = (UInt32)(start_sample & kRingMask);
        UInt32 first = kRingFrames - idx;
        if (first > frames) first = frames;
        memcpy(&dev->ring[idx * kChannels], buf, first * kChannels * sizeof(float));
        if (first < frames) {
            memcpy(&dev->ring[0], &buf[first * kChannels], (frames - first) * kChannels * sizeof(float));
        }
        atomic_store_explicit(&dev->last_write_end_sample, start_sample + frames, memory_order_release);
    } else if (opID == kAudioServerPlugInIOOperationReadInput) {
        UInt64 start_sample = (UInt64)info->mInputTime.mSampleTime;
        UInt64 last_written = atomic_load_explicit(&dev->last_write_end_sample, memory_order_acquire);
        // Output silence if no producer has written recently
        if (last_written == 0 || (start_sample > last_written + kRingFrames / 2)) {
            memset(buf, 0, frames * kChannels * sizeof(float));
            return kAudioHardwareNoError;
        }
        UInt32 idx = (UInt32)(start_sample & kRingMask);
        UInt32 first = kRingFrames - idx;
        if (first > frames) first = frames;
        memcpy(buf, &dev->ring[idx * kChannels], first * kChannels * sizeof(float));
        if (first < frames) {
            memcpy(&buf[first * kChannels], &dev->ring[0], (frames - first) * kChannels * sizeof(float));
        }
    }
    return kAudioHardwareNoError;
}

static OSStatus Vox_EndIOOperation(AudioServerPlugInDriverRef d, AudioObjectID devID, UInt32 clientID, UInt32 opID, UInt32 frames, const AudioServerPlugInIOCycleInfo *info) {
    (void)d; (void)devID; (void)clientID; (void)opID; (void)frames; (void)info;
    return kAudioHardwareNoError;
}

// ---------------------------------------------------------------------------
// Driver Interface Table & Factory Export
// ---------------------------------------------------------------------------
static AudioServerPlugInDriverInterface gDriverInterface = {
    NULL,
    Vox_QueryInterface,
    Vox_AddRef,
    Vox_Release,
    Vox_Initialize,
    Vox_CreateDevice,
    Vox_DestroyDevice,
    Vox_AddDeviceClient,
    Vox_RemoveDeviceClient,
    Vox_PerformDeviceConfigurationChange,
    Vox_AbortDeviceConfigurationChange,
    Vox_HasProperty,
    Vox_IsPropertySettable,
    Vox_GetPropertyDataSize,
    Vox_GetPropertyData,
    Vox_SetPropertyData,
    Vox_StartIO,
    Vox_StopIO,
    Vox_GetZeroTimeStamp,
    Vox_WillDoIOOperation,
    Vox_BeginIOOperation,
    Vox_DoIOOperation,
    Vox_EndIOOperation
};

static AudioServerPlugInDriverInterface *gDriverInterfacePtr = &gDriverInterface;

__attribute__((visibility("default")))
void *PowerWaveAudioPlugInFactory(CFAllocatorRef allocator, CFUUIDRef requestedTypeUUID) {
    (void)allocator;
    if (CFEqual(requestedTypeUUID, kAudioServerPlugInTypeUUID)) {
        return &gDriverInterfacePtr;
    }
    return NULL;
}
