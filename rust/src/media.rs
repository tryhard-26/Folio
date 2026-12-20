use serde::{Deserialize, Serialize};
use std::path::Path;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize, uniffi::Enum)]
pub enum MediaKind {
    Folder,
    Image,
    Video,
    Audio,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Record)]
pub struct MediaItem {
    pub path: String,
    pub name: String,
    pub extension: String,
    pub kind: MediaKind,
    pub size_bytes: u64,
    pub modified_unix: i64,
    pub created_unix: i64,
}

pub const IMAGE_EXTENSIONS: &[&str] = &[
    "jpg", "jpeg", "jpe", "png", "gif", "webp", "bmp", "tif", "tiff", "heic", "heif", "avif",
    "jp2", "jxl", "icns", "ico", "psd", "svg",
    // RAW camera formats
    "cr2", "cr3", "nef", "nrw", "arw", "srf", "sr2", "dng", "orf", "rw2", "raf", "pef", "srw",
    "raw", "3fr", "erf", "kdc", "mrw", "x3f",
];

pub const VIDEO_EXTENSIONS: &[&str] = &[
    "mp4", "mov", "m4v", "mkv", "avi", "webm", "mts", "m2ts", "ts", "mpg", "mpeg", "wmv", "flv",
    "3gp", "3g2", "ogv", "vob", "mxf", "dv",
];

pub const AUDIO_EXTENSIONS: &[&str] = &[
    "mp3", "m4a", "aac", "flac", "wav", "ogg", "oga", "opus", "aiff", "aif", "aifc", "alac",
    "caf", "wma", "m4b", "m4r", "mka", "wv", "ape",
];

pub fn classify_extension(ext: &str) -> Option<MediaKind> {
    let lower = ext.to_ascii_lowercase();
    let s = lower.as_str();
    if IMAGE_EXTENSIONS.contains(&s) {
        Some(MediaKind::Image)
    } else if VIDEO_EXTENSIONS.contains(&s) {
        Some(MediaKind::Video)
    } else if AUDIO_EXTENSIONS.contains(&s) {
        Some(MediaKind::Audio)
    } else {
        None
    }
}

pub fn classify_path(path: &Path) -> Option<MediaKind> {
    let ext = path.extension()?.to_str()?;
    classify_extension(ext)
}

pub fn all_supported_extensions() -> Vec<String> {
    let mut all = Vec::with_capacity(
        IMAGE_EXTENSIONS.len() + VIDEO_EXTENSIONS.len() + AUDIO_EXTENSIONS.len(),
    );
    all.extend(IMAGE_EXTENSIONS.iter().map(|s| (*s).to_string()));
    all.extend(VIDEO_EXTENSIONS.iter().map(|s| (*s).to_string()));
    all.extend(AUDIO_EXTENSIONS.iter().map(|s| (*s).to_string()));
    all
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classifies_common_and_raw_formats() {
        assert_eq!(classify_extension("JPG"), Some(MediaKind::Image));
        assert_eq!(classify_extension("heic"), Some(MediaKind::Image));
        assert_eq!(classify_extension("avif"), Some(MediaKind::Image));
        assert_eq!(classify_extension("CR3"), Some(MediaKind::Image));
        assert_eq!(classify_extension("dng"), Some(MediaKind::Image));
        assert_eq!(classify_extension("mkv"), Some(MediaKind::Video));
        assert_eq!(classify_extension("webm"), Some(MediaKind::Video));
        assert_eq!(classify_extension("flac"), Some(MediaKind::Audio));
        assert_eq!(classify_extension("opus"), Some(MediaKind::Audio));
        assert_eq!(classify_extension("txt"), None);
    }
}
