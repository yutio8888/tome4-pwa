'use strict';

// Compatibility path for insecure HTTP, blocked workers and older WebKit.
// Decode in short slices, but schedule well beyond the next busy game turn.
class MusicTrack extends MusicStream {
  constructor(context, output, file, entry, paused) {
    super(file, entry, paused);
    this.context = context;
    this.output = output;
    this.sources = new Set();
    this.until = 0;
    this.sliceStart = performance.now();
  }

  stop() {
    super.stop();
    for (const source of this.sources) source.stop();
    this.sources.clear();
  }

  delay() {
    const ahead = this.until - this.context.currentTime;
    // ~2 MiB per 44.1 kHz stereo layer + at most one chunk.
    if (ahead >= 6) return (ahead - 4) * 1000;
    if (ahead > .5 && performance.now() - this.sliceStart >= 4) return 0;
    return null;
  }

  async wait(ms) {
    await super.wait(ms);
    this.sliceStart = performance.now();
  }

  schedule(rate, pcm) {
    const buffer = this.context.createBuffer(pcm.length, pcm[0].length, rate);
    pcm.forEach((channel, c) => buffer.getChannelData(c).set(channel));
    const source = this.context.createBufferSource();
    source.buffer = buffer;
    source.connect(this.output);
    source.onended = () => this.sources.delete(source);
    const now = this.context.currentTime;
    if (this.until <= now) this.until = now + .025;
    source.start(this.until);
    this.sources.add(source);
    this.until += buffer.duration;
  }
}

class ThreadedMusicTrack {
  constructor(worker, id, context, output, file, entry, paused, onFailure) {
    this.worker = worker;
    this.id = id;
    this.paused = paused;
    this.stopped = false;
    this.node = new AudioWorkletNode(context, 'tome-music', {
      numberOfInputs:0, numberOfOutputs:1, outputChannelCount:[2]
    });
    try {
      const {port1, port2} = new MessageChannel();
      this.node.port.postMessage(port1, [port1]);
      worker.postMessage({type:'start', id, paused, file, entry, rate:context.sampleRate, port:port2}, [port2]);
      this.node.connect(output);
      this.node.onprocessorerror = onFailure;
    } catch (error) {
      // A browser may expose both APIs but reject a transferred port.
      // This node isn't in the scene yet, so fallback cannot stop it.
      this.node.port.postMessage(null);
      this.node.disconnect();
      throw error;
    }
  }

  pause(paused) {
    if (this.paused === paused) return;
    this.paused = paused;
    this.worker.postMessage({type:'pause', id:this.id, paused});
  }

  stop() {
    this.stopped = true;
    this.node.onprocessorerror = null;
    this.node.port.postMessage(null);
    this.node.disconnect();
    this.worker.postMessage({type:'stop', id:this.id});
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
    this.serial = 0;
  }

  async prepare(context) {
    if (!context.audioWorklet || !globalThis.AudioWorkletNode || !globalThis.Worker) return;
    const script = name => Module.musicScript ? Module.musicScript(name) : name + '.js';
    let worker, timer;
    try {
      worker = new Worker(script('music-worker'), {name:'ToME music'});
      const ready = new Promise((resolve, reject) => {
        worker.onmessage = ({data}) => { if (data.type === 'ready') resolve(); };
        worker.onerror = event => { event.preventDefault(); reject(Error(event.message)); };
      });
      const timeout = new Promise((_, reject) => {
        timer = setTimeout(() => reject(Error('Music worker timed out')), 10000);
      });
      await Promise.race([
        Promise.all([ready, context.audioWorklet.addModule(script('music-worklet'))]), timeout
      ]);
      if (context !== this.context) return;
      worker.onmessage = ({data}) => {
        for (const [name, track] of this.playing) {
          if (track.id === data.id) this.failed(name, track, Error(data.reason));
        }
      };
      worker.onerror = event => {
        event.preventDefault();
        this.fallback(worker, Error(event.message));
      };
      this.worker = worker;
    } catch (error) {
      console.warn('Using buffered music playback', error);
    } finally {
      clearTimeout(timer);
      if (worker !== this.worker) worker?.terminate();
    }
  }

  fallback(worker, error) {
    if (this.worker !== worker) return;
    console.warn('Switching to buffered music playback', error);
    for (const track of this.playing.values()) track.stop();
    this.playing.clear();
    worker.terminate();
    this.worker = null;
    this.update();
  }

  failed(name, track, error) {
    if (track.stopped) return;
    track.stop();
    this.playing.delete(name);
    console.warn('Music unavailable', name, error);
    this.error = '音乐播放失败，请检查本地音乐包';
    this.change();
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
    if (this.enabled && !this.starting) for (const name of this.wanted) {
      if (this.playing.has(name) || this.playing.size >= 4) continue;
      const entry = this.archive.tracks.get(name);
      const file = this.archive.file.slice(entry.start, entry.start + entry.packed);
      const paused = this.hidden || this.context.state !== 'running';
      const worker = this.worker;
      if (worker) {
        try {
          const track = new ThreadedMusicTrack(worker, ++this.serial, this.context, this.output,
            file, entry, paused, error => this.fallback(worker, error));
          this.playing.set(name, track);
        } catch (error) {
          return this.fallback(worker, error);
        }
      } else {
        const track = new MusicTrack(this.context, this.output, file, entry, paused);
        this.playing.set(name, track);
        track.play(Module).catch(error => this.failed(name, track, error));
      }
    }
    this.change();
  }

  syncPlayback() {
    const paused = this.hidden || this.context.state !== 'running';
    for (const track of this.playing.values()) track.pause(paused);
  }

  async enable() {
    if (!this.archive) return;
    if (!this.context) {
      const context = this.context = new AudioContext({latencyHint:'playback'});
      context.onstatechange = () => this.syncPlayback();
      this.output = context.createGain();
      this.output.gain.value = .25;
      this.output.connect(context.destination);
      this.starting = this.prepare(context);
    }
    this.enabled = true;
    this.error = '';
    this.change();
    const context = this.context;
    await Promise.all([context.resume(), this.starting]);
    if (context !== this.context) return;
    this.starting = null;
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
    if (changed) this.syncPlayback();
    if (!this.enabled || hidden) this.context.suspend().catch(() => {});
    else if (changed || this.context.state !== 'running') this.context.resume().catch(() => {});
  }

  close() {
    this.disable();
    this.worker?.terminate();
    this.worker = null;
    if (this.context) {
      this.context.onstatechange = null;
      this.context.close().catch(() => {});
    }
    this.context = this.archive = null;
  }
}
