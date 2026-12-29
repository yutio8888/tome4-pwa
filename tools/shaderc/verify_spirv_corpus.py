#!/usr/bin/env python3
"""Verify tracked ToME4 legacy shaders compile deterministically to valid Vulkan 1.0 SPIR-V.

Exercises the exact runtime SDL_GPU compilation pipeline:
  legacy GLSL -> shader_manifest -> shader_normalizer -> te4_sdl_gpu_spirv_compile (x2) -> spirv-val
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

PROBE_SOURCE = r"""
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "renderer/shader_manifest.h"
#include "renderer/shader_normalizer.h"
#include "renderer/backend/sdl_gpu/sdl_gpu_spirv.h"

static char *read_file(const char *path, size_t *out_len) {
    FILE *fp = fopen(path, "rb");
    long sz;
    char *buf;
    size_t n;
    if (!fp) return NULL;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return NULL; }
    sz = ftell(fp);
    if (sz < 0) { fclose(fp); return NULL; }
    rewind(fp);
    buf = (char *)malloc((size_t)sz + 1u);
    if (!buf) { fclose(fp); return NULL; }
    n = fread(buf, 1, (size_t)sz, fp);
    fclose(fp);
    buf[n] = '\0';
    *out_len = n;
    return buf;
}

static int write_file(const char *path, const void *data, size_t len) {
    FILE *fp = fopen(path, "wb");
    int ok;
    if (!fp) return 0;
    ok = fwrite(data, 1, len, fp) == len;
    if (fclose(fp) != 0) ok = 0;
    return ok;
}

int main(int argc, char **argv) {
    const char *kind;
    const char *path;
    const char *out_v;
    const char *out_f;
    size_t len = 0;
    char *src;
    te4_renderer_shader_manifest_source_desc ms;
    te4_renderer_shader_manifest_desc md;
    te4_renderer_shader_manifest *manifest = NULL;
    te4_renderer_shader_manifest_diagnostic mdiag;
    te4_renderer_shader_normalized_program *norm = NULL;
    te4_renderer_shader_normalizer_diagnostic ndiag;
    te4_renderer_error err;
    te4_sdl_gpu_spirv_compiler *comp = NULL;
    te4_renderer_shader_normalized_stage_info vs, fs;
    uint32_t *vw1 = NULL, *vw2 = NULL, *fw1 = NULL, *fw2 = NULL;
    size_t vl1 = 0, vl2 = 0, fl1 = 0, fl2 = 0;
    int rc = 1;

    if (argc != 5) return 2;
    kind = argv[1];
    path = argv[2];
    out_v = argv[3];
    out_f = argv[4];
    src = read_file(path, &len);
    if (!src) { fprintf(stderr, "READ_FAIL %s\n", path); return 3; }

    memset(&ms, 0, sizeof(ms));
    ms.stage = strcmp(kind, "vert") == 0 ?
        TE4_RENDERER_SHADER_STAGE_VERTEX : TE4_RENDERER_SHADER_STAGE_FRAGMENT;
    ms.source_name = path;
    ms.source = src;
    ms.source_size = len;

    memset(&md, 0, sizeof(md));
    md.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
    md.sources = &ms;
    md.source_count = 1;

    memset(&mdiag, 0, sizeof(mdiag));
    if (te4_renderer_shader_manifest_create(&md, &manifest, &mdiag) != TE4_RENDERER_OK) {
        fprintf(stderr, "MANIFEST_FAIL %s: %s\n", path, mdiag.message);
        rc = 4; goto done;
    }

    memset(&ndiag, 0, sizeof(ndiag));
    if (te4_renderer_shader_normalize_program(manifest, &norm, &ndiag) != TE4_RENDERER_OK) {
        fprintf(stderr, "NORM_FAIL %s: %s\n", path, ndiag.message);
        rc = 5; goto done;
    }

    memset(&err, 0, sizeof(err));
    comp = te4_sdl_gpu_spirv_compiler_create(&err);
    if (!comp) {
        fprintf(stderr, "COMP_INIT_FAIL: %s\n", err.message);
        rc = 6; goto done;
    }

    memset(&vs, 0, sizeof(vs));
    memset(&fs, 0, sizeof(fs));
    te4_renderer_shader_normalized_program_stage(norm, TE4_RENDERER_SHADER_STAGE_VERTEX, &vs);
    te4_renderer_shader_normalized_program_stage(norm, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &fs);

    if (vs.uniform_block_size > 4096u || ((vs.uniform_block_size + 15u) & ~15u) > 4096u ||
        fs.uniform_block_size > 4096u || ((fs.uniform_block_size + 15u) & ~15u) > 4096u) {
        fprintf(stderr, "UBO_LIMIT_FAIL %s: vert=%u frag=%u\n",
            path, vs.uniform_block_size, fs.uniform_block_size);
        rc = 12; goto done;
    }

    if (te4_sdl_gpu_spirv_compile(comp, TE4_RENDERER_SHADER_STAGE_VERTEX,
            vs.source_name, vs.entrypoint, vs.source, vs.source_size, &vw1, &vl1, &err) != TE4_RENDERER_OK ||
        te4_sdl_gpu_spirv_compile(comp, TE4_RENDERER_SHADER_STAGE_VERTEX,
            vs.source_name, vs.entrypoint, vs.source, vs.source_size, &vw2, &vl2, &err) != TE4_RENDERER_OK) {
        fprintf(stderr, "VERT_SPIRV_FAIL %s: %s\n", path, err.message);
        rc = 7; goto done;
    }
    if (vl1 != vl2 || memcmp(vw1, vw2, vl1) != 0) {
        fprintf(stderr, "VERT_NONDET %s\n", path);
        rc = 8; goto done;
    }
    if (te4_sdl_gpu_spirv_compile(comp, TE4_RENDERER_SHADER_STAGE_FRAGMENT,
            fs.source_name, fs.entrypoint, fs.source, fs.source_size, &fw1, &fl1, &err) != TE4_RENDERER_OK ||
        te4_sdl_gpu_spirv_compile(comp, TE4_RENDERER_SHADER_STAGE_FRAGMENT,
            fs.source_name, fs.entrypoint, fs.source, fs.source_size, &fw2, &fl2, &err) != TE4_RENDERER_OK) {
        fprintf(stderr, "FRAG_SPIRV_FAIL %s: %s\n", path, err.message);
        rc = 9; goto done;
    }
    if (fl1 != fl2 || memcmp(fw1, fw2, fl1) != 0) {
        fprintf(stderr, "FRAG_NONDET %s\n", path);
        rc = 10; goto done;
    }
    if (!write_file(out_v, vw1, vl1) || !write_file(out_f, fw1, fl1)) {
        fprintf(stderr, "WRITE_FAIL %s\n", path);
        rc = 11; goto done;
    }
    rc = 0;

done:
    free(vw1); free(vw2); free(fw1); free(fw2);
    if (comp) te4_sdl_gpu_spirv_compiler_destroy(comp);
    te4_renderer_shader_normalized_program_release(norm);
    te4_renderer_shader_manifest_release(manifest);
    free(src);
    return rc;
}
"""


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cc", default=os.environ.get("CC", "clang"))
    parser.add_argument("--spirv-val", default=shutil.which("spirv-val"))
    args = parser.parse_args()

    repo = Path(__file__).resolve().parents[2]
    if not args.spirv_val:
        print("ERROR: spirv-val not found in PATH (pass --spirv-val)", file=sys.stderr)
        return 2

    ls = subprocess.run(
        ["git", "ls-files", "game/*.frag", "game/*.vert", "game/**/*.frag", "game/**/*.vert"],
        cwd=repo,
        check=True,
        capture_output=True,
        text=True,
    )
    shaders = sorted(p for p in ls.stdout.splitlines() if p)
    if not shaders:
        print("ERROR: no tracked shaders found under game/", file=sys.stderr)
        return 2

    with tempfile.TemporaryDirectory(prefix="te4-spirv-corpus-") as tmp:
        tmp_path = Path(tmp)
        probe_c = tmp_path / "probe.c"
        probe_bin = tmp_path / "probe"
        out_v = tmp_path / "out.vert.spv"
        out_f = tmp_path / "out.frag.spv"
        probe_c.write_text(PROBE_SOURCE, encoding="utf-8")

        renderer_sources = sorted(
            str(p.relative_to(repo)) for p in (repo / "src/renderer").glob("*.c")
        )
        subprocess.run(
            [
                args.cc,
                "-std=gnu11",
                "-O1",
                "-Wall",
                "-Wextra",
                "-Werror",
                "-Isrc",
                str(probe_c),
                *renderer_sources,
                "src/renderer/backend/sdl_gpu/sdl_gpu_spirv.c",
                "-lshaderc_shared",
                "-lm",
                "-o",
                str(probe_bin),
            ],
            cwd=repo,
            check=True,
        )

        ok = 0
        fail = 0
        for rel in shaders:
            kind = "vert" if rel.endswith(".vert") else "frag"
            res = subprocess.run(
                [str(probe_bin), kind, str(repo / rel), str(out_v), str(out_f)],
                capture_output=True,
                text=True,
            )
            if res.returncode != 0:
                print(res.stderr.strip() or f"PROBE_FAIL {rel}", file=sys.stderr)
                fail += 1
                continue
            val_ok = True
            for spv in (out_v, out_f):
                vres = subprocess.run(
                    [args.spirv_val, "--target-env", "vulkan1.0", str(spv)],
                    capture_output=True,
                    text=True,
                )
                if vres.returncode != 0:
                    print(f"SPIRV_VAL_FAIL {rel} ({spv.name}): {vres.stderr.strip()}", file=sys.stderr)
                    val_ok = False
                    break
            if val_ok:
                ok += 1
            else:
                fail += 1

    print(f"verify_spirv_corpus: ok={ok} fail={fail} total={len(shaders)}")
    return 0 if fail == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
