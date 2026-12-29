use std::cell::RefCell;
use std::f32::consts::PI;

use rustfft::num_complex::Complex;
use rustfft::FftPlanner;

thread_local! {
    static FFT_PLANNER: RefCell<FftPlanner<f32>> = RefCell::new(FftPlanner::new());
}

/// Computes root-mean-square loudness in dBFS (`[-120.0, 0.0+]`).
pub fn compute_rms_db(pcm: &[f32]) -> f32 {
    if pcm.is_empty() {
        return -120.0;
    }
    let sum_sq: f64 = pcm
        .iter()
        .map(|&s| {
            let clean = if s.is_finite() { s as f64 } else { 0.0 };
            clean * clean
        })
        .sum();
    let rms = (sum_sq / pcm.len() as f64).sqrt();
    if !rms.is_finite() || rms <= 1e-6 {
        return -120.0;
    }
    (20.0 * rms.log10()) as f32
}

/// Returns `true` when the signal RMS level is strictly below `threshold_db`.
pub fn detect_silence(pcm: &[f32], threshold_db: f32) -> bool {
    compute_rms_db(pcm) < threshold_db
}

/// Selects the largest power-of-two FFT window size `<= len` clamped to `[256, 4096]`.
pub(crate) fn select_fft_size(len: usize) -> usize {
    if len < 256 {
        return 256;
    }
    let clamped = len.min(4096);
    let mut size = 256usize;
    while size * 2 <= clamped {
        size *= 2;
    }
    size
}

/// Applies a Hann window and computes forward FFT magnitudes for bins `0 .. fft_size/2`.
pub(crate) fn compute_hann_fft_magnitudes(pcm: &[f32], fft_size: usize) -> Vec<f32> {
    let mut buffer = vec![Complex { re: 0.0f32, im: 0.0f32 }; fft_size];
    let start = pcm.len().saturating_sub(fft_size);
    let slice = &pcm[start..];
    let denom = (fft_size.saturating_sub(1)).max(1) as f32;

    for (i, &sample) in slice.iter().enumerate() {
        let window = 0.5 * (1.0 - (2.0 * PI * i as f32 / denom).cos());
        let clean = if sample.is_finite() { sample } else { 0.0 };
        buffer[i].re = clean * window;
    }

    FFT_PLANNER.with(|planner| {
        let fft = planner.borrow_mut().plan_fft_forward(fft_size);
        fft.process(&mut buffer);
    });

    // Compensate for Hann window coherent gain (~0.5) and single-sided spectrum (2/N).
    let scale = 4.0 / fft_size as f32;
    let half = fft_size / 2;
    buffer[..half]
        .iter()
        .map(|c| {
            let mag = c.norm() * scale;
            if mag.is_finite() { mag } else { 0.0 }
        })
        .collect()
}

/// Computes raw linear FFT magnitudes into `out_bins`.
/// Returns the number of bins written.
pub fn compute_raw_fft(pcm: &[f32], out_bins: &mut [f32]) -> usize {
    if pcm.is_empty() || out_bins.is_empty() {
        return 0;
    }
    let fft_size = select_fft_size(pcm.len());
    let mags = compute_hann_fft_magnitudes(pcm, fft_size);
    let count = out_bins.len().min(mags.len());
    out_bins[..count].copy_from_slice(&mags[..count]);
    count
}

/// Computes logarithmically spaced equalizer bands normalized to `[0.0, 1.0]`
/// suitable for real-time 60 FPS `CustomPainter` audio visualization.
pub fn compute_fft_bands(pcm: &[f32], sample_rate: u32, out_bins: &mut [f32]) -> usize {
    if pcm.is_empty() || out_bins.is_empty() || sample_rate == 0 {
        return 0;
    }
    let fft_size = select_fft_size(pcm.len());
    let mags = compute_hann_fft_magnitudes(pcm, fft_size);
    let num_bands = out_bins.len();
    let nyquist = (sample_rate as f32 * 0.5).max(100.0);
    let f_min = 20.0f32.min(nyquist * 0.1);
    let f_max = 16_000.0f32.min(nyquist);
    let bin_hz = sample_rate as f32 / fft_size as f32;
    let ratio = (f_max / f_min).max(1.01);

    for band in 0..num_bands {
        let t0 = band as f32 / num_bands as f32;
        let t1 = (band + 1) as f32 / num_bands as f32;
        let lo_hz = f_min * ratio.powf(t0);
        let hi_hz = f_min * ratio.powf(t1);

        let start_bin = ((lo_hz / bin_hz).floor() as usize).clamp(1, mags.len() - 1);
        let end_bin = ((hi_hz / bin_hz).ceil() as usize).clamp(start_bin + 1, mags.len());

        let mut peak = 0.0f32;
        for &m in &mags[start_bin..end_bin] {
            if m > peak {
                peak = m;
            }
        }

        // Convert to perceptual dB scale mapped from [-66 dB, 0 dB] -> [0.0, 1.0].
        let db = if peak > 1e-6 {
            20.0 * peak.log10()
        } else {
            -120.0
        };
        out_bins[band] = ((db + 66.0) / 66.0).clamp(0.0, 1.0);
    }

    num_bands
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_silence_and_loud_signal() {
        let silent = vec![0.0f32; 2048];
        assert!(detect_silence(&silent, -50.0));

        let quiet = vec![1e-4f32; 2048]; // ~ -80 dB
        assert!(detect_silence(&quiet, -50.0));

        let loud: Vec<f32> = (0..2048)
            .map(|i| 0.5 * (2.0 * PI * 440.0 * i as f32 / 44_100.0).sin())
            .collect();
        assert!(!detect_silence(&loud, -50.0));
        assert!(compute_rms_db(&loud) > -10.0);
    }

    #[test]
    fn raw_fft_identifies_exact_sine_frequency_bin() {
        let sr = 44_100.0f32;
        let n = 2048usize;
        let freq = 1000.0f32;
        let pcm: Vec<f32> = (0..n)
            .map(|i| (2.0 * PI * freq * i as f32 / sr).sin())
            .collect();

        let mut bins = vec![0.0f32; n / 2];
        let written = compute_raw_fft(&pcm, &mut bins);
        assert_eq!(written, n / 2);

        let (peak_bin, _) = bins
            .iter()
            .enumerate()
            .max_by(|a, b| a.1.partial_cmp(b.1).unwrap())
            .unwrap();
        let expected_bin = (freq * n as f32 / sr).round() as usize;
        assert!((peak_bin as isize - expected_bin as isize).abs() <= 1);
    }

    #[test]
    fn equalizer_bands_are_normalized_and_finite() {
        let sr = 44_100u32;
        let pcm: Vec<f32> = (0..2048)
            .map(|i| {
                0.6 * (2.0 * PI * 120.0 * i as f32 / sr as f32).sin()
                    + 0.3 * (2.0 * PI * 4000.0 * i as f32 / sr as f32).sin()
            })
            .collect();

        let mut bands = vec![0.0f32; 32];
        let count = compute_fft_bands(&pcm, sr, &mut bands);
        assert_eq!(count, 32);
        assert!(bands.iter().all(|&v| v.is_finite() && (0.0..=1.0).contains(&v)));
        assert!(bands.iter().copied().fold(0.0f32, f32::max) > 0.7);
    }
}
