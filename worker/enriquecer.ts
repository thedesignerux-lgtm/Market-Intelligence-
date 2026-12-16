// Fase 3, medición: lee las webs de una muestra y escribe lo que sugeriría, sin tocar la base de datos.
// Uso: npm run enriquecer -- muestra.tsv informe.json marcas.json   (columnas de la muestra: id, nombre, web).
// Desde un entorno con proxy, añadir NODE_USE_ENV_PROXY=1.
import { readFile, writeFile } from "node:fs/promises";
import { findBrands, findCategories, classifyBusiness, findDisciplines, parsePage, pickLinks, type BrandRef, type Page } from "../src/lib/domain/enriquecimiento";
import { siteReader } from "./sources/web";

const [input, output, brandsFile] = process.argv.slice(2);
if (!input || !output || !brandsFile) {
  console.error("Uso: npm run enriquecer -- <muestra.tsv> <informe.json> <marcas.json>");
  process.exit(2);
}
const brands = JSON.parse(await readFile(brandsFile, "utf8")) as BrandRef[];
const read = siteReader("Mozilla/5.0 (compatible; MarketIntelligence/0.1; +https://github.com/thedesignerux-lgtm/Market-Intelligence-)");
// Perfiles en plataformas o artículos: no son la web de la tienda y sus menús no dicen qué vende.
const NOT_OWN_SITE = /(^|\.)(facebook|instagram|twitter|youtube|tripadvisor|portalbici|comprarpormalaga|tuvozenpinares|paginasamarillas)\.[a-z]+$/;

async function analyze(line: string) {
  const [id, name, web] = line.split("\t") as [string, string, string];
  try {
    const host = new URL(/^https?:/i.test(web) ? web : `https://${web}`).hostname;
    if (NOT_OWN_SITE.test(host)) return { id, name, web, error: "no es su propia web" };
    const home = await read(web);
    const pages: Page[] = [parsePage(home.html, home.url)];
    for (const link of pickLinks(pages[0]!)) {
      try {
        const p = await read(link);
        pages.push(parsePage(p.html, p.url));
      } catch {
        // una página interior que falla no invalida la tienda
      }
    }
    const chars = pages.reduce((n, p) => n + p.text.length, 0);
    if (chars < 200) return { id, name, web, error: "sin texto legible (web hecha con JavaScript o vacía)" };
    return { id, name, web, pages: pages.length, business: classifyBusiness(pages), brands: findBrands(pages, brands), categories: findCategories(pages), disciplines: findDisciplines(pages) };
  } catch (err) {
    const e = err as Error & { cause?: { code?: string } };
    return { id, name, web, error: e.cause?.code ?? e.message };
  }
}

const lines = (await readFile(input, "utf8")).split("\n").filter(Boolean);
const results: Awaited<ReturnType<typeof analyze>>[] = new Array(lines.length);
let next = 0;
await Promise.all(Array.from({ length: 8 }, async () => {
  while (next < lines.length) {
    const i = next++;
    results[i] = await analyze(lines[i]!);
  }
}));
await writeFile(output, JSON.stringify(results, null, 1));
console.log(`${results.length} tiendas analizadas → ${output}`);
