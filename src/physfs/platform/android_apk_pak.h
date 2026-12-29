#ifndef TE4_PHYSFS_ANDROID_APK_PAK_H
#define TE4_PHYSFS_ANDROID_APK_PAK_H

#ifdef __ANDROID__

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define TE4_APK_PAK_PREFIX "/__te4_apk_pak__"
#define TE4_APK_PAK_PREFIX_LEN 16u

/*
 * Initializes the singleton read-only APK asset pak index from an already-open
 * file descriptor slice (e.g. returned by AAsset_openFileDescriptor64).
 *
 * Supported archive subset: ZIP32, ZIP_STORED (method 0), unencrypted,
 * no data descriptors, no strong encryption/masked local headers, no ZIP64,
 * no duplicate or conflicting entry names.
 *
 * Lifecycle contract:
 * - Takes ownership of fd and closes it on error or final teardown.
 * - If already initialized and not shutting down, closes fd and returns 1
 *   (safe across PhysFS deinit/re-init reboots).
 * - If a previous instance is shutting down while active mounts/handles still
 *   hold references, closes fd and returns 0.
 * - Returns 1 on success, 0 on failure.
 */
int te4_physfs_apk_pak_init(int fd, int64_t offset, int64_t length);

/* Returns 1 if the APK asset pak index is initialized and not shutting down. */
int te4_physfs_apk_pak_is_ready(void);

/*
 * If filename starts with TE4_APK_PAK_PREFIX "/" and refers to a regular
 * STORED file inside the pak, validates its local file header, duplicates the
 * pak fd into *out_fd, and stores the absolute file slice
 * [out_offset, out_offset + out_length).
 * Caller owns *out_fd and must close() it.
 * Returns 1 on success, 0 otherwise.
 */
int te4_physfs_apk_pak_lookup_slice(const char *filename,
                                    int *out_fd,
                                    int64_t *out_offset,
                                    int64_t *out_length);

/*
 * Marks the singleton index for shutdown and rejects new mounts/opens/lookups.
 * If active_refs == 0 (no live mounted archives or open file handles), closes
 * the underlying fd and frees the index immediately. Otherwise teardown is
 * deferred until the last mount/handle is closed (or process exit), avoiding
 * use-after-free on active readers.
 */
void te4_physfs_apk_pak_shutdown(void);

#ifdef __cplusplus
}
#endif

#endif /* __ANDROID__ */
#endif /* TE4_PHYSFS_ANDROID_APK_PAK_H */
