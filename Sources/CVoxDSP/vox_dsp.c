#include "vox_dsp.h"

#include <Accelerate/Accelerate.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

static inline float db_to_lin(float db) {
    return powf(10.0f, db * 0.05f);
}

static inline float lin_to_db(float lin) {
    if (lin <= 1e-7f) return -140.0f;
    return 20.0f * log10f(lin);
}

static inline float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

// ---------------------------------------------------------------------------
// Biquad Filter (Direct Form II Transposed — numerically rock-solid for audio)
// ---------------------------------------------------------------------------
typedef struct {
    double b0, b1, b2, a1, a2;
    double z1_l, z2_l;
    double z1_r, z2_r;
} Biquad;

static void biquad_identity(Biquad *q) {
    q->b0 = 1.0; q->b1 = 0.0; q->b2 = 0.0;
    q->a1 = 0.0; q->a2 = 0.0;
}

static void biquad_reset(Biquad *q) {
    q->z1_l = q->z2_l = 0.0;
    q->z1_r = q->z2_r = 0.0;
}

static void biquad_set_hpf(Biquad *q, double sr, double freq, double Q) {
    freq = freq < 10.0 ? 10.0 : (freq > sr * 0.45 ? sr * 0.45 : freq);
    double w0 = 2.0 * M_PI * freq / sr;
    double cosw = cos(w0);
    double sinw = sin(w0);
    double alpha = sinw / (2.0 * Q);
    double a0 = 1.0 + alpha;
    q->b0 = ((1.0 + cosw) * 0.5) / a0;
    q->b1 = (-(1.0 + cosw)) / a0;
    q->b2 = ((1.0 + cosw) * 0.5) / a0;
    q->a1 = (-2.0 * cosw) / a0;
    q->a2 = (1.0 - alpha) / a0;
}

static void biquad_set_bandpass(Biquad *q, double sr, double freq, double Q) {
    freq = freq < 20.0 ? 20.0 : (freq > sr * 0.45 ? sr * 0.45 : freq);
    double w0 = 2.0 * M_PI * freq / sr;
    double cosw = cos(w0);
    double sinw = sin(w0);
    double alpha = sinw / (2.0 * Q);
    double a0 = 1.0 + alpha;
    q->b0 = alpha / a0;
    q->b1 = 0.0;
    q->b2 = -alpha / a0;
    q->a1 = (-2.0 * cosw) / a0;
    q->a2 = (1.0 - alpha) / a0;
}

static void biquad_set_eq(Biquad *q, double sr, VoxEQBandType type, double freq, double gain_db, double Q) {
    if (fabs(gain_db) < 0.01) {
        biquad_identity(q);
        return;
    }
    freq = freq < 20.0 ? 20.0 : (freq > sr * 0.45 ? sr * 0.45 : freq);
    Q = Q < 0.2 ? 0.2 : (Q > 18.0 ? 18.0 : Q);
    double A = pow(10.0, gain_db / 40.0);
    double w0 = 2.0 * M_PI * freq / sr;
    double cosw = cos(w0);
    double sinw = sin(w0);
    double alpha = sinw / (2.0 * Q);
    double b0, b1, b2, a0, a1, a2;

    if (type == VOX_EQ_PEAK) {
        b0 = 1.0 + alpha * A;
        b1 = -2.0 * cosw;
        b2 = 1.0 - alpha * A;
        a0 = 1.0 + alpha / A;
        a1 = -2.0 * cosw;
        a2 = 1.0 - alpha / A;
    } else if (type == VOX_EQ_LOW_SHELF) {
        double sq = 2.0 * sqrt(A) * alpha;
        b0 = A * ((A + 1.0) - (A - 1.0) * cosw + sq);
        b1 = 2.0 * A * ((A - 1.0) - (A + 1.0) * cosw);
        b2 = A * ((A + 1.0) - (A - 1.0) * cosw - sq);
        a0 = (A + 1.0) + (A - 1.0) * cosw + sq;
        a1 = -2.0 * ((A - 1.0) + (A + 1.0) * cosw);
        a2 = (A + 1.0) + (A - 1.0) * cosw - sq;
    } else {
        double sq = 2.0 * sqrt(A) * alpha;
        b0 = A * ((A + 1.0) + (A - 1.0) * cosw + sq);
        b1 = -2.0 * A * ((A - 1.0) + (A + 1.0) * cosw);
        b2 = A * ((A + 1.0) + (A - 1.0) * cosw - sq);
        a0 = (A + 1.0) - (A - 1.0) * cosw + sq;
        a1 = 2.0 * ((A - 1.0) - (A + 1.0) * cosw);
        a2 = (A + 1.0) - (A - 1.0) * cosw - sq;
    }
    q->b0 = b0 / a0;
    q->b1 = b1 / a0;
    q->b2 = b2 / a0;
    q->a1 = a1 / a0;
    q->a2 = a2 / a0;
}

static inline void biquad_process_stereo(Biquad *q, float *l, float *r) {
    double xl = (double)(*l);
    double yl = q->b0 * xl + q->z1_l;
    q->z1_l = q->b1 * xl - q->a1 * yl + q->z2_l;
    q->z2_l = q->b2 * xl - q->a2 * yl;
    *l = (float)yl;

    double xr = (double)(*r);
    double yr = q->b0 * xr + q->z1_r;
    q->z1_r = q->b1 * xr - q->a1 * yr + q->z2_r;
    q->z2_r = q->b2 * xr - q->a2 * yr;
    *r = (float)yr;
}

static double biquad_mag_sq(const Biquad *q, double sr, double freq) {
    double w = 2.0 * M_PI * freq / sr;
    double cw = cos(w);
    double c2w = cos(2.0 * w);
    double sw = sin(w);
    double s2w = sin(2.0 * w);
    double num_re = q->b0 + q->b1 * cw + q->b2 * c2w;
    double num_im = -q->b1 * sw - q->b2 * s2w;
    double den_re = 1.0 + q->a1 * cw + q->a2 * c2w;
    double den_im = -q->a1 * sw - q->a2 * s2w;
    double num = num_re * num_re + num_im * num_im;
    double den = den_re * den_re + den_im * den_im;
    return den > 1e-18 ? (num / den) : 1.0;
}

// ---------------------------------------------------------------------------
// Channel DSP State (double-buffered params + atomic meters — zero mutexes)
// ---------------------------------------------------------------------------
struct VoxChannelDSP {
    double sample_rate;

    // Triple-slot lock-free param mailbox
    VoxDSPParams param_slots[2];
    _Atomic uint32_t param_active_idx;
    _Atomic uint32_t param_version;
    uint32_t applied_version;
    VoxDSPParams cur;

    // Smoothed linear gain
    float smooth_input_gain;

    // 24 dB/oct Butterworth HPF (2 cascaded biquads)
    Biquad hpf1, hpf2;

    // 4-band Parametric EQ
    Biquad eq_bands[VOX_EQ_BANDS];

    // Gate state
    float gate_env;
    float gate_gain;
    uint32_t gate_hold_samples;
    bool gate_is_open;

    // De-esser state
    Biquad deess_detect;
    Biquad deess_cut;
    float deess_env;
    float deess_last_cut_db;

    // Compressor state
    float comp_env_db;
    float comp_gr_db;

    // Lookahead brickwall limiter (5 ms)
    float lim_buf_l[VOX_MAX_LOOKAHEAD];
    float lim_buf_r[VOX_MAX_LOOKAHEAD];
    uint32_t lim_delay;
    uint32_t lim_pos;
    float lim_gain;

    // ITU-R BS.1770 K-weighting filters for Momentary LUFS
    Biquad k_shelf;
    Biquad k_hpf;
    float lufs_mean_sq;

    // FFT Spectrum analyzer (Accelerate vDSP)
    FFTSetup fft_setup;
    float fft_ring[VOX_FFT_SIZE];
    uint32_t fft_write_pos;
    uint32_t fft_hop_counter;
    float fft_window[VOX_FFT_SIZE];
    float fft_temp[VOX_FFT_SIZE];
    float fft_real[VOX_FFT_SIZE / 2];
    float fft_imag[VOX_FFT_SIZE / 2];
    float spectrum_smooth[VOX_SPECTRUM_BINS];

    // Double-buffered lock-free meter output
    VoxMeterSnapshot meter_slots[2];
    _Atomic uint32_t meter_active_idx;
    float peak_in_l, peak_in_r;
    float peak_out_l, peak_out_r;
    float rms_out_l, rms_out_r;
};

VoxDSPParams vox_dsp_default_params(void) {
    VoxDSPParams p;
    memset(&p, 0, sizeof(p));
    p.bypass_all = false;
    p.input_gain_db = 4.0f;
    p.phase_invert = false;

    // 80 Hz 24dB/oct HPF kills SM7B sub-70Hz boom-arm/desk rumble cleanly
    p.hpf_enabled = true;
    p.hpf_freq_hz = 80.0f;

    // Gentle transparent voice gate
    p.gate_enabled = true;
    p.gate_threshold_db = -44.0f;
    p.gate_ratio = 3.5f;
    p.gate_range_db = -24.0f;
    p.gate_attack_ms = 3.0f;
    p.gate_hold_ms = 120.0f;
    p.gate_release_ms = 180.0f;

    // Classic SM7B Broadcast EQ curve
    p.eq_enabled = true;
    p.eq[0] = (VoxEQBandParams){ true, VOX_EQ_LOW_SHELF,  110.0f,  2.0f, 0.70f }; // Warm chest punch
    p.eq[1] = (VoxEQBandParams){ true, VOX_EQ_PEAK,       280.0f, -2.5f, 1.20f }; // Cut boxy mud
    p.eq[2] = (VoxEQBandParams){ true, VOX_EQ_PEAK,      3600.0f,  3.0f, 1.00f }; // SM7B vocal presence
    p.eq[3] = (VoxEQBandParams){ true, VOX_EQ_HIGH_SHELF, 9500.0f, 2.2f, 0.70f }; // Silky broadcast air

    // Smooth de-esser
    p.deesser_enabled = true;
    p.deesser_freq_hz = 6800.0f;
    p.deesser_threshold_db = -26.0f;
    p.deesser_max_cut_db = 6.0f;

    // Broadcast soft-knee vocal compressor
    p.comp_enabled = true;
    p.comp_threshold_db = -18.0f;
    p.comp_ratio = 3.2f;
    p.comp_knee_db = 6.0f;
    p.comp_attack_ms = 8.0f;
    p.comp_release_ms = 120.0f;
    p.comp_makeup_db = 4.0f;

    // ClipGuard brickwall limiter
    p.limiter_enabled = true;
    p.limiter_ceiling_db = -1.0f;
    p.limiter_release_ms = 80.0f;

    return p;
}

static void vox_dsp_recalc_filters(VoxChannelDSP *d) {
    // 4th-order Butterworth HPF exact pole Q values
    biquad_set_hpf(&d->hpf1, d->sample_rate, d->cur.hpf_freq_hz, 0.54119610);
    biquad_set_hpf(&d->hpf2, d->sample_rate, d->cur.hpf_freq_hz, 1.30656296);

    for (int i = 0; i < VOX_EQ_BANDS; i++) {
        if (d->cur.eq[i].enabled) {
            biquad_set_eq(&d->eq_bands[i], d->sample_rate, d->cur.eq[i].type,
                          d->cur.eq[i].freq_hz, d->cur.eq[i].gain_db, d->cur.eq[i].q);
        } else {
            biquad_identity(&d->eq_bands[i]);
        }
    }

    biquad_set_bandpass(&d->deess_detect, d->sample_rate, d->cur.deesser_freq_hz, 2.2);

    // ITU-R BS.1770 K-weighting approximation (48 kHz standard)
    biquad_set_eq(&d->k_shelf, d->sample_rate, VOX_EQ_HIGH_SHELF, 1681.0, 4.0, 0.707);
    biquad_set_hpf(&d->k_hpf, d->sample_rate, 38.0, 0.5);
}

VoxChannelDSP *vox_dsp_create(double sample_rate) {
    VoxChannelDSP *d = (VoxChannelDSP *)calloc(1, sizeof(VoxChannelDSP));
    if (!d) return NULL;
    d->fft_setup = vDSP_create_fftsetup(11, FFT_RADIX2); // 2^11 = 2048
    for (int i = 0; i < VOX_FFT_SIZE; i++) {
        d->fft_window[i] = 0.5f * (1.0f - cosf(2.0f * (float)M_PI * (float)i / (float)(VOX_FFT_SIZE - 1)));
    }
    VoxDSPParams def = vox_dsp_default_params();
    d->param_slots[0] = def;
    d->param_slots[1] = def;
    d->cur = def;
    atomic_store(&d->param_active_idx, 0);
    atomic_store(&d->param_version, 1);
    d->applied_version = 0;
    vox_dsp_reset(d, sample_rate);
    return d;
}

void vox_dsp_destroy(VoxChannelDSP *d) {
    if (!d) return;
    if (d->fft_setup) vDSP_destroy_fftsetup(d->fft_setup);
    free(d);
}

void vox_dsp_reset(VoxChannelDSP *d, double sample_rate) {
    if (!d) return;
    d->sample_rate = sample_rate > 8000.0 ? sample_rate : 48000.0;
    uint32_t active_idx = atomic_load_explicit(&d->param_active_idx, memory_order_acquire);
    d->cur = d->param_slots[active_idx];
    d->smooth_input_gain = db_to_lin(d->cur.input_gain_db);
    biquad_reset(&d->hpf1);
    biquad_reset(&d->hpf2);
    for (int i = 0; i < VOX_EQ_BANDS; i++) biquad_reset(&d->eq_bands[i]);
    biquad_reset(&d->deess_detect);
    biquad_reset(&d->deess_cut);
    biquad_identity(&d->deess_cut);
    biquad_reset(&d->k_shelf);
    biquad_reset(&d->k_hpf);
    d->gate_env = 0.0f;
    d->gate_gain = 1.0f;
    d->gate_hold_samples = 0;
    d->gate_is_open = false;
    d->deess_env = 0.0f;
    d->deess_last_cut_db = 0.0f;
    d->comp_env_db = -100.0f;
    d->comp_gr_db = 0.0f;
    d->lim_delay = (uint32_t)(d->sample_rate * 0.001); // Ultra-low 1.0 ms lookahead for live vocal monitoring
    if (d->lim_delay >= VOX_MAX_LOOKAHEAD) d->lim_delay = VOX_MAX_LOOKAHEAD - 1;
    if (d->lim_delay < 16) d->lim_delay = 16;
    memset(d->lim_buf_l, 0, sizeof(d->lim_buf_l));
    memset(d->lim_buf_r, 0, sizeof(d->lim_buf_r));
    d->lim_pos = 0;
    d->lim_gain = 1.0f;
    d->lufs_mean_sq = 1e-10f;
    memset(d->fft_ring, 0, sizeof(d->fft_ring));
    d->fft_write_pos = 0;
    d->fft_hop_counter = 0;
    for (int i = 0; i < VOX_SPECTRUM_BINS; i++) d->spectrum_smooth[i] = -96.0f;
    d->peak_in_l = d->peak_in_r = 0.0f;
    d->peak_out_l = d->peak_out_r = 0.0f;
    d->rms_out_l = d->rms_out_r = 0.0f;
    for (int s = 0; s < 2; s++) {
        VoxMeterSnapshot *m = &d->meter_slots[s];
        m->input_peak_l_db = m->input_peak_r_db = -96.0f;
        m->output_peak_l_db = m->output_peak_r_db = -96.0f;
        m->output_rms_l_db = m->output_rms_r_db = -96.0f;
        m->momentary_lufs = -70.0f;
        m->gate_gr_db = m->deesser_gr_db = m->comp_gr_db = m->limiter_gr_db = 0.0f;
        m->clipped = false;
        for (int b = 0; b < VOX_SPECTRUM_BINS; b++) m->spectrum_db[b] = -96.0f;
    }
    atomic_store(&d->meter_active_idx, 0);
    vox_dsp_recalc_filters(d);
    d->applied_version = atomic_load(&d->param_version);
}

void vox_dsp_set_params(VoxChannelDSP *d, const VoxDSPParams *params) {
    if (!d || !params) return;
    uint32_t next_idx = 1u - atomic_load_explicit(&d->param_active_idx, memory_order_relaxed);
    d->param_slots[next_idx] = *params;
    atomic_store_explicit(&d->param_active_idx, next_idx, memory_order_release);
    atomic_fetch_add_explicit(&d->param_version, 1u, memory_order_release);
}

static void vox_dsp_compute_fft(VoxChannelDSP *d) {
    if (!d->fft_setup) return;
    // Copy ring in chronological order with Hann window
    uint32_t pos = d->fft_write_pos;
    for (uint32_t i = 0; i < VOX_FFT_SIZE; i++) {
        uint32_t idx = (pos + i) & (VOX_FFT_SIZE - 1);
        d->fft_temp[i] = d->fft_ring[idx] * d->fft_window[i];
    }

    DSPSplitComplex split;
    split.realp = d->fft_real;
    split.imagp = d->fft_imag;
    vDSP_ctoz((const DSPComplex *)d->fft_temp, 2, &split, 1, VOX_FFT_SIZE / 2);
    vDSP_fft_zrip(d->fft_setup, &split, 1, 11, FFT_FORWARD);

    // Map FFT bins logarithmically from 20 Hz to 20,000 Hz into 96 UI bins
    const float f_min = 20.0f;
    const float f_max = 20000.0f;
    const float log_ratio = logf(f_max / f_min);
    const float bin_hz = (float)d->sample_rate / (float)VOX_FFT_SIZE;
    const float scale = 1.0f / ((float)VOX_FFT_SIZE * 0.5f);

    for (int b = 0; b < VOX_SPECTRUM_BINS; b++) {
        float t0 = (float)b / (float)VOX_SPECTRUM_BINS;
        float t1 = (float)(b + 1) / (float)VOX_SPECTRUM_BINS;
        float f0 = f_min * expf(t0 * log_ratio);
        float f1 = f_min * expf(t1 * log_ratio);
        int k0 = (int)floorf(f0 / bin_hz);
        int k1 = (int)ceilf(f1 / bin_hz);
        if (k0 < 1) k0 = 1;
        if (k1 >= VOX_FFT_SIZE / 2) k1 = (VOX_FFT_SIZE / 2) - 1;
        if (k1 < k0) k1 = k0;

        float max_mag = 0.0f;
        for (int k = k0; k <= k1; k++) {
            float re = d->fft_real[k];
            float im = d->fft_imag[k];
            float mag = sqrtf(re * re + im * im) * scale;
            if (mag > max_mag) max_mag = mag;
        }
        float db = clampf(lin_to_db(max_mag), -96.0f, 0.0f);
        // Crisp attack, butter-smooth studio release for live vocal spectrum animation
        if (db > d->spectrum_smooth[b]) {
            d->spectrum_smooth[b] = d->spectrum_smooth[b] * 0.28f + db * 0.72f;
        } else {
            d->spectrum_smooth[b] = d->spectrum_smooth[b] * 0.80f + db * 0.20f;
        }
    }
}

void vox_dsp_process_stereo(VoxChannelDSP *d, float *left, float *right, uint32_t n) {
    if (!d || !left || !right || n == 0) return;

    // Pull latest params lock-free
    uint32_t ver = atomic_load_explicit(&d->param_version, memory_order_acquire);
    if (ver != d->applied_version) {
        uint32_t idx = atomic_load_explicit(&d->param_active_idx, memory_order_acquire);
        d->cur = d->param_slots[idx];
        vox_dsp_recalc_filters(d);
        d->applied_version = ver;
    }

    const float sr = (float)d->sample_rate;
    const float target_gain = db_to_lin(d->cur.input_gain_db) * (d->cur.phase_invert ? -1.0f : 1.0f);
    const float gain_coeff = expf(-1.0f / (0.010f * sr));

    // Gate ballistics
    const float gate_atk = expf(-1.0f / (fmaxf(0.5f, d->cur.gate_attack_ms) * 0.001f * sr));
    const float gate_rel = expf(-1.0f / (fmaxf(10.0f, d->cur.gate_release_ms) * 0.001f * sr));
    const uint32_t gate_hold_max = (uint32_t)(fmaxf(0.0f, d->cur.gate_hold_ms) * 0.001f * sr);
    const float gate_floor_lin = db_to_lin(d->cur.gate_range_db);

    // Compressor ballistics
    const float comp_atk = expf(-1.0f / (fmaxf(0.5f, d->cur.comp_attack_ms) * 0.001f * sr));
    const float comp_rel = expf(-1.0f / (fmaxf(10.0f, d->cur.comp_release_ms) * 0.001f * sr));
    const float comp_makeup = db_to_lin(d->cur.comp_makeup_db);

    // Limiter ballistics
    const float lim_ceil = db_to_lin(d->cur.limiter_ceiling_db);
    const float lim_rel = expf(-1.0f / (fmaxf(10.0f, d->cur.limiter_release_ms) * 0.001f * sr));

    // De-esser ballistics
    const float deess_atk = expf(-1.0f / (0.002f * sr));
    const float deess_rel = expf(-1.0f / (0.045f * sr));

    // Momentary LUFS (400 ms window)
    const float lufs_coeff = expf(-1.0f / (0.400f * sr));

    float blk_in_l = 0.0f, blk_in_r = 0.0f;
    float blk_out_l = 0.0f, blk_out_r = 0.0f;
    float blk_rms_l = 0.0f, blk_rms_r = 0.0f;
    float max_gate_gr = 0.0f;
    float max_deess_gr = 0.0f;
    float max_comp_gr = 0.0f;
    float max_lim_gr = 0.0f;
    bool clipped = false;

    for (uint32_t i = 0; i < n; i++) {
        float l = left[i];
        float r = right[i];

        float al = fabsf(l), ar = fabsf(r);
        if (al > blk_in_l) blk_in_l = al;
        if (ar > blk_in_r) blk_in_r = ar;

        if (!d->cur.bypass_all) {
            // 1. Smoothed Input Gain + Phase Invert
            d->smooth_input_gain = target_gain + (d->smooth_input_gain - target_gain) * gain_coeff;
            l *= d->smooth_input_gain;
            r *= d->smooth_input_gain;

            // 2. 24 dB/oct Butterworth High-Pass Filter (kills sub-70Hz desk rumble)
            if (d->cur.hpf_enabled) {
                biquad_process_stereo(&d->hpf1, &l, &r);
                biquad_process_stereo(&d->hpf2, &l, &r);
            }

            // 3. Smart Hysteresis Noise Gate / Downward Expander
            if (d->cur.gate_enabled) {
                float det = fmaxf(fabsf(l), fabsf(r));
                float det_coeff = det > d->gate_env ? gate_atk : gate_rel;
                d->gate_env = det + (d->gate_env - det) * det_coeff;
                float env_db = lin_to_db(d->gate_env);

                float open_thresh = d->cur.gate_threshold_db;
                float close_thresh = open_thresh - 4.0f; // 4 dB hysteresis prevents chatter
                if (env_db >= open_thresh) {
                    d->gate_is_open = true;
                    d->gate_hold_samples = gate_hold_max;
                } else if (d->gate_is_open) {
                    if (env_db >= close_thresh) {
                        d->gate_hold_samples = gate_hold_max;
                    } else if (d->gate_hold_samples > 0) {
                        d->gate_hold_samples--;
                    } else {
                        d->gate_is_open = false;
                    }
                }

                float target_g = 1.0f;
                if (!d->gate_is_open) {
                    float under = close_thresh - env_db;
                    float ratio = fmaxf(1.2f, d->cur.gate_ratio);
                    float cut_db = -under * (ratio - 1.0f) / ratio;
                    if (cut_db < d->cur.gate_range_db) cut_db = d->cur.gate_range_db;
                    target_g = fmaxf(gate_floor_lin, db_to_lin(cut_db));
                }
                float g_coeff = target_g > d->gate_gain ? gate_atk : gate_rel;
                d->gate_gain = target_g + (d->gate_gain - target_g) * g_coeff;
                l *= d->gate_gain;
                r *= d->gate_gain;
                float g_gr = -lin_to_db(d->gate_gain);
                if (g_gr > max_gate_gr) max_gate_gr = g_gr;
            }

            // 4. 4-Band Parametric EQ
            if (d->cur.eq_enabled) {
                for (int b = 0; b < VOX_EQ_BANDS; b++) {
                    if (d->cur.eq[b].enabled) {
                        biquad_process_stereo(&d->eq_bands[b], &l, &r);
                    }
                }
            }

            // 5. Split-Band Vocal De-Esser (phase-coherent dynamic subtraction — zero biquad zipper noise!)
            if (d->cur.deesser_enabled) {
                float sl = l, sr_s = r;
                biquad_process_stereo(&d->deess_detect, &sl, &sr_s);
                float sib = fmaxf(fabsf(sl), fabsf(sr_s));
                float dc = sib > d->deess_env ? deess_atk : deess_rel;
                d->deess_env = sib + (d->deess_env - sib) * dc;
                float sib_db = lin_to_db(d->deess_env);
                float over = sib_db - d->cur.deesser_threshold_db;
                float target_cut_db = 0.0f;
                if (over > 0.0f) {
                    target_cut_db = clampf(over * 0.75f, 0.0f, d->cur.deesser_max_cut_db);
                }
                float cut_coeff = target_cut_db > d->deess_last_cut_db ? deess_atk : deess_rel;
                d->deess_last_cut_db = target_cut_db + (d->deess_last_cut_db - target_cut_db) * cut_coeff;
                if (d->deess_last_cut_db > 0.05f) {
                    float att = 1.0f - db_to_lin(-d->deess_last_cut_db);
                    l -= sl * att;
                    r -= sr_s * att;
                }
                if (d->deess_last_cut_db > max_deess_gr) max_deess_gr = d->deess_last_cut_db;
            }

            // 6. Soft-Knee Broadcast Vocal Compressor
            if (d->cur.comp_enabled) {
                float det = fmaxf(fabsf(l), fabsf(r));
                float det_db = lin_to_db(det);
                float c_coeff = det_db > d->comp_env_db ? comp_atk : comp_rel;
                d->comp_env_db = det_db + (d->comp_env_db - det_db) * c_coeff;

                float T = d->cur.comp_threshold_db;
                float R = fmaxf(1.0f, d->cur.comp_ratio);
                float W = fmaxf(0.0f, d->cur.comp_knee_db);
                float x = d->comp_env_db;
                float gr = 0.0f;

                if (2.0f * (x - T) < -W) {
                    gr = 0.0f;
                } else if (2.0f * fabsf(x - T) <= W && W > 0.01f) {
                    float diff = x - T + W * 0.5f;
                    gr = (1.0f / R - 1.0f) * (diff * diff) / (2.0f * W);
                } else {
                    gr = (T + (x - T) / R) - x;
                }
                float comp_lin = db_to_lin(gr) * comp_makeup;
                l *= comp_lin;
                r *= comp_lin;
                if (-gr > max_comp_gr) max_comp_gr = -gr;
            }

            // 7. Lookahead True-Peak Brickwall Limiter (ClipGuard)
            if (d->cur.limiter_enabled) {
                float peak_in = fmaxf(fabsf(l), fabsf(r));
                float req_gain = peak_in > lim_ceil ? (lim_ceil / peak_in) : 1.0f;
                if (req_gain < d->lim_gain) {
                    d->lim_gain = req_gain; // Instant lookahead grab
                } else {
                    d->lim_gain = req_gain + (d->lim_gain - req_gain) * lim_rel;
                }

                uint32_t read_pos = (d->lim_pos + VOX_MAX_LOOKAHEAD - d->lim_delay) % VOX_MAX_LOOKAHEAD;
                d->lim_buf_l[d->lim_pos] = l;
                d->lim_buf_r[d->lim_pos] = r;
                d->lim_pos = (d->lim_pos + 1) % VOX_MAX_LOOKAHEAD;

                l = clampf(d->lim_buf_l[read_pos] * d->lim_gain, -lim_ceil, lim_ceil);
                r = clampf(d->lim_buf_r[read_pos] * d->lim_gain, -lim_ceil, lim_ceil);

                float l_gr = -lin_to_db(d->lim_gain);
                if (l_gr > max_lim_gr) max_lim_gr = l_gr;
            }
        }

        // Write processed samples
        left[i] = l;
        right[i] = r;

        // Output metering + ITU-R BS.1770 K-weighted LUFS
        float ol = fabsf(l), or_v = fabsf(r);
        if (ol > blk_out_l) blk_out_l = ol;
        if (or_v > blk_out_r) blk_out_r = or_v;
        if (ol >= 0.995f || or_v >= 0.995f) clipped = true;
        blk_rms_l += l * l;
        blk_rms_r += r * r;

        float kl = l, kr = r;
        biquad_process_stereo(&d->k_shelf, &kl, &kr);
        biquad_process_stereo(&d->k_hpf, &kl, &kr);
        float k_sq = 0.5f * (kl * kl + kr * kr);
        d->lufs_mean_sq = k_sq + (d->lufs_mean_sq - k_sq) * lufs_coeff;

        // Feed FFT ring (mono sum)
        d->fft_ring[d->fft_write_pos] = 0.5f * (l + r);
        d->fft_write_pos = (d->fft_write_pos + 1) & (VOX_FFT_SIZE - 1);
    }

    // Run FFT ~30–60 times/sec (every 768 samples at 48 kHz = ~62.5 Hz)
    d->fft_hop_counter += n;
    if (d->fft_hop_counter >= 768) {
        d->fft_hop_counter = 0;
        vox_dsp_compute_fft(d);
    }

    // Smooth meter decay
    float rms_l = sqrtf(blk_rms_l / (float)n);
    float rms_r = sqrtf(blk_rms_r / (float)n);
    d->peak_in_l  = blk_in_l  > d->peak_in_l  ? blk_in_l  : d->peak_in_l  * 0.85f;
    d->peak_in_r  = blk_in_r  > d->peak_in_r  ? blk_in_r  : d->peak_in_r  * 0.85f;
    d->peak_out_l = blk_out_l > d->peak_out_l ? blk_out_l : d->peak_out_l * 0.85f;
    d->peak_out_r = blk_out_r > d->peak_out_r ? blk_out_r : d->peak_out_r * 0.85f;
    d->rms_out_l  = rms_l * 0.35f + d->rms_out_l * 0.65f;
    d->rms_out_r  = rms_r * 0.35f + d->rms_out_r * 0.65f;

    // Publish double-buffered meter snapshot lock-free
    uint32_t next_m = 1u - atomic_load_explicit(&d->meter_active_idx, memory_order_relaxed);
    VoxMeterSnapshot *m = &d->meter_slots[next_m];
    m->input_peak_l_db  = clampf(lin_to_db(d->peak_in_l),  -96.0f, 6.0f);
    m->input_peak_r_db  = clampf(lin_to_db(d->peak_in_r),  -96.0f, 6.0f);
    m->output_peak_l_db = clampf(lin_to_db(d->peak_out_l), -96.0f, 6.0f);
    m->output_peak_r_db = clampf(lin_to_db(d->peak_out_r), -96.0f, 6.0f);
    m->output_rms_l_db  = clampf(lin_to_db(d->rms_out_l),  -96.0f, 6.0f);
    m->output_rms_r_db  = clampf(lin_to_db(d->rms_out_r),  -96.0f, 6.0f);
    m->momentary_lufs   = clampf(-0.691f + 10.0f * log10f(fmaxf(1e-10f, d->lufs_mean_sq)), -70.0f, 0.0f);
    m->gate_gr_db       = max_gate_gr;
    m->deesser_gr_db    = max_deess_gr;
    m->comp_gr_db       = max_comp_gr;
    m->limiter_gr_db    = max_lim_gr;
    m->clipped          = clipped;
    memcpy(m->spectrum_db, d->spectrum_smooth, sizeof(m->spectrum_db));
    atomic_store_explicit(&d->meter_active_idx, next_m, memory_order_release);
}

void vox_dsp_read_meters(VoxChannelDSP *d, VoxMeterSnapshot *out_snapshot) {
    if (!d || !out_snapshot) return;
    uint32_t idx = atomic_load_explicit(&d->meter_active_idx, memory_order_acquire);
    *out_snapshot = d->meter_slots[idx];
}

float vox_dsp_eq_magnitude_db(const VoxDSPParams *params, double sample_rate, float freq_hz) {
    if (!params || params->bypass_all) return 0.0f;
    double sr = sample_rate > 8000.0 ? sample_rate : 48000.0;
    double total_sq = 1.0;

    if (params->hpf_enabled) {
        Biquad h1, h2;
        biquad_set_hpf(&h1, sr, params->hpf_freq_hz, 0.54119610);
        biquad_set_hpf(&h2, sr, params->hpf_freq_hz, 1.30656296);
        total_sq *= biquad_mag_sq(&h1, sr, freq_hz) * biquad_mag_sq(&h2, sr, freq_hz);
    }
    if (params->eq_enabled) {
        for (int i = 0; i < VOX_EQ_BANDS; i++) {
            if (params->eq[i].enabled) {
                Biquad b;
                biquad_set_eq(&b, sr, params->eq[i].type,
                              params->eq[i].freq_hz, params->eq[i].gain_db, params->eq[i].q);
                total_sq *= biquad_mag_sq(&b, sr, freq_hz);
            }
        }
    }
    return clampf((float)(10.0 * log10(total_sq > 1e-12 ? total_sq : 1e-12)), -36.0f, 24.0f);
}

// ---------------------------------------------------------------------------
// Lock-Free Power-of-2 Stereo SPSC Ring Buffer with Elastic Drift Compensation
// ---------------------------------------------------------------------------
struct VoxRingBuffer {
    uint32_t mask;
    uint32_t capacity;
    float *left;
    float *right;
    _Atomic uint32_t write_pos;
    _Atomic uint32_t read_pos;
    // Consumer-only adaptive resampling & anti-click state
    bool primed;
    double frac_pos;
    float smooth_ratio;
    float last_l;
    float last_r;
    uint32_t fade_in_rem;
    _Atomic uint32_t underruns;
    _Atomic uint32_t overruns;
};

static uint32_t next_pow2(uint32_t v) {
    uint32_t p = 64;
    while (p < v && p < (1u << 20)) p <<= 1;
    return p;
}

VoxRingBuffer *vox_ring_create(uint32_t capacity_frames) {
    VoxRingBuffer *rb = (VoxRingBuffer *)calloc(1, sizeof(VoxRingBuffer));
    if (!rb) return NULL;
    rb->capacity = next_pow2(capacity_frames);
    rb->mask = rb->capacity - 1;
    rb->left = (float *)calloc(rb->capacity, sizeof(float));
    rb->right = (float *)calloc(rb->capacity, sizeof(float));
    if (!rb->left || !rb->right) {
        free(rb->left); free(rb->right); free(rb);
        return NULL;
    }
    atomic_store(&rb->write_pos, 0);
    atomic_store(&rb->read_pos, 0);
    rb->primed = false;
    rb->frac_pos = 0.0;
    rb->smooth_ratio = 1.0f;
    rb->last_l = rb->last_r = 0.0f;
    rb->fade_in_rem = 0;
    atomic_store(&rb->underruns, 0);
    atomic_store(&rb->overruns, 0);
    return rb;
}

void vox_ring_destroy(VoxRingBuffer *rb) {
    if (!rb) return;
    free(rb->left);
    free(rb->right);
    free(rb);
}

void vox_ring_clear(VoxRingBuffer *rb) {
    if (!rb) return;
    uint32_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    atomic_store_explicit(&rb->read_pos, w, memory_order_release);
    rb->primed = false;
    rb->frac_pos = 0.0;
    rb->smooth_ratio = 1.0f;
    rb->last_l = rb->last_r = 0.0f;
}

uint32_t vox_ring_underruns(const VoxRingBuffer *rb) {
    return rb ? atomic_load_explicit(&rb->underruns, memory_order_relaxed) : 0;
}

uint32_t vox_ring_overruns(const VoxRingBuffer *rb) {
    return rb ? atomic_load_explicit(&rb->overruns, memory_order_relaxed) : 0;
}

uint32_t vox_ring_available_read(const VoxRingBuffer *rb) {
    uint32_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    uint32_t r = atomic_load_explicit(&rb->read_pos, memory_order_relaxed);
    return w - r;
}

uint32_t vox_ring_available_write(const VoxRingBuffer *rb) {
    uint32_t w = atomic_load_explicit(&rb->write_pos, memory_order_relaxed);
    uint32_t r = atomic_load_explicit(&rb->read_pos, memory_order_acquire);
    return rb->capacity - (w - r);
}

uint32_t vox_ring_write(VoxRingBuffer *rb, const float *left, const float *right, uint32_t frames) {
    uint32_t w = atomic_load_explicit(&rb->write_pos, memory_order_relaxed);
    uint32_t r = atomic_load_explicit(&rb->read_pos, memory_order_acquire);
    uint32_t avail = rb->capacity - (w - r);
    uint32_t to_write = frames < avail ? frames : avail;
    for (uint32_t i = 0; i < to_write; i++) {
        uint32_t idx = (w + i) & rb->mask;
        rb->left[idx] = left[i];
        rb->right[idx] = right[i];
    }
    atomic_store_explicit(&rb->write_pos, w + to_write, memory_order_release);
    return to_write;
}

uint32_t vox_ring_read(VoxRingBuffer *rb, float *left, float *right, uint32_t frames) {
    uint32_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    uint32_t r = atomic_load_explicit(&rb->read_pos, memory_order_relaxed);
    uint32_t avail = w - r;
    uint32_t to_read = frames < avail ? frames : avail;
    for (uint32_t i = 0; i < to_read; i++) {
        uint32_t idx = (r + i) & rb->mask;
        left[i] = rb->left[idx];
        right[i] = rb->right[idx];
    }
    for (uint32_t i = to_read; i < frames; i++) {
        left[i] = 0.0f;
        right[i] = 0.0f;
    }
    atomic_store_explicit(&rb->read_pos, r + to_read, memory_order_release);
    return to_read;
}

uint32_t vox_ring_read_add(VoxRingBuffer *rb, float *left, float *right, uint32_t frames, float gain_l, float gain_r) {
    uint32_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    uint32_t r = atomic_load_explicit(&rb->read_pos, memory_order_relaxed);
    uint32_t avail = w - r;
    uint32_t to_read = frames < avail ? frames : avail;
    for (uint32_t i = 0; i < to_read; i++) {
        uint32_t idx = (r + i) & rb->mask;
        left[i]  += rb->left[idx] * gain_l;
        right[i] += rb->right[idx] * gain_r;
    }
    atomic_store_explicit(&rb->read_pos, r + to_read, memory_order_release);
    return to_read;
}

uint32_t vox_ring_read_add_adaptive(VoxRingBuffer *rb, float *left, float *right, uint32_t frames, float gain_l, float gain_r, uint32_t target_fill) {
    if (!rb || !left || !right || frames == 0) return 0;
    if (target_fill < 128) target_fill = 128;
    if (target_fill > rb->capacity / 4) target_fill = rb->capacity / 4;

    uint32_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    uint32_t r = atomic_load_explicit(&rb->read_pos, memory_order_relaxed);
    uint32_t avail = w - r;

    // If producer filled far ahead while consumer was paused, trim cleanly back to target_fill
    uint32_t max_allowed = target_fill * 4 + frames * 2;
    if (avail > max_allowed) {
        r = w - target_fill;
        avail = target_fill;
        rb->frac_pos = 0.0;
        rb->fade_in_rem = 32;
        atomic_fetch_add_explicit(&rb->overruns, 1u, memory_order_relaxed);
    }

    // Prime jitter cushion before releasing audio (prevents 0-frame underrun buzz between USB clocks)
    if (!rb->primed) {
        if (avail < target_fill) {
            for (uint32_t i = 0; i < frames; i++) {
                rb->last_l *= 0.92f;
                rb->last_r *= 0.92f;
                left[i]  += rb->last_l * gain_l;
                right[i] += rb->last_r * gain_r;
            }
            atomic_store_explicit(&rb->read_pos, r, memory_order_release);
            return 0;
        }
        rb->primed = true;
        rb->frac_pos = 0.0;
        rb->smooth_ratio = 1.0f;
        rb->fade_in_rem = 32;
    }

    // Gentle PI clock-drift micro-trim (±0.4% max = inaudible, locks read/write clocks smoothly)
    float err = (float)((int32_t)avail - (int32_t)target_fill);
    float desired = clampf(1.0f + err * 0.00004f, 0.996f, 1.004f);
    rb->smooth_ratio = rb->smooth_ratio * 0.96f + desired * 0.04f;
    double step = (double)rb->smooth_ratio;
    double pos = rb->frac_pos;
    uint32_t consumed = 0;

    for (uint32_t i = 0; i < frames; i++) {
        uint32_t ipos = (uint32_t)pos;
        if (r + ipos + 1u >= w) {
            // Smooth underrun decay (zero hard step click) and re-prime cushion
            rb->primed = false;
            atomic_fetch_add_explicit(&rb->underruns, 1u, memory_order_relaxed);
            for (uint32_t j = i; j < frames; j++) {
                rb->last_l *= 0.92f;
                rb->last_r *= 0.92f;
                left[j]  += rb->last_l * gain_l;
                right[j] += rb->last_r * gain_r;
            }
            r += ipos;
            pos = 0.0;
            consumed = i;
            atomic_store_explicit(&rb->read_pos, r, memory_order_release);
            rb->frac_pos = pos;
            return consumed;
        }
        float frac = (float)(pos - (double)ipos);
        uint32_t idx0 = (r + ipos) & rb->mask;
        uint32_t idx1 = (r + ipos + 1u) & rb->mask;
        float sL = rb->left[idx0]  + (rb->left[idx1]  - rb->left[idx0])  * frac;
        float sR = rb->right[idx0] + (rb->right[idx1] - rb->right[idx0]) * frac;
        if (rb->fade_in_rem > 0) {
            float fade = 1.0f - ((float)rb->fade_in_rem / 32.0f);
            sL *= fade;
            sR *= fade;
            rb->fade_in_rem--;
        }
        rb->last_l = sL;
        rb->last_r = sR;
        left[i]  += sL * gain_l;
        right[i] += sR * gain_r;
        pos += step;
        consumed++;
    }

    uint32_t adv = (uint32_t)pos;
    rb->frac_pos = pos - (double)adv;
    atomic_store_explicit(&rb->read_pos, r + adv, memory_order_release);
    return consumed;
}
