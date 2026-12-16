// Traduce las categorías libres del catálogo de GROPO a las categorías de producto de Market Intelligence.

const RULES: [string, RegExp][] = [
  ["cascos", /cascos?\b/],
  ["gafas", /gafas/],
  ["calzado", /zapatillas|cubrezapatillas|\bshoes\b/],
  ["neumaticos", /neumaticos|cubiertas|camaras para|\btires\b/],
  ["ruedas", /componentes · wheel|ruedas/],
  ["electronica", /ciclocomputador|cycle computer|\bluces\b/],
  ["herramientas", /herramientas|bombas/],
  ["bolsas", /bolsas|alforjas|\bporto\b/],
  ["ropa", /\bropa\b|maillot|culote|guantes|calcetines|chaquetas|camisetas|primera capa|monos de|gorras|pantalones|calentadores|rodilleras/],
  ["ebikes", /^(bicicletas|bicis)\b.*electric|^turbo (vado|levo|como|tero|creo|kenevo)/],
  ["componentes", /^componentes\b|^piezas|sillines|tijas|potencias de|manillares|handlebars|pedales|punos|suspension|seat post|^sram/],
  ["accesorios", /accesorios|bidones|portabidones/],
  ["bicicletas", /^(bicicletas|bicis)\b/],
];

/** Si un producto tiene varias categorías gana la primera de esta lista. */
const PRIORITY = [
  "cascos", "gafas", "calzado", "neumaticos", "ruedas", "electronica", "herramientas",
  "bolsas", "ropa", "ebikes", "componentes", "accesorios", "bicicletas",
];

const normalize = (s: string) => s.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().trim();

function categoryOfLabel(label: string): string | null {
  const text = normalize(label);
  // Calculadoras y colecciones (p. ej. «Ruedas y componentes Roval») no dicen qué producto es.
  if (/calculadora|foundation fee|ruedas y componentes roval|herramientas del tour/.test(text)) return null;
  return RULES.find(([, pattern]) => pattern.test(text))?.[0] ?? null;
}

/** Categoría de Market Intelligence de un producto, o null si ninguna etiqueta lo dice. */
export function catalogCategory(labels: string[]): string | null {
  const found = new Set(labels.map(categoryOfLabel));
  return PRIORITY.find((c) => found.has(c)) ?? null;
}
