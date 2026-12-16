import { describe, expect, it } from "vitest";
import { catalogCategory } from "../../src/lib/domain/catalogo";

describe("catalogCategory", () => {
  it.each([
    [["Cascos para ciclismo de carretera"], "cascos"],
    [["Neumáticos de montaña"], "neumaticos"],
    [["Componentes · Wheel (Disc Brake) · MTB"], "ruedas"],
    [["Componentes · Rear Derailleur · MTB"], "componentes"],
    [["Componentes · Battery · e-bike"], "componentes"],
    [["Accesorios para Bicis Eléctricas"], "accesorios"],
    [["Bicicletas", "Bicicletas Eléctricas"], "ebikes"],
    [["Turbo Levo"], "ebikes"],
    [["Bicicletas de Montaña"], "bicicletas"],
    [["Equipamiento para Ciclismo", "Zapatillas de mountain bike"], "calzado"],
    [["Guantes de Ciclismo para Mujer"], "ropa"],
    [["Calculadora de Turbo"], null],
    [["Equipamiento para Ciclismo"], null],
    [[], null],
    [["Ruedas y componentes Roval", "Tijas para Bici", "Componentes para Bicis"], "componentes"],
    [["Ruedas y componentes Roval", "Ruedas de Bicis"], "ruedas"],
    [["Herramientas del Tour", "Manillares de Bicicleta"], "componentes"],
  ])("%j → %s", (labels, expected) => {
    expect(catalogCategory(labels)).toBe(expected);
  });
});
