# Architecture

This document describes how DiskLens is put together: the native scan engine,
the Swift kit (models and layout algorithms), and the SwiftUI application.

## Module map

```
Sources/
├── CDiskScanner/                 C11 scan engine (libc + pthread only)
│   ├── DiskScanner.c             work queue, getattrlistbulk, aggregation, progress, cancel
│   └── include/
│       ├── CDiskScanner.h        public C API and data structures
│       └── module.modulemap      Clang module for Swift
├── DiskLensKit/                  Swift library, no UI or AppKit dependency
│   ├── DiskScanner.swift         DiskScanTask: progress polling, object-graph construction, teardown
│   ├── FileNode.swift            reference-type tree node
│   ├── ScanResult.swift          lookup table, queries, removal bookkeeping
│   ├── CleanupAdvisor.swift      path-whitelist cleanup rules over a ScanResult
│   ├── FileInsights.swift        extension-based category statistics and modification-time filters
│   ├── ScanSnapshot.swift        metadata-only snapshots, comparison and local snapshot store
│   ├── ScanCoverage.swift        skipped / unreadable location summary from ScanResult
│   ├── TreemapLayout.swift       squarified nested treemap layout
│   ├── SunburstLayout.swift      annular sunburst layout
│   └── Formatting.swift          byte / percentage / count / duration / date formatting
└── DiskLens/                     SwiftUI + AppKit app
    ├── DiskLensApp.swift         App entry point, menu commands, notification names
    ├── Models/
    │   ├── AppModel.swift        observable state and actions
    │   ├── AppTypes.swift        value types (routes, volumes, quick locations, history, toasts)
    │   └── LaunchOptions.swift   DISKLENS_* automation options
    └── UI/                       theme, components, sidebar, top bar, overview (+ coverage), scanning,
                                  cleanup, insights, changes, treemap, sunburst, list / large files,
                                  inspector, analyze view
```

Dependency direction is strictly one-way:

```
CDiskScanner  ◄──  DiskLensKit  ◄──  DiskLens (app)
```

`DiskLensKit` never imports SwiftUI or AppKit, so the scan engine, layout
algorithms and formatting can be tested headlessly by both the standalone
harness and XCTest.

## Scan engine (`CDiskScanner`)

### Public API

| Function | Purpose |
| --- | --- |
| `dl_scan_start(root, threads, flags, skipPaths, skipCount)` | Validates the root, normalizes skip paths and starts the workers. |
| `dl_scan_cancel(handle)` | Sets the cancel flag, wakes every worker, marks the scan done. |
| `dl_scan_poll(handle, &progress)` | Returns 0 while running; on the first call after completion (or cancellation) finalizes totals and returns 1. |
| `dl_scan_nodes(handle, &count)` | Flat node table (index == node id, parents always precede children). |
| `dl_scan_summary(handle)` | Totals, counts and duration (valid after polling returned 1). |
| `dl_scan_free(handle)` | Joins workers and releases all memory. Safe after cancel or normal completion. |

### Traversal

- The root path and every skip path are normalized with `realpath(3)` (a skip
  path that no longer exists falls back to its literal value). A directory is
  skipped when its path equals a skip path or has a `/` boundary after it.
- The root node is always index 0 with `parent = -1`.
- Worker threads pop directories from a LIFO stack (`queue`), read them with
  `open(O_RDONLY | O_DIRECTORY | O_CLOEXEC)` and loop over `getattrlistbulk(2)`
  using a 256 KiB buffer. One call returns many entries at once with:

  | Attribute | Use |
  | --- | --- |
  | `ATTR_CMN_RETURNED_ATTRS` | Tells which fields follow in the packed record. |
  | `ATTR_CMN_ERROR` | Per-entry errno; entries with errors are counted as skipped. |
  | `ATTR_CMN_NAME` | Entry name (`.` and `..` are ignored). |
  | `ATTR_CMN_DEVID` | Requested; mount detection uses `stat(2)` for reliability. |
  | `ATTR_CMN_OBJTYPE` | `VDIR` vs regular file vs symlink. |
  | `ATTR_CMN_MODTIME` | Modification time (`struct timespec`) stored as `DLNode.modifiedAt` (`int64_t` Unix seconds; 0 when unavailable). |
  | `ATTR_CMN_FLAGS` | Requested; hidden files are derived from a leading dot. |
  | `ATTR_FILE_TOTALSIZE` / `ATTR_FILE_ALLOCSIZE` | Logical and allocated size. |
  | `ATTR_FILE_LINKCOUNT` | Requested; hard-link deduplication is not implemented (see trade-offs). |

- Fields are parsed strictly in the order the kernel packs them for the
  requested common attributes: `OBJTYPE` → `MODTIME` → `FLAGS`. The root node's
  `modifiedAt` comes from the `stat(2)` already performed by `dl_scan_start`
  (`st_mtimespec`); other entries take theirs from the bulk call, so no extra
  syscall is issued per entry.

- Symbolic links are never followed: they are recorded as leaf nodes with
  `DL_NODE_SYMLINK`, their own reported sizes (no allocation fallback), and no
  traversal.
- Unless `DL_SCAN_CROSS_FILESYSTEMS` is set, a directory whose `st_dev` differs
  from the root device is marked `DL_NODE_MOUNT` and not traversed. `stat(2)`
  is used because the attributes of a mount-point entry describe the underlying
  filesystem.
- Directories whose name matches a known package extension (`.app`,
  `.framework`, `.photoslibrary`, `.xcodeproj`, …) get `DL_NODE_PACKAGE`.
  They are still traversed so their sizes roll up correctly, but the app does
  not navigate into them.
- Entries of one directory are collected in a local array (`DLLocalNode`) and
  appended to the global table as one contiguous batch under `nodesMutex`.
  Directories are pushed onto the work queue as new tasks; `pending` counts
  queued plus in-flight tasks.

### Completion and aggregation

When a worker finishes a directory it enqueues its subdirectories, decrements
`pending`, and — if `pending` hits zero — sets `doneFlag` and the atomic `done`
flag. The Swift side polls at 80 ms; on the first poll that sees `done`, the C
side runs `dl_finalize_locked` once under `finalizeMutex`:

1. Iterate nodes backwards; add each node's subtree totals (`logicalSize`,
   `allocatedSize`, `fileCount`) to its parent and direct file payload
   (`ownLogicalSize`, `ownAllocatedSize`) to a file's parent directory.
2. For leaf files, `own*` equals the file's own size.
3. Record summary totals, directory count, skipped count and duration.

Because parents always precede children in the table, one reverse pass is
enough. The finalization is linear in the number of nodes and takes a few
milliseconds for roughly one million entries.

### Cancellation and memory safety

- Cancellation is a single atomic flag checked at the top of every directory,
  inside the entry loop, and when popping a new task. `dl_scan_cancel` clears
  the task queue, sets `pending = 0` and broadcasts the condition variable, so
  idle workers wake up and exit immediately.
- A cancelled worker frees its local node batch and returns without touching
  the global table. `dl_scan_free` joins every worker before freeing nodes,
  names, queued paths and synchronization primitives.
- Memory: one `DLNode` per entry plus the name string; nodes are grown
  geometrically (×1.5 + 1024). `sizeof(DLNode)` is 80 bytes (it gained the
  8-byte `modifiedAt`), so the whole disk (~920k entries) uses about 72 MB for
  the node table plus roughly 12 MB of name strings, and the Swift object graph
  adds the same order again.

## Kit (`DiskLensKit`)

### `DiskScanTask`

Wraps the C handle with a `DispatchSourceTimer` on a utility queue:

- every 80 ms it calls `dl_scan_poll`; while running it forwards `ScanProgress`
  to the main queue;
- once finished it detaches the C handle under the lock, builds the `FileNode`
  graph **off the main thread**, frees the C handle and only then calls the
  completion handler on the main queue;
- `cancel()` is a non-blocking flag flip on the C handle;
- `deinit` cancels the scan and hands `dl_scan_free` (which joins workers) to a
  private reaper queue, so releasing a task — for example on the main thread
  when a new scan replaces the previous one — never blocks on a slow
  filesystem call.

`buildResult` creates one `FileNode` per C node, links parents and children
using the parent index, and builds the `[FileNode?]` lookup table
(`index == id`). `DLNode.modifiedAt > 0` is converted to
`Date(timeIntervalSince1970:)` and stored as `FileNode.modifiedAt`; a zero
value (unavailable) becomes `nil`. Root URLs are only stored on the root; every
other URL is derived from the parent chain when needed.

### `FileNode` and `ScanResult` invariants

- `FileNode` is a reference type; `children` is read-only outside the kit
  (`public internal(set)`), and mutations go through `ScanResult.remove`.
  Synthetic trees in tests attach children with `FileNode.attach(_:)` (the
  production scanner builds the graph in `DiskScanTask.buildResult`).
- `modifiedAt` is immutable after construction, matching the metadata captured
  by the scan. Removed nodes keep their metadata but are skipped by queries and
  the cleanup advisor.
- `ScanResult.nodes[id] === node` for every live node; removed nodes become
  `nil` in the table and are flagged `isRemoved`.
- `ScanResult.remove(_:)` rejects:
  - the scan root;
  - nodes already removed;
  - **foreign nodes** — a node whose id maps to a different live object in this
    result, which happens when a node from an older scan is passed after a new
    scan restarted ids at zero.
- Removing a node detaches it from its parent, subtracts its totals from every
  ancestor, reduces the global directory count and marks the whole subtree as
  removed. A scan result is otherwise immutable and can be dropped freely.

### Cleanup advisor (`CleanupAdvisor`)

`CleanupAdvisor` turns a `ScanResult` into `[CleanupSuggestion]` using only
`result.node(atPath:)`; it performs no disk access, never reads file contents
and makes no network requests. Locations outside the scanned tree simply
return `nil` and are omitted, so scanning `/` or another folder cannot suggest
files that were not scanned.

Rules are a fixed whitelist relative to an injectable `homeDirectory` (default
`NSHomeDirectory()`):

| Rule id | Matched paths (relative to home) | Risk | Action |
| --- | --- | --- | --- |
| `xcode-derived-data` | `Library/Developer/Xcode/DerivedData` | `.safe` | `.moveToTrash` |
| `xcode-device-support` | `Library/Developer/Xcode/{iOS,watchOS,tvOS} DeviceSupport` (existing paths merged) | `.safe` | `.moveToTrash` |
| `dev-tool-caches` | `.npm/_cacache`, `Library/Caches/Homebrew`, `Library/Caches/pip`, `Library/Caches/CocoaPods` (merged) | `.safe` | `.moveToTrash` |
| `app-caches` | `Library/Caches` (overlaps dev caches; its literal total is shown) | `.review` | `.moveToTrash` |
| `logs` | `Library/Logs` | `.review` | `.moveToTrash` |
| `old-downloads` | Files under `Downloads` with size > 100,000,000 bytes and modification time older than 180 days; largest 20 | `.review` | `.moveToTrash` |
| `trash` | `.Trash` | `.viewOnly` | `.openTrash` |

- Missing, removed or zero-size nodes are skipped; a rule with no remaining
  matches (or zero total) is omitted, and rules keep this fixed deterministic
  order. Each `CleanupSuggestion` carries its rule id/title, risk, reason,
  matches (each pointing at the live `FileNode`, whose derived properties give
  path, size and `modifiedAt`), and a `totalSize` computed from its matches.
  `Archives`, `Application Support` and `MobileSync/Backup` are never rules.
- Old downloads are found with a single iterative walk over the `Downloads`
  subtree; only non-directory children strictly larger than the threshold and
  strictly older than `now - minimumAge` with an available `modifiedAt` become
  candidates. Candidates are sorted by size descending, then localized name,
  then node id, and truncated to the limit. Thresholds, limit and `now` are
  initializer/parameter seams for deterministic tests.
- Risk levels distinguish safe-to-regenerate caches (`.safe`), items that
  deserve review (`.review`) and view-only locations (`.viewOnly`, Trash).
  The advisor never offers deletion for `.viewOnly`; the UI only exposes
  "open Trash" there.

### File insights (`FileInsights.swift`)

All insight queries reuse metadata already captured by the scan (names,
allocated sizes, modification times). They make no filesystem calls, read no
file contents and never classify by content/UTI.

**Categories (`FileCategory`, `FileTypeAnalyzer`)**

| Category | Example extensions / rule |
| --- | --- |
| 图像 | `jpg`, `jpeg`, `png`, `gif`, `webp`, `heic`, `raw`, `dng`, `psd`, `svg`, … |
| 视频 | `mp4`, `mov`, `mkv`, `avi`, `webm`, `m4v`, … |
| 音频 | `mp3`, `wav`, `flac`, `aac`, `m4a`, `ogg`, … |
| 文稿 | `pdf`, `txt`, `md`, `rtf`, `doc(x)`, `xls(x)`, `ppt(x)`, `csv`, `pages`, `epub`, … |
| 代码与配置 | `swift`, `js`, `tsx`, `py`, `go`, `rs`, `c`, `cpp`, `sh`, `json`, `yml`, `xml`, `plist`, … |
| 压缩包 | `zip`, `rar`, `7z`, `tar`, `gz`, `bz2`, `xz`, `zst`, … |
| 磁盘映像与安装包 | `dmg`, `iso`, `img`, `pkg`, `mpkg`, `vmdk`, `vhd` |
| 应用与包 | Package directories (`.app`, `.framework`, `.photoslibrary`, …) counted once as a whole |
| 其他 | Everything else, including extensionless files, dotfiles and unknown extensions |

- Matching uses the lowercased extension after the last dot; a leading dot
  with no other dot (`.bashrc`) or a trailing dot has no extension. The
  per-pass extension cache keeps classification O(1) amortized while walking
  the tree.
- `FileTypeAnalyzer.statistics(for:limitPerCategory:)` (default 20) walks the
  live tree iteratively. Plain directories are traversed but not counted;
  package directories record their own allocated size and item count as
  `.applications` and their children are not traversed, so package contents
  are not double-counted. Live regular files with size > 0 are recorded;
  zero-size files and removed nodes are ignored.
- Categories are sorted by bytes descending, then by the fixed declaration
  order above. `share` is `bytes / totalBytes` across all counted categories
  (0…1); `totalItems` counts files plus whole packages. Each category keeps
  the largest `limitPerCategory` nodes with a bounded min-heap; ranking is
  larger allocated size first, ties by smaller node id. Removed nodes stay
  out of the heap and the returned breakdowns compare by value semantics
  (identity on retained nodes).

**Time filters (`FileTimeFilter`, `FileTimeQuery`)**

Only live regular files with `size > 0` and a non-nil `modifiedAt` can match;
files inside packages are included like in search and largest-files.

| Preset | Condition (now = query time) |
| --- | --- |
| `recent7Days` | `modifiedAt >= now - 7 days` (inclusive) |
| `recent30Days` | `modifiedAt >= now - 30 days` (inclusive) |
| `olderThan180Days` | `modifiedAt < now - 180 days` (strict) |
| `olderThanOneYear` | `modifiedAt < now - 365 days` (strict) |
| `largeAndOld` | `size > 100,000,000` bytes and `modifiedAt < now - 365 days` (both strict) |

- `FileTimeQuery.files(_:in:now:limit:largeFileMinimumSize:)` scans the flat
  `ScanResult.nodes` table once, summing all matching bytes and count, and
  keeps the largest `limit` (default 100) matches using the same bounded
  min-heap / tie-break rule as categories. `FileTimeFilterResult` exposes the
  full totals together with the ranked (possibly truncated) list.
- Thresholds and windows are constants and injectable parameters so tests
  can place files exactly on each boundary. The app caches a result per
  `(dataVersion, filter)` for 5 minutes and recomputes if the clock moved
  backwards or the cache expired.

### Scan snapshots (`ScanSnapshot.swift`)

Snapshots are metadata-only summaries of a completed scan. Capturing,
comparing, storing and clearing them never reads file contents, never touches
the scanned filesystem and makes no network requests.

**Model and capture**

- `ScanSnapshot` (`Codable`, `Equatable`, `Identifiable`, `formatVersion = 1`)
  stores the scan id, `createdAt` (the scan start time, matching
  `ScanResult.createdAt`), standardized `rootPath`, display name, allocated /
  logical totals, file / directory / skipped counts, non-empty category
  totals, directory summaries, largest-file summaries and two truncation
  flags (`directoriesTruncated`, `filesTruncated`).
- `ScanSnapshot.capture(from:createdAt:id:directoryMinimumSize:directoryLimit:largestFileLimit:)`
  walks `result.nodes` once (skipping removed nodes):
  - categories come from `FileTypeAnalyzer.statistics(for:limitPerCategory: 0)`
    and keep the fixed `FileCategory` order (bytes + item count);
  - every depth-1 directory is collected, plus nested directories whose
    rolled-up allocated size is at least `directoryMinimumSize` (default
    100,000 bytes). Depth-1 candidates are sorted largest first and kept up to
    `directoryLimit`; remaining slots go to the largest nested candidates.
    Defaults: 5,000 directories; 0 keeps none. The kept entries are sorted by
    path and flagged truncated when any candidate was dropped;
  - the largest live files come from `result.largestFiles(limit:)` (default
    200, 0 keeps none), ranked by allocated size with the kit's existing heap
    tie-breaks; `filesTruncated` is true whenever more non-empty live files
    exist than were kept.
- Keeping the directory cap at 5,000 bounds snapshot size and post-scan work:
  on an Apple M2 a 5,000-directory snapshot is about 0.8 MB and encodes in
  roughly 55 ms; loading three such files takes about 135 ms. Almost all
  folder growth is still visible because depth-1 directories are always
  covered and the largest nested directories dominate the folder delta cards.

**Comparison (`SnapshotComparator`)**

`SnapshotComparator.compare(previous:current:folderLimit:fileLimit:)` is pure
value logic:

- `totalDelta = current.totalAllocated - previous.totalAllocated` using
  saturating 64-bit arithmetic (`Int64.min` / `Int64.max` on overflow), plus
  file and directory count deltas and `isSameRoot` (standardized root paths
  must match; the UI warns instead of showing unrelated deltas).
- Category deltas include every category with bytes in either snapshot, sorted
  by absolute delta descending then fixed category order.
- Folder deltas union the directory lists by path; file deltas union the
  largest-file lists by path. A path present on one side only gets `nil` for
  the missing side and is flagged `isAdded` / `isRemoved` (for folders also
  `isApproximate`), because it may be new, deleted, outside the scan root or
  simply below the snapshot threshold / top-file cutoff. Zero deltas are
  omitted. Increases and decreases are sorted by delta magnitude (ties by
  path) and capped separately by `folderLimit` / `fileLimit` (standalone
  default 8; the app requests 5 per direction).
- `hasChanges` is true when totals, counts, categories, folders or files
  differ. File deltas keep the current modification time when available and
  fall back to the previous one.

**Store (`SnapshotStore`)**

- `SnapshotStore.defaultDirectoryURL()` resolves
  `NSHomeDirectory()/Library/Application Support/DiskLens/Snapshots`, so
  automation homes (`HOME` / `CFFIXED_USER_HOME`) keep their snapshots
  isolated. The store takes an injectable `directoryURL` and `retentionLimit`
  (default 1: only the last scan record is kept, minimum 1).
- Each snapshot is one pretty-printed, key-sorted JSON file named
  `snap-<fnv1a64(rootPath)>-<createdAt millis>-<short id>.json`. Timestamps
  use a custom ISO-8601 strategy that writes fractional seconds (milliseconds)
  so newest-first ordering survives a round trip even for back-to-back scans;
  decoding also accepts timestamps without fractions. Slashes are not escaped.
- `save(_:)` rejects unsupported format versions with
  `SnapshotStoreError.unsupportedFormat`, writes atomically and prunes the
  root. `snapshots(forRootPath:)` only reads files with that root's filename
  prefix, decodes them, drops corrupt files, format-version mismatches and
  entries whose decoded `rootPath` differs, and sorts by `createdAt`
  descending then id. `delete(_:)` removes one snapshot file and
  `deleteAll(forRootPath:)` removes every prefixed file for the root.
- `prune(forRootPath:)` orders matching files by the millisecond timestamp and
  tie-breaker embedded in their names and deletes everything beyond
  `retentionLimit`; it never decodes snapshot bodies, so saving stays cheap on
  a full-disk root. Snapshot files are internal artifacts; corruption or
  foreign files with a matching prefix can therefore affect pruning counts
  only in abnormal situations, and are still ignored when loading.
- The app's own app-support folder (`~/Library/Application Support/DiskLens`,
  parent of `Snapshots`) is skipped during scans: `AppModel` creates the
  folder eagerly at launch and adds it to `ScanOptions.skipPaths` whenever it
  lies strictly inside the scanned root. Snapshot files and their parent
  folders therefore never count toward totals, file / directory counts,
  largest-file lists or comparisons (a plain rescan reports `无变化`), while
  scanning that folder itself as the root is still allowed.

### Scan coverage (`ScanCoverage.swift`)

`ScanCoverage.analyze(_:sampleLimit:)` (default 20 samples) derives coverage
from data already in `ScanResult`; it issues no filesystem calls:

- `locatedCount` counts live nodes flagged with `FileNodeFlags.error`
  (`hasReadError`); the engine marks a directory node with the `errno` when it
  cannot be opened or listed. `skippedCount` is `result.skippedCount`, which
  also includes entries the engine skipped before any node could be created
  (per-entry errors, mounts, allocation failures).
- `unlocatedCount = max(0, skippedCount - locatedCount)` and
  `issueCount = max(skippedCount, locatedCount)` (`locatedCount +
  unlocatedCount`), so overlapping engine skips and located error nodes are
  never double counted. `isComplete` is true only when both are zero.
- `ScanCoverageReason` classifies `errorCode` (an `errno` value stored as
  `UInt32`): `EACCES` / `EPERM` → `.permissionDenied`, `ENOENT` → `.notFound`,
  `EIO` → `.inputOutput`, `ENOMEM` → `.outOfMemory`, everything else →
  `.other`. Counts per reason are exposed alongside the samples.
- Samples are the error-marked nodes sorted by depth ascending then
  relative path, capped at `sampleLimit`; each carries full path, relative
  path, reason, raw error code and directory/file kind. `ScanCoverage.complete`
  is the zero-issue value used before a scan exists.
- The app caches one `ScanCoverage` per `dataVersion`; `finishScan` and
  `finishRemoval` clear it so the overview banner and detail sheet follow
  rescans and deletions.

### Layout engines

**Treemap (`TreemapLayoutEngine`)**

- `squarify(values:in:)` implements the Bruls–Huizing–van Wijk squarified
  treemap. It cleans non-positive / non-finite input (zero rects), lays out
  rows along the shorter side while the worst aspect ratio improves, and
  assigns the remainder of a row to its last item so rounding never leaves
  gaps or overlaps.
- `layout(node:in:maxDepth:maxItems:)` lays out direct children of a folder:
  - children with zero size are ignored; the rest are sorted by size
    descending (ties by localized name);
  - at each level the tail beyond `limit` is folded into a synthetic
    `其他 N 项` cell with a negative id (`topLimit = 28` at depth 0, 14 inside);
  - every cell is inset by a gap that shrinks with depth and rounded in the
    UI; directories that still have room reserve a header strip (24 pt at
    depth 0, 16 pt deeper) and recurse into the remaining area;
  - recursion stops at `maxDepth` or when the remaining area is too small,
    so the item count stays bounded (the app requests depth 4, at most 1100
    items).

`ScanResult.search(_:in:limit:)` works the same way for names: it searches
only live descendants of the folder in the breadcrumb (the scan root means
the whole result), keeps the best `limit` hits in the same bounded heap and
returns them by size. `AppModel.searchResults(in:)` passes the current folder.
Plain ASCII queries take a fast UTF-8 path that folds ASCII letters in place;
queries with non-ASCII characters fall back to Foundation's case- and
diacritic-insensitive search. A whole-disk search over ~920k entries takes
roughly 10–30 ms per keystroke.

`ScanResult.largestFiles(in:limit:includeHidden:)` walks a folder's subtree
iteratively and returns its largest live files by allocated size;
`largestFiles(limit:includeHidden:)` is the same query scoped to the scan
root. The "Large files" view uses the folder-scoped variant with the folder in
the breadcrumb, so its list, totals and percentages follow navigation.

Selection keeps a bounded min-heap of `limit` entries instead of collecting
and sorting the subtree: larger allocated size first, ties broken by localized
name and id. Almost every file is rejected with a single size comparison, so
the cost is effectively O(n) time and O(k) memory (≈12 ms for the ~680k files
on a whole disk, versus several seconds for a full sort with the localized
tie-break). The scan root is read straight from the flat node table; nested
folders walk their child arrays. `AppModel.largestFiles(in:)` caches the result
per `(dataVersion, folderID)`.

**Sunburst (`SunburstLayoutEngine`)**

- Angles are radians measured clockwise from 12 o'clock in `[0, 2π]`.
- Each arc gets a visible gap (`min(0.0085, span × 0.11)`) subtracted from both
  ends; arcs narrower than 0.002 rad are dropped.
- Top level keeps up to 17 slices (16 + aggregate), each nested level up to 12;
  children split their parent's span proportionally to size; recursion stops
  at `maxDepth` (4 rings) or `maxArcs` (520).
- The view rotates arcs by −90° because SwiftUI `Path.addArc` starts at
  3 o'clock; hit testing converts the pointer to the same clockwise-from-top
  convention. Callouts are drawn for top-level arcs wider than 0.25 rad.

### Formatting

All formatting is locale-stable for tests: decimal byte units with 1000-based
steps and trimmed zeros, adaptive percentage precision, grouped counts,
signed byte / count deltas (`SignedByteFormat` / `SignedCountFormat`),
Chinese duration strings, relative dates, `DateFormat.shortDate` (`M月d日`
for dates in the current year, `yyyy-MM-dd` otherwise) and
`DateFormat.timestamp` (`今天 HH:mm`, `昨天 HH:mm`, `M月d日 HH:mm` within the
current year, `yyyy年M月d日 HH:mm` otherwise), using a fixed Gregorian
calendar and injectable `now`.

## App (`DiskLens`)

### State (`AppModel`)

One `ObservableObject` owns everything user-visible:

| Group | State |
| --- | --- |
| Navigation | `route` (`.overview` / `.analyze` / `.insights` / `.changes` / `.cleanup`), `viewMode`, `currentFolderID`, `selectedNodeID`, `searchText` |
| Insights | `insightsSection` (`.types` / `.time`, default `.types`), `insightsCategory: FileCategory?`, `insightsTimeFilter` (default `.recent30Days`) |
| Last-scan comparison | `currentSnapshot`, `snapshotComparison`, `isCurrentSnapshotSaved` — the record for the current scan and its comparison with the immediately preceding scan; managed automatically after each scan, with no user-facing controls or history list |
| Scanning | `isScanning`, `progress`, `scanningDisplayName`, `scanningRootPath`, `scanResult`, `dataVersion` |
| System | `volumes`, `selectedVolumeID`, `quickLocations`, `sidebarLocations`, `history` |
| Feedback | `toast`, `pendingDelete`, `isDropTargeted` |

- `dataVersion` increments whenever the scan result changes (new scan or a
  removal). Derived caches — layout caches, `largestFiles(in:)`,
  `searchResults`, `cachedCleanup`, `cachedTypeStatistics`,
  `cachedTimeFilter` and `cachedCoverage` — key on it (the large-file cache
  also keys on the folder id; the time-filter cache also keys on the filter
  and a 300 s timestamp), so no view has to observe deep tree mutations.
- The cleanup cache stores the advisor's suggestions for the current
  `dataVersion`; `finishScan` and `finishRemoval` clear it, so the sidebar
  badge, CleanupView and totals recompute after every scan or deletion.
  `cleanupTotalSize` is the sum of the cached suggestions' `totalSize`.
  Insight and coverage caches are cleared in the same two places, and
  `fileTypeStatistics()` / `fileTimeFilterResult(_:)` / `scanCoverage()`
  recompute lazily, so the insights sidebar badge (`N 类`), top-bar subtitle,
  category cards, time-filter list and overview coverage banner/sheet all
  follow deletions automatically.
- Last-scan comparison workflow (fully automatic, previous scan only): `init`
  creates `SnapshotStore` at `SnapshotStore.defaultDirectoryURL()` and eagerly
  creates the app-support folder so its parents are already part of the tree
  before the first scan. After a successful scan `finishScan` calls
  `prepareSnapshots(for:)`: capture `currentSnapshot`, read the stored record
  for the standardized root (the newest record whose id differs from the
  current one becomes the comparison baseline), then save the current record.
  Because the store's default retention limit is 1, saving replaces the
  previous record, so the next scan always compares against the immediately
  preceding scan; users upgrading from a multi-record store keep the newest
  old record as their baseline while older ones are pruned. The comparison
  requests 5 folder and 5 file deltas per direction. If saving fails, the scan
  remains usable, `isCurrentSnapshotSaved` stays false (the UI shows a passive
  `本次未记录` pill and the next scan retries automatically) and an error toast
  is shown. There are no toggle, manual-save, clear or history controls.
- `selectVolume` returns from `.insights`, `.changes` or `.cleanup` to the
  overview just like it does from `.analyze` when another volume is picked.
- `locate(_:)` resolves the node by id against the current result (rejecting
  removed/foreign nodes), delegates navigation to `openSearchResult` (which
  sets the breadcrumb parent folder and selection) and switches to the list
  view of `.analyze`.
- `startScan` increments a generation counter before cancelling the previous
  task; callbacks carrying a stale generation are ignored. This makes the
  progress/completion callbacks from cancelled or replaced scans harmless.
  Besides the `/`-only system skip list, it asks `ownSnapshotSkipPath(forRoot:)`
  for the app-support folder (comparing both standardized and symlink-resolved
  forms, never skipping when that folder is the root itself) and appends it to
  `ScanOptions.skipPaths`.
- While a scan runs the model holds a `ProcessInfo` activity
  (`userInitiated`, no idle sleep) and releases it in `finishScan`.
- Search and large-file results are memoized per `(dataVersion, folderID,
  trimmed query)` because view bodies re-evaluate on hover, selection and
  resize; navigating to another folder re-scopes the active search.
- `rescan()` passes a `returnToRoute` when the user rescans from `.insights`,
  `.changes` or `.cleanup`; `finishScan` prefers the one-shot `DISKLENS_ROUTE`
  launch override, then `returnToRoute`, and otherwise lands on `.analyze` as
  before. Cancellation or failure always returns to the previous route.
- Sidebar badges for `.insights` and `.cleanup` compute lazily from cached
  queries; the `.changes` badge shows the signed total delta (or `有变化` when
  other deltas are non-zero but the byte total ties), `无变化` when a
  comparison exists and everything matches, and nothing on the first scan
  (no previous record). The top bar shows `上次 → 本次 · 变化 ±X` (using
  total-delta and count wording without the word snapshot) or
  `尚无上次扫描可对比` for `.changes`, and offers the same rescan button as
  other analysis pages.

### Delete flow

```
Inspector / context menu / CleanupView / InsightsView row
        │  requestDelete(node) → pendingDelete
        ▼
SwiftUI alert "移到废纸篓？"  ──取消──► pendingDelete = nil
        │ 确认
        ▼
confirmDelete(): capture (result, live)   ← identity check live === node
        │  NSWorkspace.recycle([live.url]) (async)
        ▼
main queue callback
        ├─ error   → error toast
        └─ success → finishRemoval(of:from:)
                     ├─ scanResult !== result → success toast only (old result is gone)
                     └─ result.remove(node), fix folder/selection, dataVersion += 1,
                        clear caches, success toast "已移到废纸篓 · 释放 X"
```

Both guards exist for the same reason: recycling is asynchronous, so the
analysis can be replaced or the folder can change while the system moves the
file. The kit's ownership check in `ScanResult.remove` is the last line of
defense. Cleanup suggestions never get a separate delete path: every delete
button is disabled for the scan root / mount points and goes through
`AppModel.requestDelete`, and the `trash` suggestion only calls
`AppModel.openTrash()` (`NSWorkspace.open(~/.Trash)`), never a recycle.

### Views

- `RootView` picks the content for the current route, hosts the toast overlay,
  drop target, delete alert and menu notification handlers, and provides the
  derived `Theme` through the environment (dark / light / system).
- `OverviewView` composes the hero card (capacity ring, legend, actions),
  the coverage banner (`CoverageBanner`, shown whenever a scan result exists),
  quick-location grid, recent scans and insights. `AppModel.heroSlices(for:)`
  merges scanned top-level categories with the volume's used / free capacity;
  `CapacityRingView` normalizes arcs against `max(total, sum(slices))` so the
  ring always closes even if scan totals ever exceed the reported capacity.
  `CoverageBanner` reads the cached `scanCoverage()`: a clean scan shows
  `覆盖完整`; otherwise it shows the issue count, located reason parts and
  unlocated count summary, and opens `CoverageDetailView` as a sheet with
  metric tiles, an explanation of the estimate, per-reason distribution bars,
  sample rows (copy full path with inline checkmark feedback) and a Full Disk
  Access card that opens System Settings via
  `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`.
- `ChangesView` owns the comparison page and never mentions snapshots to the
  user; everything is phrased as "last scan" vs "this scan". A passive info
  row (shield icon, `仅与上次扫描对比 · 只记录占用、分类与路径元数据，不读取文件内容`;
  no buttons or switches) sits above either the comparison content or the
  first-scan state. When `previous.skippedCount != current.skippedCount`, a
  compact blue / amber note directly under the summary explains whether
  coverage became more complete (`占用增量可能包含上次未能读取的内容`) or
  skipped more items (`占用可能被低估，差值仅供参考`). Comparison content
  stacks a summary card (`与上次扫描对比`, baseline → current totals with the
  previous and current timestamps, signed total delta, file / directory count
  deltas; `无变化` pill when identical), an adaptive grid of category delta
  tiles, two `SnapshotDiffCard`s (folder and largest-file increases /
  decreases, max 5 rows each direction with `仅本次出现` / `仅上次出现`
  subtitles and explanatory tooltips), a non-comparable warning fallback and
  footnotes that interpolate the capture thresholds / caps from
  `ScanSnapshot`. The first-scan state shows `已记录本次扫描` / a failed-save
  variant (`本次未记录` pill) plus `本次扫描概览` (totals, counts, skipped
  count, category tiles) and a guidance message for the next scan.
- `ScanningView` shows live counters and the current path from `ScanProgress`.
- `AnalyzeView` owns the breadcrumb / view switcher / search field row, the
  summary bar, the content card, the inspector, the search overlay and the
  hover tooltip. The search overlay is scoped to the breadcrumb folder: its
  subtitle names that folder, row paths are relative to it, and row
  percentages use the folder's size. Charts and the file list are plain SwiftUI views over the
  current folder node.
- `TreemapView` / `SunburstView` draw on `Canvas` and receive mouse events via
  `MouseArea` (`NSViewRepresentable` wrapping a flipped `NSView` with a
  tracking area). Layout results are cached in `TreemapCache` / `SunburstCache`
  keyed by node id, data version, geometry and version-independent node facts.
- `FileListView` sorts children in memory, highlights the selected row and
  scrolls to the selection both when it changes and when the view appears with
  a selection already set (used by "locate" and search). It has a sortable
  "修改时间" column (header toggles ascending/descending, independent of the
  other keys; default remains size descending) and formats dates with
  `DateFormat.shortDate`. Missing modification times (nil) sort last and show
  "—".
- `LargeFilesView` keeps its data source as the largest 100 files of the
  current folder (size-selected by the kit); a segmented toggle switches the
  presentation between "按大小" (default, original order) and "最久未修改"
  (in-memory ascending sort of those 100 items by `modifiedAt`, nil last, with
  each row showing its modified date and the header subtitle changing). The
  largest-value normalization for the per-row bars does not depend on the
  current sort order.
- `CleanupView` renders the summary bar (`预计可释放`, rule count, scan
  scope), rule cards (title, risk badge, reason, total size and match rows with
  icon/name/path/size/mtime plus reveal and delete buttons) and the empty state
  when the current scan has no matches. Trash rows only offer "打开废纸篓". It
  calls `model.cleanupSuggestions()` so sidebar badge and page share one cached
  pass per `dataVersion`; deletion uses the normal confirmation alert and
  recomputes after removal.
- `InsightsView` owns the insights page with a segmented `.types` / `.time`
  switcher. The types section composes a summary bar (total categorized bytes,
  stacked `CategoryShareBar` drawn on `Canvas`, category/item counts), an
  adaptive `LazyVGrid` of category cards (icon, title, share, `UsageBar`,
  bytes and item count) and a detail card listing the selected category's top
  items via `LargeFileRow` (falling back to the first category when the
  remembered one no longer exists). The time section shows five preset chips,
  a matched-bytes / total-count summary and a ranked file list (up to 100)
  using the same row, with a truncation pill and empty states. Rows reuse
  `LargeFileRow`'s locate / reveal / delete actions and context menu; selecting
  or deleting a row mutates `AppModel`, so cached statistics and badges refresh
  on the next render. Both tabs fit 1180×760 and 1460×920 in dark and light.
- `InspectorView` shows the selected node or, without selection, the current
  folder. Delete is disabled for the scan root and mount points.
- The version badge in the sidebar is not hard-coded: `AppVersion.display`
  reads the bundle's `CFBundleShortVersionString`, which `build_app.sh` fills
  from the repository `VERSION` file (and verifies after assembling the
  bundle). Bumping `VERSION` / the release tag is the only place a version
  number lives.

### Automation hooks (`LaunchOptions`)

`LaunchOptions.fromEnvironment()` parses `DISKLENS_AUTOSCAN*`,
`DISKLENS_VIEW`, `DISKLENS_FOLDER`, `DISKLENS_FOCUS`, `DISKLENS_SEARCH`,
`DISKLENS_ROUTE` and the optional `DISKLENS_INSIGHTS_SECTION`,
`DISKLENS_INSIGHTS_CATEGORY` and `DISKLENS_INSIGHTS_FILTER` overrides once at
launch. `DISKLENS_ROUTE` accepts `overview`, `analyze`, `insights`, `changes`
or `cleanup` and is stored as an optional `initialRoute`; the insights
overrides are applied with the post-scan result overrides. Only autoscan
starts work by itself; the other overrides are consumed exactly once after
the first completed scan, so subsequent interactive scans are unaffected.
Snapshots saved through automation live under the home passed in `HOME` /
`CFFIXED_USER_HOME` because the store resolves `NSHomeDirectory()`.
See the README for the table of variables.

## Testing strategy

| Layer | Where | How it runs |
| --- | --- | --- |
| C engine + kit + layouts | `Tests/ManualTests/main.swift` | `./scripts/test_kit.sh` — compiles C, kit and harness with plain `swiftc`/`clang`; used locally and in CI |
| Same behaviours for Xcode / SwiftPM users | `Tests/DiskLensKitTests/DiskLensKitTests.swift`, `CleanupAdvisorTests.swift`, `FileInsightsTests.swift`, `ScanSnapshotTests.swift` | `swift test` (full Xcode toolchain); also run in CI and the release workflow |
| Build & bundle | `scripts/build_app.sh` + CI | Ad-hoc sign, `codesign --verify --deep --strict`, bundle sanity checks |
| UI & automation | `DISKLENS_*` variables | Launch with `--env`, capture window screenshots, verify visually / with accessibility actions |

The standalone harness covers formatting (including `shortDate`), squarify
area/overlap invariants, fixture scanning (counts, sizes, `utimes`-set
modification times within 1 second for files/directories/root/symlinks,
hidden files, skip paths, missing paths), removal bookkeeping including
foreign-node rejection, treemap and sunburst layouts including aggregation
limits, the complete `CleanupAdvisor` rule set (risk/action/totals, merged
paths, boundary sizes and ages, top-20 limit, zero/missing/removed skipping,
recomputation after removal, non-home scans, no Archives/Application
Support/MobileSync matches, fixture-home scan), file-type statistics
(classification of extensions/case/dotfiles/packages/plain directories/zero
size/removed nodes, ordering and shares, top-K limits and id tie-breaks,
empty result), time filters (exact inclusive/strict boundaries for all five
presets, large-file minimum, nil modifiedAt, directories/removed nodes,
ranking/truncation and totals, recomputation after removal, real fixture
scan), scan snapshots (capture scope, category order, depth-1 priority and
nested threshold / cap, file limits and truncation flags, empty tree,
comparison ordering / limits / added-removed flags / identical / cross-root /
extreme delta clamping, store round trip, millisecond ordering, retention per
root including the default single-record retention, prefix isolation,
corrupt / future-format files, single and bulk deletion, signed formatting and
timestamp formatting), scan coverage
(classification of `EACCES`/`EPERM`/`ENOENT`/`EIO`/`ENOMEM`/unknown, located
vs engine-only skips, `issueCount` formula, samples ordering / limit, clean
and located-more-than-skipped cases), and task lifecycle (cancellation and
non-blocking release). The XCTest target mirrors these checks (619 standalone
checks in total), and the standalone harness adds optional `--bench` /
`--bench-root /` flags for real-world benchmarks. CI runs
`./scripts/test_kit.sh` followed by `swift test`, then builds and verifies the
app bundle.

## Design trade-offs

- **Polling vs. callbacks from C**: 80 ms polling keeps the C engine free of
  Swift/Objective-C runtime dependencies and makes cancellation and teardown
  easy to reason about; progress latency is invisible at this interval.
- **Flat node table + side links**: the C side only stores flat nodes; Swift
  builds the parent/child graph once on a background thread. This keeps the C
  engine small while still allowing fast indexed lookups (`node(id:)`) in the
  app.
- **Package directories are traversed but opaque in the UI**: users expect
  `WeChat.app` to be a single 1.5 GB item, yet its files should still count
  towards totals and appear in "largest files"; navigation simply refuses to
  open packages.
- **Hard links are counted per directory entry** (each link contributes its
  size), because deduplicating by inode would also require deciding which
  directory owns the shared data. This is documented as a limitation; APFS
  clones are accounted for by the filesystem's allocation reporting.
- **Whitelisted cleanup rules only**: suggestions are derived from a fixed set
  of home-relative paths and metadata already present in the scan result. This
  keeps the safety story auditable (and avoids reading file contents or adding
  disk APIs), at the cost of not detecting duplicates or arbitrary stale files.
  Old-download thresholds are strict (`>` 100 MB decimal, older than 180 days)
  and capped to the 20 largest; overlapping cache paths are shown literally
  rather than deduplicated so each rule's total is easy to verify.
- **Sorting in the large-file view is presentation-only**: the kit still
  selects the top 100 by size for the current folder; switching to "oldest
  modified" reorders just those items in memory, so the curated set and its
  cost stay the same.
- **File categories are extension-only**: no content inspection or UTI
  lookup keeps insight passes pure metadata reads and cheap over ~900k
  entries. Package directories count once as `.applications` (rather than
  classifying their internals), matching the rest of the app where packages
  are opaque; the trade-off is that loose resources inside a package only
  surface in time filters, search and largest files.
- **Insights ranking breaks ties by node id**: the bounded heap shared by
  category top-K and time-filter results compares size first, then the
  stable, locale-independent node id. This avoids localized-name comparison
  on every candidate while remaining deterministic across runs.
- **Snapshots keep bounded metadata lists, not full trees**: storing every
  directory and file path would make each snapshot tens of megabytes on a full
  disk. Keeping all depth-1 directories, the largest nested directories at or
  above 100 KB (cap 5,000) and the top 200 files captures the user-visible
  growth at a fraction of the size and post-scan cost. Single-side entries are
  labelled approximate because a missing entry may simply be below the
  thresholds; total, category and count deltas still come from the full scan.
- **Coverage is an estimate over existing scan data**: the engine's skipped
  counter is the only complete count of skipped entries, while only
  error-marked directory nodes carry paths and errno values.
  `max(skippedCount, locatedCount)` avoids double counting when the two sets
  overlap, at the cost of a small error when they only partially overlap; no
  extra stat / retry pass is made, so scans stay fast and never try to bypass
  system permissions.
