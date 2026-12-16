"use client";

import { useState } from "react";

interface Option {
  id: string;
  name: string;
}

export interface CatalogItem {
  name: string;
  category_id: string | null;
  brand_id: string;
}

/** Categoría, marca y producto: la lista de productos del catálogo sigue lo elegido en los dos desplegables. */
export function ProductFields({ categories, brands, catalog }: { categories: Option[]; brands: Option[]; catalog: CatalogItem[] }) {
  const [category, setCategory] = useState("");
  const [brand, setBrand] = useState("");
  const names = [
    ...new Set(
      catalog.filter((p) => (!category || p.category_id === category) && (!brand || p.brand_id === brand)).map((p) => p.name),
    ),
  ];

  return (
    <>
      <div className="grid gap-4 sm:grid-cols-2">
        <label className="flex flex-col gap-1">
          <span className="label">Categoría</span>
          <select name="category" className="field" value={category} onChange={(e) => setCategory(e.target.value)}>
            <option value="">La del catálogo o elige una</option>
            {categories.map((c) => (
              <option key={c.id} value={c.id}>
                {c.name}
              </option>
            ))}
          </select>
        </label>
        <label className="flex flex-col gap-1">
          <span className="label">Marca (opcional)</span>
          <select name="brand" className="field" value={brand} onChange={(e) => setBrand(e.target.value)}>
            <option value="">Cualquiera</option>
            {brands.map((b) => (
              <option key={b.id} value={b.id}>
                {b.name}
              </option>
            ))}
          </select>
        </label>
      </div>
      <label className="flex flex-col gap-1">
        <span className="label">Producto</span>
        <input name="product" className="field" required minLength={3} maxLength={200} placeholder="Ej.: casco de carretera" list="catalogo" />
        <datalist id="catalogo">
          {names.map((name) => (
            <option key={name} value={name} />
          ))}
        </datalist>
        {catalog.length > 0 && (
          <span className="text-[12px] text-ink-soft">
            {names.length === 0
              ? "El catálogo de GROPO no tiene productos con esa categoría y marca. Escribe el nombre."
              : `${names.length} productos del catálogo de GROPO para esta selección. También puedes escribir otro.`}
          </span>
        )}
      </label>
    </>
  );
}
