//! conformer-engine – GPU-Vergleich von Viewer-Bildern mit der Offline-Referenz.
//!
//!   conformer-engine calibrate --dir D --first F --count N --floor-count K --ref R --ref-start S
//!                              --fps 24 --width W --height H --out O [--ffmpeg P]
//!   conformer-engine watch     --dir D --calib C --ref R --ref-start S --fps 24 --width W --height H
//!                              [--workers N] [--ffmpeg P]
//!   conformer-engine info
//!
//! watch: verarbeitet jedes Viewer-Bild cf_<frame>.jpg, sobald cf_<frame>.ready existiert,
//! schreibt "<frame> <avg> <max>" nach results.txt und löscht das Bild. Ende bei Datei STOP
//! (nach Abarbeiten der Warteschlange) bzw. sofort bei ABORT.

mod calib;
mod gpu;

use std::collections::{HashMap, HashSet, VecDeque};
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

pub const BW: u32 = 32;
pub const BH: u32 = 18;

struct Args(HashMap<String, String>);
impl Args {
    fn parse(v: &[String]) -> Args {
        let mut m = HashMap::new();
        let mut i = 0;
        while i < v.len() {
            if let Some(k) = v[i].strip_prefix("--") {
                let val = v.get(i + 1).cloned().unwrap_or_default();
                m.insert(k.to_string(), val);
                i += 2;
            } else {
                i += 1;
            }
        }
        Args(m)
    }
    fn s(&self, k: &str) -> String {
        self.0.get(k).cloned().unwrap_or_else(|| fail(&format!("Argument --{k} fehlt")))
    }
    fn n<T: std::str::FromStr>(&self, k: &str) -> T {
        self.s(k).parse().unwrap_or_else(|_| fail(&format!("Argument --{k} ist keine Zahl")))
    }
    fn opt(&self, k: &str, d: &str) -> String {
        self.0.get(k).cloned().unwrap_or_else(|| d.to_string())
    }
}

fn fail(msg: &str) -> ! {
    eprintln!("{msg}");
    std::process::exit(1)
}

pub struct RefSource {
    pub ffmpeg: String,
    pub path: String,
    pub fps: f64,
    pub w: u32,
    pub h: u32,
    hw: AtomicBool,
}

impl RefSource {
    fn from(a: &Args) -> RefSource {
        RefSource {
            ffmpeg: a.opt("ffmpeg", "/opt/homebrew/bin/ffmpeg"),
            path: a.s("ref"),
            fps: a.n("fps"),
            w: a.n("width"),
            h: a.n("height"),
            hw: AtomicBool::new(true),
        }
    }

    /// Referenz-Frame idx (0-basiert) als RGBA8 in Analysegröße. Dekodierung per ffmpeg,
    /// wenn möglich hardwarebeschleunigt (VideoToolbox).
    pub fn frame(&self, idx: i64) -> Result<Vec<u8>, String> {
        let want = (self.w * self.h * 3) as usize;
        for attempt in 0..2 {
            let use_hw = self.hw.load(Ordering::Relaxed) && attempt == 0;
            let ss = ((idx as f64 - 0.25) / self.fps).max(0.0);
            let mut cmd = Command::new(&self.ffmpeg);
            cmd.args(["-v", "error", "-nostdin"]);
            if use_hw {
                cmd.args(["-hwaccel", "videotoolbox"]);
            }
            cmd.args(["-ss", &format!("{ss:.6}"), "-i", &self.path, "-frames:v", "1", "-vf",
                &format!("scale={}:{}:flags=area,format=rgb24", self.w, self.h), "-f", "rawvideo", "-"]);
            let out = cmd.stdout(Stdio::piped()).stderr(Stdio::piped()).output()
                .map_err(|e| format!("ffmpeg nicht startbar: {e}"))?;
            if out.stdout.len() == want {
                let mut rgba = Vec::with_capacity(want / 3 * 4);
                for px in out.stdout.chunks_exact(3) {
                    rgba.extend_from_slice(&[px[0], px[1], px[2], 255]);
                }
                return Ok(rgba);
            }
            if use_hw {
                self.hw.store(false, Ordering::Relaxed);   // ohne Hardware-Dekodierung erneut
                continue;
            }
            return Err(format!("Referenz-Frame {idx} nicht lesbar: {}", String::from_utf8_lossy(&out.stderr).trim()));
        }
        unreachable!()
    }
}

pub fn load_still(path: &Path) -> Result<(Vec<u8>, u32, u32), String> {
    let mut bytes = Vec::new();
    fs::File::open(path).and_then(|mut f| f.read_to_end(&mut bytes)).map_err(|e| format!("{}: {e}", path.display()))?;
    let img = image::load_from_memory(&bytes).map_err(|e| format!("{}: {e}", path.display()))?.to_rgba8();
    let (w, h) = img.dimensions();
    Ok((img.into_raw(), w, h))
}

pub fn still_path(dir: &Path, frame: i64) -> PathBuf {
    dir.join(format!("cf_{frame:08}.jpg"))
}

/// Kennzahlen eines Frames nach Abzug des Grundrauschens: (Mittelwert, Maximum) der Blöcke
pub fn stats(blocks: &[f32], floor: &[f32]) -> (f32, f32) {
    let mut sum = 0.0;
    let mut max: f32 = 0.0;
    for (b, f) in blocks.iter().zip(floor.iter()) {
        let v = (b - f).max(0.0);
        sum += v;
        max = max.max(v);
    }
    (sum / blocks.len().max(1) as f32, max)
}

pub fn read_floats(path: &Path) -> Result<Vec<f32>, String> {
    let s = fs::read_to_string(path).map_err(|e| format!("{}: {e}", path.display()))?;
    s.split_whitespace().map(|t| t.parse::<f32>().map_err(|e| e.to_string())).collect()
}

fn watch(a: &Args) {
    let dir = PathBuf::from(a.s("dir"));
    let calib = PathBuf::from(a.s("calib"));
    let ref_start: i64 = a.n("ref-start");
    let workers: usize = a.opt("workers", "1").parse().unwrap_or(1).clamp(1, 32);
    let lut_v = read_floats(&calib.join("lut.txt")).unwrap_or_else(|e| fail(&e));
    let floor = Arc::new(read_floats(&calib.join("floor.txt")).unwrap_or_else(|e| fail(&e)));
    if lut_v.len() != 256 || floor.len() != (BW * BH) as usize {
        fail("Kalibrierdaten unvollständig");
    }
    let mut lut = [0f32; 256];
    lut.copy_from_slice(&lut_v);
    let gpu = Arc::new(gpu::Gpu::new().unwrap_or_else(|e| fail(&e)));
    let src = Arc::new(RefSource::from(a));
    let results = Arc::new(Mutex::new(
        fs::OpenOptions::new().create(true).append(true).open(dir.join("results.txt")).unwrap_or_else(|e| fail(&e.to_string())),
    ));
    let queue: Arc<Mutex<VecDeque<i64>>> = Arc::new(Mutex::new(VecDeque::new()));
    let busy = Arc::new(Mutex::new(0usize));
    let abort = Arc::new(AtomicBool::new(false));

    let mut handles = Vec::new();
    for _ in 0..workers {
        let (q, gpu, src, res, floor, busy, abort, dir) =
            (queue.clone(), gpu.clone(), src.clone(), results.clone(), floor.clone(), busy.clone(), abort.clone(), dir.clone());
        handles.push(thread::spawn(move || loop {
            if abort.load(Ordering::Relaxed) {
                return;
            }
            let job = { q.lock().unwrap().pop_front() };
            let Some(frame) = job else {
                thread::sleep(Duration::from_millis(10));
                continue;
            };
            if frame < 0 {
                return; // Ende-Signal
            }
            *busy.lock().unwrap() += 1;
            let line = (|| -> Result<String, String> {
                let still = still_path(&dir, frame);
                let (rgba, sw, sh) = load_still(&still)?;
                let reference = src.frame(frame - ref_start)?;
                let c = gpu.compare(&rgba, sw, sh, &reference, src.w, src.h, Some(&lut), BW, BH, false);
                let (avg, max) = stats(&c.blocks, &floor);
                let _ = fs::remove_file(&still);
                Ok(format!("{frame} {avg:.4} {max:.4}\n"))
            })()
            .unwrap_or_else(|e| format!("{frame} ERR {}\n", e.replace('\n', " ")));
            let _ = fs::remove_file(dir.join(format!("cf_{frame:08}.ready")));
            {
                let mut f = res.lock().unwrap();
                let _ = f.write_all(line.as_bytes());
                let _ = f.flush();
            }
            *busy.lock().unwrap() -= 1;
        }));
    }

    let mut seen: HashSet<i64> = HashSet::new();
    loop {
        if dir.join("ABORT").exists() {
            abort.store(true, Ordering::Relaxed);
            break;
        }
        if let Ok(rd) = fs::read_dir(&dir) {
            let mut fresh: Vec<i64> = rd
                .filter_map(|e| e.ok())
                .filter_map(|e| {
                    let n = e.file_name().to_string_lossy().to_string();
                    n.strip_prefix("cf_")?.strip_suffix(".ready")?.parse::<i64>().ok()
                })
                .filter(|f| !seen.contains(f))
                .collect();
            fresh.sort();
            let mut q = queue.lock().unwrap();
            for f in fresh {
                seen.insert(f);
                q.push_back(f);
            }
        }
        let idle = queue.lock().unwrap().is_empty() && *busy.lock().unwrap() == 0;
        if idle && dir.join("STOP").exists() {
            // Ein letzter Blick, ob noch etwas angekommen ist
            let more = fs::read_dir(&dir).map(|rd| rd.filter_map(|e| e.ok())
                .any(|e| e.file_name().to_string_lossy().ends_with(".ready"))).unwrap_or(false);
            if !more {
                break;
            }
        }
        thread::sleep(Duration::from_millis(20));
    }
    {
        let mut q = queue.lock().unwrap();
        for _ in 0..workers {
            q.push_back(-1);
        }
    }
    for h in handles {
        let _ = h.join();
    }
}

fn main() {
    let argv: Vec<String> = std::env::args().collect();
    let cmd = argv.get(1).map(String::as_str).unwrap_or("");
    let a = Args::parse(&argv[2.min(argv.len())..]);
    match cmd {
        "calibrate" => calib::run(&a.0).unwrap_or_else(|e| fail(&e)),
        "watch" => watch(&a),
        "info" => match gpu::Gpu::new() {
            Ok(g) => println!("GPU: {}", g.adapter_name),
            Err(e) => fail(&e),
        },
        _ => fail("Befehl: calibrate | watch | info"),
    }
}
