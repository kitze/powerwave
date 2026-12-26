// Minimal self-contained VST3 ABI C++17 host for macOS (.vst3 bundles)
// Supports scanning, real-time 32-bit float stereo processing, and native NSView GUI attachment.

#include "vox_vst3.h"

#include <CoreFoundation/CoreFoundation.h>
#include <cstring>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>
#include <algorithm>
#include <mutex>

namespace vst3 {

using TUID = int8_t[16];
using tresult = int32_t;
using uint32 = uint32_t;
using int32 = int32_t;
using int64 = int64_t;
using char8 = char;
using char16 = char16_t;

constexpr tresult kResultOk = 0;
constexpr tresult kResultTrue = 0;

struct FUnknown {
    virtual tresult queryInterface(const TUID _iid, void **obj) = 0;
    virtual uint32 addRef() = 0;
    virtual uint32 release() = 0;
};

struct PFactoryInfo {
    char8 vendor[64];
    char8 url[256];
    char8 email[128];
    int32 flags;
};

struct PClassInfo {
    TUID cid;
    int32 cardinality;
    char8 category[32];
    char8 name[64];
};

struct IPluginFactory : public FUnknown {
    virtual tresult getFactoryInfo(PFactoryInfo *info) = 0;
    virtual int32 countClasses() = 0;
    virtual tresult getClassInfo(int32 index, PClassInfo *info) = 0;
    virtual tresult createInstance(const char8 *cid, const char8 *iid, void **obj) = 0;
};

struct IPluginBase : public FUnknown {
    virtual tresult initialize(FUnknown *context) = 0;
    virtual tresult terminate() = 0;
};

struct BusInfo {
    int32 mediaType;
    int32 direction;
    int32 channelCount;
    char16 name[128];
    int32 busType;
    uint32 flags;
};

struct IComponent : public IPluginBase {
    virtual tresult getControllerClassId(TUID classId) = 0;
    virtual tresult setIoMode(int32 mode) = 0;
    virtual int32 getBusCount(int32 type, int32 dir) = 0;
    virtual tresult getBusInfo(int32 type, int32 dir, int32 index, BusInfo &bus) = 0;
    virtual tresult getRoutingInfo(void *inInfo, void *outInfo) = 0;
    virtual tresult activateBus(int32 type, int32 dir, int32 index, uint8_t state) = 0;
    virtual tresult setActive(uint8_t state) = 0;
    virtual tresult setState(void *state) = 0;
    virtual tresult getState(void *state) = 0;
};

struct ProcessSetup {
    int32 processMode;
    int32 symbolicSampleSize;
    int32 maxSamplesPerBlock;
    double sampleRate;
};

struct AudioBusBuffers {
    int32 numChannels;
    uint64_t silenceFlags;
    union {
        float **channelBuffers32;
        double **channelBuffers64;
    };
};

struct ProcessData {
    int32 processMode;
    int32 symbolicSampleSize;
    int32 numSamples;
    int32 numInputs;
    int32 numOutputs;
    AudioBusBuffers *inputs;
    AudioBusBuffers *outputs;
    void *inputParameterChanges;
    void *outputParameterChanges;
    void *inputEvents;
    void *outputEvents;
    void *processContext;
};

struct IAudioProcessor : public FUnknown {
    virtual tresult setBusArrangements(uint64_t *inputs, int32 numIns, uint64_t *outputs, int32 numOuts) = 0;
    virtual tresult getBusArrangement(int32 dir, int32 index, uint64_t &arr) = 0;
    virtual tresult canProcessSampleSize(int32 symbolicSampleSize) = 0;
    virtual uint32 getLatencySamples() = 0;
    virtual tresult setupProcessing(ProcessSetup &setup) = 0;
    virtual tresult setProcessing(uint8_t state) = 0;
    virtual tresult process(ProcessData &data) = 0;
    virtual uint32 getTailSamples() = 0;
};

struct ViewRect {
    int32 left, top, right, bottom;
};

struct IPlugView : public FUnknown {
    virtual tresult isPlatformTypeSupported(const char8 *type) = 0;
    virtual tresult attached(void *parent, const char8 *type) = 0;
    virtual tresult removed() = 0;
    virtual tresult onWheel(float distance) = 0;
    virtual tresult onKeyDown(char16 key, int16_t keyCode, int16_t modifiers) = 0;
    virtual tresult onKeyUp(char16 key, int16_t keyCode, int16_t modifiers) = 0;
    virtual tresult getSize(ViewRect *size) = 0;
    virtual tresult onSize(ViewRect *newSize) = 0;
    virtual tresult onFocus(uint8_t state) = 0;
    virtual tresult setFrame(void *frame) = 0;
    virtual tresult canResize() = 0;
    virtual tresult checkSizeConstraint(ViewRect *rect) = 0;
};

struct IBStream : public FUnknown {
    virtual tresult read(void *buffer, int32 numBytes, int32 *numBytesRead = nullptr) = 0;
    virtual tresult write(void *buffer, int32 numBytes, int32 *numBytesWritten = nullptr) = 0;
    virtual tresult seek(int64 pos, int32 mode, int64 *result = nullptr) = 0;
    virtual tresult tell(int64 *pos) = 0;
};

struct ParameterInfo {
    uint32 id;
    char16 title[128];
    char16 shortTitle[128];
    char16 units[128];
    int32 stepCount;
    double defaultNormalizedValue;
    int32 unitId;
    int32 flags;
};

struct IEditController : public IPluginBase {
    virtual tresult setComponentState(void *state) = 0;
    virtual tresult setState(void *state) = 0;
    virtual tresult getState(void *state) = 0;
    virtual int32 getParameterCount() = 0;
    virtual tresult getParameterInfo(int32 paramIndex, void *info) = 0;
    virtual tresult getParamStringByValue(uint32 id, double valueNormalized, char16 *string) = 0;
    virtual tresult getParamValueByString(uint32 id, char16 *string, double &valueNormalized) = 0;
    virtual double normalizedParamToPlain(uint32 id, double valueNormalized) = 0;
    virtual double plainParamToNormalized(uint32 id, double plainValue) = 0;
    virtual double getParamNormalized(uint32 id) = 0;
    virtual tresult setParamNormalized(uint32 id, double value) = 0;
    virtual tresult setComponentHandler(void *handler) = 0;
    virtual IPlugView *createView(const char8 *name) = 0;
};

// Standard VST3 IIDs (macOS/POSIX byte order)
static const TUID IID_IComponent = {
    (int8_t)0xE8,(int8_t)0x31,(int8_t)0xFF,(int8_t)0x31,
    (int8_t)0xF2,(int8_t)0xD5,(int8_t)0x43,(int8_t)0x01,
    (int8_t)0x92,(int8_t)0x8E,(int8_t)0xBB,(int8_t)0xEE,
    (int8_t)0x25,(int8_t)0x69,(int8_t)0x78,(int8_t)0x02
};
static const TUID IID_IAudioProcessor = {
    (int8_t)0x42,(int8_t)0x04,(int8_t)0x3F,(int8_t)0x99,
    (int8_t)0xB7,(int8_t)0xDA,(int8_t)0x45,(int8_t)0x3C,
    (int8_t)0xA5,(int8_t)0x69,(int8_t)0xE7,(int8_t)0x9D,
    (int8_t)0x9A,(int8_t)0xAE,(int8_t)0xC6,(int8_t)0x2D
};
static const TUID IID_IEditController = {
    (int8_t)0xDC,(int8_t)0xD7,(int8_t)0xBB,(int8_t)0xE3,
    (int8_t)0x77,(int8_t)0x42,(int8_t)0x44,(int8_t)0x8D,
    (int8_t)0xA8,(int8_t)0x74,(int8_t)0xAA,(int8_t)0xCC,(int8_t)0x97,(int8_t)0x9C,(int8_t)0x75,(int8_t)0x9E
};
static const TUID IID_IBStream = {
    (int8_t)0xC3,(int8_t)0xBF,(int8_t)0x6E,(int8_t)0xA2,
    (int8_t)0x30,(int8_t)0x99,(int8_t)0x47,(int8_t)0x52,
    (int8_t)0x9B,(int8_t)0x6B,(int8_t)0xF9,(int8_t)0x90,
    (int8_t)0x1E,(int8_t)0xE3,(int8_t)0x3E,(int8_t)0x9B
};
static const TUID IID_IParamValueQueue = {
    (int8_t)0x01,(int8_t)0x26,(int8_t)0x3A,(int8_t)0x18,
    (int8_t)0xED,(int8_t)0x07,(int8_t)0x4F,(int8_t)0x6F,
    (int8_t)0x98,(int8_t)0xC9,(int8_t)0xD3,(int8_t)0x56,
    (int8_t)0x46,(int8_t)0x86,(int8_t)0xF9,(int8_t)0xBA
};
static const TUID IID_IParameterChanges = {
    (int8_t)0xA4,(int8_t)0x77,(int8_t)0x96,(int8_t)0x63,
    (int8_t)0x0B,(int8_t)0xB6,(int8_t)0x4A,(int8_t)0x56,
    (int8_t)0xB4,(int8_t)0x43,(int8_t)0x84,(int8_t)0xA8,
    (int8_t)0x46,(int8_t)0x6F,(int8_t)0xEC,(int8_t)0x9D
};
static const TUID IID_FUnknown = {
    0x00,0x00,0x00,0x00, 0x00,0x00,0x00,0x00,
    (int8_t)0xC0,0x00,0x00,0x00, 0x00,0x00,0x00,0x46
};

class MemoryBStream : public IBStream {
public:
    std::vector<uint8_t> data;
    int64 pos = 0;
    uint32 refs = 1;

    MemoryBStream() = default;
    MemoryBStream(const uint8_t *src, size_t len) : data(src, src + len), pos(0) {}

    tresult queryInterface(const TUID _iid, void **obj) override {
        if (memcmp(_iid, IID_FUnknown, 16) == 0 || memcmp(_iid, IID_IBStream, 16) == 0) {
            *obj = static_cast<IBStream *>(this);
            addRef();
            return kResultOk;
        }
        *obj = nullptr;
        return -1;
    }
    uint32 addRef() override { return ++refs; }
    uint32 release() override { return refs > 0 ? --refs : 0; }

    tresult read(void *buffer, int32 numBytes, int32 *numBytesRead) override {
        if (!buffer || numBytes < 0) return -1;
        int64 avail = static_cast<int64>(data.size()) - pos;
        if (avail <= 0) {
            if (numBytesRead) *numBytesRead = 0;
            return kResultOk;
        }
        int32 toRead = static_cast<int32>(std::min<int64>(avail, numBytes));
        memcpy(buffer, data.data() + pos, static_cast<size_t>(toRead));
        pos += toRead;
        if (numBytesRead) *numBytesRead = toRead;
        return kResultOk;
    }

    tresult write(void *buffer, int32 numBytes, int32 *numBytesWritten) override {
        if (!buffer || numBytes < 0) return -1;
        if (numBytes == 0) {
            if (numBytesWritten) *numBytesWritten = 0;
            return kResultOk;
        }
        size_t endPos = static_cast<size_t>(pos) + static_cast<size_t>(numBytes);
        if (endPos > data.size()) data.resize(endPos);
        memcpy(data.data() + pos, buffer, static_cast<size_t>(numBytes));
        pos = static_cast<int64>(endPos);
        if (numBytesWritten) *numBytesWritten = numBytes;
        return kResultOk;
    }

    tresult seek(int64 offset, int32 mode, int64 *result) override {
        int64 target = pos;
        if (mode == 0) target = offset;                                     // kIBSeekSet
        else if (mode == 1) target = pos + offset;                          // kIBSeekCur
        else if (mode == 2) target = static_cast<int64>(data.size()) + offset; // kIBSeekEnd
        else return -1;
        if (target < 0) target = 0;
        pos = target;
        if (result) *result = pos;
        return kResultOk;
    }

    tresult tell(int64 *outPos) override {
        if (!outPos) return -1;
        *outPos = pos;
        return kResultOk;
    }
};

struct IParamValueQueue : public FUnknown {
    virtual uint32 getParameterId() = 0;
    virtual int32 getPointCount() = 0;
    virtual tresult getPoint(int32 index, int32 &sampleOffset, double &value) = 0;
    virtual tresult addPoint(int32 sampleOffset, double value, int32 &index) = 0;
};

struct IParameterChanges : public FUnknown {
    virtual int32 getParameterCount() = 0;
    virtual IParamValueQueue *getParameterData(int32 index) = 0;
    virtual IParamValueQueue *addParameterData(const uint32 &id, int32 &index) = 0;
};

struct SimpleParamValueQueue : public IParamValueQueue {
    uint32 paramId = 0;
    double value = 0.0;
    uint32 refs = 1;

    tresult queryInterface(const TUID _iid, void **obj) override {
        if (memcmp(_iid, IID_FUnknown, 16) == 0 || memcmp(_iid, IID_IParamValueQueue, 16) == 0) {
            *obj = static_cast<IParamValueQueue *>(this);
            addRef();
            return kResultOk;
        }
        *obj = nullptr;
        return -1;
    }
    uint32 addRef() override { return ++refs; }
    uint32 release() override { return refs > 0 ? --refs : 0; }
    uint32 getParameterId() override { return paramId; }
    int32 getPointCount() override { return 1; }
    tresult getPoint(int32 index, int32 &sampleOffset, double &outVal) override {
        if (index != 0) return -1;
        sampleOffset = 0;
        outVal = value;
        return kResultOk;
    }
    tresult addPoint(int32 sampleOffset, double inVal, int32 &index) override {
        (void)sampleOffset;
        value = inVal;
        index = 0;
        return kResultOk;
    }
};

struct SimpleParameterChanges : public IParameterChanges {
    std::vector<SimpleParamValueQueue> queues;
    uint32 refs = 1;

    tresult queryInterface(const TUID _iid, void **obj) override {
        if (memcmp(_iid, IID_FUnknown, 16) == 0 || memcmp(_iid, IID_IParameterChanges, 16) == 0) {
            *obj = static_cast<IParameterChanges *>(this);
            addRef();
            return kResultOk;
        }
        *obj = nullptr;
        return -1;
    }
    uint32 addRef() override { return ++refs; }
    uint32 release() override { return refs > 0 ? --refs : 0; }
    int32 getParameterCount() override { return static_cast<int32>(queues.size()); }
    IParamValueQueue *getParameterData(int32 index) override {
        if (index < 0 || index >= static_cast<int32>(queues.size())) return nullptr;
        return &queues[static_cast<size_t>(index)];
    }
    IParamValueQueue *addParameterData(const uint32 &id, int32 &index) override {
        for (size_t i = 0; i < queues.size(); i++) {
            if (queues[i].paramId == id) {
                index = static_cast<int32>(i);
                return &queues[i];
            }
        }
        SimpleParamValueQueue q;
        q.paramId = id;
        queues.push_back(q);
        index = static_cast<int32>(queues.size() - 1);
        return &queues.back();
    }
};

static void utf16_to_utf8(const char16 *src, int max_units, char *dst, size_t dst_cap) {
    if (!dst || dst_cap == 0) return;
    size_t out = 0;
    for (int i = 0; i < max_units && src[i] != 0; i++) {
        uint32_t cp = static_cast<uint32_t>(src[i]);
        if (cp < 0x80) {
            if (out + 1 >= dst_cap) break;
            dst[out++] = static_cast<char>(cp);
        } else if (cp < 0x800) {
            if (out + 2 >= dst_cap) break;
            dst[out++] = static_cast<char>(0xC0 | (cp >> 6));
            dst[out++] = static_cast<char>(0x80 | (cp & 0x3F));
        } else {
            if (out + 3 >= dst_cap) break;
            dst[out++] = static_cast<char>(0xE0 | (cp >> 12));
            dst[out++] = static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
            dst[out++] = static_cast<char>(0x80 | (cp & 0x3F));
        }
    }
    dst[out] = '\0';
}

struct MinimalHostContext : public FUnknown {
    uint32 refs = 1;
    tresult queryInterface(const TUID _iid, void **obj) override {
        if (memcmp(_iid, IID_FUnknown, 16) == 0) {
            *obj = static_cast<FUnknown *>(this);
            addRef();
            return kResultOk;
        }
        *obj = nullptr;
        return -1;
    }
    uint32 addRef() override { return ++refs; }
    uint32 release() override { return --refs; }
};

using GetFactoryFn = IPluginFactory *(*)();
using BundleEntryFn = bool (*)(CFBundleRef);
using BundleExitFn = bool (*)();

static void tuid_to_hex(const TUID id, char out[33]) {
    for (int i = 0; i < 16; i++) {
        snprintf(out + i * 2, 3, "%02X", (uint8_t)id[i]);
    }
    out[32] = '\0';
}

static bool hex_to_tuid(const char *hex, TUID out) {
    if (!hex || strlen(hex) != 32) return false;
    for (int i = 0; i < 16; i++) {
        unsigned int byte = 0;
        if (sscanf(hex + i * 2, "%02X", &byte) != 1) return false;
        out[i] = (int8_t)byte;
    }
    return true;
}

} // namespace vst3

struct VoxVST3Instance {
    CFBundleRef bundle = nullptr;
    vst3::BundleExitFn bundleExit = nullptr;
    vst3::IPluginFactory *factory = nullptr;
    vst3::IComponent *component = nullptr;
    vst3::IAudioProcessor *processor = nullptr;
    vst3::IEditController *controller = nullptr;
    bool controllerIsComponent = false;
    vst3::IPlugView *view = nullptr;
    vst3::MinimalHostContext hostCtx;
    std::mutex paramMutex;
    std::vector<std::pair<uint32_t, double>> pendingParams;
};

static CFBundleRef load_vst3_bundle(const char *bundle_path, vst3::IPluginFactory **out_factory, vst3::BundleExitFn *out_exit) {
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(
        kCFAllocatorDefault, (const UInt8 *)bundle_path, strlen(bundle_path), true);
    if (!url) return nullptr;
    CFBundleRef bundle = CFBundleCreate(kCFAllocatorDefault, url);
    CFRelease(url);
    if (!bundle) return nullptr;
    if (!CFBundleLoadExecutable(bundle)) {
        CFRelease(bundle);
        return nullptr;
    }
    auto entry = (vst3::BundleEntryFn)CFBundleGetFunctionPointerForName(bundle, CFSTR("bundleEntry"));
    if (entry) entry(bundle);
    auto getFactory = (vst3::GetFactoryFn)CFBundleGetFunctionPointerForName(bundle, CFSTR("GetPluginFactory"));
    if (!getFactory) {
        CFRelease(bundle);
        return nullptr;
    }
    *out_factory = getFactory();
    if (out_exit) {
        *out_exit = (vst3::BundleExitFn)CFBundleGetFunctionPointerForName(bundle, CFSTR("bundleExit"));
    }
    return bundle;
}

extern "C" int vox_vst3_scan_bundle(const char *bundle_path, VoxVST3PluginInfo *out_infos, int max_out) {
    if (!bundle_path || !out_infos || max_out <= 0) return 0;
    vst3::IPluginFactory *factory = nullptr;
    vst3::BundleExitFn exitFn = nullptr;
    CFBundleRef bundle = load_vst3_bundle(bundle_path, &factory, &exitFn);
    if (!bundle || !factory) {
        if (bundle) CFRelease(bundle);
        return 0;
    }

    vst3::PFactoryInfo finfo{};
    factory->getFactoryInfo(&finfo);
    int32_t count = factory->countClasses();
    int found = 0;

    for (int32_t i = 0; i < count && found < max_out; i++) {
        vst3::PClassInfo cinfo{};
        if (factory->getClassInfo(i, &cinfo) == vst3::kResultOk) {
            if (strcmp(cinfo.category, "Audio Module Class") == 0) {
                VoxVST3PluginInfo &dst = out_infos[found++];
                memset(&dst, 0, sizeof(dst));
                strncpy(dst.name, cinfo.name, sizeof(dst.name) - 1);
                strncpy(dst.vendor, finfo.vendor, sizeof(dst.vendor) - 1);
                strncpy(dst.category, cinfo.category, sizeof(dst.category) - 1);
                vst3::tuid_to_hex(cinfo.cid, dst.cid_hex);
                strncpy(dst.bundle_path, bundle_path, sizeof(dst.bundle_path) - 1);
            }
        }
    }

    factory->release();
    if (exitFn) exitFn();
    CFRelease(bundle);
    return found;
}

extern "C" VoxVST3Instance *vox_vst3_create(const char *bundle_path, const char *cid_hex, double sample_rate, int max_block_size) {
    vst3::TUID cid{};
    if (!vst3::hex_to_tuid(cid_hex, cid)) return nullptr;

    auto *inst = new VoxVST3Instance();
    inst->bundle = load_vst3_bundle(bundle_path, &inst->factory, &inst->bundleExit);
    if (!inst->bundle || !inst->factory) {
        vox_vst3_destroy(inst);
        return nullptr;
    }

    void *compPtr = nullptr;
    if (inst->factory->createInstance((const char *)cid, (const char *)vst3::IID_IComponent, &compPtr) != vst3::kResultOk || !compPtr) {
        vox_vst3_destroy(inst);
        return nullptr;
    }
    inst->component = static_cast<vst3::IComponent *>(compPtr);
    inst->component->initialize(&inst->hostCtx);

    void *procPtr = nullptr;
    if (inst->component->queryInterface(vst3::IID_IAudioProcessor, &procPtr) != vst3::kResultOk || !procPtr) {
        vox_vst3_destroy(inst);
        return nullptr;
    }
    inst->processor = static_cast<vst3::IAudioProcessor *>(procPtr);

    // Controller (either same object or separate class ID)
    void *ctrlPtr = nullptr;
    if (inst->component->queryInterface(vst3::IID_IEditController, &ctrlPtr) == vst3::kResultOk && ctrlPtr) {
        inst->controller = static_cast<vst3::IEditController *>(ctrlPtr);
        inst->controllerIsComponent = true;
    } else {
        vst3::TUID ctrlCid{};
        if (inst->component->getControllerClassId(ctrlCid) == vst3::kResultOk) {
            if (inst->factory->createInstance((const char *)ctrlCid, (const char *)vst3::IID_IEditController, &ctrlPtr) == vst3::kResultOk && ctrlPtr) {
                inst->controller = static_cast<vst3::IEditController *>(ctrlPtr);
                inst->controller->initialize(&inst->hostCtx);
            }
        }
    }

    // Activate stereo input/output buses (kAudio = 0, kInput = 0, kOutput = 1)
    uint64_t stereo = 0x3ULL; // kSpeakerL | kSpeakerR
    inst->processor->setBusArrangements(&stereo, 1, &stereo, 1);
    inst->component->activateBus(0, 0, 0, 1);
    inst->component->activateBus(0, 1, 0, 1);

    vst3::ProcessSetup setup{};
    setup.processMode = 0;        // kRealtime
    setup.symbolicSampleSize = 0; // kSample32
    setup.maxSamplesPerBlock = max_block_size > 0 ? max_block_size : 1024;
    setup.sampleRate = sample_rate > 8000.0 ? sample_rate : 48000.0;
    inst->processor->setupProcessing(setup);
    inst->component->setActive(1);
    inst->processor->setProcessing(1);

    return inst;
}

extern "C" void vox_vst3_destroy(VoxVST3Instance *inst) {
    if (!inst) return;
    vox_vst3_detach_view(inst);
    if (inst->processor) {
        inst->processor->setProcessing(0);
        inst->processor->release();
    }
    if (inst->controller) {
        if (!inst->controllerIsComponent) inst->controller->terminate();
        inst->controller->release();
    }
    if (inst->component) {
        inst->component->setActive(0);
        inst->component->terminate();
        inst->component->release();
    }
    if (inst->factory) inst->factory->release();
    if (inst->bundleExit) inst->bundleExit();
    if (inst->bundle) CFRelease(inst->bundle);
    delete inst;
}

extern "C" void vox_vst3_process(VoxVST3Instance *inst, float *left, float *right, int frames) {
    if (!inst || !inst->processor || !left || !right || frames <= 0) return;
    float *ptrs[2] = { left, right };
    vst3::AudioBusBuffers inBus{};
    inBus.numChannels = 2;
    inBus.silenceFlags = 0;
    inBus.channelBuffers32 = ptrs;

    vst3::AudioBusBuffers outBus{};
    outBus.numChannels = 2;
    outBus.silenceFlags = 0;
    outBus.channelBuffers32 = ptrs;

    vst3::SimpleParameterChanges paramChanges;
    {
        if (inst->paramMutex.try_lock()) {
            if (!inst->pendingParams.empty()) {
                for (const auto &kv : inst->pendingParams) {
                    int32_t idx = 0;
                    auto *q = paramChanges.addParameterData(kv.first, idx);
                    if (q) {
                        int32_t pIdx = 0;
                        q->addPoint(0, kv.second, pIdx);
                    }
                }
                inst->pendingParams.clear();
            }
            inst->paramMutex.unlock();
        }
    }

    vst3::ProcessData data{};
    data.processMode = 0;
    data.symbolicSampleSize = 0;
    data.numSamples = frames;
    data.numInputs = 1;
    data.numOutputs = 1;
    data.inputs = &inBus;
    data.outputs = &outBus;
    data.inputParameterChanges = paramChanges.queues.empty() ? nullptr : &paramChanges;
    inst->processor->process(data);
}

extern "C" uint32_t vox_vst3_get_latency_samples(VoxVST3Instance *inst) {
    if (!inst || !inst->processor) return 0;
    return inst->processor->getLatencySamples();
}

static bool copy_stream_to_malloc(const vst3::MemoryBStream &stream, uint8_t **out_data, size_t *out_len) {
    if (!out_data || !out_len || stream.data.empty()) return false;
    uint8_t *buf = static_cast<uint8_t *>(malloc(stream.data.size()));
    if (!buf) return false;
    memcpy(buf, stream.data.data(), stream.data.size());
    *out_data = buf;
    *out_len = stream.data.size();
    return true;
}

extern "C" bool vox_vst3_get_component_state(VoxVST3Instance *inst, uint8_t **out_data, size_t *out_len) {
    if (!inst || !inst->component || !out_data || !out_len) return false;
    *out_data = nullptr;
    *out_len = 0;
    vst3::MemoryBStream stream;
    if (inst->component->getState(&stream) != vst3::kResultOk) return false;
    return copy_stream_to_malloc(stream, out_data, out_len);
}

extern "C" bool vox_vst3_get_controller_state(VoxVST3Instance *inst, uint8_t **out_data, size_t *out_len) {
    if (!inst || !inst->controller || !out_data || !out_len) return false;
    *out_data = nullptr;
    *out_len = 0;
    vst3::MemoryBStream stream;
    if (inst->controller->getState(&stream) != vst3::kResultOk) return false;
    return copy_stream_to_malloc(stream, out_data, out_len);
}

extern "C" bool vox_vst3_set_state(VoxVST3Instance *inst,
                                   const uint8_t *comp_data, size_t comp_len,
                                   const uint8_t *ctrl_data, size_t ctrl_len) {
    if (!inst || !inst->component) return false;
    bool anyOk = false;
    if (comp_data && comp_len > 0) {
        vst3::MemoryBStream compStream(comp_data, comp_len);
        if (inst->component->setState(&compStream) == vst3::kResultOk) {
            anyOk = true;
        }
        if (inst->controller) {
            compStream.seek(0, 0, nullptr);
            inst->controller->setComponentState(&compStream);
        }
    }
    if (inst->controller && ctrl_data && ctrl_len > 0) {
        vst3::MemoryBStream ctrlStream(ctrl_data, ctrl_len);
        if (inst->controller->setState(&ctrlStream) == vst3::kResultOk) {
            anyOk = true;
        }
    }
    return anyOk;
}

extern "C" void vox_vst3_free_buffer(uint8_t *ptr) {
    if (ptr) free(ptr);
}

extern "C" int vox_vst3_get_parameter_count(VoxVST3Instance *inst) {
    if (!inst || !inst->controller) return 0;
    int32_t count = inst->controller->getParameterCount();
    return count > 0 ? static_cast<int>(count) : 0;
}

extern "C" bool vox_vst3_get_parameter(VoxVST3Instance *inst,
                                       int index,
                                       uint32_t *out_id,
                                       char *out_title,
                                       size_t title_cap,
                                       double *out_normalized) {
    if (!inst || !inst->controller || index < 0) return false;
    if (index >= inst->controller->getParameterCount()) return false;
    vst3::ParameterInfo info{};
    if (inst->controller->getParameterInfo(index, &info) != vst3::kResultOk) return false;
    if (out_id) *out_id = info.id;
    if (out_title && title_cap > 0) {
        vst3::utf16_to_utf8(info.title, 128, out_title, title_cap);
    }
    if (out_normalized) *out_normalized = inst->controller->getParamNormalized(info.id);
    return true;
}

extern "C" bool vox_vst3_set_parameter(VoxVST3Instance *inst, uint32_t param_id, double normalized) {
    if (!inst) return false;
    double clamped = std::max(0.0, std::min(1.0, normalized));
    bool ok = false;
    if (inst->controller) {
        if (inst->controller->setParamNormalized(param_id, clamped) == vst3::kResultOk) {
            ok = true;
        }
    }
    if (inst->processor) {
        std::lock_guard<std::mutex> guard(inst->paramMutex);
        inst->pendingParams.emplace_back(param_id, clamped);
        ok = true;
    }
    return ok;
}

extern "C" bool vox_vst3_attach_view(VoxVST3Instance *inst, void *nsview_ptr, int *out_width, int *out_height) {
    if (!inst || !inst->controller || !nsview_ptr) return false;
    vox_vst3_detach_view(inst);
    inst->view = inst->controller->createView("editor");
    if (!inst->view) return false;
    if (inst->view->isPlatformTypeSupported("NSView") != vst3::kResultTrue) {
        inst->view->release();
        inst->view = nullptr;
        return false;
    }
    vst3::ViewRect rect{ 0, 0, 720, 480 };
    inst->view->getSize(&rect);
    if (out_width)  *out_width  = rect.right - rect.left;
    if (out_height) *out_height = rect.bottom - rect.top;
    if (inst->view->attached(nsview_ptr, "NSView") != vst3::kResultOk) {
        inst->view->release();
        inst->view = nullptr;
        return false;
    }
    return true;
}

extern "C" void vox_vst3_detach_view(VoxVST3Instance *inst) {
    if (!inst || !inst->view) return;
    inst->view->removed();
    inst->view->release();
    inst->view = nullptr;
}
