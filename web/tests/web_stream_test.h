/* Web-only fixtures use the same renderer commands as the engine. */
static int check_browser_textures(te4_renderer_context *ctx)
{
    enum { COUNT = 15 };
    te4_renderer_handle textures[COUNT] = {0};
    te4_renderer_error error = {0};
    te4_renderer_texture_desc d = {
        TE4_RENDERER_TEXTURE_2D, 0, 0, 1, TE4_RENDERER_FORMAT_RGBA8_UNORM,
        TE4_RENDERER_TEXTURE_USAGE_SAMPLED | TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC |
            TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST
    };
    int failed = 1;
    puts("renderer WebGL2 small textures: begin");
    for (unsigned i = 0; i < COUNT; ++i) {
        /* Exhaust two different batches and finish with an odd size. */
        d.width = i < 9 ? 256 : i < 14 ? 128 : 63;
        d.height = i < 9 ? 32 : 64;
        if (te4_renderer_context_create_texture(ctx, &d, "UI", &textures[i], &error)
                != TE4_RENDERER_OK) goto done;
        uint8_t pixel[4] = {i, 200 - i, 255, 255};
        te4_renderer_texture_upload_desc up = {
            textures[i], {d.width - 1, d.height - 1, 0, 1, 1, 1},
            TE4_RENDERER_PIXEL_RGBA8_UNORM, 4, 4, pixel, sizeof(pixel)
        };
        if (te4_renderer_context_upload_texture(ctx, &up, &error) != TE4_RENDERER_OK) goto done;
    }
    /* Keep every handle live through the last upload. An aliased slot or
     * an uncleared neighbor must be visible in the two-pixel readback. */
    for (unsigned i = 0; i < COUNT; ++i) {
        uint8_t pixels[8], expected[] = {0, 0, 0, 0, i, 200 - i, 255, 255};
        te4_renderer_texture_readback_desc rb = {
            textures[i], {i < 9 ? 254 : i < 14 ? 126 : 61, i < 9 ? 31 : 63, 0, 2, 1, 1},
            TE4_RENDERER_PIXEL_RGBA8_UNORM, 8, 8, pixels, sizeof(pixels)
        };
        if (te4_renderer_context_readback_texture(ctx, &rb, &error) != TE4_RENDERER_OK ||
            memcmp(pixels, expected, sizeof(pixels))) goto done;
    }
    failed = 0;
    puts("renderer WebGL2 small textures: ok");
done:
    if (failed) fprintf(stderr, "WEBGL2_TEST FAIL: small textures %s\n", error.message);
    for (unsigned i = 0; i < COUNT; ++i)
        if (!te4_renderer_handle_is_null(textures[i]))
            te4_renderer_context_destroy_texture(ctx, textures[i], NULL);
    return failed;
}

/* Include a legal draw using vertex 65535. */
static int check_browser_stream(te4_renderer_context *ctx,
    const te4_renderer_target_signature *sig, uint8_t *buf, uint64_t sequence)
{
    te4_renderer_frame_desc frame = {sequence, TE4_RENDERER_FALSE};
    te4_renderer_clear_desc clear = {TE4_RENDERER_TRUE, {0,0,0,1}, TE4_RENDERER_FALSE, 1.0f};
    te4_renderer_error error = {0};
    te4_renderer_handle pipeline = {0};
    te4_renderer_triangle_quad quad;
    te4_renderer_draw_desc draw = {0};
    if (check_browser_textures(ctx)) return 1;
    te4_renderer_vertex_2d *large = calloc(65536u, sizeof(*large));
    uint16_t indices[] = {65532,65533,65534,65532,65534,65535};
    int failed = 1;
    if (!large) return 1;
    if (make_pipeline(ctx, sig, TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
            TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
            &pipeline, &error) != TE4_RENDERER_OK ||
        te4_renderer_context_begin_frame(ctx, &frame, &error) != TE4_RENDERER_OK ||
        te4_renderer_context_clear(ctx, &clear, &error) != TE4_RENDERER_OK) goto done;
    draw.pipeline = pipeline;
    draw.vertices = quad.vertices;
    draw.indices = quad.indices;
    draw.vertex_count = 4;
    draw.index_count = 6;
    te4_renderer_draw_state_2d(TEST_W, TEST_H, &draw.state);

    /* Exactly one geometry buffer, then one overlapping quad in the next. */
    for (unsigned i = 0; i < 4097; ++i) {
        fill_quad(&quad, i % 64, i / 64 % 64, 1, 1, 0, i != 4096, i == 4096, 0, 1, 0, 0, 1, 1);
        if (te4_renderer_context_draw_indexed(ctx, &draw, &error) != TE4_RENDERER_OK) goto done;
    }
    fill_quad(&quad, 8, 8, 16, 16, 0, 0, 0, 1, 1, 0, 0, 1, 1);
    memcpy(large + 65532, quad.vertices, sizeof(quad.vertices));
    draw.vertices = large;
    draw.vertex_count = 65536;
    draw.indices = indices;
    if (te4_renderer_context_draw_indexed(ctx, &draw, &error) != TE4_RENDERER_OK) goto done;

    /* Change the clipping rectangle on every quad so the draw table fills
     * before the geometry buffer. Check the post-flush state and ordering. */
    draw.vertices = quad.vertices;
    draw.vertex_count = 4;
    draw.indices = quad.indices;
    draw.state.scissor_enabled = TE4_RENDERER_TRUE;
    draw.state.scissor = (te4_renderer_rect_2d){60, 60, 1, 1};
    for (unsigned i = 0; i < 1025; ++i) {
        draw.state.scissor.x = 60 + i % 2;
        fill_quad(&quad, 0, 0, 64, 64, 0, 1, 1, i == 1024, 1, 0, 0, 1, 1);
        if (te4_renderer_context_draw_indexed(ctx, &draw, &error) != TE4_RENDERER_OK) goto done;
    }
    if (te4_renderer_context_end_frame(ctx, &error) != TE4_RENDERER_OK ||
        readback_window(ctx, TE4_RENDERER_WINDOW_READBACK_CURRENT, buf, TEST_W * TEST_H * 4, TEST_W, TEST_H))
        goto done;
    if (check_pixel("geometry rollover", buf, TEST_W, 0, 0, 0,255,0,255,0) ||
        check_pixel("large triangle B", buf, TEST_W, 9,21, 0,0,255,255,0) ||
        check_pixel("draw rollover", buf, TEST_W, 60,60, 255,255,255,255,0) ||
        check_pixel("before rollover", buf, TEST_W, 61,60, 255,255,0,255,0) ||
        check_pixel("untouched", buf, TEST_W, 63,63, 255,0,0,255,0)) goto done;
    failed = 0;
    puts("renderer WebGL2 geometry rollover and max index: ok");
done:
    if (failed) fprintf(stderr, "WEBGL2_TEST FAIL: stream rollover %s\n", error.message);
    if (!te4_renderer_handle_is_null(pipeline))
        te4_renderer_context_destroy_pipeline(ctx, pipeline, NULL);
    free(large);
    return failed;
}
