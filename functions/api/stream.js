const VIDEO_ID_REGEX = /^[a-zA-Z0-9_-]{11}$/;
const STREAM_CACHE = new Map();
const VISITOR_CACHE = new Map();
const STREAM_CACHE_TTL_MS = 15 * 60 * 1000;
const VISITOR_CACHE_TTL_MS = 60 * 60 * 1000;

const PLAYER_PROFILES = [
  {
    id: 'visionos',
    url: 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
    headerId: '101',
    clientName: 'VISIONOS',
    clientVersion: '0.1',
    userAgent:
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15',
    requiresVisitorData: true,
    client: {
      clientName: 'VISIONOS',
      clientVersion: '0.1',
      deviceMake: 'Apple',
      deviceModel: 'RealityDevice14,1',
      osName: 'visionOS',
      osVersion: '1.3.21O771',
      hl: 'fr',
      gl: 'FR',
    },
  },
  {
    id: 'ios',
    url: 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
    headerId: '5',
    clientName: 'IOS',
    clientVersion: '20.10.4',
    userAgent:
      'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
    requiresVisitorData: true,
    client: {
      clientName: 'IOS',
      clientVersion: '20.10.4',
      deviceMake: 'Apple',
      deviceModel: 'iPhone16,2',
      platform: 'MOBILE',
      osName: 'iOS',
      osVersion: '18.3.2.22D82',
      hl: 'fr',
      gl: 'FR',
    },
  },
  {
    id: 'android_sdkless',
    url: 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
    headerId: '3',
    clientName: 'ANDROID',
    clientVersion: '20.10.38',
    userAgent:
      'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip',
    requiresVisitorData: false,
    client: {
      clientName: 'ANDROID',
      clientVersion: '20.10.38',
      osName: 'Android',
      osVersion: '11',
      hl: 'fr',
      gl: 'FR',
    },
  },
  {
    id: 'android_vr',
    url: 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
    headerId: '28',
    clientName: 'ANDROID_VR',
    clientVersion: '1.56.21',
    userAgent:
      'com.google.android.apps.youtube.vr.oculus/1.56.21 (Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; Cronet/132.0.6808.3) gzip',
    requiresVisitorData: false,
    client: {
      clientName: 'ANDROID_VR',
      clientVersion: '1.56.21',
      deviceMake: 'Oculus',
      deviceModel: 'Quest 3',
      osName: 'Android',
      osVersion: '12',
      androidSdkVersion: 32,
      hl: 'fr',
      gl: 'FR',
    },
  },
];

function isAllowedGoogleVideoUrl(rawUrl) {
  try {
    const parsed = new URL(rawUrl);
    return (
      parsed.protocol === 'https:' &&
      parsed.hostname.toLowerCase().endsWith('.googlevideo.com')
    );
  } catch {
    return false;
  }
}

function buildProfileHeaders(profile, visitorData) {
  const headers = {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'Origin': 'https://www.youtube.com',
    'User-Agent': profile.userAgent,
    'Accept-Language': 'fr-FR,fr;q=0.9,en-US;q=0.8',
    'X-YouTube-Client-Name': profile.headerId,
    'X-YouTube-Client-Version': profile.clientVersion,
  };
  if (visitorData) {
    headers['X-Goog-Visitor-Id'] = visitorData;
  }
  return headers;
}

async function resolveVisitorData(profile, forceRefresh = false) {
  if (!forceRefresh) {
    const cached = VISITOR_CACHE.get(profile.id);
    if (cached && Date.now() - cached.fetchedAt < VISITOR_CACHE_TTL_MS) {
      return cached.token;
    }
  }

  // 1. Dedicated JSON endpoint `/youtubei/v1/guide` with exact client context
  try {
    const res = await fetch('https://www.youtube.com/youtubei/v1/guide?prettyPrint=false', {
      method: 'POST',
      headers: buildProfileHeaders(profile, null),
      body: JSON.stringify({ context: { client: profile.client } }),
    });
    if (res.ok) {
      const json = await res.json();
      const vd = json?.responseContext?.visitorData;
      if (typeof vd === 'string' && vd.length > 0) {
        VISITOR_CACHE.set(profile.id, { token: vd, fetchedAt: Date.now() });
        return vd;
      }
    }
  } catch {
    // Fall through to sw.js_data
  }

  // 2. Fallback `/sw.js_data` with profile's User-Agent
  try {
    const res = await fetch('https://www.youtube.com/sw.js_data', {
      headers: { 'User-Agent': profile.userAgent },
    });
    if (res.ok) {
      const text = await res.text();
      const match = text.match(/"(Cgt[a-zA-Z0-9_%+/=-]{8,})"/);
      if (match?.[1]) {
        const token = match[1];
        VISITOR_CACHE.set(profile.id, { token, fetchedAt: Date.now() });
        return token;
      }
    }
  } catch {
    // Continue without visitorData if unavailable
  }

  return VISITOR_CACHE.get(profile.id)?.token || null;
}

function pickBestAudioFormat(streamingData, preferMp4) {
  const adaptive = Array.isArray(streamingData?.adaptiveFormats)
    ? streamingData.adaptiveFormats
    : [];
  const muxed = Array.isArray(streamingData?.formats) ? streamingData.formats : [];

  const audioOnly = adaptive.filter(
    (f) =>
      typeof f?.url === 'string' &&
      isAllowedGoogleVideoUrl(f.url) &&
      typeof f?.mimeType === 'string' &&
      f.mimeType.startsWith('audio/'),
  );

  const mp4Audio = audioOnly
    .filter((f) => f.mimeType.includes('audio/mp4'))
    .sort((a, b) => (b.bitrate || 0) - (a.bitrate || 0));
  const anyAudio = [...audioOnly].sort((a, b) => (b.bitrate || 0) - (a.bitrate || 0));

  if (preferMp4 && mp4Audio.length > 0) return mp4Audio[0];
  if (anyAudio.length > 0) return anyAudio[0];

  const validMuxed = muxed
    .filter((f) => typeof f?.url === 'string' && isAllowedGoogleVideoUrl(f.url))
    .sort((a, b) => (b.bitrate || 0) - (a.bitrate || 0));
  return validMuxed[0] || null;
}

async function isStreamReachablePast1MiB(streamUrl, contentLength, userAgent) {
  const total = Number.parseInt(String(contentLength || '0'), 10);
  // Check byte 1,100,000 (1 byte only) if the track is > 1.1 MiB, to catch
  // clients throttled/403'd past 1 MiB without wasting bandwidth.
  const probeOffset = total > 1100000 ? 1100000 : 0;
  try {
    const res = await fetch(streamUrl, {
      method: 'GET',
      headers: {
        'User-Agent': userAgent,
        'Range': `bytes=${probeOffset}-${probeOffset}`,
        'Accept': '*/*',
      },
    });
    await res.body?.cancel();
    return res.status === 200 || res.status === 206;
  } catch {
    return true;
  }
}

async function resolveStream(videoId, preferMp4) {
  const cacheKey = `${videoId}:${preferMp4 ? 'mp4' : 'any'}`;
  const cached = STREAM_CACHE.get(cacheKey);
  if (cached && Date.now() - cached.cachedAt < STREAM_CACHE_TTL_MS) {
    return cached;
  }

  for (const profile of PLAYER_PROFILES) {
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        const visitorData = profile.requiresVisitorData
          ? await resolveVisitorData(profile, attempt > 0)
          : null;

        const clientPayload = visitorData
          ? { ...profile.client, visitorData }
          : profile.client;

        const res = await fetch(profile.url, {
          method: 'POST',
          headers: buildProfileHeaders(profile, visitorData),
          body: JSON.stringify({
            videoId,
            contentCheckOk: true,
            racyCheckOk: true,
            context: { client: clientPayload },
          }),
        });
        if (res.status === 400 && attempt === 0 && profile.requiresVisitorData) {
          VISITOR_CACHE.delete(profile.id);
          continue;
        }
        if (!res.ok) break;
        const json = await res.json();
        const extractedVd = json?.responseContext?.visitorData;
        if (typeof extractedVd === 'string' && extractedVd.length > 0) {
          VISITOR_CACHE.set(profile.id, { token: extractedVd, fetchedAt: Date.now() });
        }
        if (json?.playabilityStatus?.status !== 'OK') {
          if (attempt === 0 && profile.requiresVisitorData) {
            VISITOR_CACHE.delete(profile.id);
            continue;
          }
          break;
        }

        const picked = pickBestAudioFormat(json.streamingData, preferMp4);
        if (!picked) break;

        const ok = await isStreamReachablePast1MiB(
          picked.url,
          picked.contentLength,
          profile.userAgent,
        );
        if (!ok) break;

        const entry = {
          url: picked.url,
          contentType: (picked.mimeType || 'audio/mp4').split(';')[0].trim(),
          userAgent: profile.userAgent,
          cachedAt: Date.now(),
        };
        if (STREAM_CACHE.size > 200) {
          STREAM_CACHE.delete(STREAM_CACHE.keys().next().value);
        }
        STREAM_CACHE.set(cacheKey, entry);
        return entry;
      } catch {
        break;
      }
    }
  }
  return null;
}

async function handleStreamRequest(request) {
  const reqUrl = new URL(request.url);
  const videoId = (reqUrl.searchParams.get('v') || '').trim();
  if (!VIDEO_ID_REGEX.test(videoId)) {
    return new Response('Invalid videoId', { status: 400 });
  }
  const preferMp4 = reqUrl.searchParams.get('format') !== 'any';
  const rangeHeader = request.headers.get('Range');
  const isHead = request.method === 'HEAD';

  let resolved = await resolveStream(videoId, preferMp4);
  if (!resolved) {
    return new Response('Audio stream unavailable', { status: 502 });
  }

  const upstreamHeaders = new Headers({
    'User-Agent': resolved.userAgent,
    'Accept': '*/*',
  });
  if (rangeHeader) {
    upstreamHeaders.set('Range', rangeHeader);
  } else if (isHead) {
    upstreamHeaders.set('Range', 'bytes=0-0');
  }

  let upstream = await fetch(resolved.url, {
    method: 'GET',
    headers: upstreamHeaders,
  });

  // If cached URL expired (403/410), invalidate and resolve once more
  if (upstream.status === 403 || upstream.status === 410) {
    await upstream.body?.cancel();
    STREAM_CACHE.delete(`${videoId}:${preferMp4 ? 'mp4' : 'any'}`);
    resolved = await resolveStream(videoId, preferMp4);
    if (!resolved) {
      return new Response('Audio stream expired', { status: 502 });
    }
    upstreamHeaders.set('User-Agent', resolved.userAgent);
    upstream = await fetch(resolved.url, {
      method: 'GET',
      headers: upstreamHeaders,
    });
  }

  const outHeaders = new Headers({
    'Content-Type': upstream.headers.get('Content-Type') || resolved.contentType,
    'Accept-Ranges': 'bytes',
    'Cache-Control': 'private, max-age=1800',
  });
  for (const h of ['Content-Length', 'Content-Range']) {
    const v = upstream.headers.get(h);
    if (v) outHeaders.set(h, v);
  }

  if (isHead) {
    await upstream.body?.cancel();
    const contentRange = upstream.headers.get('Content-Range');
    const totalMatch = contentRange?.match(/\/(\d+)$/);
    if (totalMatch?.[1]) {
      outHeaders.set('Content-Length', totalMatch[1]);
      outHeaders.delete('Content-Range');
    }
    return new Response(null, { status: 200, headers: outHeaders });
  }

  return new Response(upstream.body, {
    status: upstream.status,
    headers: outHeaders,
  });
}

export async function onRequestGet({ request }) {
  return handleStreamRequest(request);
}

export async function onRequestHead({ request }) {
  return handleStreamRequest(request);
}
