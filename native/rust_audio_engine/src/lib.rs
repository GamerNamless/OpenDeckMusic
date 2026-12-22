pub mod bpm;
pub mod decoder;
pub mod dsp;

use std::panic::catch_unwind;
use std::path::Path;
use std::slice;

/// Current C-ABI version exported by `rust_audio_engine`.
pub const ENGINE_ABI_VERSION: u32 = 1;

/// Returns the C-ABI version so Dart FFI callers can verify library compatibility.
#[no_mangle]
pub extern "C" fn engine_abi_version() -> u32 {
    ENGINE_ABI_VERSION
}

/// Estimates tempo in BPM from a mono `f32` PCM buffer.
///
/// Returns `0.0` on null pointer, invalid arguments, silence, or error.
///
/// # Safety
/// `pcm` must be valid for reading `len` contiguous `f32` elements.
#[no_mangle]
pub unsafe extern "C" fn analyze_bpm(pcm: *const f32, len: usize, sample_rate: u32) -> f32 {
    if pcm.is_null() || len == 0 || sample_rate == 0 {
        return 0.0;
    }
    let samples = slice::from_raw_parts(pcm, len);
    catch_unwind(|| bpm::analyze_bpm(samples, sample_rate)).unwrap_or(0.0)
}

/// Computes normalized `[0.0, 1.0]` logarithmic equalizer bands for real-time FFT visualization.
///
/// Writes into caller-owned `out_bins` (zero heap allocation in the caller's 60 FPS loop)
/// and returns the number of bands written (`0` on invalid input).
///
/// # Safety
/// `pcm` must be valid for reading `len` `f32` values and `out_bins` must be valid for
/// writing `out_len` `f32` values.
#[no_mangle]
pub unsafe extern "C" fn compute_fft(
    pcm: *const f32,
    len: usize,
    sample_rate: u32,
    out_bins: *mut f32,
    out_len: usize,
) -> usize {
    if pcm.is_null() || out_bins.is_null() || len == 0 || out_len == 0 || sample_rate == 0 {
        return 0;
    }
    let samples = slice::from_raw_parts(pcm, len);
    let out = slice::from_raw_parts_mut(out_bins, out_len);
    catch_unwind(std::panic::AssertUnwindSafe(|| {
        dsp::compute_fft_bands(samples, sample_rate, out)
    }))
    .unwrap_or(0)
}

/// Computes raw linear FFT magnitudes into `out_bins` (for spectrum inspection and golden tests).
///
/// # Safety
/// `pcm` must be valid for reading `len` `f32` values and `out_bins` must be valid for
/// writing `out_len` `f32` values.
#[no_mangle]
pub unsafe extern "C" fn compute_raw_fft(
    pcm: *const f32,
    len: usize,
    out_bins: *mut f32,
    out_len: usize,
) -> usize {
    if pcm.is_null() || out_bins.is_null() || len == 0 || out_len == 0 {
        return 0;
    }
    let samples = slice::from_raw_parts(pcm, len);
    let out = slice::from_raw_parts_mut(out_bins, out_len);
    catch_unwind(std::panic::AssertUnwindSafe(|| {
        dsp::compute_raw_fft(samples, out)
    }))
    .unwrap_or(0)
}

/// Detects whether the PCM buffer RMS level is below `threshold_db`.
///
/// Returns `1` if silent, `0` if audible, or `-1` on invalid input/panic.
///
/// # Safety
/// `pcm` must be valid for reading `len` `f32` values.
#[no_mangle]
pub unsafe extern "C" fn detect_silence(pcm: *const f32, len: usize, threshold_db: f32) -> i32 {
    if pcm.is_null() || len == 0 || !threshold_db.is_finite() {
        return -1;
    }
    let samples = slice::from_raw_parts(pcm, len);
    catch_unwind(|| i32::from(dsp::detect_silence(samples, threshold_db))).unwrap_or(-1)
}

/// Decodes an audio file (MP3/M4A/FLAC/OGG/WAV) via Symphonia and estimates its BPM.
///
/// `path_utf8` is a UTF-8 byte buffer (not required to be NUL-terminated) of length `path_len`.
/// Returns `0.0` if decoding fails or no rhythmic pulse is detected.
///
/// # Safety
/// `path_utf8` must be valid for reading `path_len` bytes.
#[no_mangle]
pub unsafe extern "C" fn analyze_file_bpm(path_utf8: *const u8, path_len: usize) -> f32 {
    if path_utf8.is_null() || path_len == 0 {
        return 0.0;
    }
    let bytes = slice::from_raw_parts(path_utf8, path_len);
    let Ok(path_str) = std::str::from_utf8(bytes) else {
        return 0.0;
    };
    catch_unwind(|| match decoder::decode_file_mono(Path::new(path_str), Some(60.0)) {
        Ok(decoded) => bpm::analyze_bpm(&decoded.samples, decoded.sample_rate),
        Err(_) => 0.0,
    })
    .unwrap_or(0.0)
}

/// Computes normalized FFT equalizer bands from a local/cached audio file at `position_ms`.
///
/// # Safety
/// `path_utf8` must be valid for `path_len` bytes and `out_bins` for `out_len` `f32` values.
#[no_mangle]
pub unsafe extern "C" fn compute_file_fft_at(
    path_utf8: *const u8,
    path_len: usize,
    position_ms: u64,
    out_bins: *mut f32,
    out_len: usize,
) -> usize {
    if path_utf8.is_null() || path_len == 0 || out_bins.is_null() || out_len == 0 {
        return 0;
    }
    let bytes = slice::from_raw_parts(path_utf8, path_len);
    let Ok(path_str) = std::str::from_utf8(bytes) else {
        return 0;
    };
    let out = slice::from_raw_parts_mut(out_bins, out_len);
    catch_unwind(std::panic::AssertUnwindSafe(|| {
        match decoder::decode_file_window_at(Path::new(path_str), position_ms, 2048) {
            Ok(decoded) if !decoded.samples.is_empty() => {
                dsp::compute_fft_bands(&decoded.samples, decoded.sample_rate, out)
            }
            _ => 0,
        }
    }))
    .unwrap_or(0)
}
