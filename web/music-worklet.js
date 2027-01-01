'use strict';

// The render callback only copies ready-to-play PCM. No decoding, timers,
// waiting for the UI, or per-quantum buffer allocations on the audio thread.
class MusicOutput extends AudioWorkletProcessor {
  constructor() {
    super();
    this.queue = [];
    this.offset = 0;
    this.stopped = false;
    this.port.onmessage = ({data}) => {
      if (data === null) {
        this.stopped = true;
        this.queue.length = 0;
        this.input?.close();
      } else {
        this.input = data;
        data.onmessage = ({data:pcm}) => this.queue.push(pcm);
      }
    };
  }

  process(inputs, outputs) {
    if (this.stopped) return false;
    const out = outputs[0];
    let cursor = 0;
    // Web Audio zero-fills any remainder during startup or underrun.
    while (this.queue.length && cursor < out[0].length) {
      const pcm = this.queue[0];
      const frames = pcm[0].length;
      const n = Math.min(frames - this.offset, out[0].length - cursor);
      for (let c = 0; c < out.length; c++) {
        const channel = pcm[c] || pcm[0]; // mono → stereo
        for (let i = 0; i < n; i++) out[c][cursor + i] = channel[this.offset + i];
      }
      cursor += n;
      this.offset += n;
      if (this.offset === frames) {
        this.queue.shift();
        this.offset = 0;
        this.input.postMessage(frames);
      }
    }
    return true;
  }
}
registerProcessor('tome-music', MusicOutput);
