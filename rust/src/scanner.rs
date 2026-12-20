use crate::media::{classify_path, MediaItem, MediaKind};
use serde::{Deserialize, Serialize};
use std::cmp::Ordering;
use std::fs;
use std::path::Path;
use std::time::UNIX_EPOCH;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum)]
pub enum SortField {
    Name,
    DateModified,
    Size,
    Kind,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum)]
pub enum SortDirection {
    Ascending,
    Descending,
}

pub fn scan_directory(dir: &Path) -> Result<Vec<MediaItem>, std::io::Error> {
    let mut items = Vec::new();
    let entries = fs::read_dir(dir)?;
    for entry in entries.flatten() {
        let path = entry.path();
        if let Some(name_os) = path.file_name() {
            if let Some(name_str) = name_os.to_str() {
                if name_str.starts_with('.') {
                    continue;
                }
            }
        }
        if let Some(item) = build_folder_or_media_item(&path) {
            items.push(item);
        }
    }
    Ok(items)
}

pub fn build_folder_or_media_item(path: &Path) -> Option<MediaItem> {
    let meta = fs::metadata(path).ok()?;
    if meta.is_dir() {
        // Treat .app / .bundle / .rtfd packages as non-browsable unless explicitly opened
        if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
            let lower = ext.to_ascii_lowercase();
            if matches!(lower.as_str(), "app" | "bundle" | "framework" | "kext" | "pkg" | "photoslibrary") {
                return None;
            }
        }
        let name = path.file_name()?.to_string_lossy().into_owned();
        let modified_unix = meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_secs() as i64)
            .unwrap_or(0);
        let created_unix = meta
            .created()
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_secs() as i64)
            .unwrap_or(modified_unix);

        return Some(MediaItem {
            path: path.to_string_lossy().into_owned(),
            name,
            extension: String::new(),
            kind: MediaKind::Folder,
            size_bytes: 0,
            modified_unix,
            created_unix,
        });
    }
    build_media_item(path)
}

pub fn build_media_item(path: &Path) -> Option<MediaItem> {
    let kind = classify_path(path)?;
    let meta = fs::metadata(path).ok()?;
    if !meta.is_file() {
        return None;
    }

    let name = path.file_name()?.to_string_lossy().into_owned();
    let extension = path
        .extension()
        .map(|e| e.to_string_lossy().to_ascii_lowercase())
        .unwrap_or_default();

    let modified_unix = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);

    let created_unix = meta
        .created()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs() as i64)
        .unwrap_or(modified_unix);

    Some(MediaItem {
        path: path.to_string_lossy().into_owned(),
        name,
        extension,
        kind,
        size_bytes: meta.len(),
        modified_unix,
        created_unix,
    })
}

pub fn sort_media_items(items: &mut [MediaItem], field: SortField, direction: SortDirection) {
    items.sort_by(|a, b| {
        // Always keep folders before files
        let a_is_dir = a.kind == MediaKind::Folder;
        let b_is_dir = b.kind == MediaKind::Folder;
        if a_is_dir != b_is_dir {
            return if a_is_dir {
                Ordering::Less
            } else {
                Ordering::Greater
            };
        }

        let ord = match field {
            SortField::Name => natural_cmp(&a.name, &b.name),
            SortField::DateModified => a
                .modified_unix
                .cmp(&b.modified_unix)
                .then_with(|| natural_cmp(&a.name, &b.name)),
            SortField::Size => a
                .size_bytes
                .cmp(&b.size_bytes)
                .then_with(|| natural_cmp(&a.name, &b.name)),
            SortField::Kind => kind_rank(a.kind)
                .cmp(&kind_rank(b.kind))
                .then_with(|| a.extension.cmp(&b.extension))
                .then_with(|| natural_cmp(&a.name, &b.name)),
        };
        match direction {
            SortDirection::Ascending => ord,
            SortDirection::Descending => ord.reverse(),
        }
    });
}

fn kind_rank(kind: MediaKind) -> u8 {
    match kind {
        MediaKind::Folder => 0,
        MediaKind::Image => 1,
        MediaKind::Video => 2,
        MediaKind::Audio => 3,
    }
}

pub fn filter_media_items(items: &[MediaItem], query: &str) -> Vec<MediaItem> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return items.to_vec();
    }
    let tokens: Vec<String> = trimmed
        .split_whitespace()
        .map(|t| t.to_ascii_lowercase())
        .collect();

    items
        .iter()
        .filter(|item| {
            let lower_name = item.name.to_ascii_lowercase();
            tokens.iter().all(|tok| lower_name.contains(tok))
        })
        .cloned()
        .collect()
}

/// Natural case-insensitive comparison matching Finder order (e.g. img2 < img10).
pub fn natural_cmp(a: &str, b: &str) -> Ordering {
    let mut ai = a.chars().peekable();
    let mut bi = b.chars().peekable();

    loop {
        match (ai.peek(), bi.peek()) {
            (None, None) => return Ordering::Equal,
            (None, Some(_)) => return Ordering::Less,
            (Some(_), None) => return Ordering::Greater,
            (Some(&ac), Some(&bc)) => {
                if ac.is_ascii_digit() && bc.is_ascii_digit() {
                    let mut an = String::new();
                    while let Some(&c) = ai.peek() {
                        if c.is_ascii_digit() {
                            an.push(c);
                            ai.next();
                        } else {
                            break;
                        }
                    }
                    let mut bn = String::new();
                    while let Some(&c) = bi.peek() {
                        if c.is_ascii_digit() {
                            bn.push(c);
                            bi.next();
                        } else {
                            break;
                        }
                    }
                    let a_trimmed = an.trim_start_matches('0');
                    let b_trimmed = bn.trim_start_matches('0');
                    let num_ord = a_trimmed
                        .len()
                        .cmp(&b_trimmed.len())
                        .then_with(|| a_trimmed.cmp(b_trimmed))
                        .then_with(|| an.len().cmp(&bn.len()));
                    if num_ord != Ordering::Equal {
                        return num_ord;
                    }
                } else {
                    let al = ac.to_ascii_lowercase();
                    let bl = bc.to_ascii_lowercase();
                    ai.next();
                    bi.next();
                    if al != bl {
                        return al.cmp(&bl);
                    }
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs::File;
    use tempfile::tempdir;

    #[test]
    fn natural_sort_orders_numbers_properly() {
        let mut names = vec!["img10.jpg", "img2.jpg", "img1.jpg", "Img20.jpg"];
        names.sort_by(|a, b| natural_cmp(a, b));
        assert_eq!(names, vec!["img1.jpg", "img2.jpg", "img10.jpg", "Img20.jpg"]);
    }

    #[test]
    fn scans_subfolders_and_filters_directory() {
        let dir = tempdir().unwrap();
        fs::create_dir(dir.path().join("dir1")).unwrap();
        fs::create_dir(dir.path().join("dir2")).unwrap();
        fs::create_dir(dir.path().join(".hidden_dir")).unwrap();
        File::create(dir.path().join("alpha.jpg")).unwrap();
        File::create(dir.path().join("beta.mp4")).unwrap();
        File::create(dir.path().join("gamma.flac")).unwrap();
        File::create(dir.path().join("notes.txt")).unwrap();
        File::create(dir.path().join(".hidden.jpg")).unwrap();

        let mut items = scan_directory(dir.path()).unwrap();
        assert_eq!(items.len(), 5);
        sort_media_items(&mut items, SortField::Name, SortDirection::Ascending);
        assert_eq!(items[0].name, "dir1");
        assert_eq!(items[0].kind, MediaKind::Folder);
        assert_eq!(items[1].name, "dir2");
        assert_eq!(items[2].name, "alpha.jpg");
        assert_eq!(items[3].name, "beta.mp4");
        assert_eq!(items[4].name, "gamma.flac");

        let filtered = filter_media_items(&items, "mp4");
        assert_eq!(filtered.len(), 1);
        assert_eq!(filtered[0].name, "beta.mp4");
    }

    #[test]
    fn scans_and_sorts_5000_items_within_one_second() {
        let dir = tempdir().unwrap();
        let exts = ["jpg", "png", "heic", "mp4", "mov", "mp3", "flac"];
        for i in 0..5000 {
            let ext = exts[i % exts.len()];
            File::create(dir.path().join(format!("item_{i}.{ext}"))).unwrap();
        }

        let start = std::time::Instant::now();
        let mut items = scan_directory(dir.path()).unwrap();
        sort_media_items(&mut items, SortField::Name, SortDirection::Ascending);
        let elapsed = start.elapsed();

        assert_eq!(items.len(), 5000);
        assert_eq!(items[0].name, "item_0.jpg");
        assert_eq!(items[1].name, "item_1.png");
        assert!(
            elapsed.as_millis() < 1000,
            "scanning and sorting 5000 items took {}ms",
            elapsed.as_millis()
        );
    }
}
