// FitTrack offline support.
// Network first, so a new release shows up as soon as you're online; with no signal, or one too
// weak to answer in a few seconds, the last copy that loaded is served instead. Only this site's
// own files are kept: food searches, Open Food Facts and AI requests always go to the network.
const CACHE = 'fittrack-v1';
const PATIENCE = 3000;

// Pages opened from the saved copy. Everything they load comes from it too: half an old release
// and half a new one doesn't start. A page's own workers ask under other names, so for the first
// minute it goes for every request.
const fromSaved = new Set();
let savedUntil = 0;

self.addEventListener('install', (event) => {
  self.skipWaiting();
  // The page itself loads before there's a worker to keep it.
  event.waitUntil(caches.open(CACHE).then((c) => c.add('./')).catch(() => {}));
});
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

// On the first visit the app's files load before this worker is in charge. The page sends their
// addresses, so the next visit works without a signal. The browser still has them: no second download.
self.addEventListener('message', (event) => {
  if (!event.data || !Array.isArray(event.data.keep)) return;
  event.waitUntil(
    (async () => {
      const cache = await caches.open(CACHE);
      await Promise.all(
        event.data.keep
          .filter((u) => new URL(u).origin === self.location.origin)
          .map(async (u) => {
            if (!(await cache.match(u))) await cache.add(new Request(u, { cache: 'force-cache' })).catch(() => {});
          })
      );
    })()
  );
});

const saved = (cache, req) => cache.match(req, { ignoreSearch: req.mode === 'navigate' });

async function open_(event, cache) {
  const req = event.request;
  const hit = await saved(cache, req);
  let late = false;
  const net = fetch(req).then((res) => {
    if (res.ok && !late) event.waitUntil(cache.put(req, res.clone()));
    return res;
  });
  if (!hit) return net;
  const wait = new Promise((done) => setTimeout(done, PATIENCE, null));
  const res = await Promise.race([net.catch(() => null), wait]);
  if (res && res.status < 500) {
    savedUntil = 0;
    return res;
  }
  late = true;
  if (event.resultingClientId) fromSaved.add(event.resultingClientId);
  savedUntil = Date.now() + 60000;
  return hit;
}

async function file(event, cache) {
  const req = event.request;
  if (fromSaved.has(event.clientId) || Date.now() < savedUntil) {
    const hit = await saved(cache, req);
    if (hit) return hit;
  }
  try {
    const res = await fetch(req);
    if (res.ok) event.waitUntil(cache.put(req, res.clone()));
    return res;
  } catch (e) {
    const hit = await saved(cache, req);
    if (hit) return hit;
    throw e;
  }
}

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET' || new URL(req.url).origin !== self.location.origin) return;
  event.respondWith(caches.open(CACHE).then((c) => (req.mode === 'navigate' ? open_(event, c) : file(event, c))));
});
