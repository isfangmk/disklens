#ifndef CDISKSCANNER_H
#define CDISKSCANNER_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Bit flags describing a scanned node.
enum {
    DL_NODE_DIRECTORY = 1u << 0,
    DL_NODE_SYMLINK   = 1u << 1,
    DL_NODE_HIDDEN    = 1u << 2,
    DL_NODE_PACKAGE   = 1u << 3,
    DL_NODE_ERROR     = 1u << 4,
    DL_NODE_MOUNT     = 1u << 5
};

/// Scanner options.
enum {
    DL_SCAN_DEFAULT            = 0,
    /// Traverse directories that live on a different device than the root.
    DL_SCAN_CROSS_FILESYSTEMS  = 1u << 0
};

/// One entry in the flattened scan result. Nodes are always stored after their
/// parent, so a single forward pass is enough to rebuild the hierarchy.
typedef struct {
    /// Subtree totals (for files these equal the file's own size).
    uint64_t logicalSize;
    uint64_t allocatedSize;
    /// Number of regular files in this subtree.
    uint64_t fileCount;
    /// Bytes of files directly inside this directory (files: own size).
    uint64_t ownLogicalSize;
    uint64_t ownAllocatedSize;
    /// Modification time (Unix seconds, 0 when unavailable).
    int64_t modifiedAt;
    /// Index of the parent node, -1 for the root.
    int32_t parent;
    /// Number of direct children.
    uint32_t childCount;
    uint32_t flags;
    uint32_t errorCode;
    uint32_t depth;
    /// NUL terminated entry name, owned by the scan handle.
    char *name;
} DLNode;

typedef struct {
    uint64_t totalLogical;
    uint64_t totalAllocated;
    uint64_t fileCount;
    uint64_t directoryCount;
    uint64_t skippedCount;
    uint64_t scannedEntries;
    double duration;
    int cancelled;
} DLScanSummary;

typedef struct {
    uint64_t filesSeen;
    uint64_t dirsSeen;
    uint64_t logicalBytes;
    uint64_t allocatedBytes;
    uint64_t skipped;
    double elapsed;
    int finished;
    int cancelled;
    char currentPath[1024];
} DLScanProgress;

typedef struct DLScanHandle DLScanHandle;

/// Starts a concurrent scan. `threadCount == 0` selects a sensible default.
/// `skipPaths` contains absolute paths whose subtrees are ignored completely.
DLScanHandle *dl_scan_start(const char *rootPath,
                            uint32_t threadCount,
                            uint32_t flags,
                            const char *const *skipPaths,
                            size_t skipCount);

/// Requests cancellation. Safe to call from any thread.
void dl_scan_cancel(DLScanHandle *handle);

/// Polls progress. Returns 1 once the scan has finished (or was cancelled),
/// 0 while work is still in progress.
int dl_scan_poll(DLScanHandle *handle, DLScanProgress *outProgress);

/// Valid after dl_scan_poll returned 1 and the scan wasn't cancelled.
const DLScanSummary *dl_scan_summary(const DLScanHandle *handle);
const DLNode *dl_scan_nodes(const DLScanHandle *handle, size_t *outCount);

/// Stops workers, waits for them and releases all memory.
void dl_scan_free(DLScanHandle *handle);

#ifdef __cplusplus
}
#endif

#endif /* CDISKSCANNER_H */
