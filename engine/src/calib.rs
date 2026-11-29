//! "Calibrate Difference": aus Viewer-Bildern an einer identischen Stelle werden
//!   lut.txt   – Helligkeitsabgleich Timeline → Referenz (Histogramm-Matching auf Luma)
//!   floor.txt – Grundrauschen je Bildblock (Burn-ins, Kompression), wird später abgezogen
//!   meta.txt  – Schwellwerte und Kennzahlen (key value)
//! berechnet. Die ersten K Frames bilden das Grundrauschen, die übrigen prüfen es.

use crate::{gpu::Gpu, load_still, stats, still_path, RefSource, BH, BW};
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::AtomicBool;

pub const FLOOR_MARGIN: f32 = 4.0;

pub fn histogram_lut(tl: &[f32], rf: &[f32]) -> [f32; 256] {
    fn cdf(v: &[f32]) -> [f64; 256] {
        let mut h = [0f64; 256];
        for x in v {
            h[x.round().clamp(0.0, 255.0) as usize] += 1.0;
        }
        let total: f64 = h.iter().sum::<f64>().max(1.0);
        let mut c = [0f64; 256];
        let mut s = 0.0;
        for i in 0..256 {
            s += h[i];
            c[i] = s / total;
        }
        c
    }
    let (ct, cr) = (cdf(tl), cdf(rf));
    let mut lut = [0f32; 256];
    let mut r = 0usize;
    for v in 0..256 {
        while r < 255 && cr[r] < ct[v] - 1e-9 {
            r += 1;
        }
        lut[v] = r as f32;
    }
    lut
}

pub fn mean_abs(a: &[f32], b: &[f32]) -> f32 {
    let n = a.len().min(b.len()).max(1);
    a.iter().zip(b).map(|(x, y)| (x - y).abs()).sum::<f32>() / n as f32
}

pub fn run(m: &HashMap<String, String>) -> Result<(), String> {
    let get = |k: &str| m.get(k).cloned().ok_or(format!("Argument --{k} fehlt"));
    let num = |k: &str| -> Result<i64, String> { get(k)?.parse().map_err(|_| format!("--{k} ungültig")) };
    let dir = PathBuf::from(get("dir")?);
    let out = PathBuf::from(get("out")?);
    let (first, count, floor_count, ref_start) = (num("first")?, num("count")?, num("floor-count")?, num("ref-start")?);
    let src = RefSource {
        ffmpeg: m.get("ffmpeg").cloned().unwrap_or("/opt/homebrew/bin/ffmpeg".into()),
        path: get("ref")?,
        fps: get("fps")?.parse().map_err(|_| "--fps ungültig")?,
        w: num("width")? as u32,
        h: num("height")? as u32,
        hw: AtomicBool::new(true),
    };
    let gpu = Gpu::new()?;
    let identity: [f32; 256] = std::array::from_fn(|i| i as f32);

    // 1. Luma beider Seiten für alle Kalibrier-Frames
    let mut frames = Vec::new();
    for i in 0..count {
        let f = first + i;
        let (rgba, sw, sh) = load_still(&still_path(&dir, f))?;
        let reference = src.frame(f - ref_start)?;
        let c = gpu.compare(&rgba, sw, sh, &reference, src.w, src.h, Some(&identity), BW, BH, true);
        frames.push((rgba, sw, sh, reference, c.luma_tl.unwrap(), c.luma_ref.unwrap()));
    }
    // 2. Helligkeitsabgleich aus den ersten K Frames
    let k = (floor_count as usize).clamp(1, frames.len());
    let tl_all: Vec<f32> = frames[..k].iter().flat_map(|f| f.4.iter().copied()).collect();
    let rf_all: Vec<f32> = frames[..k].iter().flat_map(|f| f.5.iter().copied()).collect();
    let lut = histogram_lut(&tl_all, &rf_all);
    let all_tl: Vec<f32> = frames.iter().flat_map(|f| f.4.iter().copied()).collect();
    let all_rf: Vec<f32> = frames.iter().flat_map(|f| f.5.iter().copied()).collect();
    let diff_before = mean_abs(&all_tl, &all_rf);
    let mapped: Vec<f32> = all_tl.iter().map(|v| lut[v.round().clamp(0.0, 255.0) as usize]).collect();
    let diff_after = mean_abs(&mapped, &all_rf);

    // 3. Differenz-Blöcke mit LUT; Grundrauschen = Maximum je Block über die ersten K Frames
    let blocks: Vec<Vec<f32>> = frames
        .iter()
        .map(|(rgba, sw, sh, reference, _, _)| gpu.compare(rgba, *sw, *sh, reference, src.w, src.h, Some(&lut), BW, BH, false).blocks)
        .collect();
    let mut floor = vec![0f32; (BW * BH) as usize];
    for b in &blocks[..k] {
        for (f, v) in floor.iter_mut().zip(b) {
            *f = f.max(*v);
        }
    }
    for f in floor.iter_mut() {
        *f += FLOOR_MARGIN;
    }
    // 4. Restliche Frames prüfen das Grundrauschen -> Schwellwerte
    let (mut noise_block, mut noise_avg) = (0f32, 0f32);
    for b in &blocks[k..] {
        let (avg, max) = stats(b, &floor);
        noise_block = noise_block.max(max);
        noise_avg = noise_avg.max(avg);
    }
    let th_block = (noise_block * 2.5 + 25.0).max(50.0);
    let th_avg = (noise_avg * 3.0 + 3.0).max(5.0);
    let suspicious = diff_after > 40.0 || noise_avg > 12.0;

    fs::create_dir_all(&out).map_err(|e| e.to_string())?;
    let join = |v: &[f32]| v.iter().map(|x| format!("{x:.4}")).collect::<Vec<_>>().join("\n") + "\n";
    fs::write(out.join("lut.txt"), join(&lut)).map_err(|e| e.to_string())?;
    fs::write(out.join("floor.txt"), join(&floor)).map_err(|e| e.to_string())?;
    let meta = format!(
        "diff_before {diff_before:.3}\ndiff_after {diff_after:.3}\nnoise_block {noise_block:.3}\nnoise_avg {noise_avg:.3}\n\
         th_block {th_block:.3}\nth_avg {th_avg:.3}\nsuspicious {}\ngpu {}\n",
        suspicious as u8, gpu.adapter_name.replace(' ', "_")
    );
    fs::write(out.join("meta.txt"), meta).map_err(|e| e.to_string())?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn identity_lut_for_equal_images() {
        let v: Vec<f32> = (0..256).map(|x| x as f32).collect();
        let lut = histogram_lut(&v, &v);
        for i in 0..256 {
            assert_eq!(lut[i], i as f32);
        }
    }

    #[test]
    fn lut_is_monotonic_and_matches_brightness() {
        let a: Vec<f32> = (0..200).map(|x| x as f32).collect();
        let b: Vec<f32> = (0..200).map(|x| (x + 40) as f32).collect();
        let lut = histogram_lut(&a, &b);
        for i in 1..256 {
            assert!(lut[i] >= lut[i - 1]);
        }
        let mapped: Vec<f32> = a.iter().map(|v| lut[*v as usize]).collect();
        assert!(mean_abs(&mapped, &b) < 2.0);
    }

    #[test]
    fn stats_subtract_floor() {
        let (avg, max) = crate::stats(&[10.0, 3.0, 50.0], &[5.0, 5.0, 5.0]);
        assert_eq!(max, 45.0);
        assert!((avg - 50.0 / 3.0).abs() < 1e-4);
    }

    #[test]
    fn gpu_identical_images_give_zero_difference() {
        let Ok(gpu) = Gpu::new() else { return };   // ohne GPU (CI) überspringen
        let (w, h) = (64u32, 36u32);
        let img: Vec<u8> = (0..w * h).flat_map(|i| [(i % 251) as u8, (i % 13) as u8 * 9, 77, 255]).collect();
        let id: [f32; 256] = std::array::from_fn(|i| i as f32);
        let c = gpu.compare(&img, w, h, &img, w, h, Some(&id), BW, BH, false);
        assert!(c.blocks.iter().all(|v| v.abs() < 1e-3));
    }

    #[test]
    fn gpu_detects_changed_region() {
        let Ok(gpu) = Gpu::new() else { return };
        let (w, h) = (64u32, 36u32);
        let a: Vec<u8> = vec![100u8; (w * h * 4) as usize];
        let mut b = a.clone();
        for y in 0..10u32 {
            for x in 0..10u32 {
                let i = ((y * w + x) * 4) as usize;
                b[i] = 250; b[i + 1] = 250; b[i + 2] = 250;
            }
        }
        let id: [f32; 256] = std::array::from_fn(|i| i as f32);
        let c = gpu.compare(&a, w, h, &b, w, h, Some(&id), BW, BH, false);
        assert!(c.blocks[0] > 50.0, "Block oben links: {}", c.blocks[0]);
        assert!(c.blocks[(BW * BH - 1) as usize] < 1.0);
    }
}
