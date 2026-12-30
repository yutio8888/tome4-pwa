/* Browser implementation of the Renderer Core ABI.
 *
 * Every render target (including the logical screen) has row zero at the
 * top of the game image. Only the final presentation blit reverses rows.
 * The canvas is opaque, while FBOs and CPU observations retain alpha.
 */
#include "webgl2_backend.h"
#include "renderer/shader_normalizer.h"
#include <GLES3/gl3.h>
#include <emscripten/emscripten.h>
#include <emscripten/html5.h>
#include <limits.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define BUCKETS 2048u
#define STREAM_DRAWS 1024u
#define STREAM_VERTICES 16384u
#define STREAM_INDICES 24576u
#define SAMPLERS 32u

typedef struct shader_source {
    uint64_t hash;
    const char *label, *vertex, *fragment;
} shader_source;

#include "webgl2_shaders.h"
#define EFFECT_COUNT (sizeof(shader_sources) / sizeof(*shader_sources))

/* The library is closed over the game's sources. Bound both reflection and
 * draw storage, and reject a new layout that exceeds either budget. */
#define MAX_UNIFORMS 32u
#define MAX_COMPONENTS 80u
typedef struct shader_uniform {
    GLint location;
    te4_renderer_shader_value_type type;
    unsigned symbol, offset;
} shader_uniform;

typedef struct shader_program {
    GLuint name;
    int failed, linked, reflected;
    GLint matrix, extent;
    unsigned count, components;
    shader_uniform uniforms[MAX_UNIFORMS];
} shader_program;

typedef struct shader_values {
    GLuint textures[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
    GLuint samplers[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
    GLenum targets[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
    float values[MAX_COMPONENTS];
} shader_values;

typedef struct resource {
    te4_renderer_handle handle;
    te4_renderer_resource_kind kind;
    GLuint name;
    union {
        te4_renderer_texture_desc texture;
        te4_renderer_pipeline_key pipeline;
        shader_program *effect;
    };
    struct resource *next;
} resource;

typedef struct screen {
    GLuint fbo[2]; /* Ping-pong working and last presented */
    GLuint color[2];
    GLuint depth;
    int draw_idx, presented_idx;
    int w, h;
} screen;

/* Core guarantees a pass contains draws only. Keep a bounded prefix of it
 * here so hundreds of small sprites can share two WebGL buffer uploads.
 * No command pointers or application resources escape the pass. */
typedef struct draw_key {
    te4_renderer_draw_state state;
    te4_renderer_blend_mode blend;
    te4_renderer_compare_op depth; /* zero disables depth testing */
    te4_renderer_bool write_depth;
    GLuint texture, sampler;
    float uv[4];
    shader_program *effect;
    shader_values *params;
} draw_key;

typedef struct stream_draw {
    draw_key key;
    uint32_t count;
} stream_draw;

typedef struct geometry_stream {
    uint32_t draws, vertices, indices;
    stream_draw draw[STREAM_DRAWS];
    shader_values params[STREAM_DRAWS];
    te4_renderer_vertex_2d vertex[STREAM_VERTICES];
    uint16_t index[STREAM_INDICES];
} geometry_stream;

/* Font lines and icons arrive in runs of the same size. Reserve only
 * fresh immutable storage, never recycle a texture handed to the core.
 * At most 480 * (7 * 48 + 3 * 64) * 4 bytes of unused RGBA pixels. */
typedef struct texture_batch {
    GLuint names[8];
    unsigned left;
} texture_batch;

typedef struct browser_renderer {
    EMSCRIPTEN_WEBGL_CONTEXT_HANDLE context;
    GLint max_texture, max_volume;
    GLuint program, vertices, indices, white, scratch;
    GLuint samplers[SAMPLERS];
    shader_program effects[EFFECT_COUNT];
    unsigned warm_index;
    int parallel_compile;
    GLuint active_program;
    geometry_stream stream;
    GLint matrix, uv;
    screen window;
    uint64_t generation, serial, completed;
    te4_renderer_bool present;
    te4_renderer_bool discard_depth_on_end_pass;
    resource *last_pipeline;
    resource *last_texture;
    texture_batch small[3][4]; /* heights 16/32/64, widths 32/64/128/256 */
    int disable_batches;
    resource *table[BUCKETS];
} browser_renderer;

static te4_renderer_status fail(te4_renderer_error *error, const char *message)
{
    te4_renderer_error_set(error, message);
    return TE4_RENDERER_BACKEND_FAILURE;
}

static te4_renderer_status check_code(te4_renderer_error *error, const char *where, GLenum code)
{
    if (code == GL_NO_ERROR) return TE4_RENDERER_OK;
    char message[192];
    snprintf(message, sizeof(message), "WebGL 2 %s failed (0x%x)", where, code);
    return fail(error, message);
}

static te4_renderer_status check(te4_renderer_error *error, const char *where)
{
    return check_code(error, where, glGetError());
}

/* Avoid synchronous glGetError() pipeline flushes on hot per-frame and
 * per-texture paths in release gameplay builds. Renderer Core validates
 * handles, dimensions, formats and pitches before calling the backend,
 * and pixel/debug builds still verify every GL call via glGetError(). */
static inline te4_renderer_status check_hot(browser_renderer *s,
    te4_renderer_error *error, const char *where)
{
#if defined(TE4_TEST_WEBGL2) || !defined(NDEBUG)
    (void)s;
    return check(error, where);
#else
    (void)where;
    if (emscripten_is_webgl_context_lost(s->context))
        return fail(error, "WebGL context lost. Reload the page to resume.");
    return TE4_RENDERER_OK;
#endif
}

/* Hash the whole handle. No assumption about the slot/generation encoding. */
static resource **slot(browser_renderer *s, te4_renderer_handle h)
{
    uint64_t x = h.opaque;
    x ^= x >> 32;
    x ^= x >> 16;
    resource **p = &s->table[x % BUCKETS];
    while (*p && !te4_renderer_handle_equal((*p)->handle, h)) p = &(*p)->next;
    return p;
}

static resource *lookup(browser_renderer *s, te4_renderer_handle h, te4_renderer_resource_kind kind)
{
    if (kind == TE4_RENDERER_RESOURCE_PIPELINE && s->last_pipeline &&
        s->last_pipeline->handle.opaque == h.opaque)
        return s->last_pipeline;
    if (kind == TE4_RENDERER_RESOURCE_TEXTURE && s->last_texture &&
        s->last_texture->handle.opaque == h.opaque)
        return s->last_texture;
    resource *r = *slot(s, h);
    if (!r || r->kind != kind) return NULL;
    if (kind == TE4_RENDERER_RESOURCE_PIPELINE) s->last_pipeline = r;
    else if (kind == TE4_RENDERER_RESOURCE_TEXTURE) s->last_texture = r;
    return r;
}

static resource *create_resource(browser_renderer *s, te4_renderer_handle h, te4_renderer_resource_kind kind)
{
    resource **p = slot(s, h);
    if (*p) return NULL;
    resource *r = calloc(1, sizeof(*r));
    if (r) {
        r->handle = h;
        r->kind = kind;
        *p = r;
    }
    return r;
}

static void destroy_resource(void *state, te4_renderer_handle h, te4_renderer_resource_kind kind)
{
    browser_renderer *s = state;
    resource **p = slot(s, h);
    resource *r = *p;
    if (!r || r->kind != kind) return;
    if (s->last_pipeline == r) s->last_pipeline = NULL;
    if (s->last_texture == r) s->last_texture = NULL;
    *p = r->next;
    if (kind == TE4_RENDERER_RESOURCE_TEXTURE) glDeleteTextures(1, &r->name);
    if (kind == TE4_RENDERER_RESOURCE_RENDER_TARGET) glDeleteFramebuffers(1, &r->name);
    free(r);
}

static void release_screen(screen *target)
{
    glDeleteFramebuffers(2, target->fbo);
    glDeleteTextures(2, target->color);
    glDeleteRenderbuffers(1, &target->depth);
}

static void release_batches(browser_renderer *s)
{
    for (unsigned y = 0; y < 3; ++y) {
        for (unsigned x = 0; x < 4; ++x) {
            texture_batch *batch = &s->small[y][x];
            if (batch->left) glDeleteTextures(batch->left, batch->names);
            batch->left = 0;
        }
    }
}

static void destroy(void *state)
{
    browser_renderer *s = state;
    if (!s) return;
    if (s->context > 0) {
        emscripten_webgl_make_context_current(s->context);
        for (size_t i = 0; i < BUCKETS; ++i)
            while (s->table[i]) destroy_resource(s, s->table[i]->handle, s->table[i]->kind);
        release_batches(s);
        release_screen(&s->window);
        glDeleteFramebuffers(1, &s->scratch);
        glDeleteBuffers(1, &s->vertices);
        glDeleteBuffers(1, &s->indices);
        glDeleteSamplers(SAMPLERS, s->samplers);
        glDeleteTextures(1, &s->white);
        for (unsigned i = 0; i < EFFECT_COUNT; ++i)
            if (s->effects[i].name) glDeleteProgram(s->effects[i].name);
        glDeleteProgram(s->program);
        emscripten_webgl_destroy_context(s->context);
    }
    free(s);
}

static int compile_stage(GLuint program, GLenum type, const char *source, te4_renderer_error *error)
{
    char log[TE4_RENDERER_ERROR_CAPACITY] = {0};
    GLuint shader = glCreateShader(type);
    GLint ok = 0;
    glShaderSource(shader, 1, &source, NULL);
    glCompileShader(shader);
    glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
    if (ok) glAttachShader(program, shader);
    else {
        glGetShaderInfoLog(shader, sizeof(log), NULL, log);
        te4_renderer_error_set(error, log);
    }
    glDeleteShader(shader);
    return ok;
}

static int create_program(browser_renderer *s, te4_renderer_error *error)
{
    /* Convert canonical depth [0,1] to WebGL clip depth [-1,1]. */
    static const char vert[] =
        "#version 300 es\n"
        "layout(location=0) in vec3 pos;\n"
        "layout(location=1) in vec4 rgba;\n"
        "layout(location=2) in vec2 texcoord;\n"
        "uniform mat4 matrix; uniform vec4 uv;\n"
        "out vec4 tint; out vec2 coord;\n"
        "void main(){ vec4 p=matrix*vec4(pos,1.0);\n"
        " gl_Position=vec4(p.x,-p.y,2.0*p.z-p.w,p.w);\n"
        " tint=rgba; coord=texcoord*uv.xy+uv.zw; }\n";
    static const char frag[] =
        "#version 300 es\n"
        "precision highp float;\n"
        "in vec4 tint; in vec2 coord; uniform sampler2D image; out vec4 result;\n"
        "void main(){ result=tint*texture(image,coord); }\n";
    s->program = glCreateProgram();
    if (!compile_stage(s->program, GL_VERTEX_SHADER, vert, error) ||
        !compile_stage(s->program, GL_FRAGMENT_SHADER, frag, error)) return 0;
    glLinkProgram(s->program);
    GLint ok = 0;
    glGetProgramiv(s->program, GL_LINK_STATUS, &ok);
    if (!ok) {
        char log[TE4_RENDERER_ERROR_CAPACITY] = {0};
        glGetProgramInfoLog(s->program, sizeof(log), NULL, log);
        te4_renderer_error_set(error, log);
        return 0;
    }
    glUseProgram(s->program);
    s->active_program = s->program;
    s->matrix = glGetUniformLocation(s->program, "matrix");
    s->uv = glGetUniformLocation(s->program, "uv");
    glUniform1i(glGetUniformLocation(s->program, "image"), 0);
    return 1;
}

static te4_renderer_status create(const te4_renderer_context_desc *desc,
    void *user, void **out, te4_renderer_error *error)
{
    (void)desc;
    (void)user;
    EmscriptenWebGLContextAttributes attrs;
    emscripten_webgl_init_context_attributes(&attrs);
    attrs.majorVersion = 2;
    attrs.alpha = attrs.depth = attrs.stencil = attrs.antialias = 0;
    attrs.preserveDrawingBuffer = 1;
    browser_renderer *s = calloc(1, sizeof(*s));
    if (!s) return TE4_RENDERER_OUT_OF_MEMORY;
    s->context = emscripten_webgl_create_context("#canvas", &attrs);
    if (s->context <= 0 || emscripten_webgl_make_context_current(s->context) != EMSCRIPTEN_RESULT_SUCCESS) {
        destroy(s);
        return fail(error, "Could not create a WebGL 2 context");
    }
    if (!create_program(s, error)) {
        destroy(s);
        return TE4_RENDERER_BACKEND_FAILURE;
    }
    glGetIntegerv(GL_MAX_TEXTURE_SIZE, &s->max_texture);
    glGetIntegerv(GL_MAX_3D_TEXTURE_SIZE, &s->max_volume);
    glDisable(GL_DITHER);
    glGenFramebuffers(1, &s->scratch);
    glGenBuffers(1, &s->vertices);
    glGenBuffers(1, &s->indices);
    glBindBuffer(GL_ARRAY_BUFFER, s->vertices);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, s->indices);
    typedef te4_renderer_vertex_2d vertex;
    glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, sizeof(vertex), (void *)offsetof(vertex, position));
    glVertexAttribPointer(1, 4, GL_FLOAT, GL_FALSE, sizeof(vertex), (void *)offsetof(vertex, color));
    glVertexAttribPointer(2, 2, GL_FLOAT, GL_FALSE, sizeof(vertex), (void *)offsetof(vertex, uv));
    for (int i = 0; i < 3; ++i) glEnableVertexAttribArray(i);
    /* The vertex-color pipeline samples a constant white texel. */
    glGenTextures(1, &s->white);
    glBindTexture(GL_TEXTURE_2D, s->white);
    uint32_t white = UINT32_MAX;
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, 1, 1, 0, GL_RGBA, GL_UNSIGNED_BYTE, &white);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    /* Min, mag, repeat U/V/W form the 32 valid sampler keys.
     * Sampler objects avoid editing the same texture on every sprite. */
    glGenSamplers(SAMPLERS, s->samplers);
    for (unsigned i = 0; i < SAMPLERS; ++i) {
        GLuint sampler = s->samplers[i];
        glSamplerParameteri(sampler, GL_TEXTURE_MIN_FILTER, i & 1 ? GL_LINEAR : GL_NEAREST);
        glSamplerParameteri(sampler, GL_TEXTURE_MAG_FILTER, i & 2 ? GL_LINEAR : GL_NEAREST);
        glSamplerParameteri(sampler, GL_TEXTURE_WRAP_S, i & 4 ? GL_REPEAT : GL_CLAMP_TO_EDGE);
        glSamplerParameteri(sampler, GL_TEXTURE_WRAP_T, i & 8 ? GL_REPEAT : GL_CLAMP_TO_EDGE);
        glSamplerParameteri(sampler, GL_TEXTURE_WRAP_R, i & 16 ? GL_REPEAT : GL_CLAMP_TO_EDGE);
    }
    s->parallel_compile = emscripten_webgl_enable_extension(s->context, "KHR_parallel_shader_compile");
    if (!EM_ASM_INT({ return Module['shaderQuality'] | 0; })) s->warm_index = WARM_COUNT;
    if (check(error, "initialization") != TE4_RENDERER_OK) {
        destroy(s);
        return TE4_RENDERER_BACKEND_FAILURE;
    }
    *out = s;
    return TE4_RENDERER_OK;
}

static te4_renderer_status snapshot(void *state, te4_renderer_window_target_snapshot *out,
    te4_renderer_error *error)
{
    browser_renderer *s = state;
    int w, h;
    if (emscripten_webgl_get_drawing_buffer_size(s->context, &w, &h) != EMSCRIPTEN_RESULT_SUCCESS ||
        w <= 0 || h <= 0 || w > s->max_texture || h > s->max_texture)
        return fail(error, "Invalid WebGL 2 drawing buffer extent");
    if (s->window.w != w || s->window.h != h) {
        screen next = {.draw_idx = 0, .presented_idx = 1, .w = w, .h = h};
        glGenTextures(2, next.color);
        glGenFramebuffers(2, next.fbo);
        glGenRenderbuffers(1, &next.depth);
        glBindRenderbuffer(GL_RENDERBUFFER, next.depth);
        glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH_COMPONENT24, w, h);
        glDisable(GL_SCISSOR_TEST);
        glDepthMask(GL_TRUE);
        glClearColor(0, 0, 0, 1);
        glClearDepthf(1);
        for (int i = 0; i < 2; ++i) {
            glBindTexture(GL_TEXTURE_2D, next.color[i]);
            glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, w, h);
            glBindFramebuffer(GL_FRAMEBUFFER, next.fbo[i]);
            glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, next.color[i], 0);
            glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, next.depth);
            if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
                release_screen(&next);
                return fail(error, "Incomplete browser window target");
            }
            glClear(GL_COLOR_BUFFER_BIT | (i ? 0 : GL_DEPTH_BUFFER_BIT));
        }
        if (check(error, "window allocation") != TE4_RENDERER_OK) {
            release_screen(&next);
            return TE4_RENDERER_BACKEND_FAILURE;
        }
        release_screen(&s->window);
        s->window = next;
        ++s->generation;
    }
    *out = (te4_renderer_window_target_snapshot) {
        .extent = { w, h }, .generation = s->generation,
        .signature = {TE4_RENDERER_FORMAT_RGBA8_UNORM, TE4_RENDERER_TRUE,
                      TE4_RENDERER_FORMAT_DEPTH24_UNORM, 1}
    };
    return TE4_RENDERER_OK;
}

static te4_renderer_status query(void *state, te4_renderer_backend_info *out, te4_renderer_error *error)
{
    (void)state;
    memset(out, 0, sizeof(*out));
    snprintf(out->api, sizeof(out->api), "WebGL 2");
    snprintf(out->api_version, sizeof(out->api_version), "%s", glGetString(GL_VERSION));
    snprintf(out->vendor, sizeof(out->vendor), "%s", glGetString(GL_VENDOR));
    snprintf(out->device, sizeof(out->device), "%s", glGetString(GL_RENDERER));
    return check(error, "device information");
}

static te4_renderer_status begin_frame(void *state, const te4_renderer_backend_frame_desc *frame,
    te4_renderer_error *error)
{
    browser_renderer *s = state;
    if (emscripten_is_webgl_context_lost(s->context))
        return fail(error, "WebGL context lost. Reload the page to resume.");
    s->present = frame->present;
    s->serial = frame->submission_serial;
    return TE4_RENDERER_OK;
}

static te4_renderer_status noop(void *state, te4_renderer_error *error)
{
    (void)state;
    (void)error;
    return TE4_RENDERER_OK;
}

static void ensure_writable_window(browser_renderer *s, int preserve_color)
{
    if (s->window.draw_idx != s->window.presented_idx) return;
    int next_idx = 1 - s->window.presented_idx;
    if (preserve_color) {
        int w = s->window.w, h = s->window.h;
        glDisable(GL_SCISSOR_TEST);
        glBindFramebuffer(GL_READ_FRAMEBUFFER, s->window.fbo[s->window.presented_idx]);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, s->window.fbo[next_idx]);
        glBlitFramebuffer(0, 0, w, h, 0, 0, w, h, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    }
    s->window.draw_idx = next_idx;
}

/* These programs are shared across Lua clones and module reloads. Preparing
 * stages must not change bindings or wait for a compiler on the live path. */
static void submit_effect(shader_program *effect, const shader_source *source)
{
    if (effect->name || effect->failed) return;
    GLuint p = glCreateProgram();
    GLuint vertex = glCreateShader(GL_VERTEX_SHADER);
    GLuint fragment = glCreateShader(GL_FRAGMENT_SHADER);
    if (p && vertex && fragment) {
        glShaderSource(vertex, 1, &source->vertex, NULL);
        glShaderSource(fragment, 1, &source->fragment, NULL);
        glCompileShader(vertex);
        glCompileShader(fragment);
        glAttachShader(p, vertex);
        glAttachShader(p, fragment);
        glLinkProgram(p);
        effect->name = p;
    } else {
        if (p) glDeleteProgram(p);
        effect->failed = 1;
    }
    if (vertex) glDeleteShader(vertex);
    if (fragment) glDeleteShader(fragment);
}

static int finish_effect(shader_program *effect, const shader_source *source)
{
    if (effect->linked || effect->failed) return effect->linked;
    GLint ok = 0;
    glGetProgramiv(effect->name, GL_LINK_STATUS, &ok);
    if (!ok) {
        char log[TE4_RENDERER_ERROR_CAPACITY] = {0};
        glGetProgramInfoLog(effect->name, sizeof(log), NULL, log);
        fprintf(stderr, "[WEBGL] Skipping %s: %s\n", source->label, log);
        glDeleteProgram(effect->name);
        effect->name = 0;
        effect->failed = 1;
        return 0;
    }
    effect->linked = 1;
    return 1;
}

/* Queue at most one effect per presentation. Without KHR, defer synchronous
 * status queries to materialization, after the driver has had time to work. */
static void warm_effects(browser_renderer *s)
{
    if (s->warm_index >= WARM_COUNT) return;
    unsigned i = s->warm_index;
    shader_program *effect = &s->effects[i];
    if (!effect->name && !effect->failed) {
        submit_effect(effect, &shader_sources[i]);
        return;
    }
    if (s->parallel_compile && effect->name && !effect->linked) {
        GLint ready = 0;
        glGetProgramiv(effect->name, 0x91B1 /* GL_COMPLETION_STATUS_KHR */, &ready);
        if (!ready) return;
        finish_effect(effect, &shader_sources[i]);
    }
    ++s->warm_index;
}

static te4_renderer_status end_frame(void *state, te4_renderer_error *error)
{
    browser_renderer *s = state;
    if (s->present) {
        int w = s->window.w, h = s->window.h;
        glDisable(GL_SCISSOR_TEST);
        glBindFramebuffer(GL_READ_FRAMEBUFFER, s->window.fbo[s->window.draw_idx]);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
        glBlitFramebuffer(0, 0, w, h, 0, h, w, 0, GL_COLOR_BUFFER_BIT, GL_NEAREST);
        s->window.presented_idx = s->window.draw_idx;
        warm_effects(s);
    }
    if (check_hot(s, error, "frame") != TE4_RENDERER_OK) return TE4_RENDERER_BACKEND_FAILURE;
    /* WebGL retains referenced objects until submitted operations complete. */
    s->completed = s->serial;
    return TE4_RENDERER_OK;
}

static uint64_t completed(void *state)
{
    return ((browser_renderer *)state)->completed;
}

static uint32_t max_texture(void *state)
{
    return ((browser_renderer *)state)->max_texture;
}

static te4_renderer_status clear_bound(const te4_renderer_clear_desc *desc)
{
    GLbitfield mask = 0;
    if (desc->clear_color) {
        glClearColor(desc->color.r, desc->color.g, desc->color.b, desc->color.a);
        mask |= GL_COLOR_BUFFER_BIT;
    }
    if (desc->clear_depth) {
        glDepthMask(GL_TRUE);
        glClearDepthf(desc->depth);
        mask |= GL_DEPTH_BUFFER_BIT;
    }
    if (mask) {
        glDisable(GL_SCISSOR_TEST);
        glClear(mask);
    }
    return TE4_RENDERER_OK;
}

static te4_renderer_status clear(void *state, const te4_renderer_clear_desc *desc,
    te4_renderer_error *error)
{
    browser_renderer *s = state;
    (void)error;
    ensure_writable_window(s, !desc->clear_color);
    glBindFramebuffer(GL_FRAMEBUFFER, s->window.fbo[s->window.draw_idx]);
    return clear_bound(desc);
}

static te4_renderer_status begin_pass(void *state, const te4_renderer_pass_desc *pass,
    te4_renderer_error *error)
{
    browser_renderer *s = state;
    GLuint fbo;
    if (te4_renderer_handle_is_null(pass->target)) {
        ensure_writable_window(s, pass->color_load != TE4_RENDERER_CLEAR);
        fbo = s->window.fbo[s->window.draw_idx];
        s->discard_depth_on_end_pass = pass->depth_store == TE4_RENDERER_DISCARD;
    } else {
        resource *target = lookup(s, pass->target, TE4_RENDERER_RESOURCE_RENDER_TARGET);
        if (!target) return fail(error, "Unknown render target");
        fbo = target->name;
        s->discard_depth_on_end_pass = TE4_RENDERER_FALSE;
    }
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    te4_renderer_clear_desc values = {
        pass->color_load == TE4_RENDERER_CLEAR, pass->clear_color,
        pass->depth_load == TE4_RENDERER_CLEAR, pass->clear_depth
    };
    return clear_bound(&values);
}

static texture_batch *small_batch(browser_renderer *s, const te4_renderer_texture_desc *d)
{
    if (s->disable_batches || d->dimension != TE4_RENDERER_TEXTURE_2D ||
        d->format != TE4_RENDERER_FORMAT_RGBA8_UNORM ||
        d->usage != (TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
            TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC | TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST))
        return NULL;
    unsigned x, y;
    for (x = 0; x < 4 && d->width != (32u << x); ++x) {}
    for (y = 0; y < 3 && d->height != (16u << y); ++y) {}
    return x < 4 && y < 3 ? &s->small[y][x] : NULL;
}

/* One synchronous error check per allocation group. If speculative
 * storage is too much for this device, free it all and retry just the
 * requested texture. Never retry a different error or an individual OOM. */
static te4_renderer_status allocate_texture(browser_renderer *s, resource *r,
    GLenum format, te4_renderer_error *error)
{
    const te4_renderer_texture_desc *d = &r->texture;
    texture_batch *batch = small_batch(s, d);
    if (batch && batch->left) {
        r->name = batch->names[--batch->left];
        return check_hot(s, error, "texture reservation");
    }
    int volume = d->dimension == TE4_RENDERER_TEXTURE_3D;
    GLenum target = volume ? GL_TEXTURE_3D : GL_TEXTURE_2D;
    for (;;) {
        GLuint names[8] = {0};
        unsigned count = batch ? (d->height == 64 ? 4 : 8) : 1;
        glGenTextures(count, names);
        unsigned i = 0;
        for (; i < count && names[i]; ++i) {
            glBindTexture(target, names[i]);
            if (volume) glTexStorage3D(target, 1, format, d->width, d->height, d->depth);
            else glTexStorage2D(target, 1, format, d->width, d->height);
            glTexParameteri(target, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
            glTexParameteri(target, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        }
        GLenum code = glGetError();
        if (code == GL_NO_ERROR && i == count) {
            r->name = names[count - 1];
            if (batch) {
                batch->left = count - 1;
                memcpy(batch->names, names, batch->left * sizeof(*names));
            }
            return TE4_RENDERER_OK;
        }
        glDeleteTextures(count, names);
        if (code == GL_NO_ERROR) return fail(error, "WebGL texture creation failed");
        if (code != GL_OUT_OF_MEMORY || !batch)
            return check_code(error, "texture allocation", code);
        release_batches(s);
        s->disable_batches = 1;
        batch = NULL;
    }
}

static te4_renderer_status create_texture(void *state, te4_renderer_handle h,
    const te4_renderer_texture_desc *desc, te4_renderer_error *error)
{
    browser_renderer *s = state;
    int volume = desc->dimension == TE4_RENDERER_TEXTURE_3D;
    uint32_t limit = volume ? s->max_volume : s->max_texture;
    if (desc->width > limit || desc->height > limit || desc->depth > limit)
        return fail(error, "Texture larger than the WebGL device limit");
    GLenum format;
    switch (desc->format) {
    case TE4_RENDERER_FORMAT_RGBA8_UNORM: format = GL_RGBA8; break;
    case TE4_RENDERER_FORMAT_DEPTH16_UNORM: format = GL_DEPTH_COMPONENT16; break;
    case TE4_RENDERER_FORMAT_DEPTH24_UNORM: format = GL_DEPTH_COMPONENT24; break;
    case TE4_RENDERER_FORMAT_DEPTH32_FLOAT: format = GL_DEPTH_COMPONENT32F; break;
    default: return TE4_RENDERER_UNSUPPORTED;
    }
    resource *r = create_resource(s, h, TE4_RENDERER_RESOURCE_TEXTURE);
    if (!r) return TE4_RENDERER_OUT_OF_MEMORY;
    r->texture = *desc;
    if (allocate_texture(s, r, format, error) != TE4_RENDERER_OK) {
        destroy_resource(s, h, r->kind);
        return TE4_RENDERER_BACKEND_FAILURE;
    }
    return TE4_RENDERER_OK;
}

/* Renderer Core has checked the row and slice pitches, including overflow. */
static void copy_row(uint8_t *dst, const uint8_t *src, uint32_t width, te4_renderer_pixel_format fmt)
{
    if (fmt == TE4_RENDERER_PIXEL_RGBA8_UNORM) {
        memcpy(dst, src, width * 4);
        return;
    }
    for (uint32_t i = 0; i < width; ++i, dst += 4, src += 4) {
        dst[0] = src[2]; dst[1] = src[1]; dst[2] = src[0]; dst[3] = src[3];
    }
}

static te4_renderer_status upload_texture(void *state, const te4_renderer_texture_upload_desc *upload,
    te4_renderer_error *error)
{
    resource *r = lookup(state, upload->texture, TE4_RENDERER_RESOURCE_TEXTURE);
    if (!r) return fail(error, "Unknown upload texture");
    const te4_renderer_texture_region a = upload->region;
    const uint8_t *pixels = upload->pixels;
    uint8_t *buffer = NULL;
    size_t row = (size_t)a.width * 4, slice = row * a.height;
    if (upload->source_format != TE4_RENDERER_PIXEL_RGBA8_UNORM ||
        upload->row_pitch != row || (a.depth > 1 && upload->slice_pitch != slice)) {
        buffer = malloc(slice * a.depth);
        if (!buffer) return TE4_RENDERER_OUT_OF_MEMORY;
        for (uint32_t z = 0; z < a.depth; ++z)
            for (uint32_t y = 0; y < a.height; ++y)
                copy_row(buffer + z*slice + y*row, pixels + z*upload->slice_pitch + y*upload->row_pitch,
                    a.width, upload->source_format);
        pixels = buffer;
    }
    if (r->texture.dimension == TE4_RENDERER_TEXTURE_3D) {
        glBindTexture(GL_TEXTURE_3D, r->name);
        glTexSubImage3D(GL_TEXTURE_3D, 0, a.x, a.y, a.z, a.width, a.height, a.depth,
            GL_RGBA, GL_UNSIGNED_BYTE, pixels);
    } else {
        glBindTexture(GL_TEXTURE_2D, r->name);
        glTexSubImage2D(GL_TEXTURE_2D, 0, a.x, a.y, a.width, a.height, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
    }
    free(buffer);
    return check_hot(state, error, "texture upload");
}

static te4_renderer_status read_pixels(te4_renderer_texture_region a, uint8_t *pixels,
    size_t pitch, te4_renderer_pixel_format fmt, te4_renderer_error *error)
{
    size_t row = (size_t)a.width * 4;
    uint8_t *buffer = pixels;
    if (fmt != TE4_RENDERER_PIXEL_RGBA8_UNORM || pitch != row) buffer = malloc(row * a.height);
    if (!buffer) return TE4_RENDERER_OUT_OF_MEMORY;
    glReadPixels(a.x, a.y, a.width, a.height, GL_RGBA, GL_UNSIGNED_BYTE, buffer);
    te4_renderer_status status = check(error, "readback");
    if (buffer != pixels) {
        if (status == TE4_RENDERER_OK)
            for (uint32_t y = 0; y < a.height; ++y)
                copy_row(pixels + y*pitch, buffer + y*row, a.width, fmt);
        free(buffer);
    }
    return status;
}

static te4_renderer_status readback_texture(void *state, const te4_renderer_texture_readback_desc *read,
    te4_renderer_error *error)
{
    browser_renderer *s = state;
    resource *r = lookup(s, read->texture, TE4_RENDERER_RESOURCE_TEXTURE);
    if (!r) return fail(error, "Unknown readback texture");
    glBindFramebuffer(GL_READ_FRAMEBUFFER, s->scratch);
    te4_renderer_status status = TE4_RENDERER_OK;
    for (uint32_t z = 0; z < read->region.depth && status == TE4_RENDERER_OK; ++z) {
        if (r->texture.dimension == TE4_RENDERER_TEXTURE_3D)
            glFramebufferTextureLayer(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, r->name, 0, read->region.z + z);
        else
            glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, r->name, 0);
        status = read_pixels(read->region, (uint8_t *)read->pixels + z*read->slice_pitch,
            read->row_pitch, read->destination_format, error);
    }
    glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, 0, 0);
    return status;
}

static te4_renderer_status readback_window(void *state, const te4_renderer_window_readback_desc *read,
    te4_renderer_error *error)
{
    browser_renderer *s = state;
    int idx = read->source == TE4_RENDERER_WINDOW_READBACK_PRESENTED ?
        s->window.presented_idx : s->window.draw_idx;
    glBindFramebuffer(GL_READ_FRAMEBUFFER, s->window.fbo[idx]);
    return read_pixels(read->region, read->pixels, read->row_pitch, read->destination_format, error);
}

static te4_renderer_status create_render_target(void *state, te4_renderer_handle h,
    const te4_renderer_render_target_info *info, te4_renderer_error *error)
{
    resource *color = lookup(state, info->attachments.color_texture, TE4_RENDERER_RESOURCE_TEXTURE);
    resource *depth = lookup(state, info->attachments.depth_texture, TE4_RENDERER_RESOURCE_TEXTURE);
    if (!color || (info->signature.has_depth && !depth)) return fail(error, "Missing target attachments");
    resource *r = create_resource(state, h, TE4_RENDERER_RESOURCE_RENDER_TARGET);
    if (!r) return TE4_RENDERER_OUT_OF_MEMORY;
    glGenFramebuffers(1, &r->name);
    glBindFramebuffer(GL_FRAMEBUFFER, r->name);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, color->name, 0);
    if (depth) glFramebufferTexture2D(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_TEXTURE_2D, depth->name, 0);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
        destroy_resource(state, h, r->kind);
        return fail(error, "Incomplete WebGL render target");
    }
    return TE4_RENDERER_OK;
}

static int reflect_effect(shader_program *effect, const te4_renderer_shader_program_artifact *artifact)
{
    if (effect->reflected) return 1;
    effect->count = effect->components = 0;
    effect->matrix = glGetUniformLocation(effect->name, "_tome_ModelViewProjectionMatrix");
    effect->extent = glGetUniformLocation(effect->name, "_tome_RenderTargetPixelExtent");
    size_t count = te4_renderer_shader_program_artifact_symbol_count(artifact);
    for (size_t i = 0; i < count; ++i) {
        const te4_renderer_shader_symbol_info *symbol =
            te4_renderer_shader_program_artifact_symbol_at(artifact, i);
        if (!symbol || symbol->is_array || symbol->array_length != 1) return 0;
        GLint loc = glGetUniformLocation(effect->name, symbol->name);
        if (loc < 0) continue;  /* The driver can optimize away declarations. */
        unsigned size = te4_renderer_shader_value_type_is_sampler(symbol->type)
            ? 1 : te4_renderer_shader_value_component_count(symbol->type);
        if (!size || effect->count == MAX_UNIFORMS ||
            size > MAX_COMPONENTS - effect->components) return 0;
        effect->uniforms[effect->count++] = (shader_uniform){loc, symbol->type, i, effect->components};
        effect->components += size;
    }
    effect->reflected = 1;
    return 1;
}

static te4_renderer_status create_shader(void *state, te4_renderer_handle h,
    const te4_renderer_shader_program_artifact *artifact, te4_renderer_error *error)
{
    browser_renderer *s = state;
    const te4_renderer_shader_normalized_program *normalized =
        te4_renderer_shader_program_artifact_normalized_program(artifact);
    uint64_t hash = normalized ? te4_renderer_shader_normalized_program_hash(normalized) : 0;
    for (unsigned i = 0; i < EFFECT_COUNT; ++i) {
        const shader_source *source = &shader_sources[i];
        if (source->hash != hash) continue;
        shader_program *effect = &s->effects[i];
        submit_effect(effect, source);
        if (!finish_effect(effect, source) || !reflect_effect(effect, artifact)) {
            te4_renderer_error_set(error, "Game shader unavailable on this WebGL device");
            return TE4_RENDERER_UNSUPPORTED;
        }
        resource *r = create_resource(s, h, TE4_RENDERER_RESOURCE_SHADER_PROGRAM);
        if (!r) return TE4_RENDERER_OUT_OF_MEMORY;
        r->effect = effect;
        return TE4_RENDERER_OK;
    }
    te4_renderer_error_set(error, "Not in the browser's built-in shader library");
    return TE4_RENDERER_UNSUPPORTED;
}

static te4_renderer_status create_pipeline(void *state, te4_renderer_handle h,
    const te4_renderer_pipeline_key *key, te4_renderer_error *error)
{
    if (key->builtin_program == TE4_RENDERER_BUILTIN_PROGRAM_NONE) {
        if (!lookup(state, key->shader_program, TE4_RENDERER_RESOURCE_SHADER_PROGRAM))
            return fail(error, "Unknown WebGL shader program");
    } else if (key->builtin_program != TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D &&
        key->builtin_program != TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D) {
        te4_renderer_error_set(error, "Unsupported browser pipeline");
        return TE4_RENDERER_UNSUPPORTED;
    }
    resource *r = create_resource(state, h, TE4_RENDERER_RESOURCE_PIPELINE);
    if (!r) return TE4_RENDERER_OUT_OF_MEMORY;
    r->pipeline = *key;
    return TE4_RENDERER_OK;
}

static GLuint select_sampler(browser_renderer *s, const te4_renderer_sampler_key *k)
{
    return s->samplers[(k->min_filter == TE4_RENDERER_FILTER_LINEAR ? 1 : 0) |
        (k->mag_filter == TE4_RENDERER_FILTER_LINEAR ? 2 : 0) |
        (k->address_u == TE4_RENDERER_ADDRESS_REPEAT ? 4 : 0) |
        (k->address_v == TE4_RENDERER_ADDRESS_REPEAT ? 8 : 0) |
        (k->address_w == TE4_RENDERER_ADDRESS_REPEAT ? 16 : 0)];
}

/* Snapshot values, not pointers to a mutable Lua program or to command
 * storage. Core has already checked the program identity and logical units. */
static int snapshot_effect(browser_renderer *s, const te4_renderer_draw_desc *draw,
    shader_program *program, shader_values *params)
{
    memset(params, 0, offsetof(shader_values, values));
    for (uint32_t i = 0; i < draw->texture_binding_count; ++i) {
        const te4_renderer_texture_binding *binding = &draw->texture_bindings[i];
        unsigned unit = binding->logical_unit;
        resource *texture = lookup(s, binding->view.texture, TE4_RENDERER_RESOURCE_TEXTURE);
        if (unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS || !texture) return 0;
        params->targets[unit] = texture->texture.dimension == TE4_RENDERER_TEXTURE_3D
            ? GL_TEXTURE_3D : GL_TEXTURE_2D;
        params->textures[unit] = texture->name;
        params->samplers[unit] = select_sampler(s, &binding->sampler);
    }
    for (unsigned i = 0; i < program->count; ++i) {
        const shader_uniform *uniform = &program->uniforms[i];
        te4_renderer_shader_draw_value_view value;
        if (te4_renderer_shader_draw_payload_value_at(draw->shader_payload, uniform->symbol,
                &value) != TE4_RENDERER_OK || value.type != uniform->type || value.array_length != 1)
            return 0;
        float *dst = &params->values[uniform->offset];
        if (te4_renderer_shader_value_type_is_sampler(value.type))
            *dst = (float)value.logical_texture_units[0];
        else
            memcpy(dst, value.float_values, value.float_value_count * sizeof(*dst));
    }
    return 1;
}

static void apply_effect(const draw_key *key, const draw_key *previous)
{
    const shader_program *program = key->effect;
    const shader_values *params = key->params;
    const shader_values *last = previous && previous->effect == program ? previous->params : NULL;
    if (!last || memcmp(&key->state.mvp, &previous->state.mvp, sizeof(key->state.mvp)))
        glUniformMatrix4fv(program->matrix, 1, GL_FALSE, key->state.mvp.elements);
    if (program->extent >= 0 && !last)
        glUniform2f(program->extent, key->state.target_extent.width, key->state.target_extent.height);
    unsigned active = 0;
    for (unsigned unit = 0; unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++unit) {
        if (!params->targets[unit]) continue;
        if (!last || last->textures[unit] != params->textures[unit]) {
            if (active != unit) glActiveTexture(GL_TEXTURE0 + unit);
            active = unit;
            glBindTexture(params->targets[unit], params->textures[unit]);
        }
        if (!last || last->samplers[unit] != params->samplers[unit])
            glBindSampler(unit, params->samplers[unit]);
    }
    if (active) glActiveTexture(GL_TEXTURE0);
    for (unsigned i = 0; i < program->count; ++i) {
        const shader_uniform *u = &program->uniforms[i];
        const float *v = &params->values[u->offset];
        unsigned end = i + 1 == program->count ? program->components : program->uniforms[i + 1].offset;
        if (last && !memcmp(&last->values[u->offset], v, (end - u->offset) * sizeof(*v)))
            continue;
        switch (u->type) {
        case TE4_RENDERER_SHADER_VALUE_FLOAT: glUniform1f(u->location, *v); break;
        case TE4_RENDERER_SHADER_VALUE_VEC2: glUniform2fv(u->location, 1, v); break;
        case TE4_RENDERER_SHADER_VALUE_VEC3: glUniform3fv(u->location, 1, v); break;
        case TE4_RENDERER_SHADER_VALUE_VEC4: glUniform4fv(u->location, 1, v); break;
        case TE4_RENDERER_SHADER_VALUE_MAT3: glUniformMatrix3fv(u->location, 1, GL_FALSE, v); break;
        case TE4_RENDERER_SHADER_VALUE_MAT4: glUniformMatrix4fv(u->location, 1, GL_FALSE, v); break;
        case TE4_RENDERER_SHADER_VALUE_SAMPLER_2D:
        case TE4_RENDERER_SHADER_VALUE_SAMPLER_3D: glUniform1i(u->location, (GLint)*v); break;
        }
    }
}

static void apply_draw_key(browser_renderer *s, const draw_key *next, const draw_key *last)
{
    const te4_renderer_draw_state *d = &next->state;
    const te4_renderer_draw_state *prev = last ? &last->state : NULL;
    if (!prev || memcmp(&prev->viewport, &d->viewport, sizeof(d->viewport)))
        glViewport(d->viewport.x, d->viewport.y, d->viewport.width, d->viewport.height);
    if (!prev || d->min_depth != prev->min_depth || d->max_depth != prev->max_depth)
        glDepthRangef(d->min_depth, d->max_depth);
    if (!prev || d->scissor_enabled != prev->scissor_enabled) {
        if (d->scissor_enabled) glEnable(GL_SCISSOR_TEST);
        else glDisable(GL_SCISSOR_TEST);
    }
    if (d->scissor_enabled && (!prev || !prev->scissor_enabled ||
            memcmp(&prev->scissor, &d->scissor, sizeof(d->scissor))))
        glScissor(d->scissor.x, d->scissor.y, d->scissor.width, d->scissor.height);
    if (!last || last->depth != next->depth) {
        if (next->depth) {
            glEnable(GL_DEPTH_TEST);
            glDepthFunc(next->depth == TE4_RENDERER_COMPARE_ALWAYS ? GL_ALWAYS : GL_LEQUAL);
        } else glDisable(GL_DEPTH_TEST);
    }
    if (!last || last->write_depth != next->write_depth)
        glDepthMask(next->write_depth);
    if (!last || last->blend != next->blend) {
        if (next->blend == TE4_RENDERER_BLEND_REPLACE) glDisable(GL_BLEND);
        else {
            glEnable(GL_BLEND);
            switch (next->blend) {
            case TE4_RENDERER_BLEND_NORMAL: glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA); break;
            case TE4_RENDERER_BLEND_SHINY: glBlendFunc(GL_SRC_ALPHA, GL_ONE); break;
            case TE4_RENDERER_BLEND_ADDITIVE: glBlendFunc(GL_ONE, GL_ONE); break;
            case TE4_RENDERER_BLEND_MIXED: glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA); break;
            case TE4_RENDERER_BLEND_REPLACE: break;
            }
        }
    }
    GLuint program = next->effect ? next->effect->name : s->program;
    if (s->active_program != program) {
        glUseProgram(program);
        s->active_program = program;
    }
    if (next->effect) {
        apply_effect(next, last);
        return;
    }
    if (last && last->effect) {
        last = NULL;
        prev = NULL;
    }
    if (!last || last->texture != next->texture) glBindTexture(GL_TEXTURE_2D, next->texture);
    if (!last || last->sampler != next->sampler) glBindSampler(0, next->sampler);
    if (!last || memcmp(last->uv, next->uv, sizeof(next->uv)))
        glUniform4fv(s->uv, 1, next->uv);
    if (!prev || memcmp(&prev->mvp, &d->mvp, sizeof(d->mvp)))
        glUniformMatrix4fv(s->matrix, 1, GL_FALSE, d->mvp.elements);
}

static inline int draw_key_equal(const draw_key *a, const draw_key *b)
{
    if (a->effect != b->effect) return 0;
    if (a->effect && memcmp(a->params, b->params,
            offsetof(shader_values, values) + a->effect->components * sizeof(float))) return 0;
    if (a->texture != b->texture || a->sampler != b->sampler ||
        a->blend != b->blend || a->depth != b->depth ||
        a->write_depth != b->write_depth)
        return 0;
    const te4_renderer_draw_state *sa = &a->state, *sb = &b->state;
    if (sa->scissor_enabled != sb->scissor_enabled ||
        sa->min_depth != sb->min_depth || sa->max_depth != sb->max_depth ||
        memcmp(&sa->viewport, &sb->viewport, sizeof(sa->viewport)) != 0 ||
        (sa->scissor_enabled && memcmp(&sa->scissor, &sb->scissor, sizeof(sa->scissor)) != 0) ||
        memcmp(a->uv, b->uv, sizeof(a->uv)) != 0 ||
        memcmp(&sa->mvp, &sb->mvp, sizeof(sa->mvp)) != 0)
        return 0;
    return 1;
}

static void submit_geometry(browser_renderer *s, const te4_renderer_vertex_2d *vertices,
    size_t vertex_count, const void *indices, size_t index_count, GLenum index_type,
    size_t index_stride, const stream_draw *draws, uint32_t count)
{
    glBufferData(GL_ARRAY_BUFFER, vertex_count * sizeof(*vertices), vertices, GL_STREAM_DRAW);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER, index_count * index_stride, indices, GL_STREAM_DRAW);
    size_t offset = 0;
    const draw_key *last = NULL;
    for (uint32_t i = 0; i < count; ++i) {
        apply_draw_key(s, &draws[i].key, last);
        glDrawElements(GL_TRIANGLES, draws[i].count, index_type, (const void *)offset);
        offset += draws[i].count * index_stride;
        last = &draws[i].key;
    }
}

static void flush_geometry(browser_renderer *s)
{
    geometry_stream *g = &s->stream;
    if (!g->draws) return;
    submit_geometry(s, g->vertex, g->vertices, g->index, g->indices,
        GL_UNSIGNED_SHORT, sizeof(*g->index), g->draw, g->draws);
    g->vertices = g->indices = g->draws = 0;
}

static te4_renderer_status end_pass(void *state, te4_renderer_error *error)
{
    browser_renderer *s = state;
    (void)error;
    flush_geometry(s);
    if (s->discard_depth_on_end_pass) {
        static const GLenum depth_att = GL_DEPTH_ATTACHMENT;
        glInvalidateFramebuffer(GL_FRAMEBUFFER, 1, &depth_att);
        s->discard_depth_on_end_pass = TE4_RENDERER_FALSE;
    }
    return TE4_RENDERER_OK;
}

static te4_renderer_status draw_indexed(void *state, const te4_renderer_draw_desc *draw,
    te4_renderer_error *error)
{
    browser_renderer *s = state;
    resource *r = lookup(s, draw->pipeline, TE4_RENDERER_RESOURCE_PIPELINE);
    if (!r) return fail(error, "Unknown WebGL pipeline");
    const te4_renderer_pipeline_key *p = &r->pipeline;
    draw_key key = {
        .state = draw->state, .blend = p->blend_mode,
        .depth = p->effective_depth_test ? p->effective_depth_compare : 0,
        .write_depth = p->effective_depth_write, .texture = s->white,
        .sampler = s->samplers[0], .uv = {1, 1, 0, 0}
    };
    if (p->builtin_program == TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D) {
        const te4_renderer_texture_binding *b = &draw->texture_bindings[0];
        resource *tex = lookup(s, b->view.texture, TE4_RENDERER_RESOURCE_TEXTURE);
        if (!tex || tex->texture.dimension != TE4_RENDERER_TEXTURE_2D)
            return fail(error, "Missing WebGL 2D texture");
        key.texture = tex->name;
        key.sampler = select_sampler(s, &b->sampler);
        memcpy(key.uv, b->view.uv_scale, 2 * sizeof(float));
        memcpy(key.uv + 2, b->view.uv_bias, 2 * sizeof(float));
    }
    geometry_stream *g = &s->stream;
    if (g->draws == STREAM_DRAWS || draw->vertex_count > STREAM_VERTICES - g->vertices ||
        draw->index_count > STREAM_INDICES - g->indices)
        flush_geometry(s);

    if (p->builtin_program == TE4_RENDERER_BUILTIN_PROGRAM_NONE) {
        resource *shader = lookup(s, p->shader_program, TE4_RENDERER_RESOURCE_SHADER_PROGRAM);
        key.params = &g->params[g->draws];
        if (!shader || !snapshot_effect(s, draw, shader->effect, key.params))
            return fail(error, "Invalid WebGL shader draw");
        key.effect = shader->effect;
    }

    /* Do not split a single large draw. Widen indices: WebGL 2 reserves
     * 0xffff for primitive restart in an UNSIGNED_SHORT index buffer. */
    if (draw->vertex_count > STREAM_VERTICES || draw->index_count > STREAM_INDICES) {
        if (draw->index_count > INT_MAX / sizeof(uint32_t))
            return fail(error, "WebGL index buffer exceeds the addressable size");
        uint32_t *indices = malloc(draw->index_count * sizeof(*indices));
        if (!indices) return TE4_RENDERER_OUT_OF_MEMORY;
        for (uint32_t i = 0; i < draw->index_count; ++i) indices[i] = draw->indices[i];
        stream_draw item = {key, draw->index_count};
        submit_geometry(s, draw->vertices, draw->vertex_count, indices, draw->index_count,
            GL_UNSIGNED_INT, sizeof(*indices), &item, 1);
        free(indices);
        return TE4_RENDERER_OK;
    }

    memcpy(g->vertex + g->vertices, draw->vertices, draw->vertex_count * sizeof(*draw->vertices));
    for (uint32_t i = 0; i < draw->index_count; ++i)
        g->index[g->indices + i] = (uint16_t)(g->vertices + draw->indices[i]);
    g->vertices += draw->vertex_count;
    g->indices += draw->index_count;

    /* Adjacent triangles with exactly the same state can share a draw.
     * No sorting: alpha compositing and depth still see the original order. */
    stream_draw *prev = g->draws ? &g->draw[g->draws - 1] : NULL;
    if (prev && prev->count % 3 == 0 && draw_key_equal(&prev->key, &key))
        prev->count += draw->index_count;
    else
        g->draw[g->draws++] = (stream_draw){key, draw->index_count};
    return TE4_RENDERER_OK;
}

te4_renderer_backend_desc te4_renderer_webgl2_backend_desc(void *native_window)
{
    static const te4_renderer_backend_vtable backend = {
        .abi_version = TE4_RENDERER_BACKEND_ABI_VERSION, .name = "webgl2",
        .create = create, .destroy = destroy, .window_target_snapshot = snapshot,
        .query_info = query, .begin_frame = begin_frame, .abort_frame = noop,
        .clear = clear, .create_texture = create_texture, .upload_texture = upload_texture,
        .readback_texture = readback_texture, .readback_window = readback_window,
        .create_render_target = create_render_target, .create_shader_program = create_shader,
        .create_pipeline = create_pipeline, .destroy_resource = destroy_resource,
        .draw_indexed = draw_indexed, .begin_pass = begin_pass, .end_pass = end_pass,
        .end_frame = end_frame, .completed_serial = completed, .get_max_texture_size = max_texture
    };
    return (te4_renderer_backend_desc){ &backend, native_window };
}
