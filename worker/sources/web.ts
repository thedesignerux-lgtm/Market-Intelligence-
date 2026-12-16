// Lectura prudente de la web de una tienda: respeta robots.txt, no entra en direcciones internas
// y limita tamaño, tiempo y redirecciones.
import { lookup } from "node:dns/promises";
import { BlockList, isIP } from "node:net";

const blocked = new BlockList();
for (const [ip, bits] of [["0.0.0.0", 8], ["10.0.0.0", 8], ["100.64.0.0", 10], ["127.0.0.0", 8], ["169.254.0.0", 16], ["172.16.0.0", 12], ["192.0.0.0", 24], ["192.168.0.0", 16], ["198.18.0.0", 15], ["224.0.0.0", 3]] as const) {
  blocked.addSubnet(ip, bits, "ipv4");
}
for (const [ip, bits] of [["::", 127], ["64:ff9b::", 96], ["fc00::", 7], ["fe80::", 10], ["ff00::", 8]] as const) {
  blocked.addSubnet(ip, bits, "ipv6");
}

export function isPublicAddress(address: string): boolean {
  const v4 = address.toLowerCase().startsWith("::ffff:") ? address.slice(7) : address;
  const family = isIP(v4);
  return family !== 0 && !blocked.check(v4, family === 4 ? "ipv4" : "ipv6");
}

async function assertPublic(url: URL): Promise<void> {
  if (!/^https?:$/.test(url.protocol) || (url.port && !["80", "443"].includes(url.port))) throw new Error("dirección no admitida");
  const host = url.hostname.replace(/^\[|\]$/g, "");
  const found = isIP(host) ? [{ address: host }] : await lookup(host, { all: true });
  if (!found.length || found.some((a) => !isPublicAddress(a.address))) throw new Error("dirección interna");
}

const MAX_BYTES = 1_500_000;

async function get(start: string, userAgent: string): Promise<{ status: number; url: string; type: string; body: string }> {
  let url = new URL(start);
  for (let hop = 0; hop <= 4; hop++) {
    await assertPublic(url);
    const res = await fetch(url, { redirect: "manual", signal: AbortSignal.timeout(15_000), headers: {
      "User-Agent": userAgent,
      Accept: "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
      "Accept-Language": "es-ES,es;q=0.9,ca;q=0.8,en;q=0.7",
    } });
    const next = res.headers.get("location");
    if (res.status >= 300 && res.status < 400 && next) {
      await res.body?.cancel();
      url = new URL(next, url);
      continue;
    }
    const chunks: Uint8Array[] = [];
    let size = 0;
    for await (const chunk of res.body ?? []) {
      chunks.push(chunk as Uint8Array);
      size += (chunk as Uint8Array).length;
      if (size >= MAX_BYTES) break;
    }
    const bytes = Buffer.concat(chunks);
    const type = res.headers.get("content-type") ?? "";
    const charset = /charset=([\w-]+)/i.exec(type)?.[1] ?? /<meta[^>]+charset=["']?([\w-]+)/i.exec(bytes.subarray(0, 2000).toString("latin1"))?.[1] ?? "utf-8";
    let body: string;
    try {
      body = new TextDecoder(charset).decode(bytes);
    } catch {
      body = bytes.toString("utf8");
    }
    return { status: res.status, url: url.href, type, body };
  }
  throw new Error("demasiadas redirecciones");
}

/** Reintenta una vez los fallos pasajeros (tiempo agotado, corte o error del servidor). Un 403 o 429 se respeta. */
async function getWithRetry(url: string, userAgent: string) {
  try {
    const res = await get(url, userAgent);
    if (![500, 502, 503, 504].includes(res.status)) return res;
  } catch (err) {
    if (/dirección/.test((err as Error).message)) throw err;
  }
  await new Promise((r) => setTimeout(r, 1500));
  return get(url, userAgent);
}

/** La dirección guardada a veces falla solo por el «www.» o el certificado: probamos sus variantes. */
function variants(url: URL): string[] {
  const other = new URL(url.href);
  other.hostname = url.hostname.startsWith("www.") ? url.hostname.slice(4) : `www.${url.hostname}`;
  const plain = new URL(url.href);
  plain.protocol = "http:";
  return [url.href, other.href, plain.href];
}

/** ¿Permite robots.txt leer esta ruta? Grupo «*» o el nuestro; manda la regla más larga. */
export function robotsAllows(robots: string, path: string, agent = "marketintelligence"): boolean {
  const groups: { agents: string[]; rules: { allow: boolean; path: string }[] }[] = [];
  let open = false;
  for (const line of robots.split(/\r?\n/)) {
    const m = /^\s*([a-z-]+)\s*:\s*([^#]*)/i.exec(line);
    if (!m) continue;
    const key = m[1]!.toLowerCase();
    const value = m[2]!.trim();
    if (key === "user-agent") {
      if (!open) groups.push({ agents: [], rules: [] });
      groups.at(-1)!.agents.push(value.toLowerCase());
      open = true;
    } else if (key === "allow" || key === "disallow") {
      open = false;
      if (value) groups.at(-1)?.rules.push({ allow: key === "allow", path: value });
    }
  }
  const own = groups.filter((g) => g.agents.some((a) => a !== "*" && agent.includes(a)));
  const rules = (own.length ? own : groups.filter((g) => g.agents.includes("*"))).flatMap((g) => g.rules);
  const matches = rules.filter((r) => {
    const re = r.path.replace(/[.+?^{}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*");
    return new RegExp(`^${re}`).test(path);
  });
  matches.sort((a, b) => b.path.length - a.path.length || Number(b.allow) - Number(a.allow));
  return matches[0]?.allow ?? true;
}

/** Devuelve el lector de páginas de un sitio. Lee su robots.txt una sola vez. */
export function siteReader(userAgent: string) {
  const robots = new Map<string, string>();
  async function readOne(address: string): Promise<{ url: string; html: string }> {
    const url = new URL(/^https?:\/\//i.test(address) ? address : `https://${address}`);
    const rules = async (u: URL) => {
      if (!robots.has(u.origin)) {
        const r = await getWithRetry(`${u.origin}/robots.txt`, userAgent);
        // Sin robots.txt (4xx) se puede leer; con error del servidor, no.
        if (r.status >= 500) throw new Error("robots.txt no disponible");
        robots.set(u.origin, r.status === 200 && !/html/i.test(r.type) ? r.body : "");
      }
      return robots.get(u.origin)!;
    };
    const check = async (u: URL) => {
      if (!robotsAllows(await rules(u), u.pathname + u.search)) throw new Error("robots.txt no lo permite");
    };
    await check(url);
    const res = await getWithRetry(url.href, userAgent);
    if (new URL(res.url).origin !== url.origin) await check(new URL(res.url));
    if (res.status !== 200) throw new Error(`HTTP ${res.status}`);
    if (!/html/i.test(res.type)) throw new Error("no es una página");
    return { url: res.url, html: res.body };
  };

  return async function read(address: string): Promise<{ url: string; html: string }> {
    const url = new URL(/^https?:\/\//i.test(address) ? address : `https://${address}`);
    let first: unknown;
    for (const candidate of variants(url)) {
      try {
        return await readOne(candidate);
      } catch (err) {
        first ??= err;
        // Solo se cambia de variante si no se llegó a la web; una negativa del sitio se respeta.
        if (/HTTP [34]|robots|interna|admitida|no es una página/.test((err as Error).message)) break;
      }
    }
    throw first;
  };
}
