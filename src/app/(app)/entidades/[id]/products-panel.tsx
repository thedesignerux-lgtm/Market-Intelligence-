import { createClient } from "@/lib/supabase/server";
import { ProductsForm } from "./products-form";

/** Marcas y categorías de producto de una tienda o distribuidor. */
export async function ProductsSection({ entityId, canEdit }: { entityId: string; canEdit: boolean }) {
  const supabase = await createClient();
  const [brands, categories, mineBrands, mineCategories] = await Promise.all([
    supabase.from("brands").select("id, name").order("name"),
    supabase.from("product_categories").select("id, name").order("sort"),
    supabase.from("entity_brands").select("brand_id").eq("entity_id", entityId),
    supabase.from("entity_product_categories").select("category_id").eq("entity_id", entityId),
  ]);
  const failed = Boolean(brands.error || categories.error || mineBrands.error || mineCategories.error);
  const brandIds = (mineBrands.data ?? []).map((r) => r.brand_id as string);
  const categoryIds = (mineCategories.data ?? []).map((r) => r.category_id as string);
  const brandList = brands.data ?? [];
  const categoryList = categories.data ?? [];

  const tags = (list: { id: string; name: string }[], ids: string[], empty: string) =>
    ids.length === 0 ? (
      <span className="tag bg-paper text-ink-soft">{empty}</span>
    ) : (
      list
        .filter((o) => ids.includes(o.id))
        .map((o) => (
          <span key={o.id} className="tag bg-pine-wash text-pine-strong">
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
