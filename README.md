# Folio

Folio is a native macOS viewer and browser for images, video, and audio.

## What it does

- Opens a folder, multiple selected files, dragged files or folders, or a single file (scanning its parent folder so sibling files are immediately navigable with the arrow keys).
- Browses media in a thumbnail grid, a list view, and a single-item fullscreen view with shared selection across all three.
- Supports keyboard navigation throughout: arrow keys (including spatial up/down in the grid), Return to enter fullscreen, Escape to return, Space to play/pause, Home/End to jump to first/last, type-ahead filtering, zoom/pan for images, and transport controls for video and audio.
- Supports common image formats (JPEG, PNG, GIF, WebP, BMP, TIFF, HEIC, AVIF, and camera RAW formats such as CR2, CR3, NEF, ARW, DNG), video formats (MP4, MOV, M4V, MKV, AVI, WebM), and audio formats (MP3, M4A, AAC, FLAC, WAV, OGG, Opus, AIFF).
- Caches thumbnails on disk and loads full-resolution media on demand.
- Remembers per-folder sort order (name, date modified, size, kind), last selected item, recent folders, and window frame.
- Displays an optional Info panel (`⌘I`) with file details, dimensions, duration, EXIF metadata, and codec/bitrate information.
- Runs offline with no network calls or telemetry.

## Requirements

- macOS 13.0 or later
- Rust toolchain (`cargo` and `rustc`)
- Xcode Command Line Tools (`swift`, `iconutil`, `codesign`)

## Build and run

Build a release app bundle:

```sh
make release
```

This runs `cargo build --release`, generates the Swift bindings, compiles the Swift binary, and produces `build/Folio.app`.

Launch the app:

```sh
open build/Folio.app
```

Run tests:

```sh
make test
```

## License

MIT. See [LICENSE](LICENSE).
