// Cloudflare Worker: passes branham.org's sermon audio through unchanged,
// but labels it "audio/mp4". Garmin watches only accept audio downloads
// whose Content-Type is audio/*; the original host sends binary/octet-stream.
//
// Only sermons listed in our published catalog are relayed (hashes.txt,
// built by catalog/build_catalog.py), and each client IP is rate limited,
// so this can't be used as a general relay for the origin's files.
// Path layout must match AUDIO_RE in build_catalog.py and
// Library.audioUrl on the watch:  /repo/<3 hex>/<128 hex>.m4a

const ORIGIN = "https://d21kl6o5a7faj0.cloudfront.net";
const ALLOWLIST_URL = "https://philmavedzenge.github.io/the-table-garmin/hashes.txt";
const PATH_RE = /^\/repo\/([0-9a-f]{3})\/([0-9a-f]{128})\.m4a$/;
const RANGE_RE = /^bytes=\d*-\d*$/;
const ALLOWLIST_TTL_MS = 60 * 60 * 1000;

let allowlist = null;
let allowlistAt = 0;

async function getAllowlist() {
  if (allowlist && Date.now() - allowlistAt < ALLOWLIST_TTL_MS) return allowlist;
  const res = await fetch(ALLOWLIST_URL, { cf: { cacheTtl: 3600, cacheEverything: true } });
  if (!res.ok) {
    if (allowlist) return allowlist; // keep using the last good list
    throw new Error("allowlist unavailable: " + res.status);
  }
  const text = await res.text();
  allowlist = new Set(text.split("\n").map((s) => s.trim()).filter((s) => /^[0-9a-f]{128}$/.test(s)));
  allowlistAt = Date.now();
  return allowlist;
}

function plain(status, text) {
  return new Response(text, {
    status,
    headers: {
      "Content-Type": "text/plain; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

export default {
  async fetch(request, env) {
    if (request.method !== "GET" && request.method !== "HEAD") {
      return plain(405, "Method not allowed");
    }
    const url = new URL(request.url);
    const m = PATH_RE.exec(url.pathname);
    if (!m || m[2].slice(0, 3) !== m[1]) {
      return plain(404, "Not found");
    }

    if (env.LIMITER) {
      const ip = request.headers.get("CF-Connecting-IP") || "unknown";
      const { success } = await env.LIMITER.limit({ key: ip });
      if (!success) return plain(429, "Too many requests");
    }

    let allowed;
    try {
      allowed = await getAllowlist();
    } catch (e) {
      return plain(503, "Catalog unavailable, try again later");
    }
    if (!allowed.has(m[2])) {
      return plain(404, "Not found");
    }

    const headers = new Headers();
    const range = request.headers.get("Range");
    if (range && RANGE_RE.test(range)) headers.set("Range", range); // single range only

    let upstream;
    try {
      upstream = await fetch(ORIGIN + url.pathname, {
        method: request.method,
        headers,
        cf: {
          cacheEverything: true,
          cacheTtlByStatus: { "200-299": 86400, "404": 60, "400-499": 0, "500-599": 0 },
        },
      });
    } catch (e) {
      return plain(502, "Upstream unavailable");
    }

    if (!upstream.ok) {
      return plain(upstream.status === 404 ? 404 : 502, "Upstream error " + upstream.status);
    }

    const out = new Headers({
      "Content-Type": "audio/mp4",
      "X-Content-Type-Options": "nosniff",
    });
    for (const h of ["Content-Length", "Content-Range", "Accept-Ranges", "ETag", "Last-Modified"]) {
      const v = upstream.headers.get(h);
      if (v) out.set(h, v);
    }
    return new Response(upstream.body, { status: upstream.status, headers: out });
  },
};
