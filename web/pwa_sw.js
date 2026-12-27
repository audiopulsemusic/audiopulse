// AudioPulse PWA Service Worker
// 1. Offline App Shell cache (instant cold launch in Airplane Mode)
// 2. Local HTTP 206 Partial Content Range server for `/offline-media/*`
//    (mandatory for Safari iOS <audio> playback & seeking on offline tracks)

const SHELL_CACHE = 'audiopulse-shell-v1';
const OFFLINE_MEDIA_CACHE = 'audiopulse-offline-media-v1';

const PRECACHE_URLS = [
  './',
  './index.html',
  './manifest.json',
  './favicon.png',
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
  event.waitUntil(
    caches
      .keys()
      .then((keys) =>
        Promise.all(
          keys
            .filter((k) => k !== SHELL_CACHE && k !== OFFLINE_MEDIA_CACHE)
            .map((k) => caches.delete(k)),
        ),
      )
      .then(() => self.clients.claim()),
  );
});

async function handleOfflineMediaRequest(request) {
  const url = new URL(request.url);
  const cache = await caches.open(OFFLINE_MEDIA_CACHE);
  const cached = await cache.match(url.pathname);
  if (!cached) {
    return new Response('Offline media not found', { status: 404 });
  }

  const rangeHeader = request.headers.get('Range');
  if (!rangeHeader) {
    return cached;
  }

  const blob = await cached.blob();
  const totalSize = blob.size;
  const match = /bytes=(\d*)-(\d*)/.exec(rangeHeader);
  if (!match) {
    return new Response(blob, {
      status: 200,
      headers: {
        'Content-Type': cached.headers.get('Content-Type') || 'audio/mp4',
        'Content-Length': String(totalSize),
        'Accept-Ranges': 'bytes',
      },
    });
  }

  const start = match[1] ? parseInt(match[1], 10) : 0;
  const end = match[2] ? Math.min(parseInt(match[2], 10), totalSize - 1) : totalSize - 1;
  if (Number.isNaN(start) || Number.isNaN(end) || start > end || start >= totalSize) {
    return new Response(null, {
      status: 416,
      headers: { 'Content-Range': `bytes */${totalSize}` },
    });
  }

  const sliced = blob.slice(start, end + 1);
  return new Response(sliced, {
    status: 206,
    statusText: 'Partial Content',
    headers: {
      'Content-Type': cached.headers.get('Content-Type') || 'audio/mp4',
      'Content-Length': String(sliced.size),
      'Content-Range': `bytes ${start}-${end}/${totalSize}`,
      'Accept-Ranges': 'bytes',
    },
  });
}

self.addEventListener('fetch', (event) => {
  const { request } = event;
  if (request.method !== 'GET') return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  // 1. Offline audio tracks & covers stored by WebOfflineMediaStore
  if (url.pathname.startsWith('/offline-media/')) {
    event.respondWith(handleOfflineMediaRequest(request));
    return;
  }

  // 2. Live Edge API calls are never intercepted by App Shell cache
  if (url.pathname.startsWith('/api/')) {
    return;
  }

  // 3. Navigation & App Shell static assets: cache-first with background refresh
  event.respondWith(
    caches.open(SHELL_CACHE).then(async (cache) => {
      const cached = await cache.match(request);
      const networkPromise = fetch(request)
        .then((response) => {
          if (response && response.status === 200) {
            cache.put(request, response.clone()).catch(() => {});
          }
          return response;
        })
        .catch(() => null);

      if (cached) {
        event.waitUntil(networkPromise);
        return cached;
      }

      const fresh = await networkPromise;
      if (fresh) return fresh;

      if (request.mode === 'navigate') {
        const fallback = await cache.match('./index.html');
        if (fallback) return fallback;
      }
      return new Response('Offline', { status: 503 });
    }),
  );
});
