// Linked after music-stream.js into the decoder worker, with its own small
// Wasm heap. The game sends control messages only. Audio and acknowledgements
// go directly between here and the rendering thread, even during a long turn.
class WorkerMusicStream extends MusicStream {
  constructor({file, entry, paused, port, rate}) {
    super(file, entry, paused);
    this.port = port;
    this.rate = rate;
    this.queued = 0;
    // Play the first packet immediately, then keep four seconds in reserve
    // for delayed file reads or worker scheduling. Bound high-rate devices
    // to ~3 MiB of stereo PCM per layer plus the last decoder packet.
    this.capacity = Math.min(rate * 4, 384000);
    this.phase = 0;
    this.last = [];
    port.onmessage = ({data}) => {
      this.queued -= data;
      // Refill in batches rather than waking for every consumed packet.
      if (!this.paused && this.queued <= this.capacity * 7 / 8) this.wake?.();
    };
  }

  stop() {
    super.stop();
    this.port.close();
  }

  delay() {
    return this.queued >= this.capacity ? undefined : null;
  }

  schedule(rate, pcm) {
    // Resample outside the real-time callback. Keep the fractional position
    // in integer ticks and carry the previous endpoint across chunks/loops.
    const target = this.rate;
    const frames = pcm[0].length;
    let output;
    if (rate === target) {
      output = pcm.map(channel => channel.slice());
    } else {
      const count = Math.ceil(((frames - 1) * target - this.phase) / rate);
      output = pcm.map((channel, c) => {
        const result = new Float32Array(count);
        let pos = this.phase;
        for (let i = 0; i < count; i++, pos += rate) {
          const index = Math.floor(pos / target);
          const a = index < 0 ? this.last[c] : channel[index];
          result[i] = a + (channel[index + 1] - a) * ((pos - index * target) / target);
        }
        this.last[c] = channel[frames - 1];
        return result;
      });
      this.phase += count * rate - frames * target;
      if (!count) return;
    }
    this.queued += output[0].length;
    this.port.postMessage(output, output.map(channel => channel.buffer));
  }
}

const streams = new Map();
self.onmessage = ({data}) => {
  const {id, type} = data;
  if (type === 'start') {
    const stream = new WorkerMusicStream(data);
    streams.set(id, stream);
    stream.play(Module).catch(error => {
      if (!stream.stopped) {
        stream.stop();
        streams.delete(id);
        self.postMessage({type:'error', id, reason:error.message});
      }
    });
  } else if (type === 'pause') {
    streams.get(id)?.pause(data.paused);
  } else if (type === 'stop') {
    streams.get(id)?.stop();
    streams.delete(id);
  }
};
self.postMessage({type:'ready'});
