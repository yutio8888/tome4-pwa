/*
 * Read-only PhysFS 2.0.3 archiver for an uncompressed (ZIP_STORED) ZIP32 asset
 * pak embedded directly inside an Android APK via AAsset_openFileDescriptor64.
 *
 * Strictly enforces the ZIP32/STORED subset (no encryption, no data descriptor,
 * no strong encryption/masked local headers, no ZIP64, no duplicate names,
 * strict CD/LFH header & filename consistency, strict EOCD/CD bounds).
 *
 * Parses the ZIP Central Directory once into a sorted in-memory table so
 * repeated subdirectory mounts (bootstrap, game, thirdparty, engine, module,
 * fs.reset/fs.mountAll) are O(1) with zero extra disk extraction.
 */

#ifdef __ANDROID__

#if !defined(_GNU_SOURCE) && !defined(_LARGEFILE64_SOURCE)
#define _LARGEFILE64_SOURCE
#endif

#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

#include "physfs.h"
static void *pak_sys_malloc(size_t n) { return malloc(n); }
static void *pak_sys_calloc(size_t c, size_t n) { return calloc(c, n); }
static void *pak_sys_realloc(void *p, size_t n) { return realloc(p, n); }
static void pak_sys_free(void *p) { free(p); }
#define __PHYSICSFS_INTERNAL__
#include "physfs_internal.h"
#include "platform/android_apk_pak.h"

#define PAK_SIG_LFH         0x04034b50u
#define PAK_SIG_CDH         0x02014b50u
#define PAK_SIG_EOCD        0x06054b50u
#define PAK_SIG_ZIP64_LOC   0x07064b50u
#define PAK_EXTRA_ID_ZIP64  0x0001u
#define PAK_FORBIDDEN_FLAGS (0x0001u | 0x0008u | 0x0040u | 0x2000u)
#define PAK_EOCD_MIN        22
#define PAK_EOCD_MAX        (22 + 65535)
#define PAK_CDH_MIN         46
#define PAK_LFH_MIN         30
#define PAK_ZIP64_LOC_LEN   20

typedef struct PakEntry {
    uint32_t name_off;
    uint16_t name_len;
    uint16_t flags;
    uint16_t method;
    uint8_t is_dir;
    uint8_t resolved;
    uint32_t crc32;
    int64_t local_header_off;
    int64_t data_off;
    int64_t size;
} PakEntry;

typedef struct PakIndex {
    int fd;
    int64_t base_offset;
    int64_t total_length;
    int64_t cd_offset;
    uint32_t entry_count;
    uint32_t active_refs;
    int shutting_down;
    PakEntry *entries;
    char *name_pool;
    size_t name_pool_len;
} PakIndex;

typedef struct PakMount {
    char *prefix;
    size_t prefix_len;
} PakMount;

typedef struct PakFileHandle {
    int64_t abs_base;
    int64_t size;
    int64_t pos;
} PakFileHandle;

static pthread_mutex_t g_pak_mutex = PTHREAD_MUTEX_INITIALIZER;
static PakIndex g_pak = { -1, 0, 0, 0, 0, 0, 0, NULL, NULL, 0 };
static const char *g_sort_pool = NULL;

static uint16_t rd_le16(const uint8_t *p)
{
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

static uint32_t rd_le32(const uint8_t *p)
{
    return (uint32_t)p[0] |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static int add_i64_checked(int64_t a, int64_t b, int64_t *out)
{
    if (a < 0 || b < 0 || a > INT64_MAX - b) return 0;
    *out = a + b;
    return 1;
}

static int read_exact_at(int fd, void *buf, size_t len, int64_t abs_off)
{
    uint8_t *dst = (uint8_t *)buf;
    size_t done = 0;

    if (fd < 0 || abs_off < 0) return 0;
    if (len > (size_t)INT64_MAX || abs_off > INT64_MAX - (int64_t)len) return 0;

    while (done < len) {
        size_t chunk = len - done;
        if (chunk > (size_t)SSIZE_MAX) chunk = (size_t)SSIZE_MAX;
        ssize_t n = pread64(fd, dst + done, chunk, (off64_t)(abs_off + (int64_t)done));
        if (n < 0) {
            if (errno == EINTR) continue;
            return 0;
        }
        if (n == 0) return 0;
        done += (size_t)n;
    }
    return 1;
}

static int validate_extra_no_zip64(const uint8_t *buf, size_t len)
{
    size_t off = 0;
    while (off < len) {
        uint16_t hid, hsz;
        if (len - off < 4u) return 0;
        hid = rd_le16(buf + off);
        hsz = rd_le16(buf + off + 2u);
        off += 4u;
        if ((size_t)hsz > len - off) return 0;
        if (hid == PAK_EXTRA_ID_ZIP64) return 0;
        off += (size_t)hsz;
    }
    return 1;
}

static int pak_entry_cmp(const void *a, const void *b)
{
    const PakEntry *ea = (const PakEntry *)a;
    const PakEntry *eb = (const PakEntry *)b;
    return strcmp(g_sort_pool + ea->name_off, g_sort_pool + eb->name_off);
}

static int is_safe_zip_name(const char *s, size_t len)
{
    size_t i = 0;
    if (len == 0 || s[0] == '/' || s[len - 1] == '/') return 0;
    for (i = 0; i < len; ++i) {
        unsigned char c = (unsigned char)s[i];
        if (c < 0x20u || c == '\\') return 0;
    }
    i = 0;
    while (i < len) {
        size_t seg_start = i;
        while (i < len && s[i] != '/') ++i;
        size_t seg_len = i - seg_start;
        if (seg_len == 0 ||
            (seg_len == 1 && s[seg_start] == '.') ||
            (seg_len == 2 && s[seg_start] == '.' && s[seg_start + 1] == '.')) {
            return 0;
        }
        if (i < len && s[i] == '/') ++i;
    }
    return 1;
}

static uint32_t lower_bound_name(const char *key)
{
    uint32_t lo = 0;
    uint32_t hi = g_pak.entry_count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        int c = strcmp(g_pak.name_pool + g_pak.entries[mid].name_off, key);
        if (c < 0) lo = mid + 1;
        else hi = mid;
    }
    return lo;
}

static PakEntry *find_entry(const char *key)
{
    uint32_t idx = lower_bound_name(key);
    if (idx < g_pak.entry_count &&
        strcmp(g_pak.name_pool + g_pak.entries[idx].name_off, key) == 0) {
        return &g_pak.entries[idx];
    }
    return NULL;
}

static int resolve_entry_locked(PakEntry *e)
{
    uint8_t lfh[PAK_LFH_MIN];
    uint8_t *name_buf = NULL;
    uint8_t *extra_buf = NULL;
    int64_t lfh_abs = 0;
    int64_t name_abs = 0;
    int64_t extra_abs = 0;
    int64_t header_size = 0;
    int64_t data_off = 0;
    int64_t data_end = 0;
    int64_t abs_end = 0;
    uint16_t lfh_flags, lfh_method, lfh_name_len, lfh_extra_len;
    uint32_t lfh_crc, lfh_comp, lfh_uncomp;
    size_t expected_name_len;
    int ok = 0;

    if (e->resolved) return 1;
    if (g_pak.fd < 0) return 0;

    if (e->local_header_off < 0 || e->local_header_off > g_pak.cd_offset - PAK_LFH_MIN) {
        return 0;
    }
    if (!add_i64_checked(g_pak.base_offset, e->local_header_off, &lfh_abs)) return 0;
    if (!read_exact_at(g_pak.fd, lfh, sizeof(lfh), lfh_abs)) return 0;
    if (rd_le32(lfh) != PAK_SIG_LFH) return 0;

    lfh_flags = rd_le16(lfh + 6);
    lfh_method = rd_le16(lfh + 8);
    lfh_crc = rd_le32(lfh + 14);
    lfh_comp = rd_le32(lfh + 18);
    lfh_uncomp = rd_le32(lfh + 22);
    lfh_name_len = rd_le16(lfh + 26);
    lfh_extra_len = rd_le16(lfh + 28);

    if ((lfh_flags & PAK_FORBIDDEN_FLAGS) != 0u) return 0;
    if (lfh_method != 0u) return 0;
    if (lfh_comp == 0xFFFFFFFFu || lfh_uncomp == 0xFFFFFFFFu) return 0;
    if (lfh_flags != e->flags || lfh_method != e->method || lfh_crc != e->crc32 ||
        (int64_t)lfh_comp != e->size || (int64_t)lfh_uncomp != e->size) {
        return 0;
    }

    expected_name_len = (size_t)e->name_len + (e->is_dir ? 1u : 0u);
    if ((size_t)lfh_name_len != expected_name_len) return 0;

    if (!add_i64_checked(PAK_LFH_MIN, (int64_t)lfh_name_len, &header_size)) return 0;
    if (!add_i64_checked(header_size, (int64_t)lfh_extra_len, &header_size)) return 0;
    if (!add_i64_checked(e->local_header_off, header_size, &data_off)) return 0;
    if (!add_i64_checked(data_off, e->size, &data_end)) return 0;
    if (data_end > g_pak.cd_offset) return 0;
    if (!add_i64_checked(g_pak.base_offset, data_end, &abs_end)) return 0;
    (void)abs_end;

    name_buf = (uint8_t *)pak_sys_malloc(expected_name_len);
    if (!name_buf) goto out;
    if (!add_i64_checked(lfh_abs, PAK_LFH_MIN, &name_abs)) goto out;
    if (!read_exact_at(g_pak.fd, name_buf, expected_name_len, name_abs)) goto out;
    if (memcmp(name_buf, g_pak.name_pool + e->name_off, e->name_len) != 0) goto out;
    if (e->is_dir && name_buf[e->name_len] != '/') goto out;

    if (lfh_extra_len > 0) {
        extra_buf = (uint8_t *)pak_sys_malloc(lfh_extra_len);
        if (!extra_buf) goto out;
        if (!add_i64_checked(name_abs, (int64_t)lfh_name_len, &extra_abs)) goto out;
        if (!read_exact_at(g_pak.fd, extra_buf, lfh_extra_len, extra_abs)) goto out;
        if (!validate_extra_no_zip64(extra_buf, lfh_extra_len)) goto out;
    }

    e->data_off = data_off;
    __atomic_store_n(&e->resolved, 1u, __ATOMIC_RELEASE);
    ok = 1;

out:
    pak_sys_free(extra_buf);
    pak_sys_free(name_buf);
    return ok;
}

static void free_pak_locked(void)
{
    if (g_pak.fd >= 0) {
        close(g_pak.fd);
        g_pak.fd = -1;
    }
    pak_sys_free(g_pak.entries);
    pak_sys_free(g_pak.name_pool);
    g_pak.entries = NULL;
    g_pak.name_pool = NULL;
    g_pak.entry_count = 0;
    g_pak.name_pool_len = 0;
    g_pak.base_offset = 0;
    g_pak.total_length = 0;
    g_pak.cd_offset = 0;
    g_pak.active_refs = 0;
    g_pak.shutting_down = 0;
}

static void pak_release_ref(void)
{
    pthread_mutex_lock(&g_pak_mutex);
    if (g_pak.active_refs > 0) {
        g_pak.active_refs--;
    }
    if (g_pak.active_refs == 0 && g_pak.shutting_down) {
        free_pak_locked();
    }
    pthread_mutex_unlock(&g_pak_mutex);
}

/*
 * Normalize a subpath by stripping leading/trailing slashes and collapsing "//".
 * Rejects "." / ".." / control chars. Returns normalized length, or -1 on error.
 */
static int normalize_subpath(const char *src, char *dst, size_t dst_cap)
{
    size_t i = 0;
    size_t out = 0;
    if (!src) {
        if (dst_cap == 0) return -1;
        dst[0] = '\0';
        return 0;
    }
    while (src[i] == '/') ++i;
    while (src[i] != '\0') {
        size_t seg_start = i;
        while (src[i] != '\0' && src[i] != '/') {
            unsigned char c = (unsigned char)src[i];
            if (c < 0x20u || c == '\\') return -1;
            ++i;
        }
        size_t seg_len = i - seg_start;
        while (src[i] == '/') ++i;
        if (seg_len == 0) continue;
        if ((seg_len == 1 && src[seg_start] == '.') ||
            (seg_len == 2 && src[seg_start] == '.' && src[seg_start + 1] == '.')) {
            return -1;
        }
        if (out > 0) {
            if (out + 1 >= dst_cap) return -1;
            dst[out++] = '/';
        }
        if (seg_len >= dst_cap - out) return -1;
        memcpy(dst + out, src + seg_start, seg_len);
        out += seg_len;
    }
    if (out >= dst_cap) return -1;
    dst[out] = '\0';
    return (int)out;
}

static int extract_pak_subpath(const char *filename, char *dst, size_t dst_cap)
{
    const char *rest;
    if (!filename) return -1;
    if (strncmp(filename, TE4_APK_PAK_PREFIX, TE4_APK_PAK_PREFIX_LEN) != 0) return -1;
    rest = filename + TE4_APK_PAK_PREFIX_LEN;
    if (*rest != '\0' && *rest != '/') return -1;
    return normalize_subpath(rest, dst, dst_cap);
}

static int join_mount_path(const PakMount *m, const char *rel, char *dst, size_t dst_cap)
{
    char norm[4096];
    int nlen = normalize_subpath(rel, norm, sizeof(norm));
    if (nlen < 0) return -1;
    if (m->prefix_len == 0) {
        if ((size_t)nlen >= dst_cap) return -1;
        memcpy(dst, norm, (size_t)nlen + 1);
        return nlen;
    }
    if (nlen == 0) {
        if (m->prefix_len >= dst_cap) return -1;
        memcpy(dst, m->prefix, m->prefix_len + 1);
        return (int)m->prefix_len;
    }
    if (m->prefix_len + 1 + (size_t)nlen >= dst_cap) return -1;
    memcpy(dst, m->prefix, m->prefix_len);
    dst[m->prefix_len] = '/';
    memcpy(dst + m->prefix_len + 1, norm, (size_t)nlen + 1);
    return (int)(m->prefix_len + 1 + (size_t)nlen);
}

int te4_physfs_apk_pak_init(int fd, int64_t offset, int64_t length)
{
    uint8_t *tail = NULL;
    uint8_t *cd = NULL;
    PakEntry *entries = NULL;
    char *pool = NULL;
    size_t tail_len;
    int64_t tail_abs = 0;
    int64_t eocd_pos = -1;
    int64_t eocd_off = 0;
    uint16_t disk_no, cd_disk, disk_entries, total_entries;
    uint32_t cd_size, cd_off;
    int64_t cd_end = 0;
    int64_t cd_abs = 0;
    size_t pos = 0;
    size_t pool_len = 0;
    size_t pool_cap = 0;
    uint32_t out_count = 0;
    uint32_t i;

    if (fd < 0 || offset < 0 || length < PAK_EOCD_MIN || offset > INT64_MAX - length) {
        if (fd >= 0) close(fd);
        return 0;
    }

    pthread_mutex_lock(&g_pak_mutex);
    if (g_pak.fd >= 0) {
        int already_ready = !g_pak.shutting_down;
        pthread_mutex_unlock(&g_pak_mutex);
        close(fd);
        return already_ready ? 1 : 0;
    }

    tail_len = (length > PAK_EOCD_MAX) ? (size_t)PAK_EOCD_MAX : (size_t)length;
    tail = (uint8_t *)pak_sys_malloc(tail_len);
    if (!tail) goto fail;

    if (!add_i64_checked(offset, length - (int64_t)tail_len, &tail_abs)) goto fail;
    if (!read_exact_at(fd, tail, tail_len, tail_abs)) goto fail;

    for (i = (uint32_t)(tail_len - PAK_EOCD_MIN); ; --i) {
        if (rd_le32(tail + i) == PAK_SIG_EOCD) {
            uint16_t comment_len = rd_le16(tail + i + 20);
            if ((size_t)i + PAK_EOCD_MIN + (size_t)comment_len == tail_len) {
                eocd_pos = (int64_t)i;
                break;
            }
        }
        if (i == 0) break;
    }
    if (eocd_pos < 0) {
        fprintf(stderr, "[ANDROID] te4-assets.pak: ZIP EOCD not found\n");
        goto fail;
    }

    if (!add_i64_checked(length - (int64_t)tail_len, eocd_pos, &eocd_off)) goto fail;

    /* Reject ZIP64 EOCD Locator immediately preceding EOCD. */
    if (eocd_off >= PAK_ZIP64_LOC_LEN) {
        uint8_t loc_sig[4];
        if (eocd_pos >= PAK_ZIP64_LOC_LEN) {
            memcpy(loc_sig, tail + eocd_pos - PAK_ZIP64_LOC_LEN, 4);
        } else {
            int64_t loc_abs = 0;
            if (!add_i64_checked(offset, eocd_off - PAK_ZIP64_LOC_LEN, &loc_abs)) goto fail;
            if (!read_exact_at(fd, loc_sig, 4, loc_abs)) goto fail;
        }
        if (rd_le32(loc_sig) == PAK_SIG_ZIP64_LOC) {
            fprintf(stderr, "[ANDROID] te4-assets.pak: ZIP64 EOCD locator rejected\n");
            goto fail;
        }
    }

    disk_no = rd_le16(tail + eocd_pos + 4);
    cd_disk = rd_le16(tail + eocd_pos + 6);
    disk_entries = rd_le16(tail + eocd_pos + 8);
    total_entries = rd_le16(tail + eocd_pos + 10);
    cd_size = rd_le32(tail + eocd_pos + 12);
    cd_off = rd_le32(tail + eocd_pos + 16);
    pak_sys_free(tail);
    tail = NULL;

    if (disk_no != 0 || cd_disk != 0 || disk_entries != total_entries ||
        disk_entries == 0xFFFFu || total_entries == 0xFFFFu ||
        cd_size == 0xFFFFFFFFu || cd_off == 0xFFFFFFFFu) {
        fprintf(stderr, "[ANDROID] te4-assets.pak: unsupported multi-disk or ZIP64 EOCD\n");
        goto fail;
    }
    if (!add_i64_checked((int64_t)cd_off, (int64_t)cd_size, &cd_end) || cd_end > eocd_off) {
        fprintf(stderr, "[ANDROID] te4-assets.pak: central directory exceeds EOCD\n");
        goto fail;
    }
    if (!add_i64_checked(offset, (int64_t)cd_off, &cd_abs)) goto fail;

    cd = (uint8_t *)pak_sys_malloc(cd_size > 0 ? cd_size : 1);
    if (!cd) goto fail;
    if (cd_size > 0 && !read_exact_at(fd, cd, cd_size, cd_abs)) goto fail;

    entries = (PakEntry *)pak_sys_calloc(total_entries > 0 ? total_entries : 1, sizeof(PakEntry));
    if (!entries) goto fail;

    pool_cap = (size_t)cd_size + 1;
    if (pool_cap < 1024) pool_cap = 1024;
    pool = (char *)pak_sys_malloc(pool_cap);
    if (!pool) goto fail;

    for (i = 0; i < (uint32_t)total_entries; ++i) {
        uint16_t flags, method, fname_len, extra_len, comment_len, disk_start;
        uint32_t crc, comp_size, uncomp_size, lfh_off;
        size_t clean_len;
        uint8_t is_dir = 0;
        const char *fname;
        const uint8_t *extra_ptr;

        if ((size_t)cd_size - pos < PAK_CDH_MIN) goto fail;
        if (rd_le32(cd + pos) != PAK_SIG_CDH) goto fail;

        flags = rd_le16(cd + pos + 8);
        method = rd_le16(cd + pos + 10);
        crc = rd_le32(cd + pos + 16);
        comp_size = rd_le32(cd + pos + 20);
        uncomp_size = rd_le32(cd + pos + 24);
        fname_len = rd_le16(cd + pos + 28);
        extra_len = rd_le16(cd + pos + 30);
        comment_len = rd_le16(cd + pos + 32);
        disk_start = rd_le16(cd + pos + 34);
        lfh_off = rd_le32(cd + pos + 42);

        if ((size_t)fname_len + (size_t)extra_len + (size_t)comment_len > (size_t)cd_size - pos - PAK_CDH_MIN) {
            goto fail;
        }
        if ((flags & PAK_FORBIDDEN_FLAGS) != 0u) {
            fprintf(stderr, "[ANDROID] te4-assets.pak: forbidden ZIP flags 0x%04x\n", flags);
            goto fail;
        }
        if (method != 0u) {
            fprintf(stderr, "[ANDROID] te4-assets.pak: non-STORED method %u\n", method);
            goto fail;
        }
        if (disk_start != 0u || comp_size == 0xFFFFFFFFu ||
            uncomp_size == 0xFFFFFFFFu || lfh_off == 0xFFFFFFFFu) {
            fprintf(stderr, "[ANDROID] te4-assets.pak: ZIP64/multi-disk CD entry rejected\n");
            goto fail;
        }
        if (comp_size != uncomp_size) {
            fprintf(stderr, "[ANDROID] te4-assets.pak: STORED comp_size != uncomp_size\n");
            goto fail;
        }
        if ((int64_t)lfh_off > (int64_t)cd_off - PAK_LFH_MIN) {
            fprintf(stderr, "[ANDROID] te4-assets.pak: LFH offset exceeds CD\n");
            goto fail;
        }

        extra_ptr = cd + pos + PAK_CDH_MIN + fname_len;
        if (!validate_extra_no_zip64(extra_ptr, extra_len)) {
            fprintf(stderr, "[ANDROID] te4-assets.pak: invalid or ZIP64 CD extra field\n");
            goto fail;
        }

        fname = (const char *)(cd + pos + PAK_CDH_MIN);
        if (fname_len == 0) goto fail;
        clean_len = fname_len;
        if (fname[clean_len - 1] == '/') {
            is_dir = 1;
            --clean_len;
        }
        if (!is_safe_zip_name(fname, clean_len)) {
            fprintf(stderr, "[ANDROID] te4-assets.pak: rejected unsafe entry name\n");
            goto fail;
        }
        if (is_dir && uncomp_size != 0u) {
            fprintf(stderr, "[ANDROID] te4-assets.pak: non-empty directory entry\n");
            goto fail;
        }

        if (pool_len + clean_len + 1 > pool_cap) {
            size_t new_cap = pool_cap * 2 + clean_len + 1;
            char *np = (char *)pak_sys_realloc(pool, new_cap);
            if (!np) goto fail;
            pool = np;
            pool_cap = new_cap;
        }
        entries[out_count].name_off = (uint32_t)pool_len;
        entries[out_count].name_len = (uint16_t)clean_len;
        entries[out_count].flags = flags;
        entries[out_count].method = method;
        entries[out_count].is_dir = is_dir;
        entries[out_count].resolved = 0u;
        entries[out_count].crc32 = crc;
        entries[out_count].local_header_off = (int64_t)lfh_off;
        entries[out_count].data_off = 0;
        entries[out_count].size = (int64_t)uncomp_size;
        memcpy(pool + pool_len, fname, clean_len);
        pool[pool_len + clean_len] = '\0';
        pool_len += clean_len + 1;
        ++out_count;

        pos += PAK_CDH_MIN + (size_t)fname_len + (size_t)extra_len + (size_t)comment_len;
    }

    if (pos != (size_t)cd_size) {
        fprintf(stderr, "[ANDROID] te4-assets.pak: CD size mismatch after parsing\n");
        goto fail;
    }

    pak_sys_free(cd);
    cd = NULL;

    g_sort_pool = pool;
    qsort(entries, out_count, sizeof(PakEntry), pak_entry_cmp);
    g_sort_pool = NULL;

    for (i = 1; i < out_count; ++i) {
        if (strcmp(pool + entries[i - 1].name_off, pool + entries[i].name_off) == 0) {
            fprintf(stderr, "[ANDROID] te4-assets.pak: duplicate or conflicting entry '%s'\n",
                    pool + entries[i].name_off);
            goto fail;
        }
    }

    if (pool_len > 0) {
        char *shrunk = (char *)pak_sys_realloc(pool, pool_len);
        if (shrunk) pool = shrunk;
    }

    g_pak.fd = fd;
    g_pak.base_offset = offset;
    g_pak.total_length = length;
    g_pak.cd_offset = (int64_t)cd_off;
    g_pak.entry_count = out_count;
    g_pak.active_refs = 0;
    g_pak.shutting_down = 0;
    g_pak.entries = entries;
    g_pak.name_pool = pool;
    g_pak.name_pool_len = pool_len;
    pthread_mutex_unlock(&g_pak_mutex);

    printf("[ANDROID] te4-assets.pak indexed: %u entries, %lld bytes (offset %lld)\n",
           out_count, (long long)length, (long long)offset);
    return 1;

fail:
    pak_sys_free(tail);
    pak_sys_free(cd);
    pak_sys_free(entries);
    pak_sys_free(pool);
    pthread_mutex_unlock(&g_pak_mutex);
    close(fd);
    return 0;
}

int te4_physfs_apk_pak_is_ready(void)
{
    int ready;
    pthread_mutex_lock(&g_pak_mutex);
    ready = (g_pak.fd >= 0 && !g_pak.shutting_down);
    pthread_mutex_unlock(&g_pak_mutex);
    return ready;
}

int te4_physfs_apk_pak_lookup_slice(const char *filename,
                                    int *out_fd,
                                    int64_t *out_offset,
                                    int64_t *out_length)
{
    char sub[4096];
    int slen;
    PakEntry *e;
    int64_t abs_off = 0;
    int dup_fd = -1;

    if (!filename || !out_fd || !out_offset || !out_length) return 0;
    if (strncmp(filename, TE4_APK_PAK_PREFIX, TE4_APK_PAK_PREFIX_LEN) != 0) return 0;

    slen = extract_pak_subpath(filename, sub, sizeof(sub));
    if (slen <= 0) return 0;

    pthread_mutex_lock(&g_pak_mutex);
    if (g_pak.fd < 0 || g_pak.shutting_down) {
        pthread_mutex_unlock(&g_pak_mutex);
        return 0;
    }
    e = find_entry(sub);
    if (!e || e->is_dir || !resolve_entry_locked(e) ||
        !add_i64_checked(g_pak.base_offset, e->data_off, &abs_off) ||
        e->size < 0 || abs_off > INT64_MAX - e->size) {
        pthread_mutex_unlock(&g_pak_mutex);
        return 0;
    }
    dup_fd = dup(g_pak.fd);
    if (dup_fd < 0) {
        pthread_mutex_unlock(&g_pak_mutex);
        return 0;
    }
    *out_fd = dup_fd;
    *out_offset = abs_off;
    *out_length = e->size;
    pthread_mutex_unlock(&g_pak_mutex);
    return 1;
}

void te4_physfs_apk_pak_shutdown(void)
{
    pthread_mutex_lock(&g_pak_mutex);
    if (g_pak.fd >= 0) {
        g_pak.shutting_down = 1;
        if (g_pak.active_refs == 0) {
            free_pak_locked();
        }
    }
    pthread_mutex_unlock(&g_pak_mutex);
}

/* ==================== PHYSFS_Archiver implementation ==================== */

static int APK_PAK_isArchive(const char *filename, int forWriting)
{
    char sub[4096];
    int slen;
    int ok = 0;

    if (forWriting) return 0;
    slen = extract_pak_subpath(filename, sub, sizeof(sub));
    if (slen < 0) return 0;

    pthread_mutex_lock(&g_pak_mutex);
    if (g_pak.fd >= 0 && !g_pak.shutting_down) {
        if (slen == 0) {
            ok = 1;
        } else {
            PakEntry *e = find_entry(sub);
            ok = (e != NULL && e->is_dir != 0) ? 1 : 0;
        }
    }
    pthread_mutex_unlock(&g_pak_mutex);
    return ok;
}

static dvoid *APK_PAK_openArchive(const char *name, int forWriting)
{
    char sub[4096];
    int slen;
    PakMount *m;

    if (forWriting) {
        BAIL_MACRO(ERR_NOT_SUPPORTED, NULL);
    }
    slen = extract_pak_subpath(name, sub, sizeof(sub));
    if (slen < 0) {
        BAIL_MACRO(ERR_UNSUPPORTED_ARCHIVE, NULL);
    }

    pthread_mutex_lock(&g_pak_mutex);
    if (g_pak.fd < 0 || g_pak.shutting_down) {
        pthread_mutex_unlock(&g_pak_mutex);
        BAIL_MACRO(ERR_UNSUPPORTED_ARCHIVE, NULL);
    }
    if (slen > 0) {
        PakEntry *e = find_entry(sub);
        if (!e || !e->is_dir || !resolve_entry_locked(e)) {
            pthread_mutex_unlock(&g_pak_mutex);
            BAIL_MACRO(ERR_UNSUPPORTED_ARCHIVE, NULL);
        }
    }
    m = (PakMount *)allocator.Malloc(sizeof(PakMount));
    if (!m) {
        pthread_mutex_unlock(&g_pak_mutex);
        BAIL_MACRO(ERR_OUT_OF_MEMORY, NULL);
    }
    m->prefix = (char *)allocator.Malloc((size_t)slen + 1);
    if (!m->prefix) {
        allocator.Free(m);
        pthread_mutex_unlock(&g_pak_mutex);
        BAIL_MACRO(ERR_OUT_OF_MEMORY, NULL);
    }
    memcpy(m->prefix, sub, (size_t)slen + 1);
    m->prefix_len = (size_t)slen;
    g_pak.active_refs++;
    pthread_mutex_unlock(&g_pak_mutex);
    return m;
}

static void APK_PAK_enumerateFiles(dvoid *opaque, const char *dname,
                                   int omitSymLinks, PHYSFS_EnumFilesCallback cb,
                                   const char *origdir, void *callbackdata)
{
    const PakMount *m = (const PakMount *)opaque;
    char full[4096];
    char last[4096];
    char child[4096];
    int flen;
    uint32_t idx;

    (void)omitSymLinks;
    if (!m || !cb || g_pak.fd < 0) return;

    flen = join_mount_path(m, dname, full, sizeof(full) - 1);
    if (flen < 0) return;

    if (flen > 0) {
        full[flen++] = '/';
        full[flen] = '\0';
        idx = lower_bound_name(full);
    } else {
        idx = 0;
    }

    last[0] = '\0';
    for (; idx < g_pak.entry_count; ++idx) {
        const char *name = g_pak.name_pool + g_pak.entries[idx].name_off;
        const char *rest;
        const char *slash;
        size_t clen;

        if (flen > 0 && strncmp(name, full, (size_t)flen) != 0) break;
        rest = name + flen;
        if (*rest == '\0') continue;
        slash = strchr(rest, '/');
        clen = slash ? (size_t)(slash - rest) : strlen(rest);
        if (clen == 0 || clen >= sizeof(child)) continue;
        memcpy(child, rest, clen);
        child[clen] = '\0';
        if (strcmp(child, last) == 0) continue;
        memcpy(last, child, clen + 1);
        cb(callbackdata, origdir, child);
    }
}

static int APK_PAK_exists(dvoid *opaque, const char *name)
{
    const PakMount *m = (const PakMount *)opaque;
    char full[4096];
    int flen;

    if (!m || g_pak.fd < 0) return 0;
    flen = join_mount_path(m, name, full, sizeof(full));
    if (flen < 0) return 0;
    if (flen == 0) return 1;
    return find_entry(full) != NULL ? 1 : 0;
}

static int APK_PAK_isDirectory(dvoid *opaque, const char *name, int *fileExists)
{
    const PakMount *m = (const PakMount *)opaque;
    char full[4096];
    int flen;
    PakEntry *e;

    if (!m || g_pak.fd < 0) {
        *fileExists = 0;
        return 0;
    }
    flen = join_mount_path(m, name, full, sizeof(full));
    if (flen < 0) {
        *fileExists = 0;
        return 0;
    }
    if (flen == 0) {
        *fileExists = 1;
        return 1;
    }
    e = find_entry(full);
    if (!e) {
        *fileExists = 0;
        return 0;
    }
    *fileExists = 1;
    return e->is_dir ? 1 : 0;
}

static int APK_PAK_isSymLink(dvoid *opaque, const char *name, int *fileExists)
{
    *fileExists = APK_PAK_exists(opaque, name);
    return 0;
}

static PHYSFS_sint64 APK_PAK_getLastModTime(dvoid *opaque, const char *name, int *fileExists)
{
    *fileExists = APK_PAK_exists(opaque, name);
    return *fileExists ? 1735689600LL : -1LL; /* 2025-01-01T00:00:00Z */
}

static fvoid *APK_PAK_openRead(dvoid *opaque, const char *fnm, int *fileExists)
{
    const PakMount *m = (const PakMount *)opaque;
    char full[4096];
    int flen;
    PakEntry *e;
    PakFileHandle *fh;
    int64_t abs_base = 0;

    *fileExists = 0;
    if (!m) return NULL;
    flen = join_mount_path(m, fnm, full, sizeof(full));
    if (flen <= 0) return NULL;

    pthread_mutex_lock(&g_pak_mutex);
    if (g_pak.fd < 0 || g_pak.shutting_down) {
        pthread_mutex_unlock(&g_pak_mutex);
        return NULL;
    }
    e = find_entry(full);
    if (!e) {
        pthread_mutex_unlock(&g_pak_mutex);
        return NULL;
    }
    *fileExists = 1;
    if (e->is_dir) {
        pthread_mutex_unlock(&g_pak_mutex);
        BAIL_MACRO(ERR_NOT_A_FILE, NULL);
    }
    if (!resolve_entry_locked(e) || !add_i64_checked(g_pak.base_offset, e->data_off, &abs_base)) {
        pthread_mutex_unlock(&g_pak_mutex);
        BAIL_MACRO(ERR_CORRUPTED, NULL);
    }
    fh = (PakFileHandle *)allocator.Malloc(sizeof(PakFileHandle));
    if (!fh) {
        pthread_mutex_unlock(&g_pak_mutex);
        BAIL_MACRO(ERR_OUT_OF_MEMORY, NULL);
    }
    fh->abs_base = abs_base;
    fh->size = e->size;
    fh->pos = 0;
    g_pak.active_refs++;
    pthread_mutex_unlock(&g_pak_mutex);
    return fh;
}

static fvoid *APK_PAK_openWrite(dvoid *opaque, const char *filename)
{
    (void)opaque;
    (void)filename;
    BAIL_MACRO(ERR_NOT_SUPPORTED, NULL);
}

static fvoid *APK_PAK_openAppend(dvoid *opaque, const char *filename)
{
    (void)opaque;
    (void)filename;
    BAIL_MACRO(ERR_NOT_SUPPORTED, NULL);
}

static void APK_PAK_dirClose(dvoid *opaque)
{
    PakMount *m = (PakMount *)opaque;
    if (!m) return;
    allocator.Free(m->prefix);
    allocator.Free(m);
    pak_release_ref();
}

static int APK_PAK_remove(dvoid *opaque, const char *name)
{
    (void)opaque;
    (void)name;
    BAIL_MACRO(ERR_NOT_SUPPORTED, 0);
}

static int APK_PAK_mkdir(dvoid *opaque, const char *name)
{
    (void)opaque;
    (void)name;
    BAIL_MACRO(ERR_NOT_SUPPORTED, 0);
}

static int APK_PAK_rename(dvoid *opaque, const char *src, const char *dst)
{
    (void)opaque;
    (void)src;
    (void)dst;
    BAIL_MACRO(ERR_NOT_SUPPORTED, 0);
}

static PHYSFS_sint64 APK_PAK_read(fvoid *opaque, void *buf,
                                  PHYSFS_uint32 objSize, PHYSFS_uint32 objCount)
{
    PakFileHandle *fh = (PakFileHandle *)opaque;
    int64_t avail;
    uint64_t req;
    size_t to_read;
    int64_t abs_off = 0;
    size_t done = 0;
    uint8_t *dst = (uint8_t *)buf;

    if (!fh || objSize == 0 || objCount == 0) return 0;
    if (fh->pos >= fh->size) return 0;

    avail = fh->size - fh->pos;
    req = (uint64_t)objSize * (uint64_t)objCount;
    if (req > (uint64_t)avail) {
        req = ((uint64_t)avail / (uint64_t)objSize) * (uint64_t)objSize;
    }
    if (req == 0) return 0;
    if (req > (uint64_t)SIZE_MAX) req = (uint64_t)SIZE_MAX;
    to_read = (size_t)req;

    if (!add_i64_checked(fh->abs_base, fh->pos, &abs_off)) {
        BAIL_MACRO(ERR_OS_ERROR, -1);
    }

    while (done < to_read) {
        size_t chunk = to_read - done;
        int64_t read_off = 0;
        ssize_t n;
        if (chunk > (size_t)SSIZE_MAX) chunk = (size_t)SSIZE_MAX;
        if (!add_i64_checked(abs_off, (int64_t)done, &read_off)) {
            BAIL_MACRO(ERR_OS_ERROR, -1);
        }
        n = pread64(g_pak.fd, dst + done, chunk, (off64_t)read_off);
        if (n < 0) {
            if (errno == EINTR) continue;
            BAIL_MACRO(strerror(errno), -1);
        }
        if (n == 0) {
            /* Unexpected EOF inside declared slice (truncated backing file). */
            BAIL_MACRO(ERR_OS_ERROR, -1);
        }
        done += (size_t)n;
    }

    done -= (done % (size_t)objSize);
    fh->pos += (int64_t)done;
    return (PHYSFS_sint64)(done / (size_t)objSize);
}

static PHYSFS_sint64 APK_PAK_write(fvoid *opaque, const void *buf,
                                   PHYSFS_uint32 objSize, PHYSFS_uint32 objCount)
{
    (void)opaque;
    (void)buf;
    (void)objSize;
    (void)objCount;
    BAIL_MACRO(ERR_NOT_SUPPORTED, -1);
}

static int APK_PAK_eof(fvoid *opaque)
{
    const PakFileHandle *fh = (const PakFileHandle *)opaque;
    return (!fh || fh->pos >= fh->size) ? 1 : 0;
}

static PHYSFS_sint64 APK_PAK_tell(fvoid *opaque)
{
    const PakFileHandle *fh = (const PakFileHandle *)opaque;
    return fh ? (PHYSFS_sint64)fh->pos : -1;
}

static int APK_PAK_seek(fvoid *opaque, PHYSFS_uint64 offset)
{
    PakFileHandle *fh = (PakFileHandle *)opaque;
    if (!fh) BAIL_MACRO(ERR_INVALID_ARGUMENT, 0);
    if (offset > (PHYSFS_uint64)fh->size) BAIL_MACRO(ERR_PAST_EOF, 0);
    fh->pos = (int64_t)offset;
    return 1;
}

static PHYSFS_sint64 APK_PAK_fileLength(fvoid *opaque)
{
    const PakFileHandle *fh = (const PakFileHandle *)opaque;
    return fh ? (PHYSFS_sint64)fh->size : -1;
}

static int APK_PAK_fileClose(fvoid *opaque)
{
    if (!opaque) return 1;
    allocator.Free(opaque);
    pak_release_ref();
    return 1;
}

const PHYSFS_ArchiveInfo __PHYSFS_ArchiveInfo_APK_PAK = {
    "APK_PAK",
    "Android APK embedded uncompressed asset pak",
    "T-Engine4 Android",
    "https://te4.org/"
};

const PHYSFS_Archiver __PHYSFS_Archiver_APK_PAK = {
    &__PHYSFS_ArchiveInfo_APK_PAK,
    APK_PAK_isArchive,
    APK_PAK_openArchive,
    APK_PAK_enumerateFiles,
    APK_PAK_exists,
    APK_PAK_isDirectory,
    APK_PAK_isSymLink,
    APK_PAK_getLastModTime,
    APK_PAK_openRead,
    APK_PAK_openWrite,
    APK_PAK_openAppend,
    APK_PAK_remove,
    APK_PAK_rename,
    APK_PAK_mkdir,
    APK_PAK_dirClose,
    APK_PAK_read,
    APK_PAK_write,
    APK_PAK_eof,
    APK_PAK_tell,
    APK_PAK_seek,
    APK_PAK_fileLength,
    APK_PAK_fileClose
};

#endif /* __ANDROID__ */
