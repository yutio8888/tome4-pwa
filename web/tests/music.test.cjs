'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = name => fs.readFileSync(path.join(__dirname, '..', name), 'utf8');

function workerStream(rate, send) {
  const context = vm.createContext({self:{postMessage() {}}, clearTimeout, Float32Array});
  vm.runInContext(source('music-stream.js'), context);
  const Stream = vm.runInContext(source('music-decoder.js') + '\nWorkerMusicStream', context);
  const port = {postMessage:send, close() {}};
  return new Stream({entry:{}, port, rate, paused:false});
}

test('music resampling preserves channel order, endpoints and phase across chunks and loops', () => {
  for (const [rate, target] of [[44100,48000], [48000,44100], [44100,44100], [8000,48000], [96000,44100]]) {
    const left = [], right = [];
    const stream = workerStream(target, (pcm, buffers) => {
      assert.equal(pcm[0].buffer, buffers[0]);
      assert.equal(pcm[1].buffer, buffers[1]);
      left.push(...pcm[0]);
      right.push(...pcm[1]);
    });
    let input = 0;
    for (const n of [15, 1, 1024, 3, 1, 19, 61]) {
      const a = Float32Array.from({length:n}, (_, i) => input + i);
      stream.schedule(rate, [a, a.map(x => -x)]);
      input += n;
    }
    const count = rate === target ? input : Math.ceil((input - 1) * target / rate);
    assert.equal(left.length, count);
    assert.equal(stream.queued, count);
    for (let i = 0; i < count; i++) {
      assert.ok(Math.abs(left[i] - i * rate / target) < .0001);
      assert.ok(Math.abs(left[i] + right[i]) < .0001);
    }
  }
});

test('decoder reserves four seconds at common output rates and caps high-rate PCM', () => {
  for (const [rate, frames] of [[44100,176400], [48000,192000], [96000,384000], [192000,384000]]) {
    const stream = workerStream(rate, () => {});
    stream.queued = frames - 1;
    assert.equal(stream.delay(), null);
    stream.queued++;
    assert.equal(stream.delay(), undefined);
  }
});

test('a full music queue parks until consumed, a paused queue until resumed', async () => {
  const stream = workerStream(44100, () => {});
  const chunk = new Float32Array(16384);
  for (let i = 0; i < Math.ceil(4 * 44100 / chunk.length); i++) {
    assert.equal(stream.delay(), null);
    stream.schedule(44100, [chunk]);
  }
  assert.equal(stream.delay(), undefined);
  const full = stream.wait(stream.delay());
  const parked = stream.wake;
  stream.port.onmessage({data:chunk.length});
  assert.equal(stream.wake, parked, 'do not wake the decoder for every packet');
  stream.port.onmessage({data:chunk.length});
  await full;
  assert.ok(stream.queued >= 3 * 44100, 'refill with time to spare for a delayed read');
  assert.equal(stream.delay(), null);
  stream.pause(true);
  const paused = stream.wait();
  const wake = stream.wake;
  stream.port.onmessage({data:16384});
  assert.equal(stream.wake, wake);
  stream.pause(false);
  await paused;
  const pending = stream.wait();
  stream.stop();
  await pending;
  assert.ok(stream.stopped && !stream.wake);
});

test('worklet fills partial render blocks from consecutive mono and stereo buffers', () => {
  let Processor;
  const frames = [];
  vm.runInNewContext(source('music-worklet.js'), {
    AudioWorkletProcessor:class { constructor() { this.port = {}; } },
    registerProcessor:(_, type) => { Processor = type; }
  });
  const output = new Processor();
  const input = {postMessage:n => frames.push(n), close:() => { input.closed = true; }};
  output.port.onmessage({data:input});
  input.onmessage({data:[Float32Array.of(1,2)]});
  input.onmessage({data:[Float32Array.of(3,4,5), Float32Array.of(6,7,8)]});
  const block = () => {
    const channels = [new Float32Array(3), new Float32Array(3)];
    assert.ok(output.process([], [channels]));
    return channels.map(a => [...a]);
  };
  assert.deepEqual(block(), [[1,2,3],[1,2,6]]);
  assert.deepEqual(frames, [2]);
  assert.deepEqual(block(), [[4,5,0],[7,8,0]]);
  assert.deepEqual(frames, [2,3]);
  output.port.onmessage({data:null});
  assert.ok(input.closed);
  assert.equal(output.process([], []), false);
});
