use std::f32::consts::PI;

use rustfft::num_complex::Complex;
use rustfft::FftPlanner;

const MIN_BPM: f32 = 60.0;
const MAX_BPM: f32 = 195.0;
const PRIOR_CENTER_BPM: f32 = 125.0;
const PRIOR_SIGMA_OCTAVES: f32 = 0.85;

/// Pure-Rust BPM estimator using multi-band log-compressed spectral flux onset
/// detection, adaptive local-mean whitening, harmonic autocorrelation comb
/// scoring, perceptual tempo prior, and parabolic sub-frame peak interpolation.
///
/// Returns `0.0` when input is too short, invalid, or contains no rhythmic pulse.
pub fn analyze_bpm(pcm: &[f32], sample_rate: u32) -> f32 {
    if sample_rate < 8_000 || pcm.len() < (sample_rate as usize * 2) {
        return 0.0;
    }

    // Choose power-of-two STFT window (~23 ms) and 25% hop (~5.8 ms at 44.1 kHz)
    // for sub-BPM lag resolution.
    let fft_size = if sample_rate >= 32_000 { 1024 } else { 512 };
    let hop_size = fft_size / 4;
    if pcm.len() <= fft_size + hop_size * 8 {
        return 0.0;
    }

    let num_frames = (pcm.len() - fft_size) / hop_size + 1;
    let env_sr = sample_rate as f32 / hop_size as f32;

    // Precompute Hann window.
    let window: Vec<f32> = (0..fft_size)
        .map(|i| 0.5 * (1.0 - (2.0 * PI * i as f32 / (fft_size - 1) as f32).cos()))
        .collect();

    // Split [30 Hz .. 6000 Hz] into 8 logarithmically spaced perceptual bands so
    // broadband high-frequency hi-hats cannot drown out low-frequency kicks/snares
    // (which span far fewer linear FFT bins).
    const NUM_BANDS: usize = 8;
    const BAND_WEIGHTS: [f32; NUM_BANDS] = [2.4, 2.0, 1.6, 1.3, 1.0, 0.75, 0.5, 0.35];

    let bin_hz = sample_rate as f32 / fft_size as f32;
    let half = fft_size / 2;
    let f_min = 30.0f32;
    let f_max = 6_000.0f32.min(sample_rate as f32 * 0.45);
    let ratio = (f_max / f_min).max(1.1);
    let mut band_ranges = [(1usize, 2usize); NUM_BANDS];
    for b in 0..NUM_BANDS {
        let lo_hz = f_min * ratio.powf(b as f32 / NUM_BANDS as f32);
        let hi_hz = f_min * ratio.powf((b + 1) as f32 / NUM_BANDS as f32);
        let lo = ((lo_hz / bin_hz).floor() as usize).clamp(1, half - 1);
        let hi = ((hi_hz / bin_hz).ceil() as usize).clamp(lo + 1, half);
        band_ranges[b] = (lo, hi);
    }

    let mut planner = FftPlanner::<f32>::new();
    let fft = planner.plan_fft_forward(fft_size);
    let mut buffer = vec![Complex { re: 0.0f32, im: 0.0f32 }; fft_size];
    let mut prev_band_energy = [0.0f32; NUM_BANDS];
    let mut onset = vec![0.0f32; num_frames];

    for frame_idx in 0..num_frames {
        let offset = frame_idx * hop_size;
        for i in 0..fft_size {
            let s = pcm[offset + i];
            buffer[i].re = if s.is_finite() { s * window[i] } else { 0.0 };
            buffer[i].im = 0.0;
        }
        fft.process(&mut buffer);

        let mut flux = 0.0f32;
        for b in 0..NUM_BANDS {
            let (lo, hi) = band_ranges[b];
            let mut sum_energy = 0.0f32;
            for k in lo..hi {
                sum_energy += buffer[k].norm_sqr();
            }
            let mean_energy = sum_energy / (hi - lo) as f32;
            let band_amp = mean_energy.sqrt();
            let diff = band_amp - prev_band_energy[b];
            if frame_idx > 0 && diff > 0.0 {
                flux += diff * BAND_WEIGHTS[b];
            }
            prev_band_energy[b] = band_amp;
        }
        onset[frame_idx] = flux;
    }

    // Adaptive local-mean subtraction (window +-0.25 s) to remove steady DC energy.
    let half_win = ((env_sr * 0.25).round() as usize).max(2);
    let mut prefix = vec![0.0f64; num_frames + 1];
    for i in 0..num_frames {
        prefix[i + 1] = prefix[i] + onset[i] as f64;
    }

    let mut env = vec![0.0f32; num_frames];
    let mut energy = 0.0f64;
    for i in 0..num_frames {
        let start = i.saturating_sub(half_win);
        let end = (i + half_win + 1).min(num_frames);
        let local_mean = (prefix[end] - prefix[start]) / (end - start) as f64;
        let centered = (onset[i] as f64 - local_mean).max(0.0) as f32;
        env[i] = centered;
        energy += (centered as f64) * (centered as f64);
    }

    if energy <= 1e-8 {
        return 0.0;
    }

    // Determine lag search bounds corresponding to [MIN_BPM, MAX_BPM].
    let min_lag = ((60.0 * env_sr / MAX_BPM).floor() as usize).max(2);
    let max_lag = ((60.0 * env_sr / MIN_BPM).ceil() as usize).min(num_frames / 2);
    if max_lag <= min_lag + 2 {
        return 0.0;
    }

    // Compute unbiased normalized autocorrelation via FFT (O(N log N)) up to 3*max_lag.
    let acf_len = (max_lag * 3 + 2).min(num_frames - 1);
    let acf = normalized_autocorrelation(&env, acf_len);
    if acf.len() <= max_lag || acf[0] <= 1e-8 {
        return 0.0;
    }

    // Score each candidate lag using harmonic reinforcement + Ellis perceptual prior.
    let mut scores = vec![0.0f32; max_lag + 1];
    let mut best_lag = min_lag;
    let mut best_score = f32::NEG_INFINITY;

    for lag in min_lag..=max_lag {
        let bpm = 60.0 * env_sr / lag as f32;
        let octave_dist = (bpm / PRIOR_CENTER_BPM).log2();
        let prior = (-0.5 * (octave_dist / PRIOR_SIGMA_OCTAVES).powi(2)).exp();

        let h1 = acf[lag];
        // Harmonic reinforcement cannot exceed the fundamental peak `h1` itself;
        // this prevents 8th-note subdivisions (lag = T/2) from borrowing the
        // main beat's autocorrelation at 2*lag = T.
        let h2 = if lag * 2 < acf.len() {
            0.35 * h1.min(acf[lag * 2])
        } else {
            0.0
        };
        let h3 = if lag * 3 < acf.len() {
            0.15 * h1.min(acf[lag * 3])
        } else {
            0.0
        };

        let score = (h1 + h2 + h3) * prior;
        scores[lag] = score;
        if score > best_score {
            best_score = score;
            best_lag = lag;
        }
    }

    if !best_score.is_finite() || best_score <= 0.01 {
        return 0.0;
    }

    // Disambiguate 2-beat kick-snare bar periodicity (e.g., 87 BPM vs 174 BPM):
    // if `best_lag` is slow (< 100 BPM) yet the exact half-period (`best_lag / 2`)
    // also carries a dominant rhythmic peak (>= 72% of `acf[best_lag]`), the
    // half-period is the true quarter-note beat rather than an offbeat hi-hat.
    let candidate_bpm = 60.0 * env_sr / best_lag as f32;
    let half_lag = best_lag / 2;
    if candidate_bpm < 100.0 && half_lag >= min_lag {
        let search_lo = half_lag.saturating_sub(1).max(min_lag);
        let search_hi = (half_lag + 1).min(max_lag);
        let mut local_best_lag = half_lag;
        let mut local_best_val = 0.0f32;
        for lag in search_lo..=search_hi {
            if acf[lag] > local_best_val {
                local_best_val = acf[lag];
                local_best_lag = lag;
            }
        }
        if local_best_val >= 0.72 * acf[best_lag] {
            best_lag = local_best_lag;
        }
    }

    // Parabolic sub-frame interpolation around `best_lag` on raw autocorrelation
    // to achieve sub-BPM precision.
    let refined_lag = if best_lag > min_lag && best_lag < max_lag {
        let y_prev = acf[best_lag - 1];
        let y_curr = acf[best_lag];
        let y_next = acf[best_lag + 1];
        let denom = y_prev - 2.0 * y_curr + y_next;
        if denom.abs() > 1e-7 {
            let delta = (0.5 * (y_prev - y_next) / denom).clamp(-0.5, 0.5);
            best_lag as f32 + delta
        } else {
            best_lag as f32
        }
    } else {
        best_lag as f32
    };

    let bpm = 60.0 * env_sr / refined_lag;
    if bpm.is_finite() { bpm } else { 0.0 }
}

/// Computes normalized unbiased autocorrelation for lags `0..=max_lag` using FFT.
fn normalized_autocorrelation(signal: &[f32], max_lag: usize) -> Vec<f32> {
    let n = signal.len();
    let fft_len = (n * 2).next_power_of_two();

    let mut planner = FftPlanner::<f32>::new();
    let forward = planner.plan_fft_forward(fft_len);
    let inverse = planner.plan_fft_inverse(fft_len);

    let mut buf = vec![Complex { re: 0.0f32, im: 0.0f32 }; fft_len];
    for (i, &v) in signal.iter().enumerate() {
        buf[i].re = v;
    }

    forward.process(&mut buf);
    for c in &mut buf {
        let power = c.norm_sqr();
        c.re = power;
        c.im = 0.0;
    }
    inverse.process(&mut buf);

    let r0 = buf[0].re / (fft_len as f32 * n as f32);
    if r0 <= 1e-12 {
        return vec![0.0; max_lag + 1];
    }

    let mut out = vec![0.0f32; max_lag + 1];
    for lag in 0..=max_lag {
        let overlap = (n - lag) as f32;
        if overlap <= 0.0 {
            break;
        }
        let val = buf[lag].re / (fft_len as f32 * overlap);
        out[lag] = (val / r0).clamp(0.0, 1.0);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Synthesizes a realistic 4/4 drum groove (kick + snare + offbeat hi-hat)
    /// at the exact target BPM for accuracy verification.
    fn synth_drum_groove(bpm: f32, sample_rate: u32, duration_secs: f32) -> Vec<f32> {
        let total = (sample_rate as f32 * duration_secs) as usize;
        let mut pcm = vec![0.0f32; total];
        let beat_samples = sample_rate as f32 * 60.0 / bpm;

        let mut beat = 0usize;
        loop {
            let start = (beat as f32 * beat_samples).round() as usize;
            if start >= total {
                break;
            }

            // Kick on every beat (pitch-swept low sine 120 Hz -> 45 Hz).
            let kick_len = ((0.12 * sample_rate as f32) as usize).min(total - start);
            for i in 0..kick_len {
                let t = i as f32 / sample_rate as f32;
                let env = (-t * 28.0).exp();
                let phase = 2.0 * PI * (45.0 * t + 75.0 * (1.0 - (-t * 22.0).exp()) / 22.0);
                pcm[start + i] += 0.85 * env * phase.sin();
            }

            // Snare burst on beats 1 and 3 (backbeat).
            if beat % 2 == 1 {
                let snare_len = ((0.09 * sample_rate as f32) as usize).min(total - start);
                let mut lcg = 123456789u32.wrapping_add(beat as u32 * 7919);
                for i in 0..snare_len {
                    lcg = lcg.wrapping_mul(1664525).wrapping_add(1013904223);
                    let noise = ((lcg >> 9) as f32 / (1u32 << 23) as f32) * 2.0 - 1.0;
                    let t = i as f32 / sample_rate as f32;
                    let env = (-t * 36.0).exp();
                    let body = (2.0 * PI * 195.0 * t).sin();
                    pcm[start + i] += 0.45 * env * (0.65 * noise + 0.35 * body);
                }
            }

            // Subtle offbeat hi-hat on 8th-note subdivisions.
            let hat_start = ((beat as f32 + 0.5) * beat_samples).round() as usize;
            if hat_start < total {
                let hat_len = ((0.025 * sample_rate as f32) as usize).min(total - hat_start);
                let mut lcg = 987654321u32.wrapping_add(beat as u32 * 3571);
                for i in 0..hat_len {
                    lcg = lcg.wrapping_mul(1664525).wrapping_add(1013904223);
                    let noise = ((lcg >> 9) as f32 / (1u32 << 23) as f32) * 2.0 - 1.0;
                    let t = i as f32 / sample_rate as f32;
                    let env = (-t * 140.0).exp();
                    pcm[hat_start + i] += 0.14 * env * noise;
                }
            }

            beat += 1;
        }

        pcm
    }

    #[test]
    fn analyzes_ten_diverse_tempos_within_two_bpm() {
        let sample_rate = 44_100u32;
        let test_tempos = [
            75.0f32, 88.0, 95.0, 105.0, 118.0, 120.0, 128.0, 136.0, 145.0, 160.0, 174.0,
        ];

        for expected in test_tempos {
            let pcm = synth_drum_groove(expected, sample_rate, 16.0);
            let detected = analyze_bpm(&pcm, sample_rate);
            let diff = (detected - expected).abs();
            assert!(
                diff <= 2.0,
                "Expected {expected:.1} BPM, got {detected:.2} BPM (diff={diff:.2})"
            );
        }
    }

    #[test]
    fn returns_zero_for_silence_or_short_buffer() {
        assert_eq!(analyze_bpm(&vec![0.0; 44_100 * 5], 44_100), 0.0);
        assert_eq!(analyze_bpm(&vec![0.5; 44_100], 44_100), 0.0);
    }
}
