// Fase 3: lee las webs de las tiendas y guarda lo que sugieren. Con tres argumentos solo mide, sin tocar la base de datos.
// Desde un entorno con proxy, añadir NODE_USE_ENV_PROXY=1.
import { readFile, writeFile } from "node:fs/promises";
import { findBrands, findCategories, classifyBusiness, findDisciplines, parsePage, pickLinks, type BrandRef, type Page, type Suggestion } from "../src/lib/domain/enriquecimiento";
import { loadConfig } from "./config";
import { createPool } from "./db";
import { siteReader } from "./sources/web";

const [input, output, brandsFile] = process.argv.slice(2);
const measuring = Boolean(input);
if (measuring && (!output || !brandsFile)) {
  console.error("Uso: npm run enriquecer                (lee las tiendas de la base de datos y guarda las sugerencias)\n     npm run enriquecer -- <muestra.tsv> <informe.json> <marcas.json>   (solo mide)");
  process.exit(2);
}
const db = measuring ? null : createPool(loadConfig().DATABASE_URL);
const brands: BrandRef[] = db
  ? (await db.query<BrandRef>("select id, name, aliases from public.brands")).rows
  : (JSON.parse(await readFile(brandsFile!, "utf8")) as BrandRef[]);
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

// Tiendas activas y no descartadas que tienen web.
const lines = db
  ? (
      await db.query<{ line: string }>(`
        select e.id::text || E'\\t' || regexp_replace(e.name, '[\\t\\n]', ' ', 'g') || E'\\t' || regexp_replace(c.value, '[\\t\\n]', '', 'g') as line
          from public.entities e
          join lateral (select value from public.contact_points where entity_id = e.id and kind = 'website' order by id limit 1) c on true
          left join public.store_validations v on v.entity_id = e.id
         where e.entity_type = 'comercio' and e.merged_into is null and coalesce(v.status, '') <> 'descartada'`)
    ).rows.map((r) => r.line)
  : (await readFile(input!, "utf8")).split("\n").filter(Boolean);

type Result = Awaited<ReturnType<typeof analyze>>;

/** Solo se guardan las señales de confianza alta. */
async function save(r: Result) {
  if (!db) return;
  const ok = "brands" in r ? r : null;
  const high = (list: Suggestion[] | undefined) => JSON.stringify((list ?? []).filter((s) => s.confidence === "alta"));
  await db.query("select public.apply_web_read($1, $2, $3, $4, $5, $6, $7)", [
    r.id, r.web, "error" in r ? r.error : null, ok?.business ?? null, high(ok?.brands), high(ok?.categories), high(ok?.disciplines),
  ]);
}

const results: Result[] = new Array(lines.length);
let next = 0;
let failed = 0;
await Promise.all(Array.from({ length: 8 }, async () => {
  while (next < lines.length) {
    const i = next++;
    results[i] = await analyze(lines[i]!);
    try {
      await save(results[i]!);
    } catch (err) {
      failed++;
      console.error(`No se pudo guardar ${results[i]!.id}: ${(err as Error).message}`);
    }
  }
}));
const readOk = results.filter((r) => !("error" in r)).length;
if (db) {
  await db.end();
  console.log(`${results.length} tiendas · ${readOk} leídas · ${failed} sin guardar`);
  if (failed) process.exit(1);
} else {
  await writeFile(output!, JSON.stringify(results, null, 1));
  console.log(`${results.length} tiendas analizadas → ${output}`);
}
