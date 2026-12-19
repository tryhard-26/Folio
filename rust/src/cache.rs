use sha2::{Digest, Sha256};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

pub struct ThumbnailCache {
    root: PathBuf,
}

impl ThumbnailCache {
    pub fn new(root: PathBuf) -> Self {
        let _ = fs::create_dir_all(&root);
        Self { root }
    }

    fn key_path(&self, path: &str, modified_unix: i64, size_bytes: u64, max_px: u32) -> PathBuf {
        let mut hasher = Sha256::new();
        hasher.update(path.as_bytes());
        hasher.update(b"|");
        hasher.update(modified_unix.to_le_bytes());
        hasher.update(size_bytes.to_le_bytes());
        hasher.update(max_px.to_le_bytes());
        let digest = hasher.finalize();

        let hex = hex_encode(&digest);
        let shard = &hex[0..2];
        self.root.join(shard).join(format!("{hex}.thumb"))
    }

    pub fn get(
        &self,
        path: &str,
        modified_unix: i64,
        size_bytes: u64,
        max_px: u32,
    ) -> Option<Vec<u8>> {
        let target = self.key_path(path, modified_unix, size_bytes, max_px);
        fs::read(&target).ok()
    }

    pub fn put(
        &self,
        path: &str,
        modified_unix: i64,
        size_bytes: u64,
        max_px: u32,
        data: &[u8],
    ) {
        let target = self.key_path(path, modified_unix, size_bytes, max_px);
        if let Some(parent) = target.parent() {
            if fs::create_dir_all(parent).is_err() {
                return;
            }
        }
        let tmp = target.with_extension("tmp");
        if fs::write(&tmp, data).is_ok() {
            let _ = fs::rename(&tmp, &target);
        } else {
            let _ = fs::remove_file(&tmp);
        }
    }

    pub fn prune(&self, max_bytes: u64) {
        let mut entries: Vec<(PathBuf, u64, SystemTime)> = Vec::new();
        let mut total: u64 = 0;

        collect_files(&self.root, &mut entries, &mut total);
        if total <= max_bytes {
            return;
        }

        // Oldest modified first
        entries.sort_by_key(|(_, _, mtime)| *mtime);

        let target_bytes = max_bytes * 8 / 10;
        for (path, size, _) in entries {
            if total <= target_bytes {
                break;
            }
            if fs::remove_file(&path).is_ok() {
                total = total.saturating_sub(size);
            }
        }
    }
}

fn collect_files(dir: &Path, out: &mut Vec<(PathBuf, u64, SystemTime)>, total: &mut u64) {
    let Ok(read_dir) = fs::read_dir(dir) else {
        return;
    };
    for entry in read_dir.flatten() {
        let path = entry.path();
        if let Ok(meta) = entry.metadata() {
            if meta.is_dir() {
                collect_files(&path, out, total);
            } else if meta.is_file() {
                let len = meta.len();
                let mtime = meta.modified().unwrap_or(SystemTime::UNIX_EPOCH);
                *total = total.saturating_add(len);
                out.push((path, len, mtime));
            }
        }
    }
}

fn hex_encode(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut s = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        s.push(HEX[(b >> 4) as usize] as char);
        s.push(HEX[(b & 0x0f) as usize] as char);
    }
    s
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn stores_reads_and_prunes_thumbnails() {
        let dir = tempdir().unwrap();
        let cache = ThumbnailCache::new(dir.path().to_path_buf());

        assert!(cache.get("/tmp/a.jpg", 100, 200, 320).is_none());
        cache.put("/tmp/a.jpg", 100, 200, 320, &[1, 2, 3, 4, 5]);
        assert_eq!(cache.get("/tmp/a.jpg", 100, 200, 320), Some(vec![1, 2, 3, 4, 5]));
        // Different mtime misses cache
        assert!(cache.get("/tmp/a.jpg", 101, 200, 320).is_none());

        cache.put("/tmp/b.jpg", 100, 200, 320, &[9; 100]);
        cache.prune(50);
        // After pruning under 50 bytes, at least one entry is removed
        let remaining = cache.get("/tmp/a.jpg", 100, 200, 320).is_some() as u8
            + cache.get("/tmp/b.jpg", 100, 200, 320).is_some() as u8;
        assert!(remaining < 2);
    }
}
