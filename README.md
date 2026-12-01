<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="DiskAtlas icon" />
</p>

<h1 align="center">DiskAtlas</h1>

<p align="center">
  A fast, native macOS SwiftUI sunburst disk-usage visualizer and CLI scanner.
</p>

<p align="center">
  <img src="assets/screenshot-map.png" width="880" alt="DiskAtlas sunburst disk map and synced inspector panel" />
</p>

---

## Features

- **Native macOS SwiftUI interface**: Hardware-accelerated Retina `Canvas` sunburst map paired with a bidirectionally synced inspector list, unified macOS toolbar, interactive breadcrumbs, and Back/Forward/Up navigation (`⌘[`, `⌘]`, `⌘↑`).
- **Blazing-fast parallel scanner**: Uses batched `getattrlistbulk` syscalls across worker threads instead of per-file `stat` calls, scanning hundreds of thousands of files in seconds.
- **Cloud-safe by design**: Sets `IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES` off on every worker thread so scanning iCloud Drive, Dropbox, or OneDrive folders never triggers downloads, while clearly marking cloud-only items.
- **Accurate APFS & filesystem accounting**:
  - Deduplicates hard links by inode so shared files are counted once.
  - Stops cleanly at mount boundaries and handles macOS firm-linked `/System/Volumes/Data` paths without double-counting.
  - Collapses `.app` bundles and macOS packages into single entries via `UniformTypeIdentifiers` (with optional map expansion).
  - Inspects **free vs. free + purgeable**, sibling **APFS container volumes** (`VM`, `Preboot`, `Recovery`, `Update`, `System`), **Time Machine local snapshots** (with copyable `tmutil` delete commands), and restricted folders.
- **Instant memory-mapped cache & live updates**: Stores scans in a compact binary snapshot cache (`~/.cache/diskatlas/`) with quick mtime-based rescans and single-folder subtree splice updates.
- **Companion CLI (`diskatlas`)**: Shares the exact same cache for terminal workflows and coding agents (`scan`, `top`, `summary`, `view`, `children`, `volumes`, `sizes`).

## Screenshots

### Disks & Volumes Overview
Monitor internal and external drives with continuous semantic usage gauges, quick-rescan cached volumes, eject removable drives, or drag and drop any folder directly onto the window.

<p align="center">
  <img src="assets/screenshot-disks.png" width="880" alt="DiskAtlas disks and volumes overview" />
</p>

### Storage & Hidden Space Breakdown
Inspect sibling APFS volumes in the same container, list local Time Machine snapshots with one-click copyable `tmutil` cleanup commands, and check restricted-folder / Full Disk Access status.

<p align="center">
  <img src="assets/screenshot-hidden.png" width="520" alt="DiskAtlas storage and hidden space breakdown sheet" />
</p>

## Download

Download the latest universal macOS build (**Apple Silicon & Intel**, macOS 14+) from [**GitHub Releases**](https://github.com/Michaelyklam/DiskAtlas/releases/latest):

1. Open `DiskAtlas-x.y.z-macOS.dmg` and drag **DiskAtlas.app** into **Applications**.
2. Because this open-source release is ad-hoc signed (not Apple notarized), if macOS Gatekeeper warns on first launch, either **Right-click → Open** or clear the quarantine attribute once:

```bash
xattr -cr /Applications/DiskAtlas.app
```

To also install the companion `diskatlas` CLI from the app bundle:

```bash
mkdir -p ~/.local/bin
ln -sf /Applications/DiskAtlas.app/Contents/MacOS/diskatlas-cli ~/.local/bin/diskatlas
```

## Requirements

- macOS 14 (Sonoma) or later
- Swift 5.10+ (Xcode or Apple Command Line Tools, only needed when building from source)

## Build from Source

```bash
# Clone the repository
git clone https://github.com/Michaelyklam/DiskAtlas.git
cd DiskAtlas

# Run self-tests
swift run DiskAtlasSelfTest

# Build release DiskAtlas.app bundle (also builds diskatlas-cli inside the bundle)
./scripts/build-app.sh

# Launch the app
open build/DiskAtlas.app
```

Optionally symlink the CLI onto your `PATH`:

```bash
ln -sf "$(pwd)/build/DiskAtlas.app/Contents/MacOS/diskatlas-cli" ~/.local/bin/diskatlas
```

## CLI Usage

```bash
diskatlas scan                  # Full scan of the Data volume (default)
diskatlas scan --quick          # Fast rescan reusing unchanged folders
diskatlas scan ~/Projects       # Scan (or splice-rescan) a specific folder
diskatlas top ~/Projects        # Instant report of largest items, files, and folder hotspots
diskatlas summary               # Free, purgeable, APFS sibling volumes, snapshots, hidden space
diskatlas volumes               # List mounted volumes (JSON)
```

## Full Disk Access

Without **Full Disk Access** (System Settings → Privacy & Security → Full Disk Access), macOS restricts access to protected locations such as Mail, Safari, and other users' folders; their bytes are accounted for under **hidden space**. You can either grant `DiskAtlas.app` Full Disk Access or run an elevated CLI scan:

```bash
sudo env HOME="$HOME" diskatlas scan / && sudo chown -R "$USER" ~/.cache/diskatlas
```

## Architecture

```
Sources/
├── DiskAtlasCore/      # Parallel getattrlistbulk scanner, mmap snapshot cache, APFS/volume inspector, sunburst layout
├── DiskAtlasApp/       # Native macOS SwiftUI interface
├── DiskAtlasCLI/       # Companion CLI sharing DiskAtlasCore and ~/.cache/diskatlas/
└── DiskAtlasSelfTest/  # Self-contained test runner for scanner, cache, splice rescan, and hit-testing
scripts/
├── build-app.sh        # Release build + .app bundler + iconutil + ad-hoc codesign
└── generate-icon.swift # Programmatic vector-rendered macOS app icon generator
```

## License

MIT — see [LICENSE](LICENSE).
