//! Cross-session resume records for RustDesk file streams (RDK-03).
//!
//! The wire keeps a 64 KiB block index (`FileTransferBlock.blk_id`, `FileTransferSendConfirmRequest.offset_blk`) and
//! every block is compressed on its own, so a transfer can continue at a block boundary. A record only describes a
//! prefix this side can vouch for:
//!
//! * download: the verified prefix itself is kept in `<key>.part` (copied out of the stage when an attempt fails)
//!   together with its SHA-256; a later attempt copies it back into the new empty stage only when the peer, the
//!   remote path, the file size and the modification time all match and the copy hashes to the recorded value;
//! * upload: the number of blocks this side sent for the same source size and time, the upper bound of any offset
//!   the receiver may offer.
//!
//! Any mismatch removes the record, so the caller transfers the whole file again. Names are hashed: no path, peer id
//! or address is written in clear. Records expire after seven days and at most `MAX_RECORDS` are kept per scope;
//! configuring another scope (another account) removes every other scope's records.
use sha2::{Digest, Sha256};
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::{FileExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, SystemTime};

pub(crate) const RESUME_BLOCK: u64 = 65536;
const MAGIC: &[u8; 8] = b"RDRSUM01";
const RECORD_LEN: usize = 8 + 1 + 8 + 32 + 32 + 32;
const MAX_RECORDS: usize = 16;
const MAX_AGE: Duration = Duration::from_secs(7 * 24 * 60 * 60);
/// Larger prefixes are not copied out of a failed stage: the copy would double the space a failure occupies.
pub(crate) const MAX_PREFIX_BYTES: u64 = 2 * 1024 * 1024 * 1024;

/// What a file connection needs to look up and keep resume records: the store and the peer's route.
#[derive(Clone, Debug)]
pub(crate) struct FileResumeContext {
    pub store: ResumeStore,
    pub route: String,
}
impl FileResumeContext {
    pub fn identity(&self, direction: Direction, remote_path: &str, size: u64, modified: u64) -> ResumeIdentity {
        ResumeIdentity { direction, route: self.route.clone(), remote_path: remote_path.to_owned(), size, modified }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Direction {
    Upload = 1,
    Download = 2,
}

/// Who and what a record belongs to. `route` names the peer (rendezvous host, port and peer id, or the direct host).
#[derive(Clone, Debug)]
pub(crate) struct ResumeIdentity {
    pub direction: Direction,
    pub route: String,
    pub remote_path: String,
    pub size: u64,
    pub modified: u64,
}
impl ResumeIdentity {
    fn material(&self) -> Sha256 {
        let mut hash = Sha256::new();
        hash.update(b"rd-file-resume-v1\0");
        hash.update([self.direction as u8]);
        hash.update((self.route.len() as u64).to_le_bytes());
        hash.update(self.route.as_bytes());
        hash.update((self.remote_path.len() as u64).to_le_bytes());
        hash.update(self.remote_path.as_bytes());
        hash
    }
    /// The file name: the same peer, direction and remote path map to one record whatever the file's metadata.
    fn key(&self) -> String {
        hex(&self.material().finalize()[..16])
    }
    /// The full identity including the file's size and time; a record with another digest is stale.
    fn digest(&self) -> [u8; 32] {
        let mut hash = self.material();
        hash.update(self.size.to_le_bytes());
        hash.update(self.modified.to_le_bytes());
        hash.finalize().into()
    }
    /// The highest block offset a resume may name: at least one byte must remain to be sent.
    pub fn resumable_blocks(&self, blocks: u64) -> bool {
        blocks > 0 && blocks.saturating_mul(RESUME_BLOCK) < self.size && blocks <= u32::MAX as u64
    }
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

struct Record {
    direction: u8,
    blocks: u64,
    identity: [u8; 32],
    prefix: [u8; 32],
}
impl Record {
    fn encode(&self) -> Vec<u8> {
        let mut out = Vec::with_capacity(RECORD_LEN);
        out.extend_from_slice(MAGIC);
        out.push(self.direction);
        out.extend_from_slice(&self.blocks.to_le_bytes());
        out.extend_from_slice(&self.identity);
        out.extend_from_slice(&self.prefix);
        let check: [u8; 32] = Sha256::digest(&out).into();
        out.extend_from_slice(&check);
        out
    }
    fn decode(bytes: &[u8]) -> Option<Self> {
        if bytes.len() != RECORD_LEN || &bytes[..8] != MAGIC {
            return None;
        }
        let body = &bytes[..RECORD_LEN - 32];
        if Sha256::digest(body).as_slice() != &bytes[RECORD_LEN - 32..] {
            return None;
        }
        Some(Self {
            direction: bytes[8],
            blocks: u64::from_le_bytes(bytes[9..17].try_into().ok()?),
            identity: bytes[17..49].try_into().ok()?,
            prefix: bytes[49..81].try_into().ok()?,
        })
    }
}

/// A resume directory for one account scope.
#[derive(Clone, Debug)]
pub(crate) struct ResumeStore {
    dir: PathBuf,
}

static STORE: Mutex<Option<ResumeStore>> = Mutex::new(None);
/// Serializes record changes within the process (two lanes may finish the same identity).
static WRITE_LOCK: Mutex<()> = Mutex::new(());

fn valid_scope(scope: &str) -> bool {
    !scope.is_empty()
        && scope.len() <= 64
        && scope.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

/// Points resume at `root/scope`, removing every other scope below `root`. An empty scope turns resume off and
/// removes everything below `root`. Returns false (resume off) when the folder cannot be prepared.
pub(crate) fn configure(root: &Path, scope: &str) -> bool {
    let Ok(mut current) = STORE.lock() else { return false };
    *current = None;
    if !root.is_absolute() || (!scope.is_empty() && !valid_scope(scope)) {
        return false;
    }
    if fs::create_dir_all(root).is_err() {
        return false;
    }
    if let Ok(entries) = fs::read_dir(root) {
        for entry in entries.flatten() {
            if entry.file_name().to_str() != Some(scope) {
                let path = entry.path();
                let _ = if path.is_dir() { fs::remove_dir_all(&path) } else { fs::remove_file(&path) };
            }
        }
    }
    if scope.is_empty() {
        return true;
    }
    let dir = root.join(scope);
    if fs::create_dir_all(&dir).is_err() {
        return false;
    }
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(&dir, fs::Permissions::from_mode(0o700));
    }
    let store = ResumeStore { dir };
    store.prune();
    *current = Some(store);
    true
}

/// The configured store, if resume is on.
pub(crate) fn configured() -> Option<ResumeStore> {
    STORE.lock().ok().and_then(|store| store.clone())
}

impl ResumeStore {
    #[cfg(test)]
    pub(crate) fn at(dir: PathBuf) -> Self {
        fs::create_dir_all(&dir).unwrap();
        Self { dir }
    }

    fn record_path(&self, key: &str) -> PathBuf {
        self.dir.join(format!("{key}.rec"))
    }
    fn part_path(&self, key: &str) -> PathBuf {
        self.dir.join(format!("{key}.part"))
    }

    /// Removes expired and surplus records, orphan prefixes and interrupted temporary files.
    fn prune(&self) {
        let Ok(entries) = fs::read_dir(&self.dir) else { return };
        let now = SystemTime::now();
        let mut records: Vec<(SystemTime, String)> = Vec::new();
        let mut parts: Vec<String> = Vec::new();
        for entry in entries.flatten() {
            let Some(name) = entry.file_name().to_str().map(str::to_owned) else { continue };
            let modified = entry.metadata().and_then(|m| m.modified()).unwrap_or(SystemTime::UNIX_EPOCH);
            let expired = now.duration_since(modified).map(|age| age > MAX_AGE).unwrap_or(false);
            if let Some(key) = name.strip_suffix(".rec") {
                if expired {
                    self.remove_key(key);
                } else {
                    records.push((modified, key.to_owned()));
                }
            } else if let Some(key) = name.strip_suffix(".part") {
                parts.push(key.to_owned());
            } else {
                let _ = fs::remove_file(entry.path());
            }
        }
        records.sort();
        while records.len() > MAX_RECORDS {
            let (_, key) = records.remove(0);
            self.remove_key(&key);
        }
        for key in parts {
            if !records.iter().any(|(_, k)| *k == key) {
                let _ = fs::remove_file(self.part_path(&key));
            }
        }
    }

    fn remove_key(&self, key: &str) {
        let _ = fs::remove_file(self.record_path(key));
        let _ = fs::remove_file(self.part_path(key));
    }

    /// Forgets the record of this peer, direction and remote path.
    pub(crate) fn clear(&self, identity: &ResumeIdentity) {
        let _guard = WRITE_LOCK.lock();
        self.remove_key(&identity.key());
    }

    fn write_atomic(&self, path: &Path, bytes: &[u8]) -> io::Result<()> {
        let temp = path.with_extension("tmp");
        let mut file = OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&temp)?;
        file.write_all(bytes)?;
        file.sync_all()?;
        fs::rename(&temp, path)
    }

    /// A record for this exact identity, or None; any stale or damaged record is removed.
    fn load(&self, identity: &ResumeIdentity) -> Option<Record> {
        let key = identity.key();
        let path = self.record_path(&key);
        let mut bytes = Vec::new();
        let metadata = fs::metadata(&path).ok()?;
        let fresh = SystemTime::now()
            .duration_since(metadata.modified().ok()?)
            .map(|age| age <= MAX_AGE)
            .unwrap_or(true);
        let record = File::open(&path)
            .ok()
            .and_then(|f| f.take(RECORD_LEN as u64 + 1).read_to_end(&mut bytes).ok())
            .and_then(|_| Record::decode(&bytes));
        match record {
            Some(record)
                if fresh
                    && record.direction == identity.direction as u8
                    && record.identity == identity.digest()
                    && identity.resumable_blocks(record.blocks) =>
            {
                Some(record)
            }
            _ => {
                let _guard = WRITE_LOCK.lock();
                self.remove_key(&key);
                None
            }
        }
    }

    /// Upload: how many blocks an earlier attempt sent for this source, if a record matches.
    pub(crate) fn upload_blocks(&self, identity: &ResumeIdentity) -> Option<u64> {
        debug_assert_eq!(identity.direction, Direction::Upload);
        self.load(identity).map(|record| record.blocks)
    }

    /// Upload: remembers that `blocks` whole blocks were sent.
    pub(crate) fn store_upload(&self, identity: &ResumeIdentity, blocks: u64) -> io::Result<()> {
        let _guard = WRITE_LOCK.lock();
        let key = identity.key();
        if !identity.resumable_blocks(blocks) {
            self.remove_key(&key);
            return Ok(());
        }
        let record = Record { direction: Direction::Upload as u8, blocks, identity: identity.digest(), prefix: [0; 32] };
        self.write_atomic(&self.record_path(&key), &record.encode())?;
        drop(_guard);
        self.prune();
        Ok(())
    }

    /// Download: copies the first `blocks` blocks of `stage` out as the prefix of a later attempt.
    pub(crate) fn store_download(&self, identity: &ResumeIdentity, blocks: u64, stage: &File) -> io::Result<()> {
        let _guard = WRITE_LOCK.lock();
        let key = identity.key();
        self.remove_key(&key);
        let bytes = blocks.saturating_mul(RESUME_BLOCK);
        if !identity.resumable_blocks(blocks) || bytes > MAX_PREFIX_BYTES || stage.metadata()?.len() < bytes {
            return Ok(());
        }
        let part = self.part_path(&key);
        let temp = part.with_extension("tmp");
        let result = (|| -> io::Result<[u8; 32]> {
            let out = OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&temp)?;
            let hash = copy_hashed(stage, &out, bytes)?;
            out.sync_all()?;
            fs::rename(&temp, &part)?;
            Ok(hash)
        })();
        let prefix = match result {
            Ok(prefix) => prefix,
            Err(error) => {
                let _ = fs::remove_file(&temp);
                return Err(error);
            }
        };
        let record = Record { direction: Direction::Download as u8, blocks, identity: identity.digest(), prefix };
        if let Err(error) = self.write_atomic(&self.record_path(&key), &record.encode()) {
            self.remove_key(&key);
            return Err(error);
        }
        drop(_guard);
        self.prune();
        Ok(())
    }

    /// Download: copies a matching verified prefix into the empty `stage` and returns its block count. Returns 0,
    /// with the stage left empty and the record removed, when nothing matches or the stored copy fails its hash.
    pub(crate) fn restore_download(&self, identity: &ResumeIdentity, stage: &File) -> io::Result<u64> {
        debug_assert_eq!(identity.direction, Direction::Download);
        if stage.metadata()?.len() != 0 {
            return Ok(0);
        }
        let Some(record) = self.load(identity) else { return Ok(0) };
        let key = identity.key();
        let bytes = record.blocks * RESUME_BLOCK;
        let restored = File::open(self.part_path(&key)).and_then(|part| {
            if part.metadata()?.len() != bytes {
                return Err(io::Error::new(io::ErrorKind::InvalidData, "resume prefix length"));
            }
            copy_hashed(&part, stage, bytes)
        });
        match restored {
            Ok(hash) if hash == record.prefix => {
                stage.set_len(bytes)?;
                Ok(record.blocks)
            }
            _ => {
                stage.set_len(0)?;
                let _guard = WRITE_LOCK.lock();
                self.remove_key(&key);
                Ok(0)
            }
        }
    }
}

/// Copies `bytes` from the start of `from` to the start of `to`, returning the SHA-256 of what was copied.
fn copy_hashed(from: &File, to: &File, bytes: u64) -> io::Result<[u8; 32]> {
    let mut hash = Sha256::new();
    let mut buffer = vec![0u8; 1024 * 1024];
    let mut offset = 0u64;
    while offset < bytes {
        let want = (bytes - offset).min(buffer.len() as u64) as usize;
        from.read_exact_at(&mut buffer[..want], offset)?;
        hash.update(&buffer[..want]);
        to.write_all_at(&buffer[..want], offset)?;
        offset += want as u64;
    }
    Ok(hash.finalize().into())
}

#[cfg(test)]
mod tests {
    use super::*;

    pub(crate) fn temp_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "rd-resume-{}-{}-{}",
            name,
            std::process::id(),
            crate::safe_diagnostics::sensitive_id(&format!("{:?}", std::time::Instant::now()))
        ));
        let _ = fs::remove_dir_all(&dir);
        dir
    }
    fn stage(bytes: &[u8]) -> File {
        let path = temp_dir("stage");
        let file = OpenOptions::new().read(true).write(true).create_new(true).open(&path).unwrap();
        fs::remove_file(path).unwrap();
        file.write_all_at(bytes, 0).unwrap();
        file
    }
    fn identity(direction: Direction, size: u64) -> ResumeIdentity {
        ResumeIdentity {
            direction,
            route: "rs.example:21116|123456789".into(),
            remote_path: "C:\\Users\\qa\\big.bin".into(),
            size,
            modified: 1_700_000_000,
        }
    }

    #[test]
    fn download_prefix_round_trips_and_any_identity_change_falls_back_to_zero() {
        let dir = temp_dir("dl");
        let store = ResumeStore::at(dir.clone());
        let data: Vec<u8> = (0..(5 * RESUME_BLOCK)).map(|i| (i % 251) as u8).collect();
        let id = identity(Direction::Download, data.len() as u64 + 10);
        store.store_download(&id, 3, &stage(&data)).unwrap();
        // Nothing in clear on disk.
        for entry in fs::read_dir(&dir).unwrap() {
            let name = entry.unwrap().file_name().into_string().unwrap();
            assert!(!name.contains("big") && !name.contains("123456789"), "{name}");
        }
        let target = stage(&[]);
        assert_eq!(store.restore_download(&id, &target).unwrap(), 3);
        let mut copy = vec![0; 3 * RESUME_BLOCK as usize];
        target.read_exact_at(&mut copy, 0).unwrap();
        assert_eq!(copy, data[..copy.len()]);
        assert_eq!(target.metadata().unwrap().len(), 3 * RESUME_BLOCK);

        for change in 0..4 {
            store.store_download(&id, 3, &stage(&data)).unwrap();
            let mut other = id.clone();
            match change {
                0 => other.size += 1,
                1 => other.modified += 1,
                2 => other.route.push('x'),
                _ => other.remote_path.push('x'),
            }
            let target = stage(&[]);
            assert_eq!(store.restore_download(&other, &target).unwrap(), 0, "change {change}");
            assert_eq!(target.metadata().unwrap().len(), 0);
        }
    }

    #[test]
    fn damaged_prefix_or_record_is_removed_and_never_restored() {
        let store = ResumeStore::at(temp_dir("damaged"));
        let data = vec![7u8; 4 * RESUME_BLOCK as usize];
        let id = identity(Direction::Download, data.len() as u64 + 1);
        store.store_download(&id, 2, &stage(&data)).unwrap();
        let part = store.part_path(&id.key());
        OpenOptions::new().write(true).open(&part).unwrap().write_all_at(b"x", 70_000).unwrap();
        let target = stage(&[]);
        assert_eq!(store.restore_download(&id, &target).unwrap(), 0);
        assert_eq!(target.metadata().unwrap().len(), 0);
        assert!(!part.exists() && !store.record_path(&id.key()).exists());

        store.store_download(&id, 2, &stage(&data)).unwrap();
        let record = store.record_path(&id.key());
        let mut bytes = fs::read(&record).unwrap();
        bytes[10] ^= 1;
        fs::write(&record, bytes).unwrap();
        assert_eq!(store.restore_download(&id, &stage(&[])).unwrap(), 0);
        assert!(!record.exists());
    }

    #[test]
    fn upload_records_bound_offsets_and_reject_complete_or_empty_prefixes() {
        let store = ResumeStore::at(temp_dir("ul"));
        let id = identity(Direction::Upload, 10 * RESUME_BLOCK);
        assert_eq!(store.upload_blocks(&id), None);
        store.store_upload(&id, 5).unwrap();
        assert_eq!(store.upload_blocks(&id), Some(5));
        let mut moved = id.clone();
        moved.modified += 1;
        assert_eq!(store.upload_blocks(&moved), None);
        // The stale record went away with the mismatch.
        assert_eq!(store.upload_blocks(&id), None);
        store.store_upload(&id, 10).unwrap();
        assert_eq!(store.upload_blocks(&id), None, "a complete file has nothing to resume");
        store.store_upload(&id, 0).unwrap();
        assert_eq!(store.upload_blocks(&id), None);
        // A download record never answers an upload question.
        let download = ResumeIdentity { direction: Direction::Download, ..id.clone() };
        store.store_download(&download, 2, &stage(&vec![1; 3 * RESUME_BLOCK as usize])).unwrap();
        assert_eq!(store.upload_blocks(&id), None);
    }

    #[test]
    fn store_keeps_a_bounded_number_of_records() {
        let store = ResumeStore::at(temp_dir("bounded"));
        for n in 0..(MAX_RECORDS + 5) {
            let mut id = identity(Direction::Upload, 10 * RESUME_BLOCK);
            id.remote_path = format!("/f{n}");
            store.store_upload(&id, 1).unwrap();
        }
        let count = fs::read_dir(&store.dir).unwrap().count();
        assert_eq!(count, MAX_RECORDS);
    }

    #[test]
    fn configure_scopes_to_one_account_and_empty_scope_turns_resume_off() {
        let root = temp_dir("scopes");
        assert!(configure(&root, "acct_a"));
        let a = configured().unwrap();
        let id = identity(Direction::Upload, 10 * RESUME_BLOCK);
        a.store_upload(&id, 2).unwrap();
        assert!(configure(&root, "acct_b"));
        assert!(!root.join("acct_a").exists(), "another account's records are removed");
        assert_eq!(configured().unwrap().upload_blocks(&id), None);
        assert!(!configure(&root, "../escape"));
        assert!(configured().is_none());
        assert!(!configure(Path::new("relative"), "acct"));
        assert!(configure(&root, ""));
        assert!(configured().is_none());
        assert_eq!(fs::read_dir(&root).unwrap().count(), 0);
    }
}
