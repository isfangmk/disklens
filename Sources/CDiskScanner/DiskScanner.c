#include "CDiskScanner.h"

#include <sys/attr.h>
#include <sys/errno.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/vnode.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <unistd.h>

#define DL_ATTR_BUFFER_SIZE (256 * 1024)
#define DL_PATH_MAX 4096
#define DL_CURRENT_PATH_MAX 1024

typedef struct {
    int32_t nodeIndex;
    uint32_t depth;
    char *path;
} DLTask;

typedef struct {
    DLNode node;
    uint8_t traverse;
} DLLocalNode;

struct DLScanHandle {
    pthread_mutex_t queueMutex;
    pthread_cond_t queueCond;
    DLTask *queue;
    size_t queueCount;
    size_t queueCapacity;
    size_t pending;
    int doneFlag;
    int cancelledFlag;

    pthread_mutex_t nodesMutex;
    DLNode *nodes;
    size_t nodeCount;
    size_t nodeCapacity;
    int finalized;

    pthread_mutex_t pathMutex;
    char currentPath[DL_CURRENT_PATH_MAX];

    pthread_mutex_t finalizeMutex;

    pthread_t *threads;
    uint32_t threadCount;

    uint32_t flags;
    char *rootPath;
    dev_t rootDev;
    char **skipPaths;
    size_t skipCount;

    atomic_uint_fast64_t filesSeen;
    atomic_uint_fast64_t dirsSeen;
    atomic_uint_fast64_t logicalBytes;
    atomic_uint_fast64_t allocatedBytes;
    atomic_uint_fast64_t skipped;
    atomic_int done;
    atomic_int cancel;

    double startTime;

    DLScanSummary summary;
    int summaryValid;
};

#pragma mark - Time & Paths

static double dl_now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static char *dl_strdup(const char *s) {
    size_t len = strlen(s);
    char *copy = (char *)malloc(len + 1);
    if (copy) {
        memcpy(copy, s, len + 1);
    }
    return copy;
}

static char *dl_join_path(const char *dir, const char *name) {
    size_t dlen = strlen(dir);
    size_t nlen = strlen(name);
    bool slash = (dlen > 0 && dir[dlen - 1] == '/');
    size_t total = dlen + (slash ? 0 : 1) + nlen + 1;
    char *out = (char *)malloc(total);
    if (!out) return NULL;
    memcpy(out, dir, dlen);
    size_t offset = dlen;
    if (!slash) out[offset++] = '/';
    memcpy(out + offset, name, nlen + 1);
    return out;
}

static void dl_strip_trailing_slashes(char *path) {
    size_t len = strlen(path);
    while (len > 1 && path[len - 1] == '/') {
        path[--len] = '\0';
    }
}

static bool dl_path_is_skipped(const DLScanHandle *h, const char *path) {
    for (size_t i = 0; i < h->skipCount; i++) {
        const char *skip = h->skipPaths[i];
        size_t len = strlen(skip);
        if (len == 0) continue;
        if (strncmp(path, skip, len) == 0 && (path[len] == '/' || path[len] == '\0')) {
            return true;
        }
    }
    return false;
}

static const char *dl_extension(const char *name) {
    const char *dot = strrchr(name, '.');
    if (!dot || dot == name) return "";
    return dot + 1;
}

static bool dl_is_package_name(const char *name) {
    const char *ext = dl_extension(name);
    if (ext[0] == '\0') return false;
    static const char *const extensions[] = {
        "app", "framework", "bundle", "plugin", "kext", "appex", "xpc",
        "service", "systemextension", "driver", "dext", "photoslibrary",
        "xcodeproj", "xcworkspace", "playground", "logicx", "band", "rtfd",
        "doccarchive", "imovielibrary", "fcpbundle", "tvlibrary", "musiclibrary",
        NULL
    };
    for (size_t i = 0; extensions[i] != NULL; i++) {
        if (strcasecmp(ext, extensions[i]) == 0) return true;
    }
    return false;
}

#pragma mark - Queue helpers (queueMutex held)

static bool dl_queue_push_locked(DLScanHandle *h, int32_t nodeIndex, uint32_t depth, char *path) {
    if (h->queueCount == h->queueCapacity) {
        size_t newCap = h->queueCapacity == 0 ? 64 : h->queueCapacity * 2;
        DLTask *grown = (DLTask *)realloc(h->queue, newCap * sizeof(DLTask));
        if (!grown) return false;
        h->queue = grown;
        h->queueCapacity = newCap;
    }
    h->queue[h->queueCount].nodeIndex = nodeIndex;
    h->queue[h->queueCount].depth = depth;
    h->queue[h->queueCount].path = path;
    h->queueCount++;
    return true;
}

static DLTask dl_queue_pop_locked(DLScanHandle *h) {
    h->queueCount--;
    return h->queue[h->queueCount];
}

static void dl_free_queued_tasks_locked(DLScanHandle *h) {
    for (size_t i = 0; i < h->queueCount; i++) {
        free(h->queue[i].path);
        h->queue[i].path = NULL;
    }
    h->queueCount = 0;
}

#pragma mark - Nodes

static bool dl_reserve_nodes_locked(DLScanHandle *h, size_t needed) {
    if (needed <= h->nodeCapacity) return true;
    size_t newCap = h->nodeCapacity == 0 ? 4096 : h->nodeCapacity;
    while (newCap < needed) {
        newCap += newCap / 2 + 1024;
    }
    DLNode *grown = (DLNode *)realloc(h->nodes, newCap * sizeof(DLNode));
    if (!grown) return false;
    h->nodes = grown;
    h->nodeCapacity = newCap;
    return true;
}

static void dl_mark_node_error(DLScanHandle *h, int32_t index, uint32_t errorCode) {
    pthread_mutex_lock(&h->nodesMutex);
    if (index >= 0 && (size_t)index < h->nodeCount) {
        h->nodes[index].flags |= DL_NODE_ERROR;
        h->nodes[index].errorCode = errorCode;
    }
    pthread_mutex_unlock(&h->nodesMutex);
}

#pragma mark - Scanning a directory

static void dl_free_local_nodes(DLLocalNode *locals, size_t count, bool freeNames) {
    if (!locals) return;
    if (freeNames) {
        for (size_t i = 0; i < count; i++) {
            free(locals[i].node.name);
        }
    }
    free(locals);
}

static bool dl_append_local_node(DLLocalNode **locals, size_t *count, size_t *capacity,
                                 const DLNode *node, uint8_t traverse) {
    if (*count == *capacity) {
        size_t newCap = *capacity == 0 ? 64 : *capacity * 2;
        DLLocalNode *grown = (DLLocalNode *)realloc(*locals, newCap * sizeof(DLLocalNode));
        if (!grown) return false;
        *locals = grown;
        *capacity = newCap;
    }
    (*locals)[*count].node = *node;
    (*locals)[*count].traverse = traverse;
    (*count)++;
    return true;
}

/// Marks a popped task as complete and signals waiting workers / completion.
static void dl_finish_task(DLScanHandle *h) {
    pthread_mutex_lock(&h->queueMutex);
    if (!h->cancelledFlag) {
        if (h->pending > 0) h->pending--;
        if (h->pending == 0) {
            h->doneFlag = 1;
            atomic_store_explicit(&h->done, 1, memory_order_release);
            pthread_cond_broadcast(&h->queueCond);
        }
    }
    pthread_mutex_unlock(&h->queueMutex);
}

static void dl_scan_directory(DLScanHandle *h, int32_t dirIndex, uint32_t depth, const char *path) {
    if (atomic_load_explicit(&h->cancel, memory_order_relaxed)) return;

    pthread_mutex_lock(&h->pathMutex);
    strlcpy(h->currentPath, path, sizeof(h->currentPath));
    pthread_mutex_unlock(&h->pathMutex);

    int fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) {
        int err = errno;
        dl_mark_node_error(h, dirIndex, (uint32_t)err);
        atomic_fetch_add_explicit(&h->skipped, 1, memory_order_relaxed);
        dl_finish_task(h);
        return;
    }

    struct attrlist attrList;
    memset(&attrList, 0, sizeof(attrList));
    attrList.bitmapcount = ATTR_BIT_MAP_COUNT;
    attrList.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE |
                          ATTR_CMN_MODTIME | ATTR_CMN_ERROR | ATTR_CMN_DEVID |
                          ATTR_CMN_FLAGS;
    attrList.fileattr = ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE | ATTR_FILE_LINKCOUNT;

    char *rawBuffer = (char *)malloc(DL_ATTR_BUFFER_SIZE + 16);
    if (!rawBuffer) {
        close(fd);
        dl_mark_node_error(h, dirIndex, (uint32_t)ENOMEM);
        atomic_fetch_add_explicit(&h->skipped, 1, memory_order_relaxed);
        dl_finish_task(h);
        return;
    }
    char *buffer = (char *)(((uintptr_t)rawBuffer + 15) & ~(uintptr_t)15);

    DLLocalNode *locals = NULL;
    size_t localCount = 0;
    size_t localCapacity = 0;
    uint32_t readError = 0;
    bool cancelled = false;

    while (true) {
        if (atomic_load_explicit(&h->cancel, memory_order_relaxed)) {
            cancelled = true;
            break;
        }

        int entryCount = getattrlistbulk(fd, &attrList, buffer, DL_ATTR_BUFFER_SIZE, 0);
        if (entryCount < 0) {
            if (errno != ENOENT) readError = (uint32_t)errno;
            break;
        }
        if (entryCount == 0) break;

        char *cursor = buffer;
        for (int i = 0; i < entryCount; i++) {
            if (atomic_load_explicit(&h->cancel, memory_order_relaxed)) {
                cancelled = true;
                break;
            }

            char *entryStart = cursor;
            uint32_t entryLength = 0;
            memcpy(&entryLength, entryStart, sizeof(uint32_t));
            if (entryLength < 8) break; // Malformed buffer guard.
            cursor = entryStart + entryLength;

            char *field = entryStart + sizeof(uint32_t);
            attribute_set_t returned;
            memcpy(&returned, field, sizeof(attribute_set_t));
            field += sizeof(attribute_set_t);

            uint32_t entryError = 0;
            if (returned.commonattr & ATTR_CMN_ERROR) {
                memcpy(&entryError, field, sizeof(uint32_t));
                field += sizeof(uint32_t);
            }

            const char *name = NULL;
            if (returned.commonattr & ATTR_CMN_NAME) {
                attrreference_t nameRef;
                memcpy(&nameRef, field, sizeof(attrreference_t));
                name = field + nameRef.attr_dataoffset;
                field += sizeof(attrreference_t);
            }

            uint32_t devid = 0;
            if (returned.commonattr & ATTR_CMN_DEVID) {
                memcpy(&devid, field, sizeof(uint32_t));
                field += sizeof(uint32_t);
            }

            uint32_t objType = 0;
            if (returned.commonattr & ATTR_CMN_OBJTYPE) {
                memcpy(&objType, field, sizeof(uint32_t));
                field += sizeof(uint32_t);
            }

            int64_t modifiedAt = 0;
            if (returned.commonattr & ATTR_CMN_MODTIME) {
                struct timespec modTime;
                memcpy(&modTime, field, sizeof(struct timespec));
                field += sizeof(struct timespec);
                modifiedAt = (int64_t)modTime.tv_sec;
            }

            uint32_t fsFlags = 0;
            if (returned.commonattr & ATTR_CMN_FLAGS) {
                memcpy(&fsFlags, field, sizeof(uint32_t));
                field += sizeof(uint32_t);
            }
            (void)fsFlags;

            uint32_t linkCount = 1;
            if (returned.fileattr & ATTR_FILE_LINKCOUNT) {
                memcpy(&linkCount, field, sizeof(uint32_t));
                field += sizeof(uint32_t);
            }
            (void)linkCount;

            off_t totalSize = 0;
            if (returned.fileattr & ATTR_FILE_TOTALSIZE) {
                memcpy(&totalSize, field, sizeof(off_t));
                field += sizeof(off_t);
            }

            off_t allocSize = 0;
            if (returned.fileattr & ATTR_FILE_ALLOCSIZE) {
                memcpy(&allocSize, field, sizeof(off_t));
                field += sizeof(off_t);
            }

            if (entryError != 0 || name == NULL || name[0] == '\0') {
                atomic_fetch_add_explicit(&h->skipped, 1, memory_order_relaxed);
                continue;
            }
            if (name[0] == '.' && (name[1] == '\0' || (name[1] == '.' && name[2] == '\0'))) {
                continue;
            }

            bool isDir = (objType == VDIR);
            bool isLink = (objType == VLNK);

            bool isMount = false;
            if (isDir) {
                char *childPath = dl_join_path(path, name);
                if (!childPath) {
                    atomic_fetch_add_explicit(&h->skipped, 1, memory_order_relaxed);
                    continue;
                }
                bool skip = dl_path_is_skipped(h, childPath);
                if (!skip && !(h->flags & DL_SCAN_CROSS_FILESYSTEMS)) {
                    // The attributes returned for a mount point describe the
                    // underlying file system, so ask stat() about the mounted
                    // view to reliably detect nested volumes (e.g. NFS mounts).
                    struct stat childStat;
                    if (stat(childPath, &childStat) == 0 && childStat.st_dev != h->rootDev) {
                        isMount = true;
                    }
                }
                free(childPath);
                if (skip) continue;
            }
            (void)devid;

            uint64_t logical = 0;
            uint64_t allocated = 0;
            if (!isDir) {
                if (totalSize > 0) logical = (uint64_t)totalSize;
                if (allocSize > 0) {
                    allocated = (uint64_t)allocSize;
                } else if (!isLink) {
                    // File systems that don't report allocation: fall back to logical size.
                    allocated = logical;
                }
            }

            uint32_t nodeFlags = isDir ? DL_NODE_DIRECTORY : 0u;
            if (isLink) nodeFlags |= DL_NODE_SYMLINK;
            if (name[0] == '.') nodeFlags |= DL_NODE_HIDDEN;
            if (isDir && dl_is_package_name(name)) nodeFlags |= DL_NODE_PACKAGE;
            if (isMount) nodeFlags |= DL_NODE_MOUNT;

            char *nameCopy = dl_strdup(name);
            if (!nameCopy) {
                atomic_fetch_add_explicit(&h->skipped, 1, memory_order_relaxed);
                continue;
            }

            DLNode node;
            memset(&node, 0, sizeof(node));
            node.logicalSize = isDir ? 0 : logical;
            node.allocatedSize = isDir ? 0 : allocated;
            node.fileCount = isDir ? 0 : 1;
            node.ownLogicalSize = 0;
            node.ownAllocatedSize = 0;
            node.modifiedAt = modifiedAt;
            node.parent = dirIndex;
            node.childCount = 0;
            node.flags = nodeFlags;
            node.errorCode = 0;
            node.depth = depth + 1;
            node.name = nameCopy;

            if (!dl_append_local_node(&locals, &localCount, &localCapacity, &node, isDir && !isMount)) {
                free(nameCopy);
                break;
            }

            if (isDir) {
                atomic_fetch_add_explicit(&h->dirsSeen, 1, memory_order_relaxed);
            } else {
                atomic_fetch_add_explicit(&h->filesSeen, 1, memory_order_relaxed);
                atomic_fetch_add_explicit(&h->logicalBytes, logical, memory_order_relaxed);
                atomic_fetch_add_explicit(&h->allocatedBytes, allocated, memory_order_relaxed);
            }
        }
        if (cancelled) break;
    }

    close(fd);
    free(rawBuffer);

    if (cancelled) {
        dl_free_local_nodes(locals, localCount, true);
        return;
    }

    // Append the new children as one contiguous batch.
    uint32_t base = 0;
    pthread_mutex_lock(&h->nodesMutex);
    if (localCount > 0) {
        if (dl_reserve_nodes_locked(h, h->nodeCount + localCount)) {
            base = (uint32_t)h->nodeCount;
            for (size_t i = 0; i < localCount; i++) {
                h->nodes[h->nodeCount++] = locals[i].node;
            }
            if (dirIndex >= 0 && (size_t)dirIndex < h->nodeCount) {
                h->nodes[dirIndex].childCount = (uint32_t)localCount;
            }
        } else {
            // Out of memory: drop this batch.
            readError = ENOMEM;
            for (size_t i = 0; i < localCount; i++) {
                free(locals[i].node.name);
            }
            localCount = 0;
        }
    }
    if (readError != 0 && dirIndex >= 0 && (size_t)dirIndex < h->nodeCount) {
        h->nodes[dirIndex].flags |= DL_NODE_ERROR;
        h->nodes[dirIndex].errorCode = readError;
    }
    pthread_mutex_unlock(&h->nodesMutex);

    if (readError == ENOMEM) {
        atomic_fetch_add_explicit(&h->skipped, 1, memory_order_relaxed);
    }

    // Enqueue subdirectories, then mark this task as complete.
    pthread_mutex_lock(&h->queueMutex);
    if (!h->cancelledFlag) {
        size_t pushed = 0;
        for (size_t i = 0; i < localCount; i++) {
            if (!locals[i].traverse) continue;
            char *childPath = dl_join_path(path, locals[i].node.name);
            if (!childPath) {
                atomic_fetch_add_explicit(&h->skipped, 1, memory_order_relaxed);
                continue;
            }
            if (dl_queue_push_locked(h, (int32_t)(base + (uint32_t)i), depth + 1, childPath)) {
                h->pending++;
                pushed++;
            } else {
                free(childPath);
                atomic_fetch_add_explicit(&h->skipped, 1, memory_order_relaxed);
            }
        }
        if (h->pending > 0) h->pending--;
        if (h->pending == 0) {
            h->doneFlag = 1;
            atomic_store_explicit(&h->done, 1, memory_order_release);
        }
        // Wake idle workers immediately whenever new directories were queued.
        if (pushed > 0 || h->doneFlag) {
            pthread_cond_broadcast(&h->queueCond);
        }
    }
    pthread_mutex_unlock(&h->queueMutex);

    // Names now belong to the global node array; only free the local array.
    dl_free_local_nodes(locals, localCount, false);
}

#pragma mark - Workers

static void *dl_worker_main(void *arg) {
    DLScanHandle *h = (DLScanHandle *)arg;
    while (true) {
        pthread_mutex_lock(&h->queueMutex);
        while (h->queueCount == 0 && !h->doneFlag && !h->cancelledFlag) {
            pthread_cond_wait(&h->queueCond, &h->queueMutex);
        }
        if (h->cancelledFlag || (h->queueCount == 0 && h->doneFlag)) {
            pthread_mutex_unlock(&h->queueMutex);
            break;
        }
        DLTask task = dl_queue_pop_locked(h);
        pthread_mutex_unlock(&h->queueMutex);

        dl_scan_directory(h, task.nodeIndex, task.depth, task.path);
        free(task.path);
    }
    return NULL;
}

#pragma mark - Finalization

static void dl_finalize_locked(DLScanHandle *h) {
    if (h->summaryValid) return;

    if (h->nodeCount > 1) {
        for (size_t i = h->nodeCount; i-- > 1;) {
            DLNode *node = &h->nodes[i];
            int32_t parent = node->parent;
            if (parent < 0 || (size_t)parent >= h->nodeCount) continue;
            DLNode *p = &h->nodes[parent];
            p->logicalSize += node->logicalSize;
            p->allocatedSize += node->allocatedSize;
            p->fileCount += node->fileCount;
            // Direct file payload of this directory: only add leaf file sizes.
            if (!(node->flags & DL_NODE_DIRECTORY)) {
                p->ownLogicalSize += node->logicalSize;
                p->ownAllocatedSize += node->allocatedSize;
            }
        }
        // Leaf files carry their own size in own*.
        for (size_t i = 1; i < h->nodeCount; i++) {
            DLNode *node = &h->nodes[i];
            if (!(node->flags & DL_NODE_DIRECTORY)) {
                node->ownLogicalSize = node->logicalSize;
                node->ownAllocatedSize = node->allocatedSize;
            }
        }
    }

    uint64_t dirs = 0;
    for (size_t i = 0; i < h->nodeCount; i++) {
        if (h->nodes[i].flags & DL_NODE_DIRECTORY) dirs++;
    }

    memset(&h->summary, 0, sizeof(h->summary));
    if (h->nodeCount > 0) {
        h->summary.totalLogical = h->nodes[0].logicalSize;
        h->summary.totalAllocated = h->nodes[0].allocatedSize;
        h->summary.fileCount = h->nodes[0].fileCount;
    }
    h->summary.directoryCount = dirs;
    h->summary.skippedCount = atomic_load_explicit(&h->skipped, memory_order_relaxed);
    h->summary.scannedEntries = (uint64_t)h->nodeCount;
    h->summary.duration = dl_now() - h->startTime;
    h->summary.cancelled = 0;
    h->summaryValid = 1;
}

#pragma mark - Public API

DLScanHandle *dl_scan_start(const char *rootPath,
                            uint32_t threadCount,
                            uint32_t flags,
                            const char *const *skipPaths,
                            size_t skipCount) {
    if (!rootPath || rootPath[0] != '/') return NULL;

    char resolved[DL_PATH_MAX];
    if (!realpath(rootPath, resolved)) return NULL;

    struct stat st;
    if (stat(resolved, &st) != 0 || !S_ISDIR(st.st_mode)) return NULL;

    DLScanHandle *h = (DLScanHandle *)calloc(1, sizeof(DLScanHandle));
    if (!h) return NULL;

    h->flags = flags;
    h->rootDev = st.st_dev;
    h->rootPath = dl_strdup(resolved);
    h->startTime = dl_now();

    pthread_mutex_init(&h->queueMutex, NULL);
    pthread_mutex_init(&h->nodesMutex, NULL);
    pthread_mutex_init(&h->pathMutex, NULL);
    pthread_mutex_init(&h->finalizeMutex, NULL);
    pthread_cond_init(&h->queueCond, NULL);

    atomic_init(&h->filesSeen, 0);
    atomic_init(&h->dirsSeen, 1);
    atomic_init(&h->logicalBytes, 0);
    atomic_init(&h->allocatedBytes, 0);
    atomic_init(&h->skipped, 0);
    atomic_init(&h->done, 0);
    atomic_init(&h->cancel, 0);
    strlcpy(h->currentPath, resolved, sizeof(h->currentPath));

    if (skipCount > 0 && skipPaths) {
        h->skipPaths = (char **)calloc(skipCount, sizeof(char *));
        if (h->skipPaths) {
            for (size_t i = 0; i < skipCount; i++) {
                if (!skipPaths[i] || skipPaths[i][0] != '/') continue;
                char resolvedSkip[DL_PATH_MAX];
                const char *source = skipPaths[i];
                if (realpath(skipPaths[i], resolvedSkip)) {
                    source = resolvedSkip;
                }
                char *copy = dl_strdup(source);
                if (!copy) continue;
                dl_strip_trailing_slashes(copy);
                h->skipPaths[h->skipCount++] = copy;
            }
        }
    }

    if (!h->rootPath || !dl_reserve_nodes_locked(h, 64)) {
        dl_scan_free(h);
        return NULL;
    }

    DLNode root;
    memset(&root, 0, sizeof(root));
    root.modifiedAt = (int64_t)st.st_mtimespec.tv_sec;
    root.parent = -1;
    root.flags = DL_NODE_DIRECTORY;
    root.depth = 0;
    if (strcmp(resolved, "/") == 0) {
        root.name = dl_strdup("/");
    } else {
        const char *slash = strrchr(resolved, '/');
        root.name = dl_strdup(slash ? slash + 1 : resolved);
    }
    if (!root.name) {
        dl_scan_free(h);
        return NULL;
    }
    h->nodes[0] = root;
    h->nodeCount = 1;

    uint32_t tc = threadCount;
    if (tc == 0) {
        long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
        if (ncpu < 2) ncpu = 2;
        if (ncpu > 8) ncpu = 8;
        tc = (uint32_t)ncpu;
    }
    if (tc < 1) tc = 1;
    if (tc > 32) tc = 32;
    h->threads = (pthread_t *)calloc(tc, sizeof(pthread_t));
    h->threadCount = 0;

    char *rootTaskPath = dl_strdup(resolved);
    if (!h->threads || !rootTaskPath) {
        free(rootTaskPath);
        dl_scan_free(h);
        return NULL;
    }

    if (!dl_queue_push_locked(h, 0, 0, rootTaskPath)) {
        free(rootTaskPath);
        dl_scan_free(h);
        return NULL;
    }
    h->pending = 1;

    uint32_t started = 0;
    for (uint32_t i = 0; i < tc; i++) {
        if (pthread_create(&h->threads[i], NULL, dl_worker_main, h) != 0) break;
        started++;
    }
    if (started == 0) {
        dl_scan_free(h);
        return NULL;
    }
    h->threadCount = started;
    return h;
}

void dl_scan_cancel(DLScanHandle *handle) {
    if (!handle) return;
    pthread_mutex_lock(&handle->queueMutex);
    if (!handle->cancelledFlag) {
        handle->cancelledFlag = 1;
        atomic_store_explicit(&handle->cancel, 1, memory_order_release);
        dl_free_queued_tasks_locked(handle);
        handle->pending = 0;
        handle->doneFlag = 1;
        atomic_store_explicit(&handle->done, 1, memory_order_release);
        pthread_cond_broadcast(&handle->queueCond);
    }
    pthread_mutex_unlock(&handle->queueMutex);
}

static void dl_fill_progress(DLScanHandle *h, DLScanProgress *out, int finished, int cancelled) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    out->filesSeen = atomic_load_explicit(&h->filesSeen, memory_order_relaxed);
    out->dirsSeen = atomic_load_explicit(&h->dirsSeen, memory_order_relaxed);
    out->logicalBytes = atomic_load_explicit(&h->logicalBytes, memory_order_relaxed);
    out->allocatedBytes = atomic_load_explicit(&h->allocatedBytes, memory_order_relaxed);
    out->skipped = atomic_load_explicit(&h->skipped, memory_order_relaxed);
    out->elapsed = dl_now() - h->startTime;
    out->finished = finished;
    out->cancelled = cancelled;
    pthread_mutex_lock(&h->pathMutex);
    strlcpy(out->currentPath, h->currentPath, sizeof(out->currentPath));
    pthread_mutex_unlock(&h->pathMutex);
}

int dl_scan_poll(DLScanHandle *handle, DLScanProgress *outProgress) {
    if (!handle) return 1;
    int finished = atomic_load_explicit(&handle->done, memory_order_acquire);
    int cancelled = atomic_load_explicit(&handle->cancel, memory_order_acquire);
    if (!finished) {
        dl_fill_progress(handle, outProgress, 0, 0);
        return 0;
    }
    if (!cancelled) {
        pthread_mutex_lock(&handle->finalizeMutex);
        dl_finalize_locked(handle);
        pthread_mutex_unlock(&handle->finalizeMutex);
    }
    dl_fill_progress(handle, outProgress, 1, cancelled);
    return 1;
}

const DLScanSummary *dl_scan_summary(const DLScanHandle *handle) {
    if (!handle || !handle->summaryValid) return NULL;
    return &handle->summary;
}

const DLNode *dl_scan_nodes(const DLScanHandle *handle, size_t *outCount) {
    if (!handle) {
        if (outCount) *outCount = 0;
        return NULL;
    }
    if (outCount) *outCount = handle->nodeCount;
    return handle->nodes;
}

void dl_scan_free(DLScanHandle *handle) {
    if (!handle) return;

    // Ensure workers stop and are joined before touching shared state.
    if (!atomic_load_explicit(&handle->done, memory_order_acquire)) {
        dl_scan_cancel(handle);
    } else {
        pthread_mutex_lock(&handle->queueMutex);
        if (!handle->cancelledFlag) {
            // Workers exit as soon as the queue is empty and doneFlag is set.
        }
        pthread_mutex_unlock(&handle->queueMutex);
    }
    // Make sure any worker waiting on the condition variable wakes up.
    pthread_mutex_lock(&handle->queueMutex);
    handle->doneFlag = 1;
    pthread_cond_broadcast(&handle->queueCond);
    pthread_mutex_unlock(&handle->queueMutex);

    if (handle->threads) {
        for (uint32_t i = 0; i < handle->threadCount; i++) {
            pthread_join(handle->threads[i], NULL);
        }
        free(handle->threads);
    }

    pthread_mutex_lock(&handle->queueMutex);
    dl_free_queued_tasks_locked(handle);
    free(handle->queue);
    pthread_mutex_unlock(&handle->queueMutex);

    if (handle->nodes) {
        for (size_t i = 0; i < handle->nodeCount; i++) {
            free(handle->nodes[i].name);
        }
        free(handle->nodes);
    }
    free(handle->rootPath);
    if (handle->skipPaths) {
        for (size_t i = 0; i < handle->skipCount; i++) free(handle->skipPaths[i]);
        free(handle->skipPaths);
    }

    pthread_mutex_destroy(&handle->queueMutex);
    pthread_mutex_destroy(&handle->nodesMutex);
    pthread_mutex_destroy(&handle->pathMutex);
    pthread_mutex_destroy(&handle->finalizeMutex);
    pthread_cond_destroy(&handle->queueCond);
    free(handle);
}
