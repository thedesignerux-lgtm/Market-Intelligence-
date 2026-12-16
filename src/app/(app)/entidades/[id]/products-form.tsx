"use client";
import { useActionState, useState } from "react";
import { setProducts, type ActionResult } from "./actions";

interface Option {
  id: string;
  name: string;
}

const plain = (s: string) => s.normalize("NFD").replace(/\p{Diacritic}/gu, "").toLowerCase();

export function ProductsForm({
  entityId,
  brands,
  categories,
  selectedBrands,
  selectedCategories,
}: {
  entityId: string;
  brands: Option[];
  categories: Option[];
  selectedBrands: string[];
  selectedCategories: string[];
}) {
  const [state, action, pending] = useActionState<ActionResult, FormData>(setProducts.bind(null, entityId), { ok: false, error: null });
  const [q, setQ] = useState("");
  return (
    <form action={action} className="flex flex-col gap-4">
      <fieldset className="flex flex-col gap-1.5">
        <legend className="label mb-1.5">Marcas que vende</legend>
        <input
          type="search"
          value={q}
          onChange={(e) => setQ(e.target.value)}
          // Intro en el buscador no debe guardar el formulario.
          onKeyDown={(e) => e.key === "Enter" && e.preventDefault()}
          placeholder="Buscar marca"
          aria-label="Buscar marca"
          className="field"
        />
        <div className="grid max-h-56 grid-cols-2 gap-x-3 gap-y-1.5 overflow-y-auto py-1">
          {/* Las que no coinciden se ocultan sin quitarlas, para no perder lo marcado. */}
          {brands.map((o) => (
            <label key={o.id} className={plain(o.name).includes(plain(q.trim())) ? "flex items-center gap-2 text-[14px]" : "hidden"}>
              <input type="checkbox" name="brand" value={o.id} defaultChecked={selectedBrands.includes(o.id)} />
              {o.name}
            </label>
          ))}
        </div>
        <label className="mt-1 flex flex-col gap-1">
          <span className="label">Otra marca que no está en la lista</span>
          <input name="new_brand" maxLength={60} className="field" />
        </label>
      </fieldset>
      <fieldset className="grid grid-cols-1 gap-y-1.5">
        <legend className="label mb-1.5">Categorías de producto</legend>
        {categories.map((o) => (
          <label key={o.id} className="flex items-center gap-2 text-[14px]">
            <input type="checkbox" name="product_category" value={o.id} defaultChecked={selectedCategories.includes(o.id)} />
            {o.name}
          </label>
        ))}
      </fieldset>
      <div className="flex flex-wrap items-center gap-3">
        <button className="btn-primary" disabled={pending}>
          {pending ? "Guardando…" : "Guardar"}
        </button>
        <span aria-live="polite" className="text-[13px]">
          {state.error ? <span className="text-danger">{state.error}</span> : state.ok ? <span className="text-pine">Guardado</span> : null}
        </span>
      </div>
    </form>
  );
}
