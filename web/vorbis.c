#include <emscripten/emscripten.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vorbis/vorbisfile.h>

#ifndef TE4_MUSIC_ONLY
/* effects.js copies each contiguous channel to Web Audio and frees this
 * block immediately. All pointers stay inside the synchronous call. */
typedef struct {
    uint32_t rate, channels, frames;
    float samples[];
} decoded_effect;

EMSCRIPTEN_KEEPALIVE
decoded_effect *te4_decode_effect(void *data, size_t size)
{
    if (!data || !size || size > 256 * 1024) return NULL;
    FILE *file = fmemopen(data, size, "rb");
    if (!file) return NULL;
    OggVorbis_File stream;
    if (ov_open(file, &stream, NULL, 0) != 0) {
        fclose(file);
        return NULL;
    }

    decoded_effect *out = NULL;
    vorbis_info *info = ov_info(&stream, 0);
    ogg_int64_t count = ov_pcm_total(&stream, -1);
    /* The desert and rift effects use 96 kHz, and forest wind runs almost
     * 20 seconds. Bound the output independently to 8 MiB per effect. */
    if (!info || ov_streams(&stream) != 1 || info->channels < 1 || info->channels > 2 ||
        info->rate < 8000 || info->rate > 96000 || count <= 0 || count > info->rate * 20 ||
        count > 1024 * 1024)
        goto done;

    const int frames = (int)count;
    const int channels = info->channels;
    out = malloc(sizeof(*out) + channels * frames * sizeof(float));
    if (!out) goto done;
    out->rate = info->rate;
    out->channels = channels;
    out->frames = frames;
    for (int offset = 0; offset < frames;) {
        float **pcm;
        long n = ov_read_float(&stream, &pcm, frames - offset, NULL);
        if (n <= 0 || n > frames - offset) {
            free(out);
            out = NULL;
            break;
        }
        for (int c = 0; c < channels; ++c)
            memcpy(out->samples + c * frames + offset, pcm[c], n * sizeof(float));
        offset += n;
    }
done:
    ov_clear(&stream);
    return out;
}

#endif

/* Optional, user-provided background music. Consume a ZIP entry as a stream:
 * neither the complete track nor its decoded PCM needs to fit in memory.
 * A pull returns 0 for more input, 1 for a PCM chunk, -1 for a clean end
 * of stream and -2 for an invalid or unsupported bitstream. */
enum { MUSIC_FRAMES = 16384 };
typedef struct {
    /* Shared with music-stream.js while copying the current PCM chunk. */
    uint32_t rate, channels, frames;
    float samples[2][MUSIC_FRAMES];
    ogg_sync_state sync;
    ogg_stream_state stream;
    vorbis_info info;
    vorbis_comment comment;
    vorbis_dsp_state dsp;
    vorbis_block block;
    int stream_open, dsp_open, block_open, headers, eos, delivered;
} music_stream;

EMSCRIPTEN_KEEPALIVE
music_stream *te4_music_open(void)
{
    music_stream *s = calloc(1, sizeof(*s));
    if (!s) return NULL;
    if (ogg_sync_init(&s->sync)) { free(s); return NULL; }
    vorbis_info_init(&s->info);
    vorbis_comment_init(&s->comment);
    return s;
}

EMSCRIPTEN_KEEPALIVE
void te4_music_close(music_stream *s)
{
    if (!s) return;
    if (s->block_open) vorbis_block_clear(&s->block);
    if (s->dsp_open) vorbis_dsp_clear(&s->dsp);
    vorbis_comment_clear(&s->comment);
    vorbis_info_clear(&s->info);
    if (s->stream_open) ogg_stream_clear(&s->stream);
    ogg_sync_clear(&s->sync);
    free(s);
}

EMSCRIPTEN_KEEPALIVE
int te4_music_feed(music_stream *s, const void *bytes, size_t length)
{
    if (!s || !bytes || !length || length > 32768 || s->eos) return 0;
    char *buffer = ogg_sync_buffer(&s->sync, (long)length);
    if (!buffer) return 0;
    memcpy(buffer, bytes, length);
    return ogg_sync_wrote(&s->sync, (long)length) == 0;
}

static int music_packet(music_stream *s, ogg_packet *packet)
{
    if (s->headers < 3) {
        if (vorbis_synthesis_headerin(&s->info, &s->comment, packet)) return 0;
        if (++s->headers < 3) return 1;
        if (s->info.channels < 1 || s->info.channels > 2 ||
            s->info.rate < 8000 || s->info.rate > 96000) return 0;
        s->rate = (uint32_t)s->info.rate;
        s->channels = (uint32_t)s->info.channels;
        if (vorbis_synthesis_init(&s->dsp, &s->info)) return 0;
        s->dsp_open = 1;
        if (vorbis_block_init(&s->dsp, &s->block)) return 0;
        s->block_open = 1;
        return 1;
    }
    return vorbis_synthesis(&s->block, packet) == 0 &&
           vorbis_synthesis_blockin(&s->dsp, &s->block) == 0;
}

EMSCRIPTEN_KEEPALIVE
int te4_music_pull(music_stream *s)
{
    if (!s) return -2;
    if (s->delivered) s->frames = s->delivered = 0;
    for (;;) {
        if (s->dsp_open) {
            float **pcm;
            int count = vorbis_synthesis_pcmout(&s->dsp, &pcm);
            if (count < 0) return -2;
            if (count) {
                int space = MUSIC_FRAMES - (int)s->frames;
                if (count > space) count = space;
                for (uint32_t c = 0; c < s->channels; ++c)
                    memcpy(s->samples[c] + s->frames, pcm[c], count * sizeof(float));
                if (vorbis_synthesis_read(&s->dsp, count)) return -2;
                s->frames += count;
                if (s->frames == MUSIC_FRAMES) break;
                continue;
            }
        }
        if (s->stream_open) {
            ogg_packet packet;
            int status = ogg_stream_packetout(&s->stream, &packet);
            if (status < 0) return -2;
            if (status) {
                if (!music_packet(s, &packet)) return -2;
                continue;
            }
            if (s->eos) {
                if (!s->dsp_open) return -2;
                if (s->frames) break;
                return -1;
            }
            /* Bound unfinished packets, including malformed comment headers. */
            if (s->stream.body_fill - s->stream.body_returned > 4 * 1024 * 1024) return -2;
        }
        ogg_page page;
        int status = ogg_sync_pageout(&s->sync, &page);
        if (status <= 0) return status < 0 ? -2 : 0;
        if (!s->stream_open) {
            if (!ogg_page_bos(&page) || ogg_stream_init(&s->stream, ogg_page_serialno(&page))) return -2;
            s->stream_open = 1;
        }
        if (ogg_stream_pagein(&s->stream, &page)) return -2;
        s->eos = ogg_page_eos(&page);
    }
    s->delivered = 1;
    return 1;
}
