# LumaMPV

[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE.md)

*(formerly FluentMPV)*

A clean, modern, **Windows 11 Fluent-styled** mpv media player distributed as a self-contained native Windows installer ([`FluentMPV-Setup-1.0.0.exe`](https://github.com/nallekadalla/LumaMPV/releases/download/v1.0.0/FluentMPV-Setup-1.0.0.exe)).

LumaMPV pairs mpv's speed and codec support with a refined **Light & Dark Material/Fluent UI**, a visual **Keybindings** screen, an organized **Settings Hub**, dynamic **GPU hardware acceleration**, automatic **playback resume**, and safe self-updating **`yt-dlp`** streaming support—all isolated inside `portable_config\` so it never interferes with an existing plain `mpv` installation.

---

## Screenshots

| Light Mode Playback | Dark Mode Playback |
| :---: | :---: |
| ![LumaMPV Light Mode Playback](docs/screenshots/02-playback-light.png) | ![LumaMPV Dark Mode Playback](docs/screenshots/03-playback-dark.png) |

| Home Screen (Light) | Open Stream Link Modal |
| :---: | :---: |
| ![LumaMPV Home Screen Light Mode](docs/screenshots/01-home-light.png) | ![LumaMPV Open Stream Link Modal](docs/screenshots/06-open-link.png) |

| Settings Hub | Streaming & Updates |
| :---: | :---: |
| ![LumaMPV Settings Hub](docs/screenshots/04-settings-hub.png) | ![LumaMPV Streaming and Updates](docs/screenshots/04b-settings-updates.png) |

### Visual Keybindings Screen

![LumaMPV Keybindings Screen](docs/screenshots/05-keybindings.png)

> *Sample video shown in playback screenshots: [Big Buck Bunny](https://peach.blender.org/) (Sunflower version, 720p H.264) © Blender Foundation, licensed under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).*

---

## Features

- **Fluent Light & Dark UI** — Light mode by default with a one-click **Sun/Moon** toggle in the control bar, soft elevated surfaces, hairline borders, and customizable Fluent Blue (`#0078D4`) or Windows system accent colors.
- **Visual Keybindings Screen** — Searchable, categorized shortcut manager replacing mpv's raw text popup. Rebind keys live directly to `input.conf`, run commands, restore defaults, or open `input.conf` in one click.
- **Organized Settings Hub** — Grouped into clean pages for *Video & Playback*, *Audio*, *Subtitles*, *Appearance*, *Controls & Keys*, *Streaming & Updates*, and *Playback Speed*.
- **Dynamic GPU Hardware Acceleration** — Automatically detects Windows video adapters at runtime and prefers discrete GPUs (NVIDIA, AMD, Intel Arc) with `hwdec=auto-safe` when enabled—zero hardcoded GPU names.
- **Automatic Resume (Watch Later)** — Lightweight `watch-later-periodic.lua` saves playback position every 5 seconds while playing, plus on pause and seek, and clears saved state automatically at end of file.
- **Safe Self-Updating Components & One-Click Rollback** — Bundles `yt-dlp.exe`, `ffmpeg.exe`, `ffprobe.exe`, and `thumbfast.lua` inside `portable_config\` for seamless streaming and downloading (`Open Stream Link` modal with Paste, Stream, and Download buttons + live progress toast). The unified component updater checks `yt-dlp`, `FFmpeg`, `thumbfast`, and `mpv` for updates every 24 hours, verifies checksums/syntax (`SHA2-256SUMS`, `--version`, LuaJIT `loadfile`), backs up previous versions to `.bak`, swaps atomically, and supports one-click **Rollback** (skipping rolled-back broken versions until a newer release ships).
- **Native Windows Installer** — Single `.exe` installer built with Inno Setup 6. Supports both **per-user** (no admin required) and **all-users** installs, preserves user configs on upgrade, adds Start Menu/Desktop shortcuts, and registers video/audio file associations + Windows Default Apps (`HKA`).

---

## Default Keyboard Shortcuts

| Key | Action |
| :--- | :--- |
| `Space` / `k` | Play / Pause |
| `l` | Seek forward 10 seconds |
| `j` | Seek backward 10 seconds |
| `>` (`Shift + .`) | Increase speed by `0.25x` |
| `<` (`Shift + ,`) | Decrease speed by `0.25x` |
| `Ctrl + K` | Open Fluent Keybindings screen |

All default mpv bindings remain available and can be customized live from the Keybindings screen or `portable_config\input.conf`.

---

## Project Layout

```text
LumaMPV/
├── assets/
│   ├── fluentmpv.ico          # Multi-resolution Windows app icon (16–256px)
│   └── fluentmpv.png          # 256px brand icon
├── config/
│   ├── mpv.conf               # Lightweight default mpv configuration
│   ├── input.conf             # Custom LumaMPV keybindings
│   └── script-opts/
│       ├── material-osc.conf
│       ├── material-osc-menu.conf
│       └── ytdl_hook.conf     # Template; installer writes dynamic ytdl_path
├── fonts/                     # Bundled UI text & Material Symbols fonts
├── installer/
│   └── FluentMPV.iss          # Inno Setup 6 installer script
├── scripts/
│   ├── thumbfast.lua          # Seekbar hover thumbnails
│   └── watch-later-periodic.lua
├── src/                       # Modular Lua UI, theme, settings & services
├── build.py                   # Bundles src/ + assets into dist/
└── build_installer.ps1        # Runs build.py and compiles the single .exe installer
```

---

## Building from Source

### Prerequisites

- **Python 3.10+** (standard library only; no FontTools required)
- **Inno Setup 6** (`ISCC.exe`) for building the Windows installer `.exe`
- Local `vendor/` binaries (ignored by Git):
  - `vendor/mpv/` (`mpv.exe`, `mpv.com`, `d3dcompiler_43.dll`, etc.)
  - `vendor/yt-dlp.exe`
  - `vendor/ffmpeg/` (`ffmpeg.exe`, `ffprobe.exe`)

### Build the Portable Bundle (`dist/`)

```powershell
python build.py
```

### Build the Single `.exe` Installer

```powershell
.\build_installer.ps1
```

This compiles `dist\FluentMPV-Setup-1.0.0.exe`.

### Installed File Associations

The optional **Register file associations & Windows Default Apps** task (enabled by default) registers:

- **Video:** `.mp4`, `.mkv`, `.webm`, `.avi`, `.mov`, `.wmv`, `.flv`, `.m4v`, `.ts`, `.m2ts`, `.ogv`, `.3gp`
- **Audio:** `.mp3`, `.flac`, `.wav`, `.m4a`, `.aac`, `.ogg`, `.opus`

All registry keys are written under `HKA` (`HKCU` for per-user installs, `HKLM` for all-users installs) and cleanly removed on uninstall.

---

## License

LumaMPV is distributed under the **GNU General Public License v3.0 (GPL-3.0)**, matching its upstream `material-osc` foundation and the combined bundled binaries. See [LICENSE.md](LICENSE.md) for the full component breakdown and [UPSTREAM_LICENSE.md](UPSTREAM_LICENSE.md) for the verbatim GPLv3 text.

## AI-Assisted Development

LumaMPV was designed, customized, tested, and packaged with AI assistance (**Google Antigravity / Gemini**), while human direction, testing, and curation guided every feature and decision.

## Credits & Acknowledgements

LumaMPV is built on top of the incredible work of the open-source community. Component licenses below are verified directly against upstream repositories, source headers, and binary build flags:

### Bundled / Redistributed Components

| Project / Creator | Role | License |
| :--- | :--- | :--- |
| [brahmkshatriya / material-osc](https://github.com/brahmkshatriya/material-osc) | Upstream Lua OSC base & design foundation (see [UPSTREAM_LICENSE.md](UPSTREAM_LICENSE.md)) | GPL-3.0 |
| [mpv](https://github.com/mpv-player/mpv) | Core media player engine | GPL-2.0-or-later (LGPL-2.1-or-later without GPL files) |
| [shinchiro / mpv-winbuild-cmake](https://github.com/shinchiro/mpv-winbuild-cmake) | Windows `mpv` builds with FFmpeg built in | GPL / LGPL (build output) |
| [po5 / thumbfast](https://github.com/po5/thumbfast) | On-the-fly seekbar preview thumbnailer | MPL-2.0 |
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | Streaming extractor & video downloader | Unlicense |
| [FFmpeg & ffprobe](https://ffmpeg.org/) (Windows essentials builds by [Gyan Doshi](https://www.gyan.dev/ffmpeg/builds/)) | Video/audio decoding & muxing (`--enable-gpl --enable-version3`) | GPL-3.0-or-later |
| [Google Fonts](https://fonts.google.com/) — **Google Sans Flex** | UI typography | OFL-1.1 |
| [Google Fonts](https://fonts.google.com/) — **Material Symbols Rounded** | Vector iconography | Apache-2.0 |

### External Service / API (Not Bundled)

| Project | Role | License |
| :--- | :--- | :--- |
| [SponsorBlock](https://sponsor.ajay.app/) ([source](https://github.com/ajayyy/SponsorBlock)) | Crowd-sourced segment skipping API | GPL-3.0 |

### Build-Time-Only Tools (Not Bundled)

| Tool | Role | License |
| :--- | :--- | :--- |
| [Inno Setup 6](https://jrsoftware.org/isinfo.php) | Windows single-`.exe` installer compiler | Inno Setup License |
| [7-Zip](https://www.7-zip.org/) | Archive extraction during packaging | LGPL-2.1+ (with unRAR restriction) |

### Sample Media (Screenshots Only, Not Bundled)

| Asset | Credit | License |
| :--- | :--- | :--- |
| *Big Buck Bunny* (Sunflower version) | © [Blender Foundation](https://peach.blender.org/) (streamed via `test-videos.co.uk`) | [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) |
