// FitTrack offline support.
// Network first, so a new release shows up as soon as you're online; with no signal, or one too
// weak to answer in a few seconds, the last copy that opened is served instead. Only this site's
// own files are kept: food searches, Open Food Facts and AI requests always go to the network.

// The saved copy: one release that has opened, never half of one and half of another.
const SAVED = 'fittrack-v1';
// What the page now loading gets from the network. It joins the saved copy once the app is up.
const LOADING = 'fittrack-loading';
const PAGE = new URL('./', self.location.href).href;
const PATIENCE = 3000;

// Pages opened from the saved copy. Everything they load comes from it too: half an old release
// and half a new one doesn't start. A page's own workers ask under other names, so for the first
// minute it goes for every request.
const fromSaved = new Set();
let savedUntil = 0;

async function useSaved(clientId) {
  if (clientId) fromSaved.add(clientId);
  savedUntil = Date.now() + 60000;
  await caches.delete(LOADING); // a load that was given up on
}

self.addEventListener('install', (event) => {
  self.skipWaiting();
  // The page itself loads before there's a worker to keep it.
  event.waitUntil(
    (async () => {
      const cache = await caches.open(SAVED);
      if (!(await savedPage(cache))) await cache.add(PAGE);
    })().catch(() => {})
  );
});
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

self.addEventListener('message', (event) => {
  const data = event.data || {};
  if (Array.isArray(data.keep)) event.waitUntil(keep(data.keep));
  if (data.stuck) event.waitUntil(stuck(event));
});

/** The app is up: what it loaded is a release that works, so it becomes the saved copy. */
async function keep(files) {
  const saved = await caches.open(SAVED);
  const loading = await caches.open(LOADING);
  const page = await loading.match(PAGE);
  await Promise.all(
    files
      .filter((u) => new URL(u).origin === self.location.origin)
      .map(async (u) => {
        const fresh = page && (await loading.match(u));
        if (fresh) {
          await saved.put(u, fresh);
          await loading.delete(u);
        } else if (!(await saved.match(u))) {
          // Loaded before this worker was in charge (the first visit). The browser still has it:
          // no second download.
          await saved.add(new Request(u, { cache: 'force-cache' })).catch(() => {});
        }
      })
  );
  if (page) {
    await saved.delete(PAGE, { ignoreSearch: true });
    await saved.put(PAGE, page);
  }
}

/** The page has waited too long for its files. Says whether opening it again will use the saved copy. */
async function stuck(event) {
  const client = event.source && event.source.id;
  const saved = await caches.open(SAVED);
  const hasApp = (await saved.keys()).some((r) => /\/main\.dart\.(js|mjs|wasm)$/.test(new URL(r.url).pathname));
  const ok = !fromSaved.has(client) && hasApp && !!(await savedPage(saved));
  if (ok) await useSaved();
  event.ports[0].postMessage(ok);
}

const savedPage = (cache) => cache.match(PAGE, { ignoreSearch: true });

async function openPage(event) {
  const hit = await savedPage(await caches.open(SAVED));
  if (hit && Date.now() < savedUntil) {
    await useSaved(event.resultingClientId);
    return hit;
  }
  let late = false;
  const net = fetch(event.request).then(async (res) => {
    if (res.ok && !late) {
      await caches.delete(LOADING);
      const copy = res.clone();
      event.waitUntil(caches.open(LOADING).then((c) => c.put(PAGE, copy)));
    }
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
  await useSaved(event.resultingClientId);
  return hit;
}

async function file(event) {
  const req = event.request;
  const saved = await caches.open(SAVED);
  const useIt = fromSaved.has(event.clientId) || Date.now() < savedUntil;
  if (useIt) {
    const hit = await saved.match(req);
    if (hit) return hit;
  }
  try {
    const res = await fetch(req);
    if (res.ok && !useIt) {
      const copy = res.clone();
      event.waitUntil(
        caches
          .open(LOADING)
          .then((c) => c.put(req, copy))
          .catch(() => {})
      );
    }
    return res;
  } catch (e) {
    const hit = await saved.match(req);
    if (hit) return hit;
    throw e;
  }
}

self.addEventListener('fetch', (event) => {
  const req = event.request;
  const url = new URL(req.url);
  if (req.method !== 'GET' || url.origin !== self.location.origin) return;
  const page = req.mode === 'navigate' && [PAGE, PAGE + 'index.html'].includes(url.origin + url.pathname);
  event.respondWith(page ? openPage(event) : file(event));
});
