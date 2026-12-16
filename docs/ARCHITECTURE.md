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
│   ├── TreemapLayout.swift       squarified nested treemap layout
│   ├── SunburstLayout.swift      annular sunburst layout
│   └── Formatting.swift          byte / percentage / count / duration / relative date formatting
└── DiskLens/                     SwiftUI + AppKit app
    ├── DiskLensApp.swift         App entry point, menu commands, notification names
    ├── Models/
    │   ├── AppModel.swift        observable state and actions
    │   ├── AppTypes.swift        value types (routes, volumes, quick locations, history, toasts)
    │   └── LaunchOptions.swift   DISKLENS_* automation options
    └── UI/                       theme, components, sidebar, top bar, overview, scanning,
                                  treemap, sunburst, list / large files, inspector, analyze view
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
  | `ATTR_CMN_FLAGS` | Requested; hidden files are derived from a leading dot. |
  | `ATTR_FILE_TOTALSIZE` / `ATTR_FILE_ALLOCSIZE` | Logical and allocated size. |
  | `ATTR_FILE_LINKCOUNT` | Requested; hard-link deduplication is not implemented (see trade-offs). |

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
  geometrically (×1.5 + 1024). For the whole disk (~920k entries) the node
  table is about 66 MB (72 bytes per node) plus roughly 12 MB of name strings,
  and the Swift object graph adds the same order again.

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
(`index == id`). Root URLs are only stored on the root; every other URL is
derived from the parent chain when needed.

### `FileNode` and `ScanResult` invariants

- `FileNode` is a reference type; `children` is read-only outside the kit
  (`public internal(set)`), and mutations go through `ScanResult.remove`.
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
Chinese duration strings and relative dates.

## App (`DiskLens`)

### State (`AppModel`)

One `ObservableObject` owns everything user-visible:

| Group | State |
| --- | --- |
| Navigation | `route` (`.overview` / `.analyze`), `viewMode`, `currentFolderID`, `selectedNodeID`, `searchText` |
| Scanning | `isScanning`, `progress`, `scanningDisplayName`, `scanningRootPath`, `scanResult`, `dataVersion` |
| System | `volumes`, `selectedVolumeID`, `quickLocations`, `sidebarLocations`, `history` |
| Feedback | `toast`, `pendingDelete`, `isDropTargeted` |

- `dataVersion` increments whenever the scan result changes (new scan or a
  removal). Derived caches — layout caches, `largestFiles(in:)`,
  `searchResults` — key on it (the large-file cache also keys on the folder
  id), so no view has to observe deep tree mutations.
- `startScan` increments a generation counter before cancelling the previous
  task; callbacks carrying a stale generation are ignored. This makes the
  progress/completion callbacks from cancelled or replaced scans harmless.
- While a scan runs the model holds a `ProcessInfo` activity
  (`userInitiated`, no idle sleep) and releases it in `finishScan`.
- Search and large-file results are memoized per `(dataVersion, folderID,
  trimmed query)` because view bodies re-evaluate on hover, selection and
  resize; navigating to another folder re-scopes the active search.
- `finishScan` routes to the analysis view on success; on cancellation it
  returns to the route the user came from, keeping any earlier result.

### Delete flow

```
Inspector / context menu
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
defense.

### Views

- `RootView` picks the content for the current route, hosts the toast overlay,
  drop target, delete alert and menu notification handlers, and provides the
  derived `Theme` through the environment (dark / light / system).
- `OverviewView` composes the hero card (capacity ring, legend, actions),
  quick-location grid, recent scans and insights. `AppModel.heroSlices(for:)`
  merges scanned top-level categories with the volume's used / free capacity;
  `CapacityRingView` normalizes arcs against `max(total, sum(slices))` so the
  ring always closes even if scan totals ever exceed the reported capacity.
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
  a selection already set (used by "locate" and search).
- `InspectorView` shows the selected node or, without selection, the current
  folder. Delete is disabled for the scan root and mount points.
- The version badge in the sidebar is not hard-coded: `AppVersion.display`
  reads the bundle's `CFBundleShortVersionString`, which `build_app.sh` fills
  from the repository `VERSION` file (and verifies after assembling the
  bundle). Bumping `VERSION` / the release tag is the only place a version
  number lives.

### Automation hooks (`LaunchOptions`)

`LaunchOptions.fromEnvironment()` parses `DISKLENS_AUTOSCAN*`,
`DISKLENS_VIEW`, `DISKLENS_FOLDER`, `DISKLENS_FOCUS`, `DISKLENS_SEARCH` and
`DISKLENS_ROUTE` once at launch. Only autoscan starts work by itself; the
other overrides are consumed exactly once after the first completed scan, so
subsequent interactive scans are unaffected. See the README for the table of
variables.

## Testing strategy

| Layer | Where | How it runs |
| --- | --- | --- |
| C engine + kit + layouts | `Tests/ManualTests/main.swift` | `./scripts/test_kit.sh` — compiles C, kit and harness with plain `swiftc`/`clang`; used locally and in CI |
| Same behaviours for Xcode / SwiftPM users | `Tests/DiskLensKitTests/DiskLensKitTests.swift` | `swift test` or Xcode (needs a full Xcode toolchain with XCTest) |
| Build & bundle | `scripts/build_app.sh` + CI | Ad-hoc sign, `codesign --verify --deep --strict`, bundle sanity checks |
| UI & automation | `DISKLENS_*` variables | Launch with `--env`, capture window screenshots, verify visually |

The standalone harness covers formatting, squarify area/overlap invariants,
fixture scanning (counts, sizes, symlinks, hidden files, skip paths, missing
paths), removal bookkeeping including foreign-node rejection, treemap and
sunburst layouts including aggregation limits, and task lifecycle
(cancellation and non-blocking release). Optional `--bench` / `--bench-root /`
flags run real-world benchmarks.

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
