//! Übereinstimmung zweier Luma-Bilder in Prozent.
//!
//! 1. Helligkeitsverteilung der Timeline per Histogramm-Matching an die Referenz
//!    angleichen (gleicht Grading, Log/709, Gamma pro Frame aus – keine Kalibrierung nötig).
//! 2. Mittlere absolute Pixeldifferenz D (0..255) → Übereinstimmung = 100 · (1 − D/255).
//!    100 % = identisch; Kompressionsrauschen liegt typisch bei 98–99,5 %,
//!    ein falscher Shot deutlich darunter.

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

fn apply(lut: &[f32; 256], v: f32) -> f32 {
    let c = v.clamp(0.0, 255.0);
    let i0 = c.floor() as usize;
    let i1 = (i0 + 1).min(255);
    lut[i0] + (lut[i1] - lut[i0]) * (c - i0 as f32)
}

pub fn similarity(tl: &[f32], rf: &[f32]) -> f32 {
    let lut = histogram_lut(tl, rf);
    let n = tl.len().min(rf.len()).max(1);
    let sum: f64 = tl.iter().zip(rf).map(|(a, b)| (apply(&lut, *a) - b).abs() as f64).sum();
    let d = sum / n as f64;
    (100.0 * (1.0 - d / 255.0)).clamp(0.0, 100.0) as f32
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn identical_is_100() {
        let v: Vec<f32> = (0..10000).map(|i| (i % 256) as f32).collect();
        assert!((similarity(&v, &v) - 100.0).abs() < 1e-3);
    }

    #[test]
    fn brightness_and_gamma_changes_are_compensated() {
        let a: Vec<f32> = (0..20000).map(|i| ((i * 7) % 200) as f32).collect();
        let b: Vec<f32> = a.iter().map(|v| 255.0 * (v / 255.0).powf(0.7) * 0.9 + 10.0).collect();
        assert!(similarity(&a, &b) > 99.0, "{}", similarity(&a, &b));
    }

    #[test]
    fn different_content_scores_low() {
        let a: Vec<f32> = (0..20000).map(|i| ((i * 7) % 256) as f32).collect();
        let b: Vec<f32> = (0..20000).map(|i| ((i * 13 + 91) % 256) as f32).collect();
        assert!(similarity(&a, &b) < 80.0, "{}", similarity(&a, &b));
    }

    #[test]
    fn local_change_lowers_score_measurably() {
        let a: Vec<f32> = (0..20000).map(|i| ((i * 7) % 200 + 20) as f32).collect();
        let mut b = a.clone();
        for v in b.iter_mut().take(2000) {
            *v = 255.0 - *v;
        }
        let s = similarity(&a, &b);
        assert!(s < 98.0 && s > 80.0, "{s}");
    }
}
