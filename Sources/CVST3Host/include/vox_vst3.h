#ifndef VOX_VST3_H
#define VOX_VST3_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    char name[128];
    char vendor[128];
    char category[128];
    char cid_hex[33];
    char bundle_path[512];
} VoxVST3PluginInfo;

typedef struct VoxVST3Instance VoxVST3Instance;

// Scans a .vst3 bundle and returns discovered Audio Module Class count (up to max_out)
int vox_vst3_scan_bundle(const char *bundle_path, VoxVST3PluginInfo *out_infos, int max_out);

// Instantiates a VST3 plugin by bundle path + 32-char hex class ID
VoxVST3Instance *vox_vst3_create(const char *bundle_path, const char *cid_hex, double sample_rate, int max_block_size);
void vox_vst3_destroy(VoxVST3Instance *inst);

// Real-time stereo Float32 processing
void vox_vst3_process(VoxVST3Instance *inst, float *left, float *right, int frames);

// Attach plugin's native Cocoa NSView UI to a parent NSView* (returns true on success)
bool vox_vst3_attach_view(VoxVST3Instance *inst, void *nsview_ptr, int *out_width, int *out_height);
void vox_vst3_detach_view(VoxVST3Instance *inst);

#ifdef __cplusplus
}
#endif

#endif // VOX_VST3_H
