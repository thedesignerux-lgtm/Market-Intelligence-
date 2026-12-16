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

const MAX_VISIBLE = 100;
const normalize = (s: string) => s.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();

/** Categoría, marca y producto. La lista de productos se abre al pulsar el campo, una vez elegida la categoría. */
export function ProductFields({ categories, brands, catalog }: { categories: Option[]; brands: Option[]; catalog: CatalogItem[] }) {
  const [category, setCategory] = useState("");
  const [brand, setBrand] = useState("");
  const [product, setProduct] = useState("");
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(-1);

  const namesFor = (cat: string, br: string) =>
    cat ? [...new Set(catalog.filter((p) => p.category_id === cat && (!br || p.brand_id === br)).map((p) => p.name))] : [];
  const names = namesFor(category, brand);
  // Con un producto ya elegido se vuelve a enseñar la lista entera, no solo ese.
  const typed = names.includes(product) ? "" : normalize(product.trim());
  const matches = names.filter((n) => normalize(n).includes(typed));
  const visible = matches.slice(0, MAX_VISIBLE);
  const showList = open && visible.length > 0;

  function changeFilter(cat: string, br: string) {
    setCategory(cat);
    setBrand(br);
    setActive(-1);
    // Un producto del catálogo que ya no encaja con la selección se borra.
    if (catalog.some((p) => p.name === product) && !namesFor(cat, br).includes(product)) setProduct("");
  }

  function pick(name: string) {
    setProduct(name);
    setOpen(false);
    setActive(-1);
  }

  function onKeyDown(e: React.KeyboardEvent<HTMLInputElement>) {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      setOpen(true);
      const step = e.key === "ArrowDown" ? 1 : -1;
      setActive((i) => Math.max(0, Math.min(visible.length - 1, i + step)));
    } else if (e.key === "Enter" && showList && visible[active]) {
      e.preventDefault();
      pick(visible[active]);
    } else if (e.key === "Escape") {
      setOpen(false);
    }
  }

  let hint = "";
  if (catalog.length > 0) {
    if (!category) hint = "Elige una categoría para ver los productos del catálogo de GROPO.";
    else if (names.length === 0) hint = "El catálogo de GROPO no tiene productos con esa categoría y marca. Escribe el nombre.";
    else if (matches.length === 0) hint = "Ningún producto del catálogo coincide. Se guardará lo que has escrito.";
    else if (matches.length > MAX_VISIBLE) hint = `${matches.length} productos. Se muestran ${MAX_VISIBLE}: escribe para acotar.`;
    else hint = `${matches.length} productos del catálogo de GROPO. También puedes escribir otro.`;
  }

  return (
    <>
      <div className="grid gap-4 sm:grid-cols-2">
        <label className="flex flex-col gap-1">
          <span className="label">Categoría</span>
          <select name="category" className="field" required value={category} onChange={(e) => changeFilter(e.target.value, brand)}>
            <option value="">Elige una categoría</option>
            {categories.map((c) => (
              <option key={c.id} value={c.id}>
                {c.name}
              </option>
            ))}
          </select>
        </label>
        <label className="flex flex-col gap-1">
          <span className="label">Marca (opcional)</span>
          <select name="brand" className="field" value={brand} onChange={(e) => changeFilter(category, e.target.value)}>
            <option value="">Cualquiera</option>
            {brands.map((b) => (
              <option key={b.id} value={b.id}>
                {b.name}
              </option>
            ))}
          </select>
        </label>
      </div>
      <div className="flex flex-col gap-1">
        <label htmlFor="product" className="label">
          Producto
        </label>
        <div className="relative">
          <input
            id="product"
            name="product"
            className="field w-full"
            required
            minLength={3}
            maxLength={200}
            placeholder="Ej.: casco de carretera"
            autoComplete="off"
            role="combobox"
            aria-expanded={showList}
            aria-controls="catalogo"
            aria-autocomplete="list"
            aria-activedescendant={showList && active >= 0 ? `catalogo-${active}` : undefined}
            value={product}
            onChange={(e) => {
              setProduct(e.target.value);
              setOpen(true);
              setActive(-1);
            }}
            onFocus={() => setOpen(true)}
            onClick={() => setOpen(true)}
            onBlur={() => setOpen(false)}
            onKeyDown={onKeyDown}
          />
          {showList && (
            <ul
              id="catalogo"
              role="listbox"
              className="panel absolute inset-x-0 top-full z-20 mt-1 max-h-72 overflow-y-auto shadow-lg"
              // Evita que el campo pierda el foco al pulsar o desplazar la lista.
              onMouseDown={(e) => e.preventDefault()}
            >
              {visible.map((name, i) => (
                <li
                  key={name}
                  id={`catalogo-${i}`}
                  role="option"
                  aria-selected={i === active}
                  ref={i === active ? (el) => el?.scrollIntoView({ block: "nearest" }) : undefined}
                  className={`cursor-pointer px-3 py-2 hover:bg-paper ${i === active ? "bg-paper" : ""}`}
                  onClick={() => pick(name)}
                >
                  {name}
                </li>
              ))}
            </ul>
          )}
        </div>
        {hint && <span className="text-[12px] text-ink-soft">{hint}</span>}
      </div>
    </>
  );
}
