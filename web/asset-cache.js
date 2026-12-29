'use strict';

// Used both by the normal page and (inlined) by the offline installer.
// A compressed pack may be shared by several releases of the shell. Its
// identity includes the gzip bytes, not just the uncompressed file list.
class AssetCache {
  constructor(scope, version, hash) {
    this.prefix = 'te4-web:' + scope + ':pack:';
    this.name = this.prefix + version + ':' + hash;
    this.url = new URL('assets.bin?v=' + version, scope).href;
    this.hash = hash;
  }

  request() {
    // Cache Storage owns the only copy. Bypass the ordinary HTTP disk cache
    // even on a generic static host with long-lived Cache-Control headers.
    return new Request(this.url, {cache:'no-store', integrity:this.hash, mode:'same-origin'});
  }

  async lookup() {
    return caches.match(this.url, {cacheName:this.name});
  }

  async matches(bytes) {
    const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
    return 'sha256-' + btoa(String.fromCharCode(...hash)) === this.hash;
  }

  // Fetch with integrity buffers the entire response before exposing its
  // stream to the UI. On the first visit count network chunks, then verify
  // the same digest before either caching or decoding a single game file.
  async download(size, report) {
    const response = await fetch(this.url, {cache:'no-store', mode:'same-origin'});
    if (!response.ok || !response.body) throw new Error('Missing asset pack');
    let received = 0;
    const stream = response.body.pipeThrough(new TransformStream({
      transform(chunk, controller) {
        received += chunk.byteLength;
        if (received > size) throw new Error('Oversized asset pack');
        report(received);
        controller.enqueue(chunk);
      }
    }));
    const blob = await new Response(stream).blob();
    if (blob.size !== size) throw new Error('Truncated asset pack');
    const bytes = await blob.arrayBuffer();
    const valid = await this.matches(bytes);
    // The blob owns its data. Release this short-lived verification copy
    // before decompression when the browser supports ArrayBuffer.transfer.
    bytes.transfer?.(0);
    if (!valid) throw new Error('Invalid asset pack');
    return blob;
  }

  async present() {
    if (!await caches.has(this.name)) return false;
    const cache = await caches.open(this.name);
    return (await cache.keys(this.url)).length > 0;
  }

  static async discard(name) {
    // Removing just the cache name can leave all its bytes accessible via
    // live Cache handles (for example in a still-controlling worker).
    // Drop the entries before releasing their container.
    if (!await caches.has(name)) return;
    const cache = await caches.open(name);
    await Promise.all((await cache.keys()).map(key => cache.delete(key)));
    await caches.delete(name);
  }

  async install() {
    // Verify a warmed entry against the worker's own build manifest before
    // sharing it. A failed refetch leaves the old version untouched.
    const cached = await this.lookup();
    if (cached) {
      const bytes = await cached.arrayBuffer().catch(() => null);
      if (bytes && await this.matches(bytes)) return;
    }
    const cache = await caches.open(this.name);
    await cache.add(this.request());
  }

  async remember(response) {
    const cache = await caches.open(this.name);
    await cache.put(this.url, response);
    // Never retire a live or waiting worker's pack. Once registered, the
    // worker alone collects older versions after the last old tab closes.
    if (await navigator.serviceWorker.getRegistration()) return;
    const old = (await caches.keys()).filter(key => key.startsWith(this.prefix) && key !== this.name);
    await Promise.all(old.map(AssetCache.discard));
  }
}
