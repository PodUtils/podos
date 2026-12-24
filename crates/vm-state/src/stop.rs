// SPDX-License-Identifier: 0BSD
//! Stop all host processes of a guest for a moment. A guard, a second
//! process, lets them go on when this one is killed in between.
use rustix::process::{Pid, Signal, kill_process};
use std::collections::BTreeSet;
use std::fs::{read_dir, read_to_string};
use std::io::{self, BufRead, Write};
use std::os::unix::fs::MetadataExt;
use std::os::unix::process::CommandExt;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

/// Whether the process `pid` runs the program `exe`.
pub fn runs(pid: i32, exe: &str) -> io::Result<bool> {
    let want = std::fs::metadata(exe)?;
    Ok(std::fs::metadata(format!("/proc/{pid}/exe")).is_ok_and(|m| (m.dev(), m.ino()) == (want.dev(), want.ino())))
}

/// The processes that run the program `exe`.
fn of_program(exe: &str) -> io::Result<BTreeSet<i32>> {
    let mut v = BTreeSet::new();
    for e in read_dir("/proc")? {
        let Some(pid) = e?.file_name().to_str().and_then(|n| n.parse::<i32>().ok()) else { continue };
        if runs(pid, exe)? {
            v.insert(pid);
        }
    }
    Ok(v)
}

/// Each thread is stopped, or the process is gone.
fn is_stopped(pid: i32) -> bool {
    let Ok(dir) = read_dir(format!("/proc/{pid}/task")) else { return true };
    dir.flatten().all(|t| {
        let Ok(s) = read_to_string(t.path().join("stat")) else { return true };
        // The name of the program can hold spaces and parentheses.
        let state = s.rsplit_once(") ").map_or("", |(_, r)| r);
        state.starts_with(['T', 't', 'Z', 'X'])
    })
}

fn signal(pid: i32, s: Signal) {
    if let Some(p) = Pid::from_raw(pid) {
        let _ = kill_process(p, s);
    }
}

pub struct Stopped {
    pids: BTreeSet<i32>,
    guard: Child,
    since: Instant,
}

impl Stopped {
    /// `None`: they did not all stand still within `limit`, for example because
    /// one waits for the disk, and they go on.
    pub fn new(exe: &str, limit: Option<Duration>) -> io::Result<Option<Stopped>> {
        let guard = Command::new("/proc/self/exe").arg("guard").stdin(Stdio::piped()).process_group(0).spawn()?;
        let mut s = Stopped { pids: BTreeSet::new(), guard, since: Instant::now() };
        // A process can start another one until it stands still. So only a
        // list made after all of them stand still is complete.
        loop {
            let still = s.pids.iter().all(|p| is_stopped(*p));
            let new: Vec<i32> = of_program(exe)?.difference(&s.pids).copied().collect();
            if still && new.is_empty() {
                break;
            }
            for pid in &new {
                let to = s.guard.stdin.as_mut().ok_or_else(|| io::Error::other("no guard"))?;
                writeln!(to, "{pid}")?;
                signal(*pid, Signal::STOP);
                s.pids.insert(*pid);
            }
            if limit.is_some_and(|l| s.since.elapsed() > l) {
                return Ok(None);
            }
            if s.since.elapsed() > Duration::from_secs(5) {
                return Err(io::Error::other("the processes of the guest do not stop"));
            }
            std::thread::sleep(Duration::from_micros(200));
        }
        if s.pids.is_empty() {
            return Err(io::Error::other(format!("no process runs {exe}")));
        }
        Ok(Some(s))
    }

    /// The time that they stand still by now.
    pub fn so_far(&self) -> Duration {
        self.since.elapsed()
    }

    /// Let them go on. The time that they stood still.
    pub fn go(mut self) -> io::Result<Duration> {
        let t = self.since.elapsed();
        match self.guard.try_wait()? {
            None => Ok(t),
            Some(_) => Err(io::Error::other("the guest stood still too long, and the guard let it go on")),
        }
    }
}

impl Drop for Stopped {
    fn drop(&mut self) {
        for p in &self.pids {
            signal(*p, Signal::CONT);
        }
        drop(self.guard.stdin.take());
        let _ = self.guard.wait();
    }
}

/// The guard: read process numbers until the end of the input, or for 20 s,
/// then let them all go on.
pub fn guard() {
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        for l in io::stdin().lock().lines().map_while(Result::ok) {
            let _ = tx.send(l.parse::<i32>().unwrap_or(0));
        }
    });
    let end = Instant::now() + Duration::from_secs(20);
    let mut pids = Vec::new();
    while let Ok(p) = rx.recv_timeout(end.saturating_duration_since(Instant::now())) {
        pids.push(p);
    }
    for p in pids.into_iter().filter(|p| *p > 1) {
        signal(p, Signal::CONT);
    }
}
