const ALLOWED_IMAGE_HOSTS = new Set([
  'i.ytimg.com',
  'img.youtube.com',
  'lh3.googleusercontent.com',
  'yt3.ggpht.com',
  'yt3.googleusercontent.com',
]);

export async function onRequestGet({ request }) {
  const reqUrl = new URL(request.url);
  const rawTarget = (reqUrl.searchParams.get('u') || '').trim();
  let target;
  try {
    target = new URL(rawTarget);
  } catch {
    return new Response('Invalid image URL', { status: 400 });
  }

  if (
    target.protocol !== 'https:' ||
    !ALLOWED_IMAGE_HOSTS.has(target.hostname.toLowerCase())
  ) {
    return new Response('Disallowed image host', { status: 403 });
  }

  const upstream = await fetch(target.toString(), {
    headers: {
      'Accept': 'image/webp,image/jpeg,image/png,image/*;q=0.8',
    },
    cf: { cacheEverything: true, cacheTtl: 604800 },
  });

  if (!upstream.ok) {
    return new Response('Image unavailable', { status: upstream.status });
  }

  const contentType = upstream.headers.get('Content-Type') || 'image/jpeg';
  if (!contentType.toLowerCase().startsWith('image/')) {
    return new Response('Unsupported media type', { status: 415 });
  }

  return new Response(upstream.body, {
    status: 200,
    headers: {
      'Content-Type': contentType,
      'Cache-Control': 'public, max-age=604800, immutable',
    },
  });
}
