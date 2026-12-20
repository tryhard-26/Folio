use crate::media::{classify_path, MediaKind};
use exif::{In, Reader, Tag};
use lofty::prelude::{Accessor, AudioFile, TaggedFileExt};
use std::fs::{self, File};
use std::io::BufReader;
use std::path::Path;
use std::time::UNIX_EPOCH;

#[derive(Debug, Clone, Default, uniffi::Record)]
pub struct ExifSummary {
    pub camera_make: Option<String>,
    pub camera_model: Option<String>,
    pub lens_model: Option<String>,
    pub focal_length: Option<String>,
    pub aperture: Option<String>,
    pub shutter_speed: Option<String>,
    pub iso: Option<String>,
    pub date_taken: Option<String>,
}

#[derive(Debug, Clone, Default, uniffi::Record)]
pub struct AudioSummary {
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub duration_secs: Option<f64>,
    pub bitrate_kbps: Option<u32>,
    pub sample_rate_hz: Option<u32>,
    pub channels: Option<u8>,
    pub codec: Option<String>,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct ItemMetadata {
    pub path: String,
    pub name: String,
    pub kind: MediaKind,
    pub size_bytes: u64,
    pub modified_unix: i64,
    pub created_unix: i64,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub exif: Option<ExifSummary>,
    pub audio: Option<AudioSummary>,
}

pub fn read_metadata(path: &Path) -> ItemMetadata {
    let kind = if path.is_dir() {
        MediaKind::Folder
    } else {
        classify_path(path).unwrap_or(MediaKind::Image)
    };
    let name = path
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();

    let (size_bytes, modified_unix, created_unix) = match fs::metadata(path) {
        Ok(meta) => {
            let m = meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                .map(|d| d.as_secs() as i64)
                .unwrap_or(0);
            let c = meta
                .created()
                .ok()
                .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                .map(|d| d.as_secs() as i64)
                .unwrap_or(m);
            (meta.len(), m, c)
        }
        Err(_) => (0, 0, 0),
    };

    let (width, height) = if kind == MediaKind::Image {
        match imagesize::size(path) {
            Ok(dim) => (Some(dim.width as u32), Some(dim.height as u32)),
            Err(_) => (None, None),
        }
    } else {
        (None, None)
    };

    let exif = if kind == MediaKind::Image {
        read_exif(path)
    } else {
        None
    };

    let audio = if kind == MediaKind::Audio {
        read_audio(path)
    } else {
        None
    };

    ItemMetadata {
        path: path.to_string_lossy().into_owned(),
        name,
        kind,
        size_bytes,
        modified_unix,
        created_unix,
        width,
        height,
        exif,
        audio,
    }
}

fn read_exif(path: &Path) -> Option<ExifSummary> {
    let file = File::open(path).ok()?;
    let mut reader = BufReader::new(file);
    let exif = Reader::new().read_from_container(&mut reader).ok()?;

    let get_str = |tag: Tag| -> Option<String> {
        exif.get_field(tag, In::PRIMARY).map(|f| {
            f.display_value()
                .with_unit(&exif)
                .to_string()
                .trim_matches('"')
                .trim()
                .to_string()
        })
    };

    let summary = ExifSummary {
        camera_make: get_str(Tag::Make),
        camera_model: get_str(Tag::Model),
        lens_model: get_str(Tag::LensModel),
        focal_length: get_str(Tag::FocalLength),
        aperture: get_str(Tag::FNumber),
        shutter_speed: get_str(Tag::ExposureTime),
        iso: get_str(Tag::PhotographicSensitivity),
        date_taken: get_str(Tag::DateTimeOriginal).or_else(|| get_str(Tag::DateTime)),
    };

    let has_any = summary.camera_make.is_some()
        || summary.camera_model.is_some()
        || summary.lens_model.is_some()
        || summary.focal_length.is_some()
        || summary.aperture.is_some()
        || summary.shutter_speed.is_some()
        || summary.iso.is_some()
        || summary.date_taken.is_some();

    if has_any {
        Some(summary)
    } else {
        None
    }
}

fn read_audio(path: &Path) -> Option<AudioSummary> {
    let tagged = lofty::read_from_path(path).ok()?;
    let props = tagged.properties();
    let tag = tagged.primary_tag().or_else(|| tagged.first_tag());

    let duration_secs = {
        let d = props.duration().as_secs_f64();
        if d > 0.0 {
            Some(d)
        } else {
            None
        }
    };

    let codec = Some(format!("{:?}", tagged.file_type()));

    Some(AudioSummary {
        title: tag.and_then(|t| t.title().map(|s| s.into_owned())),
        artist: tag.and_then(|t| t.artist().map(|s| s.into_owned())),
        album: tag.and_then(|t| t.album().map(|s| s.into_owned())),
        duration_secs,
        bitrate_kbps: props.audio_bitrate(),
        sample_rate_hz: props.sample_rate(),
        channels: props.channels(),
        codec,
    })
}

pub fn extract_audio_artwork(path: &Path) -> Option<Vec<u8>> {
    let tagged = lofty::read_from_path(path).ok()?;
    let tag = tagged.primary_tag().or_else(|| tagged.first_tag())?;
    let pic = tag.pictures().first()?;
    let data = pic.data();
    if data.is_empty() {
        None
    } else {
        Some(data.to_vec())
    }
}
