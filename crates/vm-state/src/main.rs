// SPDX-License-Identifier: 0BSD
//! Keep the state of a running VM disk as a directory of parts, and put it
//! back on a fresh image (`vm/STATE.md`).
mod disk;
mod map;
mod state;
mod stop;

use disk::{Hash, ZERO, each, hash, scan};
use map::Map;
use state::{Manifest, Parts, State};
use std::collections::{BTreeMap, BTreeSet};
use std::fs::{File, OpenOptions};
use std::io::{self, ErrorKind};
use std::process::ExitCode;
use std::time::{Duration, Instant, SystemTime};

const USAGE: &str = "usage:
  vm-state init IMAGE STATE NAME        STATE is of this unpacked, unmodified image, with a NAME for messages
  vm-state save DISK STATE [--map FILE --program KERNEL [--still MS]]
                                        bring STATE up to date. FILE is that of ubd.dirty=, KERNEL the program
                                        that runs the guest. Without both, nothing may write to DISK.
                                        When the guest would stand still for longer than MS milliseconds,
                                        nothing is saved and the exit code is 3
  vm-state restore STATE DISK           DISK, the same unmodified image, becomes the disk of STATE
  vm-state verify STATE                 read each part and compare its hash
  vm-state show STATE                   the facts of STATE
exit codes: 0 done, 1 a fault, 2 the state is damaged or the image is another one,
  3 nothing is saved: the guest would stand still for too long, 64 usage";

/// As many parts as one pause copies into memory.
const FEW: usize = 64;

/// As many parts are read between two looks at the clock while the guest stands.
const STEP: usize = 8;

/// The guest that a save reads while it runs.
struct Live {
    map: String,
    program: String,
    /// The longest time that it may stand still.
    limit: Option<Duration>,
}

/// The guest would stand still for too long, so nothing was saved.
#[derive(Debug)]
struct TooLong(String);

impl std::fmt::Display for TooLong {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

impl std::error::Error for TooLong {}

struct Save<'a> {
    disk: File,
    size: u64,
    state: &'a State,
    base: Parts,
    old: Parts,
    /// What this save has seen: each part that it read, and its hash.
    seen: BTreeMap<u64, Hash>,
    /// The time that one part took in the last copy that had enough of them.
    pace: Duration,
}

impl Save<'_> {
    /// The hash of part `i` in the state as it was before this save.
    fn before(&self, i: u64) -> Hash {
        *self.old.get(&i).or_else(|| self.base.get(&i)).unwrap_or(&ZERO)
    }

    /// Take the contents of one part into the new state.
    fn keep(&self, i: u64, data: &[u8]) -> io::Result<(u64, Hash)> {
        let h = hash(data);
        if h == self.before(i) || h == ZERO || Some(&h) == self.base.get(&i) {
            self.state.unstage(i)?; // an earlier pass can have put it there
        } else {
            self.state.stage(i, data)?;
        }
        Ok((i, h))
    }

    fn copy(&mut self, v: &[u64]) -> io::Result<()> {
        let t = Instant::now();
        let r = each(v, |i| self.keep(i, &disk::read(&self.disk, self.size, i)?))?;
        self.seen.extend(r);
        if v.len() >= STEP || self.pace.is_zero() {
            self.pace = t.elapsed() / v.len().max(1) as u32;
        }
        Ok(())
    }

    /// Every part that can differ: those with data, and those that had data.
    fn all(&self) -> Vec<u64> {
        let mut s: BTreeSet<u64> = disk::with_data(&self.disk, self.size).into_iter().collect();
        s.extend(self.base.keys().chain(self.old.keys()).filter(|i| **i < disk::parts(self.size)));
        s.into_iter().collect()
    }

    /// The parts that differ from the image, after this save.
    fn parts(&self) -> Parts {
        let mut p = self.old.clone();
        p.extend(&self.seen);
        p.retain(|i, h| *i < disk::parts(self.size) && self.base.get(i).unwrap_or(&ZERO) != h);
        p
    }
}

fn save(disk: &str, dir: &str, live: Option<Live>) -> io::Result<String> {
    for _ in 0..3 {
        if let Some(done) = try_save(disk, dir, &live)? {
            return Ok(done);
        }
    }
    Err(io::Error::other("the disk of the guest grew, or the guest started again, during each of three saves"))
}

/// `None`: the disk grew meanwhile, or the guest started again. The state is as before, and the next save
/// reads the whole disk, because the marks that this one took are lost.
fn try_save(disk: &str, dir: &str, live: &Option<Live>) -> io::Result<Option<String>> {
    let t0 = Instant::now();
    let state = State::open(dir)?;
    let (image, _, base, list) = state.base()?;
    let old = state.manifest()?;
    let file = File::open(disk)?;
    let length = file.metadata()?.len();
    let map = match live {
        Some(l) => Map::open(&l.map, &l.program)?
            .ok_or_else(|| io::Error::other("no guest runs with this map of changed parts"))?
            .into(),
        None => None::<Map>,
    };
    // The file can be larger than the disk: the guest has not taken the new size yet.
    let size = map.as_ref().map_or(length, |m| m.size);
    if size > length {
        return Err(io::Error::other("the map of changed parts: it is of another disk"));
    }
    let last = old.clone().unwrap_or_default();
    let mut s = Save {
        disk: file,
        size,
        state: &state,
        base,
        old: last.parts.clone(),
        seen: BTreeMap::new(),
        pace: Duration::ZERO,
    };
    let lost = state.begin()?;
    let mut stood = Duration::ZERO;
    let mut expected = Duration::ZERO;
    let mut how = "read all";
    if let (Some(map), Some(live)) = (&map, live) {
        let first = map.take()?;
        // The map knows all changes only since its guest started.
        if !lost && old.is_some() && map.nonce == last.nonce && size == last.size {
            how = "by the map";
            s.copy(&first)?;
        } else {
            s.copy(&s.all())?;
        }
        let mut before = usize::MAX;
        for _ in 0..8 {
            let n = map.count()?;
            if n <= FEW / 2 || n >= before {
                break;
            }
            before = n;
            s.copy(&map.take()?)?;
        }
        let left = map.count()?;
        expected = s.pace * left as u32;
        // The marks that this save took are of changes that it does not keep.
        let refuse = |s: &Save, more: &[u64], why: String| -> io::Result<Option<String>> {
            map.put_back(s.seen.keys().chain(more).copied())?;
            if !lost {
                state.abandon()?;
            }
            Err(io::Error::other(TooLong(format!("nothing is saved: {why}"))))
        };
        if let Some(limit) = live.limit.filter(|l| expected > *l) {
            let (t, limit) = (expected.as_millis(), limit.as_millis());
            let why = format!("{left} MiB are left, and the machine would stand still for {t} ms, not {limit} ms");
            return refuse(&s, &[], why);
        }
        let Some(still) = stop::Stopped::new(&live.program, live.limit)? else {
            return refuse(&s, &[], "the machine did not stop in time: it waits for its disk".into());
        };
        // Another start of the guest, or a disk that grew: what was copied is of no
        // one moment.
        let now =
            Map::open(&live.map, &live.program)?.ok_or_else(|| io::Error::other("the guest ended during the save"))?;
        if now.nonce != map.nonce || now.size != size {
            return Ok(None);
        }
        let v = map.take()?;
        let (few, many) = v.split_at(v.len().min(FEW));
        let late = || live.limit.is_some_and(|l| still.so_far() > l);
        let (mut held, mut cut) = (Vec::new(), false);
        for step in few.chunks(STEP) {
            cut = cut || late();
            if !cut {
                held.extend(each(step, |i| Ok((i, disk::read(&s.disk, size, i)?)))?);
            }
        }
        for step in many.chunks(STEP) {
            cut = cut || late();
            if !cut {
                s.copy(step)?;
            }
        }
        stood = still.go()?;
        if cut {
            let why = format!("the machine stood still for {} ms, and more than that was left", stood.as_millis());
            return refuse(&s, &v, why);
        }
        for (i, data) in held {
            let r = s.keep(i, &data)?;
            s.seen.insert(r.0, r.1);
        }
    } else {
        s.copy(&s.all())?;
    }
    let changed = s.seen.iter().filter(|(i, h)| s.before(**i) != **h).count();
    let now = SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or(0, |d| d.as_secs());
    let parts = s.parts();
    let held = parts.values().filter(|h| **h != ZERO).count();
    let nonce = map.map_or("-".into(), |m| m.nonce);
    let generation = if changed == 0 && size == last.size && nonce == last.nonce && old.is_some() {
        state.abandon()?;
        last.generation
    } else {
        let generation = last.generation + 1;
        state.commit(&Manifest { size, image, base: list, generation, time: now, nonce, parts })?;
        generation
    };
    Ok(Some(format!(
        "saved {}: {changed} MiB changed, {held} MiB held, the machine stood still for {:.0} ms \
         (generation {generation}, {how}, {} ms expected, {} ms in all)",
        utc(now),
        (stood.as_secs_f64() * 1e3).ceil(),
        expected.as_millis(),
        t0.elapsed().as_millis()
    )))
}

/// A time as `2026-12-16 21:20 UTC`.
fn utc(t: u64) -> String {
    // The days to a date in the Gregorian calendar, with years from March on.
    let z = t / 86400 + 719_468;
    let era = z / 146_097;
    let doe = z % 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let (d, m) = (doy - (153 * mp + 2) / 5 + 1, if mp < 10 { mp + 3 } else { mp - 9 });
    let y = yoe + era * 400 + u64::from(m <= 2);
    format!("{y}-{m:02}-{d:02} {:02}:{:02} UTC", t / 3600 % 24, t / 60 % 60)
}

#[cfg(test)]
#[test]
fn dates() {
    for (t, s) in [
        (0, "1970-01-01 00:00 UTC"),
        (951_782_399, "2000-02-28 23:59 UTC"),
        (951_782_400, "2000-02-29 00:00 UTC"),
        (951_868_800, "2000-03-01 00:00 UTC"),
        (1_798_761_540, "2026-12-31 23:59 UTC"),
        (1_798_761_600, "2027-01-01 00:00 UTC"),
    ] {
        assert_eq!(utc(t), s);
    }
}

fn complete(state: &State) -> io::Result<Manifest> {
    state.manifest()?.ok_or_else(|| io::Error::other("there is no complete save"))
}

fn restore(dir: &str, path: &str) -> io::Result<String> {
    let t0 = Instant::now();
    let state = State::open(dir)?;
    let m = complete(&state)?;
    let (image, size, base, list) = state.base()?;
    let refuse = |w: String| io::Error::new(ErrorKind::InvalidData, w);
    if list != m.base {
        return Err(refuse("the manifest and the list of the image do not belong together".into()));
    }
    let disk = OpenOptions::new().read(true).write(true).open(path)?;
    if disk.metadata()?.len() != size || scan(&disk, size)?.into_iter().collect::<Parts>() != base {
        return Err(refuse(format!("{path} is not the unmodified image {image}")));
    }
    let put = || {
        disk.set_len(m.size)?;
        let v: Vec<u64> = m.parts.keys().copied().collect();
        each(&v, |i| match &m.parts[&i] {
            &ZERO => disk::clear(&disk, m.size, i),
            h => disk::write(&disk, m.size, i, &state.read(i, h)?),
        })
    };
    if let Err(e) = put() {
        // Half a state must not start.
        disk.set_len(0)?;
        return Err(io::Error::new(e.kind(), format!("{e}; {path} is empty now")));
    }
    Ok(format!(
        "generation {}: {} parts on the image {image}, {} ms",
        m.generation,
        m.parts.len(),
        t0.elapsed().as_millis()
    ))
}

fn init(image: &str, dir: &str, name: &str) -> io::Result<String> {
    if name.is_empty() || name.contains(char::is_whitespace) {
        return Err(io::Error::other("NAME must be one word"));
    }
    let f = File::open(image)?;
    let size = f.metadata()?.len();
    let parts: Parts = scan(&f, size)?.into_iter().collect();
    State::init(dir, name, size, &parts)?;
    Ok(format!("{dir}: the image {name} has {} parts with data", parts.len()))
}

fn show(dir: &str) -> io::Result<String> {
    let m = complete(&State::open(dir)?)?;
    let n = m.parts.values().filter(|h| **h != ZERO).count();
    Ok(format!(
        "generation {}\ntime {} ({})\nimage {}\nsize {}\nparts {} ({n} with data)",
        m.generation,
        m.time,
        utc(m.time),
        m.image,
        m.size,
        m.parts.len()
    ))
}

fn run(a: &[&str]) -> Option<io::Result<String>> {
    Some(match a {
        ["init", image, dir, name] => init(image, dir, name),
        ["save", disk, dir] => save(disk, dir, None),
        ["save", disk, dir, "--map", m, "--program", p, limit @ ..] => {
            let limit = match limit {
                [] => None,
                ["--still", ms] => Some(Duration::from_millis(ms.parse().ok()?)),
                _ => return None,
            };
            save(disk, dir, Some(Live { map: m.to_string(), program: p.to_string(), limit }))
        }
        ["restore", dir, disk] => restore(dir, disk),
        ["verify", dir] => State::open(dir).and_then(|s| {
            let m = complete(&s)?;
            Ok(format!("generation {}: {} bytes in {} parts are right", m.generation, s.verify(&m)?, m.parts.len()))
        }),
        ["show", dir] => show(dir),
        _ => return None,
    })
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let a: Vec<&str> = args.iter().map(String::as_str).collect();
    if a == ["guard"] {
        stop::guard();
        return ExitCode::SUCCESS;
    }
    match run(&a) {
        Some(Ok(s)) => {
            println!("vm-state: {s}");
            ExitCode::SUCCESS
        }
        Some(Err(e)) => {
            eprintln!("vm-state: {e}");
            ExitCode::from(match e.kind() {
                ErrorKind::InvalidData => 2,
                _ if e.get_ref().is_some_and(|r| r.is::<TooLong>()) => 3,
                _ => 1,
            })
        }
        None => {
            eprintln!("{USAGE}");
            ExitCode::from(64)
        }
    }
}
