// Fase 3: qué marcas, productos y modalidades dice la web de una tienda.
// Funciones puras: reciben HTML y devuelven sugerencias con su prueba. No escriben nada.
import { fold } from "./normalize";

export type Confidence = "alta" | "media";
export interface Suggestion {
  id: string;
  confidence: Confidence;
  evidence: string;
  url: string;
}
export interface Page {
  url: string;
  /** Texto visible. */
  text: string;
  /** Lo que la tienda destaca: título, descripción, encabezados y textos de enlace. */
  labels: string[];
  /** Posibles logotipos o enlaces de marca: alt de imagen, nombre de fichero y final de cada enlace. */
  marks: string[];
  links: { href: string; text: string }[];
}
export interface BrandRef {
  id: string;
  name: string;
  aliases?: string[];
}

/** Minúsculas, sin acentos ni signos, con un espacio a cada lado para buscar palabras completas. */
export const clean = (s: string) => ` ${fold(s).toLowerCase().replace(/[^a-z0-9]+/g, " ").trim()} `;

const ENTITIES: Record<string, string> = { amp: "&", nbsp: " ", quot: '"', apos: "'", lt: "<", gt: ">", aacute: "á", eacute: "é", iacute: "í", oacute: "ó", uacute: "ú", ntilde: "ñ", ccedil: "ç", uuml: "ü" };
const decode = (s: string) =>
  s.replace(/&(#x?[0-9a-f]+|[a-z]+);/gi, (m, c: string) => {
    if (c[0] !== "#") return ENTITIES[c.toLowerCase()] ?? " ";
    const n = c[1]?.toLowerCase() === "x" ? parseInt(c.slice(2), 16) : parseInt(c.slice(1), 10);
    return n > 0 && n < 0x110000 ? String.fromCodePoint(n) : " ";
  });
const strip = (s: string) => decode(s.replace(/<[^>]*>/g, " ")).replace(/\s+/g, " ").trim();
const attr = (tag: string, name: string) => {
  const m = tag.match(new RegExp(`\\s${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s>]+))`, "i"));
  return m ? decode(m[1] ?? m[2] ?? m[3] ?? "") : "";
};
const lastSegment = (path: string) => path.split(/[?#]/)[0]!.replace(/\/+$/, "").split("/").pop() ?? "";

const BRAND_SECTION = /(^|-)(marcas|marques|brands|markak)$/i;

export function parsePage(html: string, url: string): Page {
  const body = html.replace(/<!--[\s\S]*?-->/g, " ").replace(/<(script|style|noscript|svg|template)\b[\s\S]*?<\/\1\s*>/gi, " ");
  const labels: string[] = [];
  const marks: string[] = [];
  const links: Page["links"] = [];
  // Un texto largo o con cifras suele ser el nombre de un producto, no una sección de la tienda.
  const section = (t: string) => t.length <= 40 && !/\d/.test(t);
  for (const m of body.matchAll(/<(title|h[1-3])\b[^>]*>([\s\S]*?)<\/\1\s*>/gi)) {
    const t = strip(m[2]!);
    if (m[1]!.toLowerCase() === "title" || section(t)) labels.push(t);
  }
  for (const m of body.matchAll(/<meta\b[^>]*>/gi)) {
    if (/^(description|keywords)$/i.test(attr(m[0], "name"))) labels.push(attr(m[0], "content"));
  }
  for (const m of body.matchAll(/<a\b[^>]*>([\s\S]*?)<\/a\s*>/gi)) {
    const open = m[0].slice(0, m[0].indexOf(">") + 1);
    const text = strip(m[1]!);
    if (text && section(text)) labels.push(text);
    const href = attr(open, "href");
    let abs: URL;
    try {
      abs = new URL(href, url);
    } catch {
      continue;
    }
    if (!/^https?:$/.test(abs.protocol)) continue;
    links.push({ href: abs.href, text });
    // Solo enlaces propios: el final de un enlace externo (redes, plataformas) no dice qué vende.
    if (abs.host === new URL(url).host) {
      marks.push(lastSegment(abs.pathname));
      // En «…/marcas/cervelo/producto» la marca es el tramo que sigue a «marcas».
      const parts = abs.pathname.split("/");
      parts.forEach((part, i) => {
        if (BRAND_SECTION.test(part) && parts[i + 1]) marks.push(parts[i + 1]!);
      });
    }
  }
  for (const m of body.matchAll(/<img\b[^>]*>/gi)) {
    marks.push(attr(m[0], "alt"), lastSegment(attr(m[0], "data-src") || attr(m[0], "src")).replace(/\.[a-z0-9]+$/i, ""));
  }
  return { url, text: strip(body), labels: labels.filter(Boolean), marks: marks.filter(Boolean), links };
}

// Palabras corrientes, nombres o lugares: en el texto no prueban nada; solo cuentan como logotipo o enlace.
const AMBIGUOUS = new Set(["bh", "conor", "cube", "elite", "factor", "fizik", "focus", "fox", "ghost", "giant", "giro", "liv", "look", "msc", "ridley", "santa_cruz", "scott", "trek", "abus", "dahon", "kask", "oakley",
  "amat", "el_gallo", "ges", "hope", "inverse", "pivot", "shiro"]);
// Palabras que acompañan a un logotipo sin cambiar de qué marca es.
const LOGO_NOISE = /\b(logo|logotipo|marca|brand|bikes?|bicicletas?|cycling|bicycles?|oficial|png|jpg|webp|svg|white|black|blanco|negro|color|trans|horizontal|scaled|\d+x?\d*)\b/g;

export function findBrands(pages: Page[], brands: BrandRef[]): Suggestion[] {
  const found = new Map<string, Suggestion>();
  for (const b of brands) {
    const keys = [b.name, ...(b.aliases ?? [])].map(clean);
    for (const p of pages) {
      const mark = p.marks.find((m) => {
        const rest = clean(clean(m).replace(LOGO_NOISE, " "));
        return keys.includes(rest) || keys.includes(clean(m));
      });
      if (mark) {
        found.set(b.id, { id: b.id, confidence: "alta", evidence: `logotipo o enlace «${mark}»`, url: p.url });
        break;
      }
      if (AMBIGUOUS.has(b.id)) continue;
      // Una mención en la página de marcas de la tienda vale tanto como un logotipo.
      const brandPage = new URL(p.url).pathname.split("/").some((s) => BRAND_SECTION.test(s.replace(/\.[a-z]+$/i, "")));
      if (found.has(b.id) && !brandPage) continue;
      const text = clean(p.text);
      const key = keys.find((k) => text.includes(k));
      if (key) {
        const i = text.indexOf(key);
        found.set(b.id, { id: b.id, confidence: brandPage ? "alta" : "media", evidence: `«…${text.slice(Math.max(0, i - 50), i + key.length + 50).trim()}…»`, url: p.url });
        if (brandPage) break;
      }
    }
  }
  return [...found.values()];
}

// Términos en castellano, catalán, gallego, euskera e inglés, ya sin acentos.
const CATEGORY_TERMS: Record<string, string> = {
  bicicletas: "bicicletas?|bicicletes|bikes|bicycles|bizikletak",
  ebikes: "e ?bikes?|ebikes?|(bicicletas?|bicicletes) electri\\w+|electric bikes?",
  componentes: "componentes|components|transmision|recambios|repuestos|recanvis|spare parts",
  ruedas: "ruedas|rodes|wheels|wheelsets?",
  neumaticos: "neumaticos|cubiertas|cobertes|tubeless|tyres|tires|camaras de aire",
  cascos: "cascos|cascs|helmets?",
  gafas: "gafas|ulleres|sunglasses|eyewear",
  ropa: "ropa|maillots?|culottes?|roba|textil|equipacion\\w*|apparel|clothing",
  calzado: "zapatillas|sabatilles|calzado|shoes",
  accesorios: "accesorios|accessoris|accessories|complementos",
  bolsas: "alforjas|bikepacking|alforges|panniers",
  electronica: "gps|ciclocomputador\\w*|cuentakilometros|potenciometros?|electronica",
  rodillos: "rodillos?|corrons|smart trainers?|turbo trainers?",
  nutricion: "nutricion|nutricio|nutrition|barritas|geles energeticos|isotonic\\w*",
  herramientas: "herramientas|eines|tools|lubricantes",
};
const DISCIPLINE_TERMS: Record<string, string> = {
  carretera: "(bicicletas? |ciclismo )?de carretera|road bikes?|road cycling|carretera",
  mtb: "mtb|btt|mountain ?bikes?|bicicletas? de montana",
  gravel: "gravel",
  ebike: "e ?bikes?|ebikes?|(bicicletas?|bicicletes) electri\\w+|electric bikes?",
  bmx: "bmx",
  ciclocross: "ciclo ?cross",
  enduro_dh: "enduro|downhill|descenso",
  cicloturismo: "cicloturismo|cicloturisme|cycle touring|bikepacking",
  triatlon: "triatlon|triatlo|triathlon",
  urbano: "urban\\w*|de ciudad|city bikes?|plegables?|folding",
};

const RENTAL = / (alquiler|alquilar|alquila|lloguer|rent|rental|rentals|tour|tours|huren) /;

/** El título o la descripción anuncian alquiler o rutas: quizá no venda. Es un aviso para revisarlo, no una decisión. */
export function looksLikeRental(home: Page, url: string): boolean {
  return /alquiler|lloguer|rental|rentabike|biketours?/i.test(new URL(url).host) || RENTAL.test(clean(home.labels.slice(0, 2).join(" ")));
}

/** «alta» = la tienda lo destaca (menú, título, encabezado). Si solo aparece en el texto, no se sugiere. */
function findTerms(pages: Page[], terms: Record<string, string>): Suggestion[] {
  const out: Suggestion[] = [];
  for (const [id, pattern] of Object.entries(terms)) {
    const re = new RegExp(` (?:${pattern}) `);
    for (const p of pages) {
      // Alquilar o hacer rutas no es vender: esas etiquetas no cuentan.
      const label = p.labels.find((l) => re.test(clean(l)) && !RENTAL.test(clean(l)));
      if (label) {
        out.push({ id, confidence: "alta", evidence: `«${label.slice(0, 80)}»`, url: p.url });
        break;
      }
    }
  }
  return out;
}

export const findCategories = (pages: Page[]) => findTerms(pages, CATEGORY_TERMS);
export const findDisciplines = (pages: Page[]) => findTerms(pages, DISCIPLINE_TERMS);

/** Páginas interiores que merece la pena leer: primero las de marcas, luego las de productos. */
export function pickLinks(home: Page, max = 2): string[] {
  const host = new URL(home.url).host;
  const score = (l: Page["links"][number]) => {
    const s = clean(`${l.text} ${lastSegment(new URL(l.href).pathname)}`);
    return / (marcas|marques|brands|markak) /.test(s) ? 3 : / (tienda|botiga|shop|productos|productes|bicicletas|bicicletes|bikes) /.test(s) ? 2 : 0;
  };
  const best = home.links
    .filter((l) => new URL(l.href).host === host && !/\.(pdf|jpe?g|png|zip|webp)($|\?)/i.test(l.href))
    .map((l) => ({ href: l.href.split("#")[0]!, s: score(l) }))
    .filter((l) => l.s > 0 && l.href !== home.url)
    .sort((a, b) => b.s - a.s);
  return [...new Set(best.map((l) => l.href))].slice(0, max);
}
