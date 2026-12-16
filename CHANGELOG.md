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
  callouts), sortable file list, and the 100 largest files.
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

[Unreleased]: https://github.com/isfangmk/disklens/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/isfangmk/disklens/releases/tag/v1.0.0
