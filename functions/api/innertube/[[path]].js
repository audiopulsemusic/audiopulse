const ALLOWED_ENDPOINTS = new Set(['player', 'search', 'browse', 'next', 'guide']);
const ALLOWED_HOSTS = new Set([
  'www.youtube.com',
  'music.youtube.com',
  'youtubei.googleapis.com',
]);
const MAX_BODY_BYTES = 64 * 1024;
const FALLBACK_HOST = 'www.youtube.com';
const BLOCKED_HOST_TTL_MS = 10 * 60 * 1000;
const BLOCKED_HOSTS = new Map();

function corsHeaders(request, env) {
  const origin = request.headers.get('Origin');
  const allowed = env?.ALLOWED_ORIGIN;
  if (!origin) return {};
  if (allowed && origin !== allowed) return {};
  return {
    'Access-Control-Allow-Origin': allowed || origin,
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Access-Control-Allow-Headers':
      'Content-Type, X-AP-Target-Host, X-AP-User-Agent, X-AP-Origin, X-YouTube-Client-Name, X-YouTube-Client-Version, X-Goog-Visitor-Id',
    'Vary': 'Origin',
  };
}

export async function onRequestOptions({ request, env }) {
  return new Response(null, { status: 204, headers: corsHeaders(request, env) });
}

export async function onRequestPost({ request, params, env }) {
  const secFetchSite = request.headers.get('Sec-Fetch-Site');
  const allowedOrigin = env?.ALLOWED_ORIGIN;
  const reqOrigin = request.headers.get('Origin');
  if (
    secFetchSite &&
    secFetchSite !== 'same-origin' &&
    secFetchSite !== 'none' &&
    (!allowedOrigin || reqOrigin !== allowedOrigin)
  ) {
    return new Response('Forbidden origin', { status: 403 });
  }

  const rawPath = Array.isArray(params.path) ? params.path.join('/') : (params.path || '');
  const endpoint = rawPath.replace(/^\/+/, '');
  if (!ALLOWED_ENDPOINTS.has(endpoint)) {
    return new Response('Unsupported InnerTube endpoint', { status: 400 });
  }

  const targetHost = (request.headers.get('X-AP-Target-Host') || 'www.youtube.com').toLowerCase();
  if (!ALLOWED_HOSTS.has(targetHost)) {
    return new Response('Disallowed target host', { status: 403 });
  }

  const bodyText = await request.text();
  if (bodyText.length > MAX_BODY_BYTES) {
    return new Response('Payload too large', { status: 413 });
  }

  const incomingUrl = new URL(request.url);
  const blockedUntil = BLOCKED_HOSTS.get(targetHost) || 0;
  const effectiveHost =
    targetHost !== FALLBACK_HOST && Date.now() < blockedUntil
      ? FALLBACK_HOST
      : targetHost;

  const buildUpstreamUrl = (host) => {
    const u = new URL(`https://${host}/youtubei/v1/${endpoint}`);
    if (incomingUrl.search) {
      u.search = incomingUrl.search;
    }
    return u.toString();
  };

  const upstreamHeaders = new Headers({
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'Accept-Language': 'fr-FR,fr;q=0.9,en-US;q=0.8,en;q=0.7',
  });

  const ua = request.headers.get('X-AP-User-Agent');
  if (ua) upstreamHeaders.set('User-Agent', ua);
  const origin = request.headers.get('X-AP-Origin');
  if (origin) upstreamHeaders.set('Origin', origin);
  for (const headerName of [
    'X-YouTube-Client-Name',
    'X-YouTube-Client-Version',
    'X-Goog-Visitor-Id',
  ]) {
    const val = request.headers.get(headerName);
    if (val) upstreamHeaders.set(headerName, val);
  }

  let upstream = await fetch(buildUpstreamUrl(effectiveHost), {
    method: 'POST',
    headers: upstreamHeaders,
    body: bodyText,
  });

  // Cloudflare Edge IPs occasionally receive 403/429 on `music.youtube.com`
  // or `youtubei.googleapis.com` while `www.youtube.com` accepts the exact
  // same `WEB_REMIX` InnerTube payload and returns full YouTube Music JSON.
  if (
    effectiveHost !== FALLBACK_HOST &&
    (upstream.status === 403 || upstream.status === 429)
  ) {
    await upstream.body?.cancel();
    BLOCKED_HOSTS.set(effectiveHost, Date.now() + BLOCKED_HOST_TTL_MS);
    upstream = await fetch(buildUpstreamUrl(FALLBACK_HOST), {
      method: 'POST',
      headers: upstreamHeaders,
      body: bodyText,
    });
  }

  const responseHeaders = new Headers({
    'Content-Type': upstream.headers.get('Content-Type') || 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    ...corsHeaders(request, env),
  });

  return new Response(upstream.body, {
    status: upstream.status,
    headers: responseHeaders,
  });
}
