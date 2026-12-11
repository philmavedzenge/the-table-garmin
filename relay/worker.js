// Cloudflare Worker: passes branham.org's sermon audio through unchanged,
// but labels it "audio/mp4". Garmin watches only accept audio downloads
// whose Content-Type is audio/*; the original host sends binary/octet-stream.
//
// Only the exact audio file layout is allowed, so this can't be used to
// fetch anything else:  /repo/<3 hex>/<128 hex>.m4a

const ORIGIN = "https://d21kl6o5a7faj0.cloudfront.net";
const PATH_RE = /^\/repo\/([0-9a-f]{3})\/([0-9a-f]{128})\.m4a$/;

export default {
  async fetch(request) {
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method not allowed", { status: 405 });
    }
    const url = new URL(request.url);
    const m = PATH_RE.exec(url.pathname);
    if (!m || m[2].slice(0, 3) !== m[1]) {
      return new Response("Not found", { status: 404 });
    }

    const headers = new Headers();
    const range = request.headers.get("Range");
    if (range) headers.set("Range", range);

    const upstream = await fetch(ORIGIN + url.pathname, {
      method: request.method,
      headers,
      cf: { cacheEverything: true, cacheTtl: 86400 },
    });

    const out = new Headers();
    for (const h of ["Content-Length", "Content-Range", "Accept-Ranges", "ETag", "Last-Modified"]) {
      const v = upstream.headers.get(h);
      if (v) out.set(h, v);
    }
    if (upstream.ok) out.set("Content-Type", "audio/mp4");
    return new Response(upstream.body, { status: upstream.status, headers: out });
  },
};
