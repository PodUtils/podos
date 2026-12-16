// SPDX-License-Identifier: 0BSD
//! The directory that holds one complete state of a disk:
//!
//! - `base`: the hash of each part of the released image;
//! - `manifest`: the size, the generation, and the hash of each part that
//!   differs from the image;
//! - `parts/AAAA/NNNNNNNN`: these parts, one file for each;
//! - `new/`: a save that is not complete. It is thrown away;
//! - `commit/`: a save that is complete. The next command finishes it.
use crate::disk::{Hash, PART, ZERO, each, hash};
use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, File};
use std::io::{self, ErrorKind};
use std::path::{Path, PathBuf};

pub type Parts = BTreeMap<u64, Hash>;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Manifest {
    pub size: u64,
    /// The name of the image, for a person and for the error messages.
    pub image: String,
    /// The hash of the file `base`.
    pub base: String,
    pub generation: u64,
    pub time: u64,
    /// The map of changed parts that this state goes on from.
    pub nonce: String,
    /// The parts that differ from the image.
    pub parts: Parts,
}

fn bad(what: String) -> io::Error {
    io::Error::new(ErrorKind::InvalidData, what)
}

fn hex(h: &Hash) -> String {
    if *h == ZERO { "0".into() } else { blake3::Hash::from_bytes(*h).to_hex().to_string() }
}

fn unhex(s: &str) -> Option<Hash> {
    if s == "0" { Some(ZERO) } else { blake3::Hash::from_hex(s).ok().map(|h| *h.as_bytes()) }
}

fn lines(parts: &Parts) -> String {
    parts.iter().map(|(i, h)| format!("{i} {}\n", hex(h))).collect()
}

/// A text with its own hash in the last line.
fn seal(text: String) -> String {
    let h = blake3::hash(text.as_bytes()).to_hex();
    format!("{text}end {h}\n")
}

/// The fields and the parts of a sealed text.
fn unseal(text: &str, name: &str) -> io::Result<(BTreeMap<String, String>, Parts)> {
    let fault = |w: &str| bad(format!("{name} is damaged: {w}"));
    let (body, end) = text.rsplit_once("end ").ok_or_else(|| fault("it has no last line"))?;
    if end.trim_end() != blake3::hash(body.as_bytes()).to_hex().as_str() {
        return Err(fault("the hash of its text is another one"));
    }
    let (mut f, mut p) = (BTreeMap::new(), Parts::new());
    for l in body.lines() {
        let (k, v) = l.split_once(' ').ok_or_else(|| fault("a line has no value"))?;
        match k.parse::<u64>() {
            Ok(i) => drop(p.insert(i, unhex(v).ok_or_else(|| fault("a hash is wrong"))?)),
            Err(_) => drop(f.insert(k.to_owned(), v.to_owned())),
        }
    }
    Ok((f, p))
}

impl Manifest {
    fn text(&self) -> String {
        seal(format!(
            "podos-vm-state 1\nsize {}\npart {PART}\nimage {}\nbase {}\ngeneration {}\ntime {}\nnonce {}\n{}",
            self.size,
            self.image,
            self.base,
            self.generation,
            self.time,
            self.nonce,
            lines(&self.parts)
        ))
    }

    fn parse(text: &str) -> io::Result<Manifest> {
        let (f, parts) = unseal(text, "the manifest")?;
        let get = |k: &str| f.get(k).cloned().ok_or_else(|| bad(format!("the manifest has no line \"{k}\"")));
        let num = |k: &str| get(k)?.parse::<u64>().map_err(|_| bad(format!("the manifest: \"{k}\" is no number")));
        if get("podos-vm-state")? != "1" || num("part")? != PART {
            return Err(bad("the manifest has a format that this program does not know".into()));
        }
        Ok(Manifest {
            size: num("size")?,
            image: get("image")?,
            base: get("base")?,
            generation: num("generation")?,
            time: num("time")?,
            nonce: get("nonce")?,
            parts,
        })
    }
}

pub struct State {
    dir: PathBuf,
    _lock: File,
}

fn gone(r: io::Result<()>) -> io::Result<()> {
    match r {
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(()),
        r => r,
    }
}

impl State {
    /// Open the directory for this process only, and finish a save that was
    /// complete when its process ended.
    pub fn open(dir: &str) -> io::Result<State> {
        let dir = PathBuf::from(dir);
        if !dir.join("base").is_file() && !dir.join("manifest").is_file() {
            return Err(io::Error::other(format!("{} holds no state (vm-state init makes one)", dir.display())));
        }
        let lock = File::create(dir.join("lock"))?;
        lock.try_lock().map_err(|_| io::Error::other("another vm-state works on this state"))?;
        let s = State { dir, _lock: lock };
        s.finish()?;
        Ok(s)
    }

    pub fn init(dir: &str, image: &str, size: u64, parts: &Parts) -> io::Result<()> {
        fs::create_dir_all(dir)?;
        let base = Path::new(dir).join("base");
        if base.exists() {
            return Err(io::Error::other(format!("{dir} holds a state already")));
        }
        let t = Path::new(dir).join("base.tmp");
        fs::write(&t, seal(format!("podos-vm-base 1\nsize {size}\nimage {image}\n{}", lines(parts))))?;
        fs::rename(t, base)
    }

    /// The image: its name, its size, its parts, and the hash of the list.
    pub fn base(&self) -> io::Result<(String, u64, Parts, String)> {
        let text = fs::read_to_string(self.dir.join("base"))?;
        let (f, parts) = unseal(&text, "the list of the image")?;
        let size = f
            .get("size")
            .and_then(|s| s.parse().ok())
            .ok_or_else(|| bad("the list of the image has no size".into()))?;
        let list = blake3::hash(text.as_bytes()).to_hex().to_string();
        Ok((f.get("image").cloned().unwrap_or_default(), size, parts, list))
    }

    pub fn manifest(&self) -> io::Result<Option<Manifest>> {
        match fs::read_to_string(self.dir.join("manifest")) {
            Ok(t) => Manifest::parse(&t).map(Some),
            Err(e) if e.kind() == ErrorKind::NotFound => Ok(None),
            Err(e) => Err(e),
        }
    }

    fn part(&self, i: u64) -> PathBuf {
        self.dir.join(format!("parts/{:04}/{i:08}", i / 1024))
    }

    /// Part `i` of the state, with its hash checked.
    pub fn read(&self, i: u64, want: &Hash) -> io::Result<Vec<u8>> {
        let p = self.part(i);
        let b = fs::read(&p).map_err(|e| bad(format!("{}: {e}", p.display())))?;
        if hash(&b) != *want {
            return Err(bad(format!("{} is damaged", p.display())));
        }
        Ok(b)
    }

    pub fn verify(&self, m: &Manifest) -> io::Result<u64> {
        if self.base()?.3 != m.base {
            return Err(bad("the manifest and the list of the image do not belong together".into()));
        }
        let v: Vec<u64> = m.parts.iter().filter(|(_, h)| **h != ZERO).map(|(i, _)| *i).collect();
        Ok(each(&v, |i| Ok(self.read(i, &m.parts[&i])?.len() as u64))?.iter().sum())
    }

    /// A save begins. `true`: the save before it did not end, so what it took
    /// from the map of changed parts is lost.
    pub fn begin(&self) -> io::Result<bool> {
        let new = self.dir.join("new");
        let left = new.exists();
        if left {
            fs::remove_dir_all(&new)?;
        }
        fs::create_dir(&new)?;
        Ok(left)
    }

    pub fn stage(&self, i: u64, data: &[u8]) -> io::Result<()> {
        fs::write(self.dir.join(format!("new/{i:08}")), data)
    }

    pub fn unstage(&self, i: u64) -> io::Result<()> {
        gone(fs::remove_file(self.dir.join(format!("new/{i:08}"))))
    }

    /// Nothing changed: no new generation.
    pub fn abandon(&self) -> io::Result<()> {
        fs::remove_dir_all(self.dir.join("new"))
    }

    /// The save is complete from the moment of the rename on.
    pub fn commit(&self, m: &Manifest) -> io::Result<()> {
        fs::write(self.dir.join("new/manifest"), m.text())?;
        fs::rename(self.dir.join("new"), self.dir.join("commit"))?;
        self.finish()
    }

    fn finish(&self) -> io::Result<()> {
        let commit = self.dir.join("commit");
        let m = match fs::read_to_string(commit.join("manifest")) {
            Ok(t) => Manifest::parse(&t)?,
            // After the last rename, only the empty directory can be left.
            Err(e) if e.kind() == ErrorKind::NotFound => return gone(fs::remove_dir(&commit)),
            Err(e) => return Err(e),
        };
        for e in fs::read_dir(&commit)? {
            let e = e?;
            let Some(i) = e.file_name().to_str().and_then(|n| n.parse::<u64>().ok()) else { continue };
            let to = self.part(i);
            fs::create_dir_all(to.parent().unwrap_or(&self.dir))?;
            fs::rename(e.path(), to)?;
        }
        let keep: BTreeSet<u64> = m.parts.iter().filter(|(_, h)| **h != ZERO).map(|(i, _)| *i).collect();
        for i in self.manifest()?.map(|m| m.parts).unwrap_or_default().into_keys().filter(|i| !keep.contains(i)) {
            gone(fs::remove_file(self.part(i)))?;
        }
        fs::rename(commit.join("manifest"), self.dir.join("manifest"))?;
        gone(fs::remove_dir(&commit))
    }
}
