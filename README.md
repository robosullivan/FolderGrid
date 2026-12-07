# FolderGrid

A lightweight Windows dashboard for monitoring folder-based workflows and queues.

![FolderGrid Demo](docs/demo.gif)

## Why?

Whether you're managing operational document queues, Kanban-style workflows, or AI processes with human review stages, keeping track of multiple folders can quickly turn into a game of whack-a-mole.

**FolderGrid** provides a simple visual overview of workflow stages, queue sizes, bottlenecks, and exceptions on a single screen.

## Features

- Monitor up to 20 folders in a 5 × 4 grid
- Organise folders into workflows
- File type filtering (`*.pdf`, `*.xlsx`, `*.csv`, `*.*`, or custom patterns)
- Optional subfolder counting
- Configurable queue thresholds
- Colour-coded queue status indicators
- Visual shimmer when counts change
- One-click folder access
- Dark and light modes
- Fullscreen and compact layouts
- Local JSON configuration
- Zero external dependencies

## Example Uses

- Kanban-style workflows
- Document review workflows
- Human-in-the-loop (HITL) AI processes

## Requirements

- Windows
- PowerShell 5.1 or later

> No installers, third-party libraries, databases, cloud services, or external packages required.

## Quick Start

1. Download `FolderGrid.ps1`
2. Run with PowerShell
3. Click **Setup Cards**
4. Link folders to cards
5. Optionally add workflow column titles
6. Click **Done Setup** to begin monitoring

## Example Workflow

```text
Process
├─ New Requests
├─ Validation
├─ Approval
└─ Complete
```

Each stage points to a folder. FolderGrid displays the file count for each stage, helping you spot bottlenecks, exceptions, and backlogs at a glance.

## License

MIT License
