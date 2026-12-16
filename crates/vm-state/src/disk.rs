// SPDX-License-Identifier: 0BSD
//! The disk as parts of 1 MiB: hashes, holes, and work on several CPUs.
use rustix::fs::{FallocateFlags, SeekFrom, fallocate, seek};
use rustix::io::Errno;
use std::fs::File;
use std::io;
use std::os::unix::fs::FileExt;
use std::sync::atomic::{AtomicUsize, Ordering};

pub const PART: u64 = 1 << 20;

/// The BLAKE3 hash of a part. A part of zeros has the hash of only zeros.
pub type Hash = [u8; 32];
pub const ZERO: Hash = [0; 32];

pub fn hash(data: &[u8]) -> Hash {
    if data.iter().all(|b| *b == 0) { ZERO } else { *blake3::hash(data).as_bytes() }
}

pub fn parts(size: u64) -> u64 {
    size.div_ceil(PART)
}

/// The length of part `i` of a disk of `size` bytes.
fn len(size: u64, i: u64) -> usize {
    (size - i * PART).min(PART) as usize
}

pub fn read(disk: &File, size: u64, i: u64) -> io::Result<Vec<u8>> {
    let mut b = vec![0; len(size, i)];
    disk.read_exact_at(&mut b, i * PART)?;
    Ok(b)
}

pub fn write(disk: &File, size: u64, i: u64, data: &[u8]) -> io::Result<()> {
    if data.len() != len(size, i) {
        return Err(io::Error::other(format!("part {i} has {} bytes, not {}", data.len(), len(size, i))));
    }
    disk.write_all_at(data, i * PART)
}

/// Make part `i` zeros: a hole, or written zeros where the host has no holes.
pub fn clear(disk: &File, size: u64, i: u64) -> io::Result<()> {
    let n = len(size, i);
    match fallocate(disk, FallocateFlags::PUNCH_HOLE | FallocateFlags::KEEP_SIZE, i * PART, n as u64) {
        Ok(()) => Ok(()),
        Err(_) => disk.write_all_at(&vec![0; n], i * PART),
    }
}

/// The parts that are not only holes. Each part, when the host cannot tell.
pub fn with_data(disk: &File, size: u64) -> Vec<u64> {
    let (mut v, mut at) = (Vec::new(), 0);
    while at < size {
        let from = match seek(disk, SeekFrom::Data(at)) {
            Ok(d) => d,
            Err(Errno::NXIO) => break,
            Err(_) => return (0..parts(size)).collect(),
        };
        let Ok(to) = seek(disk, SeekFrom::Hole(from)) else { return (0..parts(size)).collect() };
        let first = (from / PART).max(v.last().map_or(0, |l| l + 1));
        v.extend(first..parts(to.min(size)));
        at = to;
    }
    v
}

/// Run `f` for each item on up to 8 CPUs. The results come in the order of
/// the items. The first error ends the work.
pub fn each<T: Send>(items: &[u64], f: impl Fn(u64) -> io::Result<T> + Sync) -> io::Result<Vec<T>> {
    let next = AtomicUsize::new(0);
    let cpus = std::thread::available_parallelism().map_or(1, |n| n.get()).min(8);
    let work = || {
        let mut out = Vec::new();
        loop {
            let k = next.fetch_add(1, Ordering::Relaxed);
            let Some(i) = items.get(k) else { return Ok(out) };
            match f(*i) {
                Ok(r) => out.push((k, r)),
                Err(e) => {
                    next.store(items.len(), Ordering::Relaxed);
                    return Err(e);
                }
            }
        }
    };
    let mut all = Vec::with_capacity(items.len());
    std::thread::scope(|s| {
        let t: Vec<_> = (0..cpus).map(|_| s.spawn(work)).collect();
        for h in t {
            all.extend(h.join().map_err(|_| io::Error::other("a worker thread failed"))??);
        }
        io::Result::Ok(())
    })?;
    all.sort_by_key(|(k, _)| *k);
    Ok(all.into_iter().map(|(_, r)| r).collect())
}

/// The hash of each part that has data.
pub fn scan(disk: &File, size: u64) -> io::Result<Vec<(u64, Hash)>> {
    let v = with_data(disk, size);
    let h = each(&v, |i| Ok(hash(&read(disk, size, i)?)))?;
    Ok(v.into_iter().zip(h).filter(|(_, h)| *h != ZERO).collect())
}
