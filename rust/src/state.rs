use crate::scanner::{SortDirection, SortField};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;

const MAX_RECENT_FOLDERS: usize = 12;

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, uniffi::Record)]
pub struct WindowFrame {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FolderPreference {
    pub sort_field: SortField,
    pub sort_direction: SortDirection,
    pub last_selected_path: Option<String>,
}

impl Default for FolderPreference {
    fn default() -> Self {
        Self {
            sort_field: SortField::Name,
            sort_direction: SortDirection::Ascending,
            last_selected_path: None,
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct PersistedState {
    pub last_folder: Option<String>,
    pub recent_folders: Vec<String>,
    pub folder_prefs: HashMap<String, FolderPreference>,
    pub window_frame: Option<WindowFrame>,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct AppRestoreState {
    pub last_folder: Option<String>,
    pub last_selected_path: Option<String>,
    pub recent_folders: Vec<String>,
    pub window_frame: Option<WindowFrame>,
}

pub struct StateStore {
    file_path: PathBuf,
    state: PersistedState,
}

impl StateStore {
    pub fn load(app_support_dir: PathBuf) -> Self {
        let _ = fs::create_dir_all(&app_support_dir);
        let file_path = app_support_dir.join("state.json");
        let state = fs::read_to_string(&file_path)
            .ok()
            .and_then(|s| serde_json::from_str::<PersistedState>(&s).ok())
            .unwrap_or_default();

        Self { file_path, state }
    }

    fn save(&self) {
        if let Some(parent) = self.file_path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        if let Ok(json) = serde_json::to_string_pretty(&self.state) {
            let tmp = self.file_path.with_extension("json.tmp");
            if fs::write(&tmp, json).is_ok() {
                let _ = fs::rename(&tmp, &self.file_path);
            } else {
                let _ = fs::remove_file(&tmp);
            }
        }
    }

    pub fn record_folder_open(&mut self, folder_path: &str) {
        self.state.last_folder = Some(folder_path.to_string());
        self.state.recent_folders.retain(|p| p != folder_path);
        self.state.recent_folders.insert(0, folder_path.to_string());
        self.state.recent_folders.truncate(MAX_RECENT_FOLDERS);
        self.save();
    }

    pub fn folder_pref(&self, folder_path: &str) -> FolderPreference {
        self.state
            .folder_prefs
            .get(folder_path)
            .cloned()
            .unwrap_or_default()
    }

    pub fn set_folder_sort(
        &mut self,
        folder_path: &str,
        field: SortField,
        direction: SortDirection,
    ) {
        let entry = self
            .state
            .folder_prefs
            .entry(folder_path.to_string())
            .or_default();
        entry.sort_field = field;
        entry.sort_direction = direction;
        self.save();
    }

    pub fn set_folder_selection(&mut self, folder_path: &str, selected_path: &str) {
        let entry = self
            .state
            .folder_prefs
            .entry(folder_path.to_string())
            .or_default();
        entry.last_selected_path = Some(selected_path.to_string());
        self.save();
    }

    pub fn set_window_frame(&mut self, frame: WindowFrame) {
        self.state.window_frame = Some(frame);
        self.save();
    }

    pub fn recent_folders(&self) -> Vec<String> {
        self.state
            .recent_folders
            .iter()
            .filter(|p| PathBuf::from(p).is_dir())
            .cloned()
            .collect()
    }

    pub fn clear_recent_folders(&mut self) {
        self.state.recent_folders.clear();
        self.save();
    }

    pub fn restore_state(&self) -> AppRestoreState {
        let last_folder = self
            .state
            .last_folder
            .as_ref()
            .filter(|p| PathBuf::from(p).is_dir())
            .cloned();
        let last_selected_path = last_folder
            .as_ref()
            .and_then(|f| self.state.folder_prefs.get(f))
            .and_then(|pref| pref.last_selected_path.clone());

        AppRestoreState {
            last_folder,
            last_selected_path,
            recent_folders: self.recent_folders(),
            window_frame: self.state.window_frame,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn persists_sort_selection_and_recents() {
        let dir = tempdir().unwrap();
        let media_dir = tempdir().unwrap();
        let media_path = media_dir.path().to_string_lossy().into_owned();

        {
            let mut store = StateStore::load(dir.path().to_path_buf());
            store.record_folder_open(&media_path);
            store.set_folder_sort(&media_path, SortField::Size, SortDirection::Descending);
            store.set_folder_selection(&media_path, &format!("{media_path}/a.jpg"));
            store.set_window_frame(WindowFrame {
                x: 100.0,
                y: 120.0,
                width: 1200.0,
                height: 800.0,
            });
        }

        let reloaded = StateStore::load(dir.path().to_path_buf());
        let pref = reloaded.folder_pref(&media_path);
        assert_eq!(pref.sort_field, SortField::Size);
        assert_eq!(pref.sort_direction, SortDirection::Descending);
        assert_eq!(
            pref.last_selected_path.as_deref(),
            Some(format!("{media_path}/a.jpg").as_str())
        );
        let restore = reloaded.restore_state();
        assert_eq!(restore.last_folder.as_deref(), Some(media_path.as_str()));
        assert_eq!(restore.recent_folders, vec![media_path]);
        assert!(restore.window_frame.is_some());
    }
}
