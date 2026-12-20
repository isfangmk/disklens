# Contributing to DiskLens

Thanks for taking the time to contribute! This document explains how to set
up, build, test and propose changes.

## Prerequisites

- macOS 13 (Ventura) or later
- Xcode Command Line Tools (`xcode-select --install`) — a full Xcode
  installation is optional
- No third-party dependencies, no package manager, no network access needed

## Getting the source

```bash
git clone https://github.com/isfangmk/disklens.git
cd disklens
# or, when working from a fork:
# git clone https://github.com/<your-username>/disklens.git
```

## Everyday commands

| Task | Command |
| --- | --- |
| Run engine + kit tests | `./scripts/test_kit.sh` (or `make test`) |
| Run XCTest suite (full Xcode toolchain, as in CI) | `swift test` |
| Tests plus benchmarks | `make bench` |
| Build `dist/DiskLens.app` | `./scripts/build_app.sh` (or `make build`) |
| Build, sign and verify (same as CI) | `./scripts/build_app.sh && codesign --verify --deep --strict dist/DiskLens.app` |
| Build DMG | `./scripts/build_app.sh --dmg` |
| Build and install to `/Applications` | `./scripts/build_app.sh --install` |
| Regenerate the icon | `./scripts/make_icon.sh` |

`Package.swift` is provided for contributors using a full Xcode toolchain
(`swift build`, `swift test`). Command Line Tools-only installations lack
XCTest and the platform lookup SwiftPM needs, which is why the scripts above
compile the targets directly; CI and the release workflow run both
`./scripts/test_kit.sh` and `swift test` so the standalone and XCTest suites
stay in sync.

## Project layout

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the full picture. In
short:

- `Sources/CDiskScanner/` — C11 scan engine. Keep it free of Swift and
  Objective-C. All functions and structs are prefixed with `dl_` / `DL`.
- `Sources/DiskLensKit/` — pure Swift models, scan wrapper, layout engines and
  formatting. Must not import SwiftUI or AppKit.
- `Sources/DiskLens/` — the app target: `Models/` for state and value types,
  `UI/` for views and shared components.
- `Tests/ManualTests/main.swift` — standalone test harness used by
  `scripts/test_kit.sh` and CI.
- `Tests/DiskLensKitTests/` — the same behaviours expressed for XCTest
  (`DiskLensKitTests.swift`, `CleanupAdvisorTests.swift`,
  `FileInsightsTests.swift`, `ScanSnapshotTests.swift`), run by `swift test`
  in CI and the release workflow. When you add a check to one suite, mirror
  it in the other if it applies.
- `scripts/` — build, test and tooling scripts. Keep them POSIX-friendly bash
  with `set -euo pipefail`.
- `docs/` — architecture notes and screenshots.
- `Resources/` — committed icon assets only (`AppIcon.icns`, `icon-1024.png`).
  Intermediates belong in `.build/`.

## Coding guidelines

- **Language level**: Swift 5.8, C11, macOS 13 deployment target.
- **No new dependencies**: the app builds from source with the system
  toolchain only. Keep UI work in SwiftUI + small AppKit bridges.
- **Threading**: `AppModel` and all views are main-thread bound. Heavy work
  (scanning, tree construction, layout) must stay off the main thread. The C
  engine owns its locks; document any new shared state in
  `docs/ARCHITECTURE.md`.
- **Identity over indices**: `FileNode` objects are compared with `===` when
  membership in a result matters. Never assume ids are unique across scans.
- **Caches**: anything derived from a scan result is keyed by `dataVersion`
  and invalidated when the result changes.
- **Warnings**: the build must stay warning-free with `-Wall -Wextra` (C) and
  default Swift warnings.
- **Comments** explain *why*, not *what*. Prefer clear names over comments.
- Follow `.editorconfig` (4 spaces for Swift/C, 2 for YAML, tabs in Makefile,
  LF line endings, trailing newline).

## Adding tests

- Pure logic (kit, layouts, formatting, cleanup rules, file insights, scan
  snapshots, scan coverage, engine wrappers) belongs in
  `Tests/ManualTests/main.swift`; add the same assertions to
  `Tests/DiskLensKitTests/` (for cleanup rules, `CleanupAdvisorTests.swift`;
  for file insights and scan snapshots / coverage, `FileInsightsTests.swift`
  and `ScanSnapshotTests.swift`) when practical.
- A new standalone test section is just `section("Name")` plus `check` /
  `checkEqual` / `checkClose` calls. Use `makeFixture()` for file-system
  fixtures and `defer { try? FileManager.default.removeItem(at:) }` so temp
  data is cleaned up even on failure. `SyntheticTreeBuilder` builds in-memory
  `ScanResult`s (via `FileNode.attach`) for path/time boundary rules without
  touching the user's home directory.
- Keep tests deterministic and fast; do not depend on files outside temporary
  directories (home-directory scans are opt-in behind `--bench`).
- UI changes should be verified visually. The app supports automation
  environment variables (see the README) so a window can be launched straight
  into a given scan, view, folder, selection or search and captured with
  `screencapture -l <windowID>`.

## Releasing

Releases are cut from `main` and published automatically from a tag:

1. Bump `VERSION` (used by `scripts/build_app.sh` for the app bundle and DMG
   name) and move the `[未发布]` notes in `CHANGELOG.md` into a new
   `## [x.y.z] - YYYY-MM-DD` section. Add the matching link definitions at the
   bottom of the changelog. **Write changelog entries in Chinese**: the
   matching section is published verbatim as the GitHub Release notes, followed
   by `docs/release-footer.md` (download and install hints, `@VERSION@` is
   replaced).
2. Merge the release preparation to `main` and wait for CI to pass.
3. Tag the commit and push the tag:

   ```bash
   git tag -a v1.5.0 -m "DiskLens 1.5.0"
   git push origin v1.5.0
   ```

4. `.github/workflows/release.yml` then checks that the tag matches `VERSION`,
   runs the test suite, builds the app and DMG, verifies the signature and
   image, packs the zipped app, writes `SHA256SUMS.txt`, and publishes a
   GitHub Release titled `DiskLens <version>` with `scripts/release_notes.sh`
   output (Chinese changelog section + `docs/release-footer.md`) as release
   notes. Tags with a hyphen (for example `v1.5.0-beta.1`) are published as
   pre-releases.

Preview the release notes locally with `./scripts/release_notes.sh 1.5.0`.

## Pull requests

1. Open an issue first for anything larger than a small fix so the approach
   can be discussed.
2. Keep commits focused; write commit messages in the imperative mood
   (`fix: ...`, `feat: ...`, `docs: ...`, `test: ...`).
3. Make sure `./scripts/test_kit.sh`, `swift test` (when a full Xcode
   toolchain is available) and `./scripts/build_app.sh` pass and the build
   produces no new warnings.
4. Update `README.md` / `docs/ARCHITECTURE.md` when behaviour, options or
   internals change, and add an entry under `[Unreleased]` in
   `CHANGELOG.md` for user-visible changes.
5. Screenshots are welcome for visual changes; keep them in
   `docs/screenshots/` at 1800 px wide.

## Reporting bugs

Please include:

- macOS version and Mac model / CPU
- Steps to reproduce, expected vs. actual behaviour
- Whether the target is a local APFS volume, external disk or network mount
- Relevant console output if the app misbehaves during a scan

By contributing you agree that your contributions are licensed under the
[MIT License](LICENSE).
