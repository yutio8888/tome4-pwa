'use strict';

// Shared by the dedicated decoder and the Web Audio fallback. Only a slice
// of the selected ZIP entry is ever visible to the decoder. Keep the reader
// and the Wasm state across pauses; stop cancels both backpressure and I/O.
class MusicStream {
  constructor(file, {method, length}, paused) {
    this.file = file;
    this.method = method;
    this.length = length;
    this.paused = paused;
    this.stopped = false;
  }

  stop() {
    this.stopped = true;
    this.reader?.cancel().catch(() => {});
    this.wake?.();
  }

  pause(paused) {
    this.paused = paused;
    this.wake?.();
  }

  wait(ms) {
    return new Promise(resolve => {
      let timer;
      this.wake = () => {
        clearTimeout(timer);
        this.wake = null;
        resolve();
      };
      // A paused stream or a full worker queue needs no timer.
      if (ms !== undefined) timer = setTimeout(this.wake, ms);
    });
  }

  async play(decoder) {
    while (!this.stopped) {
      let stream = this.file.stream();
      if (this.method === 8) stream = stream.pipeThrough(new DecompressionStream('deflate-raw'));
      const reader = this.reader = stream.getReader();
      const ptr = decoder._te4_music_open();
      try {
        if (!ptr) throw new Error('音乐解码器启动失败');
        let bytes, pos = 0, received = 0, duration = 0;
        while (!this.stopped) {
          if (this.paused) {
            await this.wait();
            continue;
          }
          const delay = this.delay();
          if (delay !== null) {
            await this.wait(delay);
            continue;
          }
          const result = decoder._te4_music_pull(ptr);
          if (result === 1) {
            // Views are valid only until the next decoder call or memory growth.
            const heap = decoder.HEAPU8.buffer;
            const [rate, channels, frames] = new Uint32Array(heap, ptr, 3);
            const pcm = [];
            for (let c = 0; c < channels; ++c) {
              pcm.push(new Float32Array(heap, ptr + 12 + c * 16384 * 4, frames));
            }
            this.schedule(rate, pcm);
            duration += frames / rate;
          } else if (result === 0) {
            if (!bytes || pos === bytes.length) {
              const part = await reader.read();
              if (this.stopped) return;
              if (part.done || (received += part.value.length) > this.length) throw new Error('曲目数据不完整');
              bytes = part.value;
              pos = 0;
              if (this.paused) continue;
            }
            const chunk = bytes.subarray(pos, pos + 32768);
            if (!decoder.ccall('te4_music_feed', 'number', ['number','array','number'],
              [ptr, chunk, chunk.length])) throw new Error('无法读取曲目');
            pos += chunk.length;
          } else if (result === -1 && duration >= .1) {
            break;
          } else {
            throw new Error('无法解码这首 Ogg Vorbis 曲目');
          }
        }
      } finally {
        if (ptr) decoder._te4_music_close(ptr);
        this.reader = null;
        await reader.cancel().catch(() => {});
      }
    }
  }
}
