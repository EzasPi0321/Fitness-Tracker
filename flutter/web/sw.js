// FitTrack offline support.
// Network first, so a new release shows up as soon as you're online; when there's no signal,
// the last copy that loaded is served instead. Only this site's own files are kept: food
// searches, Open Food Facts and AI requests always go to the network.
const CACHE = 'fittrack-v1';

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET' || new URL(req.url).origin !== self.location.origin) return;
  event.respondWith(
    (async () => {
      const cache = await caches.open(CACHE);
      try {
        const res = await fetch(req);
        if (res.ok) cache.put(req, res.clone());
        return res;
      } catch (e) {
        const hit = await cache.match(req, { ignoreSearch: req.mode === 'navigate' });
        if (hit) return hit;
        throw e;
      }
    })()
  );
});
