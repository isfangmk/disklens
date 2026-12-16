# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.0] - 2026-12-16

### Added

- Native macOS disk usage analyzer (macOS 13+, SwiftUI + AppKit) with a
  concurrent C scan engine built on `getattrlistbulk(2)`.
- Analysis views: nested squarified treemap, sunburst chart (4 rings with
  callouts), sortable file list, and the 100 largest files of the current
  folder.
- Overview dashboard with live volume capacity ring, scan-aware breakdown
  legend, quick locations, recent scans and insights.
- Global search across the whole scan result, ranked by size.
- Inspector with size breakdown, largest children, reveal in Finder, copy
  path, and move-to-Trash with an explicit confirmation alert and undo hint.
- Drag & drop folders onto the window, folder picker, breadcrumb navigation,
  right-click menus and keyboard shortcuts.
- Dark, light and system appearance with a shared semantic theme.
- Programmatic app icon generation (`scripts/make_icon.sh`).
- One-step Command Line Tools-only build (`scripts/build_app.sh`, optional
  DMG and `/Applications` install) and a standalone test harness
  (`scripts/test_kit.sh`).
- Tag-driven release automation (`.github/workflows/release.yml`): pushing a
  `v*` tag runs the tests, builds and verifies the app, publishes the DMG,
  a zipped app bundle and `SHA256SUMS.txt` to a GitHub Release using the
  matching `CHANGELOG.md` section as release notes.

### Changed

- The "Large files" view is scoped to the folder in the breadcrumb
  (recursively) instead of always listing the whole scan; the total and
  per-row percentages are relative to that folder. At the scan root it still
  shows the global top 100.

### Fixed

- Switching to the "Large files" view no longer freezes the UI for several
  seconds. Top-K selection now uses a bounded min-heap (larger size first,
  localized-name tie-break) instead of collecting and sorting every file in
  the subtree: the whole-disk top 100 drops from ~7.8 s to ~12 ms.
- The standard close / minimize / zoom buttons are visible again in the
  top-left corner of the window. The window was made non-opaque with a clear
  background, which made AppKit drop the titlebar buttons from the rendered
  window.
- Removed the duplicate "copy path" icon button next to "Reveal in Finder" in
  the inspector; the copy button in the path box remains.

[Unreleased]: https://github.com/isfangmk/disklens/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/isfangmk/disklens/releases/tag/v1.0.0
