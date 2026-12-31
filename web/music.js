'use strict';

// Read only the requested entry from an imported local ZIP. The bundled
// Vorbis decoder handles both Safari without Ogg and other Web Audio clients.
class MusicTrack {
  constructor(context, output, file, entry, hidden) {
    this.context = context;
    this.hidden = hidden;
    this.output = output;
    this.file = file;
    this.entry = entry;
    this.sources = new Set();
    this.until = 0;
    this.stopped = false;
  }

  stop() {
    this.stopped = true;
    this.reader?.cancel().catch(() => {});
    this.wake?.();
    for (const source of this.sources) source.stop();
    this.sources.clear();
  }

  wait(ms) {
    return new Promise(resolve => {
      let timer;
      this.wake = () => {
        clearTimeout(timer);
        this.wake = null;
        resolve();
      };
      // Suspended tracks wake on visibility, audio state or stop only.
      if (ms !== undefined) timer = setTimeout(this.wake, ms);
    });
  }

  schedule(ptr) {
    const heap = Module.HEAPU8.buffer;
    const [rate, channels, frames] = new Uint32Array(heap, ptr, 3);
    const buffer = this.context.createBuffer(channels, frames, rate);
    for (let c = 0; c < channels; ++c) {
      buffer.getChannelData(c).set(new Float32Array(heap, ptr + 12 + c * 16384 * 4, frames));
    }
    const source = this.context.createBufferSource();
    source.buffer = buffer;
    source.connect(this.output);
    source.onended = () => this.sources.delete(source);
    this.until = Math.max(this.until, this.context.currentTime + .015);
    source.start(this.until);
    this.sources.add(source);
    this.until += buffer.duration;
    return buffer.duration;
  }

  async play() {
    const {start, packed, length, method} = this.entry;
    while (!this.stopped) {
      let stream = this.file.slice(start, start + packed).stream();
      if (method === 8) stream = stream.pipeThrough(new DecompressionStream('deflate-raw'));
      const reader = this.reader = stream.getReader();
      const ptr = Module._te4_music_open();
      try {
        if (!ptr) throw new Error('音乐解码器启动失败');
        let bytes, pos = 0, received = 0, duration = 0;
        while (!this.stopped) {
          if (this.hidden || this.context.state !== 'running') {
            await this.wait();
            continue;
          }
          const ahead = this.until - this.context.currentTime;
          if (ahead > 1.2) {
            await this.wait((ahead - .7) * 1000);
            continue;
          }
          const result = Module._te4_music_pull(ptr);
          if (result === 1) {
            duration += this.schedule(ptr);
          } else if (result === 0) {
            if (!bytes || pos === bytes.length) {
              const part = await reader.read();
              if (this.stopped) return;
              if (part.done || (received += part.value.length) > length) throw new Error('曲目数据不完整');
              bytes = part.value;
              pos = 0;
              if (this.hidden || this.context.state !== 'running') continue;
            }
            const chunk = bytes.subarray(pos, pos + 32768);
            if (!Module.ccall('te4_music_feed', 'number', ['number','array','number'],
              [ptr, chunk, chunk.length])) throw new Error('无法读取曲目');
            pos += chunk.length;
          } else if (result === -1 && duration >= .1) {
            break;
          } else {
            throw new Error('无法解码这首 Ogg Vorbis 曲目');
          }
        }
      } finally {
        if (ptr) Module._te4_music_close(ptr);
        this.reader = null;
        await reader.cancel().catch(() => {});
      }
    }
  }
}

// Tracks belong to a scene, not to a save or the effect cache. Keep a
// continuing track when just the weather layer changes.
class LocalMusic {
  constructor(change) {
    this.change = change;
    this.hidden = document.hidden;
    this.wanted = new Set();
    this.playing = new Map();
    this.enabled = false;
    this.error = '';
  }

  select(names) {
    if (!this.archive) return;
    const wanted = new Set(names.filter(name => this.archive.tracks.has(name)));
    if (wanted.size === this.wanted.size && [...wanted].every(name => this.wanted.has(name))) return;
    this.wanted = wanted;
    this.error = '';
    this.update();
  }

  update() {
    for (const [name, track] of this.playing) {
      if (!this.enabled || !this.wanted.has(name)) {
        track.stop();
        this.playing.delete(name);
      }
    }
    if (this.enabled) for (const name of this.wanted) {
      if (this.playing.has(name) || this.playing.size >= 4) continue;
      const track = new MusicTrack(this.context, this.output, this.archive.file, this.archive.tracks.get(name), this.hidden);
      this.playing.set(name, track);
      track.play().catch(error => {
        if (track.stopped) return;
        track.stop();
        this.playing.delete(name);
        console.warn('Music unavailable', name, error);
        this.error = '音乐播放失败，请检查本地音乐包';
        this.change();
      });
    }
    this.change();
  }

  async enable() {
    if (!this.archive) return;
    if (!this.context) {
      this.context = new AudioContext({latencyHint:'playback'});
      this.context.onstatechange = () => {
        for (const track of this.playing.values()) track.wake?.();
      };
      this.output = this.context.createGain();
      this.output.gain.value = .25;
      this.output.connect(this.context.destination);
    }
    this.enabled = true;
    this.error = '';
    this.change();
    await this.context.resume();
    if (this.enabled) this.update();
  }

  disable() {
    this.enabled = false;
    this.error = '';
    this.update();
    this.visibility();
  }

  visibility(hidden = document.hidden) {
    const changed = this.hidden !== hidden;
    this.hidden = hidden;
    if (!this.context) return;
    if (changed) for (const track of this.playing.values()) {
      track.hidden = hidden;
      track.wake?.();
    }
    if (!this.enabled || hidden) this.context.suspend().catch(() => {});
    else if (changed || this.context.state !== 'running') this.context.resume().catch(() => {});
  }

  close() {
    this.disable();
    this.context?.close().catch(() => {});
    this.context = this.archive = null;
  }
}
