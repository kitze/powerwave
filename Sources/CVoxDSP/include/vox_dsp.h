#ifndef VOX_DSP_H
#define VOX_DSP_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define VOX_SPECTRUM_BINS 96
#define VOX_FFT_SIZE 2048
#define VOX_EQ_BANDS 4
#define VOX_MAX_LOOKAHEAD 512

typedef enum {
    VOX_EQ_LOW_SHELF = 0,
    VOX_EQ_PEAK = 1,
    VOX_EQ_HIGH_SHELF = 2
} VoxEQBandType;

typedef struct {
    bool enabled;
    VoxEQBandType type;
    float freq_hz;
    float gain_db;
    float q;
} VoxEQBandParams;

typedef struct {
    bool bypass_all;

    // Input stage
    float input_gain_db;
    bool phase_invert;

    // 24 dB/oct Butterworth High-Pass Filter
    bool hpf_enabled;
    float hpf_freq_hz; // 20..250 Hz

    // Smart Noise Gate / Downward Expander
    bool gate_enabled;
    float gate_threshold_db; // -80..-10 dB
    float gate_ratio;        // 1.5..20.0
    float gate_range_db;     // -60..0 dB (max attenuation)
    float gate_attack_ms;    // 0.5..30 ms
    float gate_hold_ms;      // 10..500 ms
    float gate_release_ms;   // 20..800 ms

    // 4-Band Parametric EQ
    bool eq_enabled;
    VoxEQBandParams eq[VOX_EQ_BANDS];

    // Split-Band Vocal De-Esser
    bool deesser_enabled;
    float deesser_freq_hz;      // 4000..10000 Hz
    float deesser_threshold_db; // -45..-5 dB
    float deesser_max_cut_db;   // 0..18 dB

    // Soft-Knee Broadcast Vocal Compressor
    bool comp_enabled;
    float comp_threshold_db; // -40..0 dB
    float comp_ratio;        // 1.0..20.0
    float comp_knee_db;      // 0.0..18.0
    float comp_attack_ms;    // 0.5..100 ms
    float comp_release_ms;   // 20..1000 ms
    float comp_makeup_db;    // -6..24 dB

    // True-Peak Lookahead Brickwall Limiter (ClipGuard)
    bool limiter_enabled;
    float limiter_ceiling_db; // -6.0..-0.1 dBTP
    float limiter_release_ms; // 20..300 ms
} VoxDSPParams;

typedef struct {
    float input_peak_l_db;
    float input_peak_r_db;
    float output_peak_l_db;
    float output_peak_r_db;
    float output_rms_l_db;
    float output_rms_r_db;
    float momentary_lufs;
    float gate_gr_db;
    float deesser_gr_db;
    float comp_gr_db;
    float limiter_gr_db;
    bool clipped;
    float spectrum_db[VOX_SPECTRUM_BINS];
} VoxMeterSnapshot;

typedef struct VoxChannelDSP VoxChannelDSP;
typedef struct VoxRingBuffer VoxRingBuffer;

// Default SM7B Broadcast params
VoxDSPParams vox_dsp_default_params(void);

// Channel DSP lifecycle (call create/destroy off audio thread)
VoxChannelDSP *vox_dsp_create(double sample_rate);
void vox_dsp_destroy(VoxChannelDSP *dsp);
void vox_dsp_reset(VoxChannelDSP *dsp, double sample_rate);

// Lock-free parameter update (UI thread -> audio thread)
void vox_dsp_set_params(VoxChannelDSP *dsp, const VoxDSPParams *params);

// Real-time audio thread processing (stereo de-interleaved Float32, lock-free, zero alloc)
void vox_dsp_process_stereo(VoxChannelDSP *dsp, float *left, float *right, uint32_t frame_count);

// Lock-free meter & FFT spectrum snapshot (audio thread -> UI thread)
void vox_dsp_read_meters(VoxChannelDSP *dsp, VoxMeterSnapshot *out_snapshot);

// Exact mathematical EQ frequency response (dB) for interactive EQ graph rendering
float vox_dsp_eq_magnitude_db(const VoxDSPParams *params, double sample_rate, float freq_hz);

// Lock-free Stereo SPSC Ring Buffer (real-time safe)
VoxRingBuffer *vox_ring_create(uint32_t capacity_frames);
void vox_ring_destroy(VoxRingBuffer *rb);
void vox_ring_clear(VoxRingBuffer *rb);
uint32_t vox_ring_available_read(const VoxRingBuffer *rb);
uint32_t vox_ring_available_write(const VoxRingBuffer *rb);
uint32_t vox_ring_write(VoxRingBuffer *rb, const float *left, const float *right, uint32_t frames);
uint32_t vox_ring_read(VoxRingBuffer *rb, float *left, float *right, uint32_t frames);
uint32_t vox_ring_read_add(VoxRingBuffer *rb, float *left, float *right, uint32_t frames, float gain_l, float gain_r);
uint32_t vox_ring_read_add_adaptive(VoxRingBuffer *rb, float *left, float *right, uint32_t frames, float gain_l, float gain_r, uint32_t target_fill);
uint32_t vox_ring_underruns(const VoxRingBuffer *rb);
uint32_t vox_ring_overruns(const VoxRingBuffer *rb);

#ifdef __cplusplus
}
#endif

#endif // VOX_DSP_H
