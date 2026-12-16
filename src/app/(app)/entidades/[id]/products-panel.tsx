import { formatDate } from "@/lib/labels";
import { createClient } from "@/lib/supabase/server";
import { ProductsForm } from "./products-form";

/** Marcas y categorías de producto de una tienda o distribuidor. */
export async function ProductsSection({ entityId, canEdit }: { entityId: string; canEdit: boolean }) {
  const supabase = await createClient();
  const [brands, categories, mineBrands, mineCategories, web] = await Promise.all([
    supabase.from("brands").select("id, name").order("name"),
    supabase.from("product_categories").select("id, name").order("sort"),
    supabase.from("entity_brands").select("brand_id, origin").eq("entity_id", entityId),
    supabase.from("entity_product_categories").select("category_id, origin").eq("entity_id", entityId),
    supabase.from("entity_web_reads").select("url, business, read_at").eq("entity_id", entityId).eq("status", "leida").maybeSingle(),
  ]);
  const failed = Boolean(brands.error || categories.error || mineBrands.error || mineCategories.error);
  const brandIds = (mineBrands.data ?? []).map((r) => r.brand_id as string);
  const categoryIds = (mineCategories.data ?? []).map((r) => r.category_id as string);
  const brandList = brands.data ?? [];
  // Lo leído de la web que nadie ha confirmado todavía.
  const suggested = new Set([
    ...(mineBrands.data ?? []).filter((r) => r.origin === "auto").map((r) => r.brand_id as string),
    ...(mineCategories.data ?? []).filter((r) => r.origin === "auto").map((r) => r.category_id as string),
  ]);
  const categoryList = categories.data ?? [];

  const tags = (list: { id: string; name: string }[], ids: string[], empty: string) =>
    ids.length === 0 ? (
      <span className="tag bg-paper text-ink-soft">{empty}</span>
    ) : (
      list
        .filter((o) => ids.includes(o.id))
        .map((o) => (
          <span key={o.id} className={suggested.has(o.id) ? "tag border border-dashed border-ink-soft bg-transparent text-ink" : "tag bg-pine-wash text-pine-strong"}>
            {o.name}
          </span>
        ))
    );

  return (
    <section aria-labelledby="productos" className="panel flex flex-col gap-3 p-4">
      <h2 id="productos" className="text-[16px] font-semibold">
        Marcas y productos
      </h2>
      {failed ? (
        <p className="text-[13px] text-danger">No se pudieron cargar las marcas y productos. Recarga la página.</p>
      ) : (
        <>
          {web.data?.business === "solo_alquiler" && (
            <p className="text-[13px] text-danger">Aviso: la web parece de solo alquiler o tours. Comprueba si vende antes de contactar.</p>
          )}
          {suggested.size > 0 && web.data && (
            <p className="text-[13px] text-ink-soft">
              Con borde discontinuo: sugerencias leídas de{" "}
              <a href={web.data.url as string} target="_blank" rel="noreferrer noopener" className="text-atlantic">
                su web
              </a>{" "}
              el {formatDate(web.data.read_at as string)}, sin confirmar. Al guardar la edición quedan confirmadas.
            </p>
          )}
          <div>
            <p className="label">Marcas</p>
            <div className="mt-1 flex flex-wrap gap-1">{tags(brandList, brandIds, "Sin marcas")}</div>
          </div>
          <div>
            <p className="label">Categorías de producto</p>
            <div className="mt-1 flex flex-wrap gap-1">{tags(categoryList, categoryIds, "Sin categorías")}</div>
          </div>
          {canEdit && (
            <details className="border-t border-line pt-3">
              <summary className="cursor-pointer text-[13px] text-atlantic">Editar marcas y productos</summary>
              <div className="mt-3">
                <ProductsForm
                  // Se vuelve a montar tras guardar para que las casillas reflejen lo guardado.
                  key={`${brandIds.join()}|${categoryIds.join()}`}
                  entityId={entityId}
                  brands={brandList}
                  categories={categoryList}
                  selectedBrands={brandIds}
                  selectedCategories={categoryIds}
                />
              </div>
            </details>
          )}
        </>
      )}
    </section>
  );
}
