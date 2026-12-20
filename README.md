# Folio

Folio is a native macOS app for browsing photos and playing video and audio. When you open a single file, Folio scans its folder so you can use the left and right arrow keys to move through the other media in it.

You can also open a folder, select several files at once, or drag files and folders into the window. Your selection stays in place as you switch between the thumbnail grid, list, and fullscreen views.

## Browsing and playback

Start typing to filter the current folder, or sort its contents by name, modification date, size, or kind. Folio remembers the sort order and last selected file for each folder. It also keeps a list of recent folders and restores the window size and position when you reopen the app.

In fullscreen, you can zoom and pan across photos or use the playback controls to seek through video and audio. The Info panel shows file size and dates, along with dimensions, duration, EXIF data, codec, and bitrate when available.

Folio caches thumbnails on disk and loads full-resolution media only when you select it. It runs offline and sends no telemetry.

### Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘O` | Open files |
| `⇧⌘O` | Open a folder |
| `←` / `→` | Move to the previous or next item |
| `↑` / `↓` | Move up or down one row in the grid |
| `Home` / `End` | Jump to the first or last item |
| `Return` | Open the selected item in fullscreen |
| `Esc` | Return to the grid |
| `Space` | Play or pause video or audio |
| `⌘I` | Show or hide the Info panel |

## Supported formats

| Media | Formats |
| --- | --- |
| Images | JPEG, PNG, GIF, WebP, BMP, TIFF, HEIC, AVIF |
| Camera RAW | CR2, CR3, NEF, ARW, DNG |
| Video | MP4, MOV, M4V, MKV, AVI, WebM |
| Audio | MP3, M4A, AAC, FLAC, WAV, OGG, Opus, AIFF |

## Building from source

Building Folio requires macOS 13 or later, the [Rust toolchain](https://rustup.rs/) (`cargo` and `rustc`), and Xcode Command Line Tools (`swift`, `iconutil`, and `codesign`).

From the repository root, run the following commands to build and launch Folio.

```sh
make release
open build/Folio.app
```

The release target runs `cargo build --release`, generates the Swift bindings, compiles the Swift interface, and packages the app at `build/Folio.app`.

To run the test suite, use `make test`.

## License

Folio is licensed under the [GNU General Public License](LICENSE).
