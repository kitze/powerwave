// Minimal self-contained VST3 ABI C++17 host for macOS (.vst3 bundles)
// Supports scanning, real-time 32-bit float stereo processing, and native NSView GUI attachment.

#include "vox_vst3.h"

#include <CoreFoundation/CoreFoundation.h>
#include <cstring>
#include <cstdio>
#include <cstdlib>
#include <string>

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
static const TUID IID_FUnknown = {
    0x00,0x00,0x00,0x00, 0x00,0x00,0x00,0x00,
    (int8_t)0xC0,0x00,0x00,0x00, 0x00,0x00,0x00,0x46
};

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

    vst3::ProcessData data{};
    data.processMode = 0;
    data.symbolicSampleSize = 0;
    data.numSamples = frames;
    data.numInputs = 1;
    data.numOutputs = 1;
    data.inputs = &inBus;
    data.outputs = &outBus;
    inst->processor->process(data);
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
