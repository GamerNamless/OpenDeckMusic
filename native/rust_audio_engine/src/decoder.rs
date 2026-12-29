use std::fs::File;
use std::path::Path;

use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::{DecoderOptions, CODEC_TYPE_NULL};
use symphonia::core::errors::Error as SymphoniaError;
use symphonia::core::formats::{FormatOptions, SeekMode, SeekTo};
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;
use symphonia::core::units::Time;

/// Decoded mono `f32` audio buffer returned by Symphonia.
pub struct DecodedAudio {
    pub samples: Vec<f32>,
    pub sample_rate: u32,
}

/// Decodes an audio file (MP3, AAC/M4A, FLAC, OGG/Vorbis, WAV) into mono `f32` PCM.
///
/// `max_seconds` caps decoding length (e.g., `Some(60.0)` for fast BPM analysis).
pub fn decode_file_mono(path: &Path, max_seconds: Option<f32>) -> Result<DecodedAudio, String> {
    let file = File::open(path).map_err(|e| format!("Failed to open audio file: {e}"))?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());

    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        hint.with_extension(ext);
    }

    let probed = symphonia::default::get_probe()
        .format(
            &hint,
            mss,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )
        .map_err(|e| format!("Unsupported or invalid audio format: {e}"))?;

    let mut format = probed.format;
    let track = format
        .tracks()
        .iter()
        .find(|t| t.codec_params.codec != CODEC_TYPE_NULL)
        .ok_or_else(|| "No supported audio track found".to_string())?;

    let track_id = track.id;
    let mut sample_rate = track
        .codec_params
        .sample_rate
        .ok_or_else(|| "Missing sample rate metadata".to_string())?;
    if !(8_000..=384_000).contains(&sample_rate) {
        return Err(format!("Invalid sample rate: {sample_rate}"));
    }

    let mut decoder = symphonia::default::get_codecs()
        .make(&track.codec_params, &DecoderOptions::default())
        .map_err(|e| format!("Failed to create audio decoder: {e}"))?;

    let max_samples = max_seconds.map(|secs| {
        let clamped_secs = if secs.is_finite() && secs > 0.0 {
            secs.min(600.0)
        } else {
            60.0
        };
        ((sample_rate as f64) * (clamped_secs as f64)).min((48_000 * 600) as f64) as usize
    });
    let initial_cap = max_samples
        .unwrap_or_else(|| (sample_rate as usize).saturating_mul(10))
        .min(48_000usize.saturating_mul(60));
    let mut mono = Vec::with_capacity(initial_cap);
    let mut sample_buf: Option<SampleBuffer<f32>> = None;

    loop {
        let packet = match format.next_packet() {
            Ok(packet) => packet,
            Err(SymphoniaError::IoError(err))
                if err.kind() == std::io::ErrorKind::UnexpectedEof =>
            {
                break;
            }
            Err(SymphoniaError::ResetRequired) => {
                decoder.reset();
                continue;
            }
            Err(err) => return Err(format!("Demux error: {err}")),
        };

        if packet.track_id() != track_id {
            continue;
        }

        let decoded = match decoder.decode(&packet) {
            Ok(buf) => buf,
            Err(SymphoniaError::DecodeError(_)) => continue,
            Err(err) => return Err(format!("Decode error: {err}")),
        };

        let spec = *decoded.spec();
        if (8_000..=384_000).contains(&spec.rate) {
            sample_rate = spec.rate;
        }
        let ch_count = spec.channels.count();
        if ch_count == 0 {
            continue;
        }
        let frames = decoded.frames();
        let needed = frames.saturating_mul(ch_count);
        let buf = sample_buf.get_or_insert_with(|| SampleBuffer::<f32>::new(decoded.capacity() as u64, spec));
        if buf.capacity() < needed {
            *buf = SampleBuffer::<f32>::new(decoded.capacity() as u64, spec);
        }
        buf.copy_interleaved_ref(decoded);
        let interleaved = buf.samples();

        if ch_count == 1 {
            mono.extend_from_slice(interleaved);
        } else {
            let inv = 1.0 / ch_count as f32;
            for frame in interleaved.chunks_exact(ch_count) {
                let sum: f32 = frame.iter().copied().sum();
                mono.push(sum * inv);
            }
        }

        if let Some(limit) = max_samples {
            if mono.len() >= limit {
                mono.truncate(limit);
                break;
            }
        }
    }

    Ok(DecodedAudio {
        samples: mono,
        sample_rate,
    })
}

/// Seeks to `position_ms` in an audio file and decodes `window_samples` mono PCM
/// frames for playback-synced FFT visualization.
pub fn decode_file_window_at(
    path: &Path,
    position_ms: u64,
    window_samples: usize,
) -> Result<DecodedAudio, String> {
    let file = File::open(path).map_err(|e| format!("Failed to open audio file: {e}"))?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());

    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        hint.with_extension(ext);
    }

    let probed = symphonia::default::get_probe()
        .format(
            &hint,
            mss,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )
        .map_err(|e| format!("Unsupported or invalid audio format: {e}"))?;

    let mut format = probed.format;
    let track = format
        .tracks()
        .iter()
        .find(|t| t.codec_params.codec != CODEC_TYPE_NULL)
        .ok_or_else(|| "No supported audio track found".to_string())?;

    let track_id = track.id;
    let codec_params = track.codec_params.clone();
    let mut sample_rate = codec_params
        .sample_rate
        .ok_or_else(|| "Missing sample rate metadata".to_string())?;
    if !(8_000..=384_000).contains(&sample_rate) {
        return Err(format!("Invalid sample rate: {sample_rate}"));
    }

    if position_ms > 0 {
        let secs = position_ms / 1000;
        let frac = (position_ms % 1000) as f64 / 1000.0;
        let _ = format.seek(
            SeekMode::Coarse,
            SeekTo::Time {
                time: Time::new(secs, frac),
                track_id: Some(track_id),
            },
        );
    }

    let mut decoder = symphonia::default::get_codecs()
        .make(&codec_params, &DecoderOptions::default())
        .map_err(|e| format!("Failed to create audio decoder: {e}"))?;

    let capped_window = window_samples.min(48_000 * 10);
    let mut mono = Vec::with_capacity(capped_window);
    let mut sample_buf: Option<SampleBuffer<f32>> = None;

    while mono.len() < capped_window {
        let packet = match format.next_packet() {
            Ok(packet) => packet,
            Err(SymphoniaError::IoError(err))
                if err.kind() == std::io::ErrorKind::UnexpectedEof =>
            {
                break;
            }
            Err(SymphoniaError::ResetRequired) => {
                decoder.reset();
                continue;
            }
            Err(err) => return Err(format!("Demux error: {err}")),
        };

        if packet.track_id() != track_id {
            continue;
        }

        let decoded = match decoder.decode(&packet) {
            Ok(buf) => buf,
            Err(SymphoniaError::DecodeError(_)) => continue,
            Err(err) => return Err(format!("Decode error: {err}")),
        };

        let spec = *decoded.spec();
        if (8_000..=384_000).contains(&spec.rate) {
            sample_rate = spec.rate;
        }
        let ch_count = spec.channels.count();
        if ch_count == 0 {
            continue;
        }
        let frames = decoded.frames();
        let needed = frames.saturating_mul(ch_count);
        let buf = sample_buf.get_or_insert_with(|| SampleBuffer::<f32>::new(decoded.capacity() as u64, spec));
        if buf.capacity() < needed {
            *buf = SampleBuffer::<f32>::new(decoded.capacity() as u64, spec);
        }
        buf.copy_interleaved_ref(decoded);
        let interleaved = buf.samples();

        if ch_count == 1 {
            mono.extend_from_slice(interleaved);
        } else {
            let inv = 1.0 / ch_count as f32;
            for frame in interleaved.chunks_exact(ch_count) {
                let sum: f32 = frame.iter().copied().sum();
                mono.push(sum * inv);
            }
        }
    }

    if mono.len() > capped_window {
        mono.truncate(capped_window);
    }

    Ok(DecodedAudio {
        samples: mono,
        sample_rate,
    })
}

#[cfg(test)]
mod tests {
    use std::f32::consts::PI;
    use std::io::Write;
    use std::time::{SystemTime, UNIX_EPOCH};

    use super::*;
    use crate::bpm;

    fn write_test_wav(path: &Path, sample_rate: u32, samples: &[f32]) {
        let mut f = File::create(path).unwrap();
        let data_bytes = (samples.len() * 2) as u32;
        let riff_size = 36 + data_bytes;

        f.write_all(b"RIFF").unwrap();
        f.write_all(&riff_size.to_le_bytes()).unwrap();
        f.write_all(b"WAVE").unwrap();
        f.write_all(b"fmt ").unwrap();
        f.write_all(&16u32.to_le_bytes()).unwrap();
        f.write_all(&1u16.to_le_bytes()).unwrap(); // PCM
        f.write_all(&1u16.to_le_bytes()).unwrap(); // Mono
        f.write_all(&sample_rate.to_le_bytes()).unwrap();
        f.write_all(&(sample_rate * 2).to_le_bytes()).unwrap();
        f.write_all(&2u16.to_le_bytes()).unwrap();
        f.write_all(&16u16.to_le_bytes()).unwrap();
        f.write_all(b"data").unwrap();
        f.write_all(&data_bytes.to_le_bytes()).unwrap();

        for &s in samples {
            let clamped = s.clamp(-1.0, 1.0);
            let q = (clamped * 32767.0).round() as i16;
            f.write_all(&q.to_le_bytes()).unwrap();
        }
    }

    #[test]
    fn symphonia_decodes_wav_and_estimates_bpm() {
        let sr = 44_100u32;
        let bpm_target = 128.0f32;
        let beat_samples = sr as f32 * 60.0 / bpm_target;
        let total = sr as usize * 12;
        let mut pcm = vec![0.0f32; total];

        let mut beat = 0usize;
        loop {
            let start = (beat as f32 * beat_samples).round() as usize;
            if start >= total {
                break;
            }
            let len = ((0.1 * sr as f32) as usize).min(total - start);
            for i in 0..len {
                let t = i as f32 / sr as f32;
                let env = (-t * 30.0).exp();
                pcm[start + i] = 0.8 * env * (2.0 * PI * 65.0 * t).sin();
            }
            beat += 1;
        }

        let nonce = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .expect("system clock")
            .as_nanos();
        // Keep test audio inside Cargo's target directory: some Windows
        // environments deny Rust test binaries access to the system %TEMP%.
        let tmp_dir = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("target")
            .join("test-tmp");
        std::fs::create_dir_all(&tmp_dir).expect("create test temp dir");
        let tmp = tmp_dir.join(format!(
            "opendeck_symphonia_test_{}_{}.wav",
            std::process::id(),
            nonce
        ));
        write_test_wav(&tmp, sr, &pcm);

        let decoded = decode_file_mono(&tmp, Some(15.0)).expect("decode wav");
        let _ = std::fs::remove_file(&tmp);

        assert_eq!(decoded.sample_rate, sr);
        assert!(decoded.samples.len() >= sr as usize * 11);

        let detected = bpm::analyze_bpm(&decoded.samples, decoded.sample_rate);
        assert!(
            (detected - bpm_target).abs() <= 2.0,
            "Expected ~{bpm_target} BPM from decoded WAV, got {detected:.2}"
        );
    }
}
