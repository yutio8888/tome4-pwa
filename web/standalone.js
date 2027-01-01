'use strict';
// This script is inlined only for the portable file. The ordinary website
// streams assets from HTTP and uses the toolchain's streaming Wasm loader.
(() => {
  function take(id) {
    const node = document.getElementById(id);
    const text = node.textContent;
    node.remove();
    return text;
  }

  function decode(data) {
    if (Uint8Array.fromBase64) return Uint8Array.fromBase64(data);
    const raw = atob(data);
    const bytes = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; ++i) bytes[i] = raw.charCodeAt(i);
    return bytes;
  }

  Module.instantiateWasm = (imports, ready) => {
    WebAssembly.instantiate(decode(take('game-wasm')), imports)
      .then(({instance, module}) => ready(instance, module))
      .catch(error => Module.onAbort(error.message));
  };

  // A file: page has an opaque origin in Chromium. Its worklet can load
  // an inline data URL, but importing a blob:null module fails CORS.
  Module.musicScript = name => 'data:text/javascript;base64,' +
    document.getElementById('game-' + name).textContent;

  Module.embeddedPack = () => {
    const manifest = JSON.parse(take('game-manifest'));
    const data = take('game-pack');
    // Decode on demand in complete base64 quartets. Do not allocate another
    // 40 MiB copy of the compressed pack while installing the game files.
    let offset = 0;
    const body = new ReadableStream({
      pull(controller) {
        if (offset >= data.length) {
          controller.close();
          return;
        }
        const chunk = data.slice(offset, offset + 262144);
        offset += chunk.length;
        controller.enqueue(decode(chunk));
      }
    });
    return {manifest, body};
  };
})();
