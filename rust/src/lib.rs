pub mod cache;
pub mod media;
pub mod metadata;
pub mod scanner;
pub mod state;

use cache::ThumbnailCache;
use media::{all_supported_extensions, classify_path, MediaItem};
use metadata::{extract_audio_artwork as read_artwork, read_metadata, ItemMetadata};
use scanner::{
    build_media_item, filter_media_items, scan_directory, sort_media_items, SortDirection,
    SortField,
};
use state::{AppRestoreState, StateStore, WindowFrame};
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

uniffi::setup_scaffolding!();

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum FolioError {
    #[error("No readable media paths were provided")]
    EmptyInput,
    #[error("Could not read folder: {message}")]
    Io { message: String },
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct FolderSession {
    pub root_path: String,
    pub title: String,
    pub items: Vec<MediaItem>,
    pub selected_path: Option<String>,
    pub sort_field: SortField,
    pub sort_direction: SortDirection,
    pub opened_single_file: bool,
}

#[derive(uniffi::Object)]
pub struct FolioEngine {
    state: Mutex<StateStore>,
    cache: ThumbnailCache,
}

#[uniffi::export]
impl FolioEngine {
    #[uniffi::constructor]
    pub fn new(app_support_dir: String, cache_dir: String) -> Arc<Self> {
        Arc::new(Self {
            state: Mutex::new(StateStore::load(PathBuf::from(app_support_dir))),
            cache: ThumbnailCache::new(PathBuf::from(cache_dir)),
        })
    }

    pub fn open_paths(&self, paths: Vec<String>) -> Result<FolderSession, FolioError> {
        if paths.is_empty() {
            return Err(FolioError::EmptyInput);
        }

        let resolved: Vec<PathBuf> = paths.into_iter().map(PathBuf::from).collect();

        if resolved.len() == 1 {
            let single = &resolved[0];
            if single.is_dir() {
                return self.open_folder_internal(single, None, false);
            }
            if single.is_file() {
                let parent = single.parent().unwrap_or_else(|| Path::new("/"));
                let target_str = single.to_string_lossy().into_owned();
                return self.open_folder_internal(parent, Some(target_str), true);
            }
            return Err(FolioError::Io {
                message: format!("Path not found: {}", single.display()),
            });
        }

        // Multiple paths selected or dropped
        let mut seen = HashSet::new();
        let mut items = Vec::new();
        for path in &resolved {
            if path.is_dir() {
                if let Ok(dir_items) = scan_directory(path) {
                    for item in dir_items {
                        if seen.insert(item.path.clone()) {
                            items.push(item);
                        }
                    }
                }
            } else if let Some(item) = build_media_item(path) {
                if seen.insert(item.path.clone()) {
                    items.push(item);
                }
            }
        }

        let sort_field = SortField::Name;
        let sort_direction = SortDirection::Ascending;
        sort_media_items(&mut items, sort_field, sort_direction);

        let selected_path = items.first().map(|i| i.path.clone());
        Ok(FolderSession {
            root_path: String::new(),
            title: "Selection".to_string(),
            items,
            selected_path,
            sort_field,
            sort_direction,
            opened_single_file: false,
        })
    }

    pub fn sort_items(
        &self,
        mut items: Vec<MediaItem>,
        field: SortField,
        direction: SortDirection,
    ) -> Vec<MediaItem> {
        sort_media_items(&mut items, field, direction);
        items
    }

    pub fn filter_items(&self, items: Vec<MediaItem>, query: String) -> Vec<MediaItem> {
        filter_media_items(&items, &query)
    }

    pub fn set_folder_sort(&self, folder_path: String, field: SortField, direction: SortDirection) {
        if folder_path.is_empty() {
            return;
        }
        if let Ok(mut store) = self.state.lock() {
            store.set_folder_sort(&folder_path, field, direction);
        }
    }

    pub fn set_folder_selection(&self, folder_path: String, selected_path: String) {
        if folder_path.is_empty() || selected_path.is_empty() {
            return;
        }
        if let Ok(mut store) = self.state.lock() {
            store.set_folder_selection(&folder_path, &selected_path);
        }
    }

    pub fn set_window_frame(&self, frame: WindowFrame) {
        if let Ok(mut store) = self.state.lock() {
            store.set_window_frame(frame);
        }
    }

    pub fn get_restore_state(&self) -> AppRestoreState {
        self.state
            .lock()
            .map(|s| s.restore_state())
            .unwrap_or(AppRestoreState {
                last_folder: None,
                last_selected_path: None,
                recent_folders: Vec::new(),
                window_frame: None,
            })
    }

    pub fn get_recent_folders(&self) -> Vec<String> {
        self.state
            .lock()
            .map(|s| s.recent_folders())
            .unwrap_or_default()
    }

    pub fn clear_recent_folders(&self) {
        if let Ok(mut store) = self.state.lock() {
            store.clear_recent_folders();
        }
    }

    pub fn read_item_metadata(&self, path: String) -> ItemMetadata {
        read_metadata(Path::new(&path))
    }

    pub fn extract_audio_artwork(&self, path: String) -> Option<Vec<u8>> {
        read_artwork(Path::new(&path))
    }

    pub fn get_cached_thumbnail(
        &self,
        path: String,
        modified_unix: i64,
        size_bytes: u64,
        max_px: u32,
    ) -> Option<Vec<u8>> {
        self.cache.get(&path, modified_unix, size_bytes, max_px)
    }

    pub fn put_cached_thumbnail(
        &self,
        path: String,
        modified_unix: i64,
        size_bytes: u64,
        max_px: u32,
        data: Vec<u8>,
    ) {
        self.cache
            .put(&path, modified_unix, size_bytes, max_px, &data);
    }

    pub fn prune_thumbnail_cache(&self, max_bytes: u64) {
        self.cache.prune(max_bytes);
    }

    pub fn is_supported_path(&self, path: String) -> bool {
        classify_path(Path::new(&path)).is_some()
    }

    pub fn supported_extensions(&self) -> Vec<String> {
        all_supported_extensions()
    }
}

impl FolioEngine {
    fn open_folder_internal(
        &self,
        dir: &Path,
        explicit_selected: Option<String>,
        opened_single_file: bool,
    ) -> Result<FolderSession, FolioError> {
        let mut items = scan_directory(dir).map_err(|e| FolioError::Io {
            message: e.to_string(),
        })?;

        let root_path = dir.to_string_lossy().into_owned();
        let title = dir
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| root_path.clone());

        let pref = if let Ok(mut store) = self.state.lock() {
            store.record_folder_open(&root_path);
            store.folder_pref(&root_path)
        } else {
            Default::default()
        };

        sort_media_items(&mut items, pref.sort_field, pref.sort_direction);

        let selected_path = explicit_selected
            .filter(|p| items.iter().any(|i| &i.path == p))
            .or_else(|| {
                pref.last_selected_path
                    .filter(|p| items.iter().any(|i| &i.path == p))
            })
            .or_else(|| items.first().map(|i| i.path.clone()));

        Ok(FolderSession {
            root_path,
            title,
            items,
            selected_path,
            sort_field: pref.sort_field,
            sort_direction: pref.sort_direction,
            opened_single_file,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs::File;
    use tempfile::tempdir;

    #[test]
    fn opening_single_file_scans_parent_folder_and_selects_file() {
        let state_dir = tempdir().unwrap();
        let cache_dir = tempdir().unwrap();
        let media_dir = tempdir().unwrap();

        let p1 = media_dir.path().join("01.jpg");
        let p2 = media_dir.path().join("02.mp4");
        let p3 = media_dir.path().join("03.mp3");
        File::create(&p1).unwrap();
        File::create(&p2).unwrap();
        File::create(&p3).unwrap();

        let engine = FolioEngine::new(
            state_dir.path().to_string_lossy().into_owned(),
            cache_dir.path().to_string_lossy().into_owned(),
        );

        let session = engine
            .open_paths(vec![p2.to_string_lossy().into_owned()])
            .unwrap();

        assert!(session.opened_single_file);
        assert_eq!(session.items.len(), 3);
        assert_eq!(
            session.selected_path.as_deref(),
            Some(p2.to_string_lossy().as_ref())
        );
        assert_eq!(session.root_path, media_dir.path().to_string_lossy());
    }
}
