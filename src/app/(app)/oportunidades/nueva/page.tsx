import Link from "next/link";
import { redirect } from "next/navigation";
import { ErrorNote, PageHeader } from "@/components/ui";
import { DISCIPLINES } from "@/lib/labels";
import { canEditCrm, getSession } from "@/lib/session";
import { createClient } from "@/lib/supabase/server";
import { createOpportunity } from "../actions";

export const metadata = { title: "Nueva oportunidad" };

type Params = Record<string, string | string[] | undefined>;
const one = (v: string | string[] | undefined) => (Array.isArray(v) ? v[0] : v)?.trim() || undefined;

export default async function NewOpportunityPage({ searchParams }: { searchParams: Promise<Params> }) {
  const session = await getSession();
  if (!canEditCrm(session.role)) redirect("/oportunidades");
  const sp = await searchParams;
  const q = one(sp.q)?.slice(0, 80);
  const clubId = one(sp.club);
  const error = one(sp.error);
  const supabase = await createClient();
  const clubs = () =>
    supabase.from("entities").select("id, name, address, geom, municipality_code").in("entity_type", ["club", "asociacion", "comunidad"]).is("merged_into", null);

  const club = clubId && /^[0-9a-f-]{36}$/i.test(clubId) ? (await clubs().eq("id", clubId).maybeSingle()).data : null;
  const found =
    !club && q
      ? ((await clubs().ilike("name", `%${q.replace(/[%_\\]/g, "\\$&")}%`).order("name").limit(25)).data ?? [])
      : [];
  const [brands, categories] = club
    ? await Promise.all([
        supabase.from("brands").select("id, name").order("name"),
        supabase.from("product_categories").select("id, name").order("sort"),
      ])
    : [null, null];
  // La API devuelve como mucho 1.000 filas por consulta.
  const catalog: string[] = [];
  if (club) {
    for (let from = 0; from < 20000; from += 1000) {
      const { data } = await supabase.from("catalog_products").select("name").order("name").order("id").range(from, from + 999);
      catalog.push(...(data ?? []).map((p) => p.name as string));
      if (!data || data.length < 1000) break;
    }
  }

  return (
    <main className="mx-auto max-w-[720px] px-4 py-6 md:px-8">
      <PageHeader title="Nueva oportunidad" description="Qué pide un club. Las tiendas se ordenan por marca, categoría y cercanía." />

      {!club ? (
        <>
          <form action="/oportunidades/nueva" className="mt-5 flex flex-wrap items-end gap-2">
            <label className="flex flex-1 flex-col gap-1">
              <span className="label">Club</span>
              <input name="q" defaultValue={q ?? ""} className="field" placeholder="Nombre del club" required minLength={2} />
            </label>
            <button className="btn-secondary">Buscar</button>
          </form>
          {q && (
            <ul className="panel mt-4 divide-y divide-line">
              {found.length === 0 && <li className="px-4 py-3 text-ink-soft">Ningún club con ese nombre.</li>}
              {found.map((c) => (
                <li key={c.id} className="px-4 py-2.5">
                  <Link href={`/oportunidades/nueva?club=${c.id}`} className="font-medium hover:underline">
                    {c.name}
                  </Link>
                  <div className="text-[12px] text-ink-soft">
                    {[c.address, !c.geom && (c.municipality_code ? "Ubicación aproximada (municipio)" : "Sin ubicación: no se puede calcular el ranking")].filter(Boolean).join(" · ")}
                  </div>
                </li>
              ))}
            </ul>
          )}
        </>
      ) : (
        <form action={createOpportunity} className="panel mt-5 flex flex-col gap-4 p-5">
          <input type="hidden" name="club" value={club.id} />
          <p>
            <span className="font-medium">{club.name}</span>{" "}
            <Link href="/oportunidades/nueva" className="text-[13px] text-atlantic underline">
              Cambiar
            </Link>
          </p>
          {!club.geom &&
            (club.municipality_code ? (
              <p className="text-[13px] text-ink-soft">Este club no tiene dirección en el mapa: las distancias se medirán desde su municipio.</p>
            ) : (
              <ErrorNote>Este club no tiene ubicación, así que no habrá ranking.</ErrorNote>
            ))}
          {error && (
            <ErrorNote>
              {error === "datos" ? "Revisa los campos." : error === "categoria" ? "Elige una categoría." : "No se pudo guardar. Inténtalo de nuevo."}
            </ErrorNote>
          )}
          <label className="flex flex-col gap-1">
            <span className="label">Producto</span>
            <input name="product" className="field" required minLength={3} maxLength={200} placeholder="Ej.: casco de carretera" list="catalogo" />
            {catalog.length > 0 && (
              <>
                <datalist id="catalogo">
                  {[...new Set(catalog)].map((name) => (
                    <option key={name} value={name} />
                  ))}
                </datalist>
                <span className="text-[12px] text-ink-soft">
                  Puedes elegir un producto del catálogo de GROPO: completa la marca y la categoría si las dejas vacías.
                </span>
              </>
            )}
          </label>
          <div className="grid gap-4 sm:grid-cols-2">
            <label className="flex flex-col gap-1">
              <span className="label">Categoría</span>
              <select name="category" className="field" defaultValue="">
                <option value="">La del catálogo o elige una</option>
                {categories?.data?.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name}
                  </option>
                ))}
              </select>
            </label>
            <label className="flex flex-col gap-1">
              <span className="label">Marca (opcional)</span>
              <select name="brand" className="field" defaultValue="">
                <option value="">Cualquiera</option>
                {brands?.data?.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.name}
                  </option>
                ))}
              </select>
            </label>
            <label className="flex flex-col gap-1">
              <span className="label">Modalidad (opcional)</span>
              <select name="discipline" className="field" defaultValue="">
                <option value="">Sin indicar</option>
                {Object.entries(DISCIPLINES).map(([id, label]) => (
                  <option key={id} value={id}>
                    {label}
                  </option>
                ))}
              </select>
            </label>
            <label className="flex flex-col gap-1">
              <span className="label">Unidades (opcional)</span>
              <input type="number" name="units" min={1} max={10000} className="field" />
            </label>
            <label className="flex flex-col gap-1">
              <span className="label">Plazo (opcional)</span>
              <input type="date" name="deadline" className="field" />
            </label>
          </div>
          <div>
            <button className="btn-secondary">Guardar y ver tiendas</button>
          </div>
        </form>
      )}
    </main>
  );
}
