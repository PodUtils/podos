// SPDX-License-Identifier: 0BSD
//! The map of changed parts that the kernel of the guest keeps
//! (`ubd.dirty=FILE`, the comment in `arch/um/drivers/ubd_dirty.c`).
use crate::disk::PART;
use crate::stop;
use std::fs::{File, OpenOptions, read_to_string};
use std::io;
use std::os::unix::fs::FileExt;

pub struct Map {
    memory: File,
    at: u64,
    len: usize,
    /// The size of the disk that the guest knows, in bytes.
    pub size: u64,
    /// It differs at each boot of the guest.
    pub nonce: String,
}

fn bad(what: &str) -> io::Error {
    io::Error::other(format!("the map of changed parts: {what}"))
}

impl Map {
    /// `Ok(None)`: the guest that wrote `file` does not run. The line names a
    /// process and one of its files, and marks are written there: so `file` is no
    /// link, and the process runs `program`.
    pub fn open(file: &str, program: &str) -> io::Result<Option<Map>> {
        if std::fs::symlink_metadata(file).is_ok_and(|m| !m.is_file()) {
            return Err(bad("it is no file"));
        }
        let line = match read_to_string(file) {
            Ok(l) => l,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
            Err(e) => return Err(e),
        };
        let w: Vec<&str> = line.split_whitespace().collect();
        let ["podos-ubd-dirty", "1", pid, fd, at, len, shift, disk, nonce] = w[..] else {
            return Err(bad("the file has another format"));
        };
        let num = |s: &str| s.parse::<u64>().map_err(|_| bad("the file has another format"));
        let size = num(disk)?;
        if 1 << num(shift)?.min(63) != PART || num(len)? != size.div_ceil(PART) {
            return Err(bad("the file has another format"));
        }
        let owner = i32::try_from(num(pid)?).map_err(|_| bad("the file has another format"))?;
        if !stop::runs(owner, program)? {
            return Ok(None);
        }
        let path = format!("/proc/{owner}/fd/{}", num(fd)?);
        let Ok(memory) = OpenOptions::new().read(true).write(true).open(path) else { return Ok(None) };
        let mut head = [0; 16];
        // The process can have ended, and its number can be of another one.
        if memory.read_exact_at(&mut head, num(at)?).is_err() || head != *nonce.as_bytes() {
            return Ok(None);
        }
        Ok(Some(Map { memory, at: num(at)? + 16, len: num(len)? as usize, size, nonce: nonce.into() }))
    }

    /// The parts that changed since the last call. Copy them after this call.
    pub fn take(&self) -> io::Result<Vec<u64>> {
        let mut b = vec![0; self.len];
        self.memory.read_exact_at(&mut b, self.at)?;
        let v: Vec<u64> = (0..self.len as u64).filter(|i| b[*i as usize] != 0).collect();
        for i in &v {
            self.memory.write_all_at(&[0], self.at + i)?;
        }
        Ok(v)
    }

    /// Mark these parts again: a save that ends early has not kept them.
    pub fn put_back(&self, parts: impl IntoIterator<Item = u64>) -> io::Result<()> {
        parts.into_iter().try_for_each(|i| self.memory.write_all_at(&[1], self.at + i))
    }

    pub fn count(&self) -> io::Result<usize> {
        let mut b = vec![0; self.len];
        self.memory.read_exact_at(&mut b, self.at)?;
        Ok(b.iter().filter(|x| **x != 0).count())
    }
}
