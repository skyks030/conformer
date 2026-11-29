//! conformer-engine – vergleicht Viewer-Bilder aus Resolve mit der Offline-Referenz.
//!
//!   conformer-engine watch --dir D --ref R --ref-start S --fps 24 --width W --height H [--workers N] [--ffmpeg P]
//!       verarbeitet jedes cf_<frame>.jpg, sobald cf_<frame>.ready existiert, schreibt
//!       "<frame> <übereinstimmung%> <ms_bild> <ms_referenz> <ms_gpu> <ms_metrik>" nach results.txt
//!       und löscht das Bild. Ende bei Datei STOP (nach der Warteschlange) bzw. sofort bei ABORT.
//!   conformer-engine check --still F --frame N --ref R --ref-start S --fps 24 --width W --height H
//!       vergleicht ein einzelnes Bild, Ausgabe wie oben auf stdout.
//!   conformer-engine bench --dir D --first N --count C ... [--workers N]
//!       misst den Durchsatz mit vorhandenen Bildern (ohne sie zu löschen).
//!   conformer-engine info

mod gpu;
mod metric;
mod reference;

use reference::RefPool;
use std::collections::{HashMap, HashSet, VecDeque};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

struct Args(HashMap<String, String>);
impl Args {
    fn parse(v: &[String]) -> Args {
        let mut m = HashMap::new();
        let mut i = 0;
        while i < v.len() {
            if let Some(k) = v[i].strip_prefix("--") {
                m.insert(k.to_string(), v.get(i + 1).cloned().unwrap_or_default());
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

fn ms(t: Instant) -> f64 {
    t.elapsed().as_secs_f64() * 1000.0
}

pub fn load_still(path: &Path) -> Result<(Vec<u8>, u32, u32), String> {
    let bytes = fs::read(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let img = image::load_from_memory(&bytes).map_err(|e| format!("{}: {e}", path.display()))?.to_rgba8();
    let (w, h) = img.dimensions();
    Ok((img.into_raw(), w, h))
}

struct Engine {
    gpu: gpu::Gpu,
    refs: RefPool,
    ref_start: i64,
    w: u32,
    h: u32,
}

impl Engine {
    fn from(a: &Args, readers: usize) -> Engine {
        let (w, h) = (a.n("width"), a.n("height"));
        Engine {
            gpu: gpu::Gpu::new().unwrap_or_else(|e| fail(&e)),
            refs: RefPool::new(a.opt("ffmpeg", "/opt/homebrew/bin/ffmpeg"), a.s("ref"), a.n("fps"), w, h, readers),
            ref_start: a.n("ref-start"),
            w,
            h,
        }
    }

    /// Ein Frame: Ergebniszeile "<frame> <sim> <ms_bild> <ms_ref> <ms_gpu> <ms_metrik>"
    fn compare(&self, still: &Path, frame: i64) -> Result<String, String> {
        let t = Instant::now();
        let (rgba, sw, sh) = load_still(still)?;
        let t_still = ms(t);
        let t = Instant::now();
        let reference = self.refs.frame(frame - self.ref_start)?;
        let t_ref = ms(t);
        let t = Instant::now();
        let (a, b) = self.gpu.lumas(&rgba, sw, sh, &reference, self.w, self.h);
        let t_gpu = ms(t);
        let t = Instant::now();
        let sim = metric::similarity(&a, &b);
        let t_metric = ms(t);
        Ok(format!("{frame} {sim:.3} {t_still:.1} {t_ref:.1} {t_gpu:.1} {t_metric:.1}\n"))
    }
}

pub fn still_path(dir: &Path, frame: i64) -> PathBuf {
    dir.join(format!("cf_{frame:08}.jpg"))
}

fn run_pool(engine: Arc<Engine>, dir: PathBuf, workers: usize, frames: Option<Vec<i64>>, delete: bool) {
    let results = Arc::new(Mutex::new(
        fs::OpenOptions::new().create(true).append(true).open(dir.join("results.txt")).unwrap_or_else(|e| fail(&e.to_string())),
    ));
    let queue: Arc<Mutex<VecDeque<i64>>> = Arc::new(Mutex::new(VecDeque::new()));
    let busy = Arc::new(Mutex::new(0usize));
    let abort = Arc::new(AtomicBool::new(false));
    let mut handles = Vec::new();
    for _ in 0..workers {
        let (q, eng, res, busy, abort, dir) = (queue.clone(), engine.clone(), results.clone(), busy.clone(), abort.clone(), dir.clone());
        handles.push(thread::spawn(move || loop {
            if abort.load(Ordering::Relaxed) {
                return;
            }
            let job = {
                let mut q = q.lock().unwrap();
                let j = q.pop_front();
                if j.is_some() {
                    *busy.lock().unwrap() += 1;
                }
                j
            };
            let Some(frame) = job else {
                thread::sleep(Duration::from_millis(2));
                continue;
            };
            if frame < 0 {
                *busy.lock().unwrap() -= 1;
                return;
            }
            let still = still_path(&dir, frame);
            let line = eng.compare(&still, frame).unwrap_or_else(|e| format!("{frame} ERR {}\n", e.replace('\n', " ")));
            if delete {
                let _ = fs::remove_file(&still);
                let _ = fs::remove_file(dir.join(format!("cf_{frame:08}.ready")));
            }
            {
                let mut f = res.lock().unwrap();
                let _ = f.write_all(line.as_bytes());
                let _ = f.flush();
            }
            *busy.lock().unwrap() -= 1;
        }));
    }

    if let Some(list) = frames {
        // bench: feste Liste
        queue.lock().unwrap().extend(list);
        while !(queue.lock().unwrap().is_empty() && *busy.lock().unwrap() == 0) {
            thread::sleep(Duration::from_millis(2));
        }
    } else {
        let mut seen: HashSet<i64> = HashSet::new();
        loop {
            if dir.join("ABORT").exists() || !dir.exists() {
                abort.store(true, Ordering::Relaxed);
                break;
            }
            if let Ok(rd) = fs::read_dir(&dir) {
                let mut fresh: Vec<i64> = rd
                    .filter_map(|e| e.ok())
                    .filter_map(|e| e.file_name().to_string_lossy().strip_prefix("cf_")?.strip_suffix(".ready")?.parse::<i64>().ok())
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
                break;
            }
            thread::sleep(Duration::from_millis(3));
        }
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
        "watch" => {
            let workers: usize = a.opt("workers", "1").parse().unwrap_or(1).clamp(1, 32);
            let engine = Arc::new(Engine::from(&a, workers));
            run_pool(engine, PathBuf::from(a.s("dir")), workers, None, true);
        }
        "bench" => {
            let workers: usize = a.opt("workers", "1").parse().unwrap_or(1).clamp(1, 32);
            let engine = Arc::new(Engine::from(&a, workers));
            let (first, count): (i64, i64) = (a.n("first"), a.n("count"));
            let t = Instant::now();
            run_pool(engine, PathBuf::from(a.s("dir")), workers, Some((first..first + count).collect()), false);
            let secs = t.elapsed().as_secs_f64();
            println!("{count} Frames, {workers} Worker: {secs:.2} s = {:.1} fps", count as f64 / secs);
        }
        "check" => {
            let engine = Engine::from(&a, 1);
            match engine.compare(Path::new(&a.s("still")), a.n("frame")) {
                Ok(l) => print!("{l}"),
                Err(e) => fail(&e),
            }
        }
        "info" => match gpu::Gpu::new() {
            Ok(g) => println!("GPU: {}", g.adapter_name),
            Err(e) => fail(&e),
        },
        _ => fail("Befehl: watch | check | bench | info"),
    }
}
