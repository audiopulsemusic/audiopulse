// AudioPulse PWA Service Worker
// Lightweight App Shell cache (metadata & UI only — no offline media storage).

const SHELL_CACHE = 'audiopulse-shell-v4';

const PRECACHE_URLS = [
  './',
  './index.html',
  './manifest.json',
  './version.json',
  './favicon.png',
  './yt_iframe_engine.js',
  './flutter_bootstrap.js',
  './sqlite3.wasm',
  './sqflite_sw.js',
  './icons/Icon-192.png',
  './icons/Icon-512.png',
];

self.addEventListener('install', (event) => {
  self.skipWaiting();
  event.waitUntil(
    caches.open(SHELL_CACHE).then((cache) =>
      Promise.allSettled(PRECACHE_URLS.map((u) => cache.add(u))),
    ),
  );
});

self.addEventListener('activate', (event) => {
  // Delete all old caches including legacy `audiopulse-offline-media-v1`.
  event.waitUntil(
    caches
      .keys()
      .then((keys) =>
        Promise.all(
          keys
            .filter((k) => k !== SHELL_CACHE)
            .map((k) => caches.delete(k)),
        ),
      )
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', (event) => {
  const { request } = event;
  if (request.method !== 'GET') return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  // Live Edge API calls are never intercepted by App Shell cache.
  if (url.pathname.startsWith('/api/')) {
    return;
  }

  // App Shell static assets: network-first, fallback to SHELL_CACHE.
  event.respondWith(
    caches.open(SHELL_CACHE).then(async (cache) => {
      try {
        const fresh = await fetch(request, { cache: 'no-store' });
        if (fresh && fresh.status === 200) {
          cache.put(request, fresh.clone()).catch(() => {});
          return fresh;
        }
      } catch (_) {}

      const cached = await cache.match(request);
      if (cached) return cached;

      if (request.mode === 'navigate') {
        const fallback = await cache.match('./index.html');
        if (fallback) return fallback;
      }
      return new Response('Offline', { status: 503 });
    }),
  );
});
