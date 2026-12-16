// Fase 4: copia el catálogo publicado de GROPO a través de su API de solo lectura.
// Necesita DATABASE_URL, CONTACT y CATALOG_API_KEY. GROPO_URL es opcional.
import { catalogCategory } from "../src/lib/domain/catalogo";
import { loadConfig, userAgent } from "./config";
import { createPool } from "./db";

interface Product {
  id: string;
  name: string;
  brand: string;
  categories: string[];
  slug: string | null;
}

const config = loadConfig();
const key = process.env.CATALOG_API_KEY;
if (!key) {
  console.error("Falta CATALOG_API_KEY.");
  process.exit(2);
}
const base = process.env.GROPO_URL || "https://www.gropo.es";

const products: (Product & { category_id: string | null })[] = [];
let cursor: string | null = "";
for (let page = 0; cursor !== null; page++) {
  if (page > 500) throw new Error("Demasiadas páginas: se detiene la copia.");
  const res: Response = await fetch(`${base}/api/v1/partner/catalog?cursor=${encodeURIComponent(cursor)}`, {
    headers: { authorization: `Bearer ${key}`, "user-agent": userAgent(config) },
    signal: AbortSignal.timeout(30_000),
    redirect: "error",
  });
  if (!res.ok) throw new Error(`GROPO respondió ${res.status}`);
  const { data } = (await res.json()) as { data: { products: Product[]; next: string | null } };
  products.push(...data.products.map((p) => ({ ...p, category_id: catalogCategory(p.categories) })));
  cursor = data.next;
}

const db = createPool(config.DATABASE_URL);
const { rows } = await db.query<{ total: number }>("select public.apply_catalog($1::jsonb) as total", [JSON.stringify(products)]);
await db.end();
console.log(`${rows[0]!.total} productos copiados · ${products.filter((p) => !p.category_id).length} sin categoría`);
