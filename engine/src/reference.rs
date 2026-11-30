//! Dekodiert Frames der Offline-Referenz mit ffmpeg (VideoToolbox, wenn möglich).
//!
//! Statt pro Frame ffmpeg neu zu starten und zu suchen, hält jeder Leser einen
//! laufenden Dekoder-Stream. Liegt der gewünschte Frame kurz voraus, wird einfach
//! weitergelesen (aufeinanderfolgende Frames kosten nur Millisekunden); bei Sprüngen
//! wird neu gesucht. Ein kleiner Cache fängt leicht vertauschte Reihenfolgen ab.

use std::collections::VecDeque;
use std::io::Read;
use std::process::{Child, ChildStdout, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;

const READ_AHEAD: i64 = 96; // so weit wird vorgelesen statt neu gesucht
const CACHE: usize = 24;

struct Reader {
    child: Option<(Child, ChildStdout)>,
    next: i64,
    cache: VecDeque<(i64, Vec<u8>)>,
}

impl Drop for Reader {
    fn drop(&mut self) {
        if let Some((mut c, _)) = self.child.take() {
            let _ = c.kill();
            let _ = c.wait();
        }
    }
}

pub struct RefPool {
    ffmpeg: String,
    path: String,
    fps: f64,
    w: u32,
    h: u32,
    hw: AtomicBool,
    readers: Vec<Mutex<Reader>>,
    pick: Mutex<usize>,
}

impl RefPool {
    pub fn new(ffmpeg: String, path: String, fps: f64, w: u32, h: u32, readers: usize) -> RefPool {
        RefPool {
            ffmpeg, path, fps, w, h,
            hw: AtomicBool::new(true),
            readers: (0..readers.max(1)).map(|_| Mutex::new(Reader { child: None, next: -1, cache: VecDeque::new() })).collect(),
            pick: Mutex::new(0),
        }
    }

    fn spawn(&self, idx: i64, hw: bool) -> Result<(Child, ChildStdout), String> {
        let ss = ((idx as f64 - 0.25) / self.fps).max(0.0);
        let mut cmd = Command::new(&self.ffmpeg);
        cmd.args(["-v", "error", "-nostdin"]);
        if hw {
            cmd.args(["-hwaccel", "videotoolbox"]);
        }
        cmd.args(["-ss", &format!("{ss:.6}"), "-i", &self.path, "-an", "-sn", "-dn", "-vf",
            &format!("scale={}:{}:flags=area,format=rgba", self.w, self.h), "-f", "rawvideo", "-"]);
        let mut child = cmd.stdout(Stdio::piped()).stderr(Stdio::null()).spawn().map_err(|e| format!("ffmpeg: {e}"))?;
        let out = child.stdout.take().ok_or("ffmpeg ohne Ausgabe")?;
        Ok((child, out))
    }

    /// Leser wählen: einer, dessen Stream kurz vor idx steht – sonst reihum.
    fn choose(&self, idx: i64) -> usize {
        for (i, r) in self.readers.iter().enumerate() {
            if let Ok(r) = r.try_lock() {
                if r.cache.iter().any(|(f, _)| *f == idx) || (r.child.is_some() && idx >= r.next && idx - r.next <= READ_AHEAD) {
                    return i;
                }
            }
        }
        let mut p = self.pick.lock().unwrap();
        *p = (*p + 1) % self.readers.len();
        *p
    }

    /// Referenz-Frame idx (0-basiert) als RGBA8 in Analysegröße
    pub fn frame(&self, idx: i64) -> Result<Vec<u8>, String> {
        if idx < 0 {
            return Err(format!("Referenz beginnt erst später (Frame {idx})"));
        }
        let size = (self.w * self.h * 4) as usize;
        let mut r = self.readers[self.choose(idx)].lock().unwrap();
        if let Some((_, v)) = r.cache.iter().find(|(f, _)| *f == idx) {
            return Ok(v.clone());
        }
        for attempt in 0..2 {
            let hw = self.hw.load(Ordering::Relaxed) && attempt == 0;
            if attempt > 0 || r.child.is_none() || idx < r.next || idx - r.next > READ_AHEAD {
                r.child = None;
                r.child = Some(self.spawn(idx, hw)?);
                r.next = idx;
                r.cache.clear();
            }
            let mut ok = true;
            while r.next <= idx {
                let mut buf = vec![0u8; size];
                let res = r.child.as_mut().map(|(_, out)| out.read_exact(&mut buf));
                if !matches!(res, Some(Ok(()))) {
                    ok = false;
                    break;
                }
                let n = r.next;
                r.cache.push_back((n, buf));
                if r.cache.len() > CACHE {
                    r.cache.pop_front();
                }
                r.next += 1;
            }
            if ok {
                if let Some((_, v)) = r.cache.iter().find(|(f, _)| *f == idx) {
                    return Ok(v.clone());
                }
            }
            r.child = None;
            if hw {
                self.hw.store(false, Ordering::Relaxed); // ohne Hardware-Dekodierung erneut
                continue;
            }
            return Err(format!("Referenz-Frame {idx} nicht lesbar (hinter dem Ende?)"));
        }
        Err(format!("Referenz-Frame {idx} nicht lesbar"))
    }
}
