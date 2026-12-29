/*
 * Standalone regression tests for src/physfs/platform/android_apk_pak.c
 * (Batch 31b M1, N156, N157).
 *
 * Compile:
 *   clang -std=gnu11 -Wall -Wextra -Werror -D__ANDROID__ -D_GNU_SOURCE \
 *     -isystem src/physfs tests/android_apk_pak_test.c \
 *     src/physfs/platform/android_apk_pak.c -o /tmp/te4-apk-pak-test
 */

#ifdef NDEBUG
#error "android_apk_pak_test must be compiled without NDEBUG"
#endif

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "physfs.h"
#include "platform/android_apk_pak.h"

#define __PHYSICSFS_INTERNAL__
#include "physfs_internal.h"
#undef malloc
#undef realloc
#undef free

static void *test_malloc(PHYSFS_uint64 s) { return malloc((size_t)s); }
static void *test_realloc(void *p, PHYSFS_uint64 s) { return realloc(p, (size_t)s); }
static void test_free(void *p) { free(p); }

PHYSFS_Allocator allocator = {
    NULL, NULL, test_malloc, test_realloc, test_free
};

static const char *g_last_err = NULL;
void __PHYSFS_setError(const char *str) { g_last_err = str; }

extern const PHYSFS_Archiver __PHYSFS_Archiver_APK_PAK;

static int g_passed = 0;

#define CHECK(expr) do { \
    if (!(expr)) { \
        fprintf(stderr, "CHECK failed at %s:%d: %s\n", __FILE__, __LINE__, #expr); \
        abort(); \
    } \
} while (0)

/* ==================== Minimal ZIP32 builder for tests ==================== */

typedef struct Buf {
    uint8_t *data;
    size_t len;
    size_t cap;
} Buf;

static void buf_reserve(Buf *b, size_t add)
{
    if (b->len + add <= b->cap) return;
    size_t ncap = b->cap ? b->cap * 2 : 1024;
    while (ncap < b->len + add) ncap *= 2;
    b->data = (uint8_t *)realloc(b->data, ncap);
    CHECK(b->data != NULL);
    b->cap = ncap;
}

static void buf_put_bytes(Buf *b, const void *p, size_t n)
{
    buf_reserve(b, n);
    if (n > 0) memcpy(b->data + b->len, p, n);
    b->len += n;
}

static void buf_put16(Buf *b, uint16_t v)
{
    uint8_t t[2] = { (uint8_t)(v & 0xFFu), (uint8_t)((v >> 8) & 0xFFu) };
    buf_put_bytes(b, t, 2);
}

static void buf_put32(Buf *b, uint32_t v)
{
    uint8_t t[4] = {
        (uint8_t)(v & 0xFFu),
        (uint8_t)((v >> 8) & 0xFFu),
        (uint8_t)((v >> 16) & 0xFFu),
        (uint8_t)((v >> 24) & 0xFFu)
    };
    buf_put_bytes(b, t, 4);
}

static void wr32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static void wr16(uint8_t *p, uint16_t v)
{
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
}

typedef struct ZipSpec {
    const char *cd_name;
    size_t cd_name_len;
    const char *lfh_name;
    size_t lfh_name_len;
    const uint8_t *data;
    uint32_t data_len;
    uint16_t cd_flags;
    uint16_t lfh_flags;
    uint16_t cd_method;
    uint16_t lfh_method;
    uint32_t cd_crc;
    uint32_t lfh_crc;
    uint32_t cd_comp;
    uint32_t cd_uncomp;
    uint32_t lfh_comp;
    uint32_t lfh_uncomp;
    uint16_t cd_disk_start;
    const uint8_t *cd_extra;
    uint16_t cd_extra_len;
    const uint8_t *lfh_extra;
    uint16_t lfh_extra_len;
    int override_lfh_off;
    uint32_t custom_lfh_off;
} ZipSpec;

static ZipSpec make_spec(const char *name, const char *payload)
{
    ZipSpec s;
    memset(&s, 0, sizeof(s));
    s.cd_name = name;
    s.cd_name_len = strlen(name);
    s.lfh_name = name;
    s.lfh_name_len = strlen(name);
    if (payload) {
        s.data = (const uint8_t *)payload;
        s.data_len = (uint32_t)strlen(payload);
    }
    s.cd_crc = 0x12345678u;
    s.lfh_crc = 0x12345678u;
    s.cd_comp = s.data_len;
    s.cd_uncomp = s.data_len;
    s.lfh_comp = s.data_len;
    s.lfh_uncomp = s.data_len;
    return s;
}

typedef struct BuildResult {
    Buf buf;
    size_t cd_off;
    size_t cd_size;
    size_t eocd_off;
} BuildResult;

static BuildResult build_zip(const ZipSpec *specs, size_t count, int add_zip64_loc)
{
    BuildResult r;
    uint32_t lfh_offs[16];
    memset(&r, 0, sizeof(r));
    CHECK(count <= 16);

    for (size_t i = 0; i < count; ++i) {
        const ZipSpec *s = &specs[i];
        lfh_offs[i] = (uint32_t)r.buf.len;
        buf_put32(&r.buf, 0x04034b50u);
        buf_put16(&r.buf, 20);
        buf_put16(&r.buf, s->lfh_flags);
        buf_put16(&r.buf, s->lfh_method);
        buf_put16(&r.buf, 0);
        buf_put16(&r.buf, 0);
        buf_put32(&r.buf, s->lfh_crc);
        buf_put32(&r.buf, s->lfh_comp);
        buf_put32(&r.buf, s->lfh_uncomp);
        buf_put16(&r.buf, (uint16_t)s->lfh_name_len);
        buf_put16(&r.buf, s->lfh_extra_len);
        buf_put_bytes(&r.buf, s->lfh_name, s->lfh_name_len);
        buf_put_bytes(&r.buf, s->lfh_extra, s->lfh_extra_len);
        buf_put_bytes(&r.buf, s->data, s->data_len);
    }

    r.cd_off = r.buf.len;
    for (size_t i = 0; i < count; ++i) {
        const ZipSpec *s = &specs[i];
        buf_put32(&r.buf, 0x02014b50u);
        buf_put16(&r.buf, 20);
        buf_put16(&r.buf, 20);
        buf_put16(&r.buf, s->cd_flags);
        buf_put16(&r.buf, s->cd_method);
        buf_put16(&r.buf, 0);
        buf_put16(&r.buf, 0);
        buf_put32(&r.buf, s->cd_crc);
        buf_put32(&r.buf, s->cd_comp);
        buf_put32(&r.buf, s->cd_uncomp);
        buf_put16(&r.buf, (uint16_t)s->cd_name_len);
        buf_put16(&r.buf, s->cd_extra_len);
        buf_put16(&r.buf, 0);
        buf_put16(&r.buf, s->cd_disk_start);
        buf_put16(&r.buf, 0);
        buf_put32(&r.buf, 0);
        buf_put32(&r.buf, s->override_lfh_off ? s->custom_lfh_off : lfh_offs[i]);
        buf_put_bytes(&r.buf, s->cd_name, s->cd_name_len);
        buf_put_bytes(&r.buf, s->cd_extra, s->cd_extra_len);
    }
    r.cd_size = r.buf.len - r.cd_off;

    if (add_zip64_loc) {
        buf_put32(&r.buf, 0x07064b50u);
        uint8_t zeros[16] = { 0 };
        buf_put_bytes(&r.buf, zeros, sizeof(zeros));
    }

    r.eocd_off = r.buf.len;
    buf_put32(&r.buf, 0x06054b50u);
    buf_put16(&r.buf, 0);
    buf_put16(&r.buf, 0);
    buf_put16(&r.buf, (uint16_t)count);
    buf_put16(&r.buf, (uint16_t)count);
    buf_put32(&r.buf, (uint32_t)r.cd_size);
    buf_put32(&r.buf, (uint32_t)r.cd_off);
    buf_put16(&r.buf, 0);
    return r;
}

static int write_temp_file(const uint8_t *prefix, size_t prefix_len,
                           const uint8_t *data, size_t len,
                           char *out_path, size_t out_cap)
{
    CHECK(out_cap >= 32);
    snprintf(out_path, out_cap, "/tmp/te4-pak-test-XXXXXX");
    int fd = mkstemp(out_path);
    CHECK(fd >= 0);
    if (prefix_len > 0) {
        CHECK(write(fd, prefix, prefix_len) == (ssize_t)prefix_len);
    }
    if (len > 0) {
        CHECK(write(fd, data, len) == (ssize_t)len);
    }
    return fd;
}

static int init_from_buf(const uint8_t *data, size_t len, size_t pad)
{
    char path[64];
    uint8_t *zeros = pad ? (uint8_t *)calloc(1, pad) : NULL;
    int fd = write_temp_file(zeros, pad, data, len, path, sizeof(path));
    free(zeros);
    unlink(path);
    return te4_physfs_apk_pak_init(fd, (int64_t)pad, (int64_t)len);
}

typedef struct EnumList {
    char items[16][64];
    int count;
} EnumList;

static void enum_cb(void *data, const char *origdir, const char *fname)
{
    EnumList *el = (EnumList *)data;
    (void)origdir;
    CHECK(el->count < 16);
    snprintf(el->items[el->count++], 64, "%s", fname);
}

/* ==================== Test cases ==================== */

static void test_valid_and_refcount(void)
{
    ZipSpec specs[4] = {
        make_spec("bootstrap/", NULL),
        make_spec("bootstrap/boot.lua", "print('hi')"),
        make_spec("game/", NULL),
        make_spec("game/hello.txt", "0123456789ABCDEF"),
    };
    BuildResult br = build_zip(specs, 4, 0);
    CHECK(init_from_buf(br.buf.data, br.buf.len, 1234) == 1);
    CHECK(te4_physfs_apk_pak_is_ready() == 1);

    /* Re-init while active succeeds and closes fd. */
    CHECK(init_from_buf(br.buf.data, br.buf.len, 0) == 1);

    /* isArchive boundary checks */
    CHECK(__PHYSFS_Archiver_APK_PAK.isArchive(TE4_APK_PAK_PREFIX, 0) == 1);
    CHECK(__PHYSFS_Archiver_APK_PAK.isArchive(TE4_APK_PAK_PREFIX "/game/", 0) == 1);
    CHECK(__PHYSFS_Archiver_APK_PAK.isArchive(TE4_APK_PAK_PREFIX "/game", 1) == 0);
    CHECK(__PHYSFS_Archiver_APK_PAK.isArchive(TE4_APK_PAK_PREFIX "evil", 0) == 0);
    CHECK(__PHYSFS_Archiver_APK_PAK.isArchive(TE4_APK_PAK_PREFIX "/game/hello.txt", 0) == 0);
    CHECK(__PHYSFS_Archiver_APK_PAK.isArchive(TE4_APK_PAK_PREFIX "/missing", 0) == 0);

    dvoid *m = __PHYSFS_Archiver_APK_PAK.openArchive(TE4_APK_PAK_PREFIX "/game", 0);
    CHECK(m != NULL);
    CHECK(__PHYSFS_Archiver_APK_PAK.exists(m, "hello.txt") == 1);
    CHECK(__PHYSFS_Archiver_APK_PAK.exists(m, "../bootstrap/boot.lua") == 0);

    EnumList el;
    memset(&el, 0, sizeof(el));
    __PHYSFS_Archiver_APK_PAK.enumerateFiles(m, "", 1, enum_cb, "", &el);
    CHECK(el.count == 1 && strcmp(el.items[0], "hello.txt") == 0);

    int exists = 0;
    fvoid *fh = __PHYSFS_Archiver_APK_PAK.openRead(m, "hello.txt", &exists);
    CHECK(fh != NULL && exists == 1);
    CHECK(__PHYSFS_Archiver_APK_PAK.fileLength(fh) == 16);

    char out[32];
    memset(out, 0, sizeof(out));
    CHECK(__PHYSFS_Archiver_APK_PAK.read(fh, out, 4, 2) == 2);
    CHECK(memcmp(out, "01234567", 8) == 0);
    CHECK(__PHYSFS_Archiver_APK_PAK.tell(fh) == 8);
    CHECK(__PHYSFS_Archiver_APK_PAK.seek(fh, 17) == 0);
    CHECK(__PHYSFS_Archiver_APK_PAK.seek(fh, 12) == 1);
    CHECK(__PHYSFS_Archiver_APK_PAK.read(fh, out, 1, 10) == 4);
    CHECK(memcmp(out, "CDEF", 4) == 0);
    CHECK(__PHYSFS_Archiver_APK_PAK.eof(fh) == 1);

    /* Slice lookup returns independent dup'd fd */
    int sfd = -1;
    int64_t soff = 0, slen = 0;
    CHECK(te4_physfs_apk_pak_lookup_slice(TE4_APK_PAK_PREFIX "/bootstrap/boot.lua", &sfd, &soff, &slen) == 1);
    CHECK(sfd >= 0 && slen == 11);
    char sbuf[12] = { 0 };
    CHECK(pread64(sfd, sbuf, 11, (off64_t)soff) == 11);
    CHECK(strcmp(sbuf, "print('hi')") == 0);

    /* N157: shutdown while mount+handle active defers free and blocks new opens */
    te4_physfs_apk_pak_shutdown();
    CHECK(te4_physfs_apk_pak_is_ready() == 0);
    CHECK(__PHYSFS_Archiver_APK_PAK.isArchive(TE4_APK_PAK_PREFIX, 0) == 0);
    CHECK(__PHYSFS_Archiver_APK_PAK.openArchive(TE4_APK_PAK_PREFIX "/game", 0) == NULL);
    CHECK(__PHYSFS_Archiver_APK_PAK.openRead(m, "hello.txt", &exists) == NULL);
    CHECK(init_from_buf(br.buf.data, br.buf.len, 0) == 0);

    /* Existing handle & dup'd slice fd remain readable safely */
    CHECK(__PHYSFS_Archiver_APK_PAK.seek(fh, 0) == 1);
    CHECK(__PHYSFS_Archiver_APK_PAK.read(fh, out, 1, 4) == 4);
    CHECK(memcmp(out, "0123", 4) == 0);
    CHECK(pread64(sfd, sbuf, 5, (off64_t)soff) == 5);
    close(sfd);

    /* Releasing last refs frees index so re-init works */
    __PHYSFS_Archiver_APK_PAK.fileClose(fh);
    CHECK(init_from_buf(br.buf.data, br.buf.len, 0) == 0); /* mount still holds ref */
    __PHYSFS_Archiver_APK_PAK.dirClose(m);
    CHECK(init_from_buf(br.buf.data, br.buf.len, 0) == 1);
    te4_physfs_apk_pak_shutdown();

    free(br.buf.data);
    printf("[PASS] valid PAK + subdir mount + slice + N157 deferred shutdown\n");
    g_passed++;
}

static void test_truncated_read_n156(void)
{
    ZipSpec s = make_spec("a.bin", "0123456789ABCDEF");
    BuildResult br = build_zip(&s, 1, 0);
    char path[64];
    int fd = write_temp_file(NULL, 0, br.buf.data, br.buf.len, path, sizeof(path));
    int trunc_fd = open(path, O_RDWR);
    CHECK(trunc_fd >= 0);
    unlink(path);

    CHECK(te4_physfs_apk_pak_init(fd, 0, (int64_t)br.buf.len) == 1);
    dvoid *m = __PHYSFS_Archiver_APK_PAK.openArchive(TE4_APK_PAK_PREFIX, 0);
    CHECK(m != NULL);
    int exists = 0;
    fvoid *fh = __PHYSFS_Archiver_APK_PAK.openRead(m, "a.bin", &exists);
    CHECK(fh != NULL);

    /* Shrink backing file right into the middle of the payload */
    CHECK(ftruncate(trunc_fd, 35 + 4) == 0);
    close(trunc_fd);

    char out[16];
    g_last_err = NULL;
    PHYSFS_sint64 rc = __PHYSFS_Archiver_APK_PAK.read(fh, out, 1, 16);
    CHECK(rc == -1);
    CHECK(g_last_err != NULL && strcmp(g_last_err, ERR_OS_ERROR) == 0);

    __PHYSFS_Archiver_APK_PAK.fileClose(fh);
    __PHYSFS_Archiver_APK_PAK.dirClose(m);
    te4_physfs_apk_pak_shutdown();
    free(br.buf.data);
    printf("[PASS] N156 truncated slice pread64==0 returns -1 with ERR_OS_ERROR\n");
    g_passed++;
}

static void assert_init_rejected(const char *label, const uint8_t *data, size_t len)
{
    int rc = init_from_buf(data, len, 0);
    if (rc != 0) {
        fprintf(stderr, "FAIL: %s was unexpectedly accepted!\n", label);
        te4_physfs_apk_pak_shutdown();
        abort();
    }
    printf("[PASS] reject init: %s\n", label);
    g_passed++;
}

static void assert_open_rejected(const char *label, const uint8_t *data, size_t len, const char *fn)
{
    int init_rc = init_from_buf(data, len, 0);
    CHECK(init_rc == 1);
    dvoid *m = __PHYSFS_Archiver_APK_PAK.openArchive(TE4_APK_PAK_PREFIX, 0);
    CHECK(m != NULL);
    int exists = 0;
    g_last_err = NULL;
    fvoid *fh = __PHYSFS_Archiver_APK_PAK.openRead(m, fn, &exists);
    if (fh != NULL) {
        fprintf(stderr, "FAIL: %s openRead unexpectedly succeeded!\n", label);
        __PHYSFS_Archiver_APK_PAK.fileClose(fh);
        __PHYSFS_Archiver_APK_PAK.dirClose(m);
        te4_physfs_apk_pak_shutdown();
        abort();
    }
    if (exists != 1) {
        fprintf(stderr, "FAIL: %s expected exists==1, got %d\n", label, exists);
        __PHYSFS_Archiver_APK_PAK.dirClose(m);
        te4_physfs_apk_pak_shutdown();
        abort();
    }
    if (g_last_err == NULL || strcmp(g_last_err, ERR_CORRUPTED) != 0) {
        fprintf(stderr, "FAIL: %s expected error '%s', got '%s'\n",
                label, ERR_CORRUPTED, g_last_err ? g_last_err : "(null)");
        __PHYSFS_Archiver_APK_PAK.dirClose(m);
        te4_physfs_apk_pak_shutdown();
        abort();
    }
    __PHYSFS_Archiver_APK_PAK.dirClose(m);
    te4_physfs_apk_pak_shutdown();
    printf("[PASS] reject openRead: %s\n", label);
    g_passed++;
}

static void test_malformed_archives(void)
{
    const uint16_t bad_flags[] = { 0x0001u, 0x0008u, 0x0040u, 0x2000u };
    for (size_t i = 0; i < 4; ++i) {
        char lbl[64];
        ZipSpec s = make_spec("f", "abc");
        s.cd_flags = bad_flags[i];
        s.lfh_flags = bad_flags[i];
        BuildResult br = build_zip(&s, 1, 0);
        snprintf(lbl, sizeof(lbl), "CD forbidden flag 0x%04x", bad_flags[i]);
        assert_init_rejected(lbl, br.buf.data, br.buf.len);
        free(br.buf.data);

        s = make_spec("f", "abc");
        s.lfh_flags = bad_flags[i];
        br = build_zip(&s, 1, 0);
        snprintf(lbl, sizeof(lbl), "LFH forbidden flag 0x%04x", bad_flags[i]);
        assert_open_rejected(lbl, br.buf.data, br.buf.len, "f");
        free(br.buf.data);
    }

    /* Deflate method in CD / LFH */
    {
        ZipSpec s = make_spec("f", "abc");
        s.cd_method = 8;
        s.lfh_method = 8;
        BuildResult br = build_zip(&s, 1, 0);
        assert_init_rejected("CD deflate method", br.buf.data, br.buf.len);
        free(br.buf.data);

        s = make_spec("f", "abc");
        s.lfh_method = 8;
        br = build_zip(&s, 1, 0);
        assert_open_rejected("LFH deflate method", br.buf.data, br.buf.len, "f");
        free(br.buf.data);
    }

    /* ZIP64 EOCD locator */
    {
        ZipSpec s = make_spec("f", "abc");
        BuildResult br = build_zip(&s, 1, 1);
        assert_init_rejected("ZIP64 EOCD locator", br.buf.data, br.buf.len);
        free(br.buf.data);
    }

    /* ZIP64 / multi-disk EOCD sentinels */
    {
        ZipSpec s = make_spec("f", "abc");
        BuildResult br = build_zip(&s, 1, 0);
        wr16(br.buf.data + br.eocd_off + 4, 1);
        assert_init_rejected("EOCD disk_no != 0", br.buf.data, br.buf.len);
        wr16(br.buf.data + br.eocd_off + 4, 0);

        wr16(br.buf.data + br.eocd_off + 8, 2);
        assert_init_rejected("EOCD disk_entries != total_entries", br.buf.data, br.buf.len);
        wr16(br.buf.data + br.eocd_off + 8, 0xFFFFu);
        wr16(br.buf.data + br.eocd_off + 10, 0xFFFFu);
        assert_init_rejected("EOCD entries == 0xFFFF", br.buf.data, br.buf.len);
        wr16(br.buf.data + br.eocd_off + 8, 1);
        wr16(br.buf.data + br.eocd_off + 10, 1);

        wr32(br.buf.data + br.eocd_off + 12, 0xFFFFFFFFu);
        assert_init_rejected("EOCD cd_size == 0xFFFFFFFF", br.buf.data, br.buf.len);
        wr32(br.buf.data + br.eocd_off + 12, (uint32_t)br.cd_size);

        wr32(br.buf.data + br.eocd_off + 16, 0xFFFFFFFFu);
        assert_init_rejected("EOCD cd_off == 0xFFFFFFFF", br.buf.data, br.buf.len);
        wr32(br.buf.data + br.eocd_off + 16, (uint32_t)br.cd_off);

        /* CD extends past EOCD */
        wr32(br.buf.data + br.eocd_off + 12, (uint32_t)(br.cd_size + 1));
        assert_init_rejected("CD exceeds EOCD", br.buf.data, br.buf.len);
        free(br.buf.data);
    }

    /* ZIP64 CD sentinels & disk_start */
    {
        ZipSpec s = make_spec("f", "abc");
        s.cd_comp = 0xFFFFFFFFu;
        BuildResult br = build_zip(&s, 1, 0);
        assert_init_rejected("CD comp_size == 0xFFFFFFFF", br.buf.data, br.buf.len);
        free(br.buf.data);

        s = make_spec("f", "abc");
        s.cd_disk_start = 1;
        br = build_zip(&s, 1, 0);
        assert_init_rejected("CD disk_start != 0", br.buf.data, br.buf.len);
        free(br.buf.data);

        s = make_spec("f", "abc");
        s.override_lfh_off = 1;
        s.custom_lfh_off = 0xFFFFFFFFu;
        br = build_zip(&s, 1, 0);
        assert_init_rejected("CD lfh_off == 0xFFFFFFFF", br.buf.data, br.buf.len);
        free(br.buf.data);
    }

    /* ZIP64 extra field (0x0001) & truncated TLV in CD and LFH */
    {
        const uint8_t z64_extra[4] = { 0x01, 0x00, 0x00, 0x00 };
        const uint8_t bad_tlv[3] = { 0x55, 0x55, 0x00 };
        ZipSpec s = make_spec("f", "abc");
        s.cd_extra = z64_extra;
        s.cd_extra_len = 4;
        BuildResult br = build_zip(&s, 1, 0);
        assert_init_rejected("CD ZIP64 extra 0x0001", br.buf.data, br.buf.len);
        free(br.buf.data);

        s = make_spec("f", "abc");
        s.cd_extra = bad_tlv;
        s.cd_extra_len = 3;
        br = build_zip(&s, 1, 0);
        assert_init_rejected("CD truncated extra TLV", br.buf.data, br.buf.len);
        free(br.buf.data);

        s = make_spec("f", "abc");
        s.lfh_extra = z64_extra;
        s.lfh_extra_len = 4;
        br = build_zip(&s, 1, 0);
        assert_open_rejected("LFH ZIP64 extra 0x0001", br.buf.data, br.buf.len, "f");
        free(br.buf.data);

        /* LFH truncated extra TLV (< 4 bytes), strictly within CD bounds */
        s = make_spec("f", "abc");
        s.lfh_extra = bad_tlv;
        s.lfh_extra_len = 3;
        br = build_zip(&s, 1, 0);
        assert_open_rejected("LFH truncated extra TLV", br.buf.data, br.buf.len, "f");
        free(br.buf.data);
    }

    /* LFH / data exceeds CD (using a valid 4-byte extra TLV so only bounds check fails) */
    {
        const uint8_t payload_with_valid_tlv[5] = { 0x55, 0x55, 0x00, 0x00, 'X' };
        ZipSpec s = make_spec("f", NULL);
        s.data = payload_with_valid_tlv;
        s.data_len = 5;
        s.cd_comp = 5;
        s.cd_uncomp = 5;
        s.lfh_comp = 5;
        s.lfh_uncomp = 5;
        BuildResult br = build_zip(&s, 1, 0);
        /* Inflate LFH extra_len to 4 (pointing at the valid 4-byte TLV) so data_end == cd_off + 4 */
        wr16(br.buf.data + 28, 4);
        assert_open_rejected("LFH+data exceeds CD", br.buf.data, br.buf.len, "f");
        free(br.buf.data);
    }

    /* LFH filename / flags / size / CRC mismatches */
    {
        ZipSpec s = make_spec("a", "abc");
        s.lfh_name = "b";
        s.lfh_name_len = 1;
        BuildResult br = build_zip(&s, 1, 0);
        assert_open_rejected("LFH filename mismatch", br.buf.data, br.buf.len, "a");
        free(br.buf.data);

        s = make_spec("a", "abc");
        s.lfh_flags = 0x0800u; /* allowed UTF-8 bit, but differs from CD */
        br = build_zip(&s, 1, 0);
        assert_open_rejected("LFH flags mismatch", br.buf.data, br.buf.len, "a");
        free(br.buf.data);

        s = make_spec("a", "abc");
        s.lfh_crc = 0xDEADBEEFu;
        br = build_zip(&s, 1, 0);
        assert_open_rejected("LFH crc32 mismatch", br.buf.data, br.buf.len, "a");
        free(br.buf.data);

        s = make_spec("a", "abc");
        s.lfh_comp = 2;
        br = build_zip(&s, 1, 0);
        assert_open_rejected("LFH comp_size mismatch", br.buf.data, br.buf.len, "a");
        free(br.buf.data);
    }

    /* Duplicate entries & file/dir conflict */
    {
        ZipSpec dup[2] = { make_spec("same", "1"), make_spec("same", "2") };
        BuildResult br = build_zip(dup, 2, 0);
        assert_init_rejected("duplicate file entry", br.buf.data, br.buf.len);
        free(br.buf.data);

        ZipSpec conf[2] = { make_spec("item", "1"), make_spec("item/", NULL) };
        br = build_zip(conf, 2, 0);
        assert_init_rejected("file/dir conflict", br.buf.data, br.buf.len);
        free(br.buf.data);
    }

    /* Unsafe names / path traversal */
    {
        const char *bad_names[] = { "../x", "a/../b", "a/./b", "a\\b", "/abs", "a//b", "a\x01b", "dir//" };
        for (size_t i = 0; i < sizeof(bad_names) / sizeof(bad_names[0]); ++i) {
            ZipSpec s = make_spec(bad_names[i], "1");
            BuildResult br = build_zip(&s, 1, 0);
            char lbl[64];
            snprintf(lbl, sizeof(lbl), "unsafe name #%zu", i);
            assert_init_rejected(lbl, br.buf.data, br.buf.len);
            free(br.buf.data);
        }
        /* Embedded NUL */
        ZipSpec s = make_spec("ab", "1");
        s.cd_name = "a\0b";
        s.cd_name_len = 3;
        s.lfh_name = "a\0b";
        s.lfh_name_len = 3;
        BuildResult br = build_zip(&s, 1, 0);
        assert_init_rejected("embedded NUL in name", br.buf.data, br.buf.len);
        free(br.buf.data);
    }
}

static void test_real_pak(const char *path)
{
    int fd = open(path, O_RDONLY);
    CHECK(fd >= 0);
    struct stat st;
    CHECK(fstat(fd, &st) == 0);
    CHECK(te4_physfs_apk_pak_init(fd, 0, (int64_t)st.st_size) == 1);

    dvoid *m = __PHYSFS_Archiver_APK_PAK.openArchive(TE4_APK_PAK_PREFIX, 0);
    CHECK(m != NULL);
    int exists = 0;
    fvoid *fh = __PHYSFS_Archiver_APK_PAK.openRead(m, "bootstrap/boot.lua", &exists);
    CHECK(fh != NULL && exists == 1);
    char buf[64] = { 0 };
    CHECK(__PHYSFS_Archiver_APK_PAK.read(fh, buf, 1, 16) == 16);
    __PHYSFS_Archiver_APK_PAK.fileClose(fh);

    /* Mount game subdir (checks game/ LFH too) */
    dvoid *gm = __PHYSFS_Archiver_APK_PAK.openArchive(TE4_APK_PAK_PREFIX "/game", 0);
    CHECK(gm != NULL);
    CHECK(__PHYSFS_Archiver_APK_PAK.exists(gm, "engines/default/engine/version.lua") == 1);
    __PHYSFS_Archiver_APK_PAK.dirClose(gm);
    __PHYSFS_Archiver_APK_PAK.dirClose(m);
    te4_physfs_apk_pak_shutdown();
    printf("[PASS] real pak validated: %s\n", path);
    g_passed++;
}

int main(int argc, char **argv)
{
    test_valid_and_refcount();
    test_truncated_read_n156();
    test_malformed_archives();
    if (argc > 1 && argv[1][0] != '\0') {
        test_real_pak(argv[1]);
    }
    printf("android_apk_pak_test: %d passed, 0 failed\n", g_passed);
    return 0;
}
