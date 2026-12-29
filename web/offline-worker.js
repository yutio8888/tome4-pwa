// web/package.py prepends the exact file list, AssetCache and build identifier.
const scope = self.registration.scope;
const prefix = 'te4-web:' + scope + ':';
const cacheName = prefix + release;
const pack = new AssetCache(scope, packVersion, integrity['assets.bin']);
const paths = new Map(Object.keys(integrity).map(path => [new URL(path, scope).pathname, path]));
paths.set(new URL(scope).pathname, 'index.html');
const shell = Object.keys(integrity).filter(name => name !== 'assets.bin');

async function install() {
  const cache = await caches.open(cacheName);
  const requests = shell.map(name => new Request(new URL(name, scope),
    {integrity:integrity[name], cache:'no-store', mode:'same-origin'}));
  await cache.addAll(requests);
  await pack.install();
}

self.addEventListener('install', event => {
  event.waitUntil(install().catch(async error => {
    await caches.delete(cacheName);
    if (!await pack.present()) await caches.delete(pack.name);
    throw error;
  }));
});

// Only the old single-cache installer kept both URLs in the browser HTTP
// cache. On our local launcher, revalidate those exact URLs with a bodyless
// no-store response. Never clear site data or download packs on generic hosts.
async function retireLegacyPack(name) {
  if (!/^[a-f0-9]{64}$/.test(name.slice(prefix.length))) return;
  const manifest = await caches.match(new URL('assets.json', scope).href, {cacheName});
  if (manifest?.headers.get('X-TE4-Retire') !== 'http-pack') return;
  const base = new URL('assets.bin?v=', scope).href;
  const requests = await (await caches.open(name)).keys();
  const legacy = requests.find(r => r.url.startsWith(base) && /^[a-f0-9]{64}$/.test(r.url.slice(base.length)));
  if (!legacy) return;
  const options = {cache:'reload', mode:'same-origin', redirect:'error',
    headers:{'X-TE4-Retire':'http-pack'}, signal:AbortSignal.timeout(1500)};
  await Promise.all(['', '&decode=1'].map(async suffix => {
    const response = await fetch(legacy.url + suffix, options);
    await response.body?.cancel();
  }));
}

// Normally the browser waits for all old tabs to close. Only an idle game
// can request an earlier switch, and never on behalf of a second game tab.
async function activateIfAlone(source) {
  if (!source?.url?.startsWith(scope) || !await complete()) return false;
  const windows = await self.clients.matchAll({type:'window', includeUncontrolled:true});
  if (!windows.some(client => client.id === source.id)) return false;
  if (windows.some(client => client.id !== source.id && client.url.startsWith(scope))) return 'other';
  await self.skipWaiting();
  return true;
}

self.addEventListener('activate', event => {
  event.waitUntil((async () => {
    const old = (await caches.keys()).filter(name =>
      name.startsWith(prefix) && name !== cacheName && name !== pack.name);
    await Promise.all(old.map(async name => {
      // Cleanup is optional. Activation must also work after going offline.
      await retireLegacyPack(name).catch(() => {});
      await AssetCache.discard(name);
    }));
    await self.clients.claim();
  })());
});

// A worker can outlive its cached files. Never report "ready" on the basis
// of a registration alone. Check keys only; don't read 42 MiB on every boot.
async function complete() {
  if (!await caches.has(cacheName) || !await pack.present()) return false;
  const files = await (await caches.open(cacheName)).keys();
  const urls = new Set(files.map(request => request.url));
  return shell.every(name => urls.has(new URL(name, scope).href));
}

self.addEventListener('message', event => {
  const port = event.ports[0];
  if (!port || !['te4-check','te4-repair','te4-repair-pack','te4-activate'].includes(event.data)) return;
  event.waitUntil((async () => {
    try {
      if (event.data === 'te4-activate') {
        port.postMessage(await activateIfAlone(event.source));
        return;
      }
      if (event.data === 'te4-repair-pack') {
        await pack.install();
        port.postMessage(true);
        return;
      }
      if (event.data === 'te4-repair') await install();
      port.postMessage(await complete());
    } catch {
      port.postMessage(false);
    }
  })());
});

self.addEventListener('fetch', event => {
  const request = event.request;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  const path = paths.get(url.pathname);
  if (!path) return;
  const isPack = path === 'assets.bin';
  if (isPack && url.searchParams.get('v') !== packVersion) return;
  event.respondWith((async () => {
    const cached = isPack ? await pack.lookup() :
      await caches.match(new URL(path, scope).href, {cacheName});
    return cached || fetch(request);
  })());
});
