const ALLOWED_ENDPOINTS = new Set(['player', 'search', 'browse', 'next', 'guide']);
const ALLOWED_HOSTS = new Set([
  'www.youtube.com',
  'music.youtube.com',
  'youtubei.googleapis.com',
]);
const MAX_BODY_BYTES = 64 * 1024;
const UPSTREAM_HOSTS = [
  'www.youtube.com',
  'youtubei.googleapis.com',
  'music.youtube.com',
];
const UPSTREAM_TIMEOUT_MS = 4500;
const DEFAULT_UA =
  'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';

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
  const rawUa = (request.headers.get('X-AP-User-Agent') || '').trim();
  // Avoid forwarding truncated desktop UAs (missing Safari/Chrome tokens) that
  // trigger Google's "Sorry..." 403 page on Cloudflare Edge IPs.
  const effectiveUa =
    rawUa && (!rawUa.startsWith('Mozilla/') || rawUa.includes('Safari/'))
      ? rawUa
      : DEFAULT_UA;

  const baseResponseHeaders = {
    'Cache-Control': 'no-store',
    ...corsHeaders(request, env),
  };

  let lastUpstream = null;
  for (const host of UPSTREAM_HOSTS) {
    const upstreamUrl = new URL(`https://${host}/youtubei/v1/${endpoint}`);
    if (incomingUrl.search) {
      upstreamUrl.search = incomingUrl.search;
    }

    const upstreamHeaders = new Headers({
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Accept-Language': 'fr-FR,fr;q=0.9,en-US;q=0.8,en;q=0.7',
      'Origin': `https://${host}`,
      'User-Agent': effectiveUa,
    });
    for (const headerName of [
      'X-YouTube-Client-Name',
      'X-YouTube-Client-Version',
      'X-Goog-Visitor-Id',
    ]) {
      const val = request.headers.get(headerName);
      if (val) upstreamHeaders.set(headerName, val);
    }

    try {
      const upstream = await fetch(upstreamUrl.toString(), {
        method: 'POST',
        headers: upstreamHeaders,
        body: bodyText,
        signal: AbortSignal.timeout(UPSTREAM_TIMEOUT_MS),
      });

      if (upstream.ok) {
        return new Response(upstream.body, {
          status: upstream.status,
          headers: {
            'Content-Type':
              upstream.headers.get('Content-Type') || 'application/json; charset=utf-8',
            ...baseResponseHeaders,
          },
        });
      }

      if (upstream.status !== 403 && upstream.status !== 429 && upstream.status < 500) {
        return new Response(upstream.body, {
          status: upstream.status,
          headers: {
            'Content-Type':
              upstream.headers.get('Content-Type') || 'application/json; charset=utf-8',
            ...baseResponseHeaders,
          },
        });
      }

      await upstream.body?.cancel();
      lastUpstream = { status: upstream.status };
    } catch {
      lastUpstream = { status: 504 };
    }
  }

  return new Response('Upstream InnerTube unavailable', {
    status: lastUpstream?.status || 502,
    headers: {
      'Content-Type': 'text/plain; charset=utf-8',
      ...baseResponseHeaders,
    },
  });
}
