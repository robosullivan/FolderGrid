# FolderGrid

A lightweight Windows dashboard for monitoring folder-based workflows and queues.

![FolderGrid Demo](docs/demo.gif)

## Why?

Whether you're managing operational document queues, Kanban-style workflows, or AI processes with human review stages, keeping track of multiple folders can quickly turn into a game of whack-a-mole.

**FolderGrid** gives you a clear bird's-eye view of workflow stages, queue sizes, bottlenecks, and exceptions on a single screen.

## Features

- **5 × 4 Workflow Grid:** Monitor up to 20 folders organized under customizable column headers with optional vertical or horizontal grid dividers.
- **Real-Time + Backup Sync:** Instant updates via `FileSystemWatcher` paired with a configurable periodic backup sweep (`5m`, `15m`, or `30m`).
- **Drag-and-Drop Setup:** Drop a folder (or a sample file to auto-detect its extension) directly onto any card slot, or click to configure manually.
- **Smart Filtering & Offsets:** Filter by single file extension (`*.pdf`, `*.xlsx`, `*.csv`, `*.*`, or custom), include subfolders, and apply positive/negative count offsets (e.g. `-1` to ignore a template file).
- **Visual Alerts & Themes:** 8 color palettes, green/red alert thresholds, dark/light themes, fullscreen/compact views, and a subtle shimmer animation when counts change.
- **Minimal System Tray Badge:** Left-click the tray icon (or press `Esc`) to toggle window visibility while keeping a live green/red alert counter in your taskbar.
- **Zero Dependencies:** Single `.ps1` script built on native Windows Forms and GDI+—no installers, admin rights, or external packages required.

## Requirements

- Windows 10 / 11
- PowerShell 7.0+ (also compatible with Windows PowerShell 5.1)

## Quick Start

1. Download `FolderGrid.ps1` and run it with PowerShell.
2. Click the **Setup** sliders icon (top-left) to enter Setup Mode.
3. Click any card or column header to configure—or drag and drop a folder or sample file onto a card slot.
4. Click **Done** (or press `Esc`) to switch to Live monitoring.

## Controls & Shortcuts

- **Click active card:** Open its folder in File Explorer
- **Left-click Tray icon:** Show or hide FolderGrid
- **Setup Mode toolbar:** Toggle column dividers (`Lines`) or adjust the periodic background sweep interval (`Fallback: 5m / 15m / 30m`)
- **`F5`:** Refresh counts immediately
- **`F11`:** Toggle Fullscreen / Compact view
- **`Esc`:** Exit Setup Mode, or hide window to System Tray

## Example Workflow

```text
Process
├─ New Requests
├─ Validation
├─ Approval
└─ Complete
```

## License

MIT License
