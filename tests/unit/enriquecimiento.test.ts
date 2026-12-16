import { describe, expect, it } from "vitest";
import { findBrands, findCategories, findDisciplines, parsePage, pickLinks } from "../../src/lib/domain/enriquecimiento";
import { isPublicAddress, robotsAllows } from "../../worker/sources/web";

const brands = [
  { id: "orbea", name: "Orbea" },
  { id: "giant", name: "Giant" },
  { id: "specialized", name: "Specialized", aliases: ["s works"] },
];
const page = (html: string) => parsePage(html, "https://tienda.example/");

describe("marcas", () => {
  it("un logotipo o enlace propio es confianza alta", () => {
    const found = findBrands([page('<img alt="Logo Orbea" src="/x.png"><a href="/marcas/giant">ver</a>')], brands);
    expect(found.map((b) => [b.id, b.confidence])).toEqual([["orbea", "alta"], ["giant", "alta"]]);
  });
  it("una mención en el texto es media, y las palabras corrientes no cuentan", () => {
    const found = findBrands([page("<p>Somos un equipo giant con bicis Specialized</p>")], brands);
    expect(found.map((b) => [b.id, b.confidence])).toEqual([["specialized", "media"]]);
  });
  it("ignora los enlaces a otros sitios y el código", () => {
    expect(findBrands([page('<a href="https://otro.example/orbea">x</a><script>var a="Orbea"</script>')], brands)).toEqual([]);
  });
});

describe("productos y modalidades", () => {
  it("salen de los menús", () => {
    const p = [page('<a href="/a">Cascos</a><h2>Bicicletas de montaña</h2>')];
    expect(findCategories(p).map((c) => c.id)).toEqual(["bicicletas", "cascos"]);
    expect(findDisciplines(p).map((c) => c.id)).toEqual(["mtb"]);
  });
  it("no salen de nombres de producto ni del alquiler", () => {
    const p = [page('<a href="/p">Maillot Enduro FS260 para hombre</a><a href="/r">Alquiler de e-bikes</a>')];
    expect(findCategories(p)).toEqual([]);
    expect(findDisciplines(p)).toEqual([]);
  });
  it("primero lee la página de marcas", () => {
    const home = page('<a href="/tienda">Tienda</a><a href="/marcas">Marcas</a><a href="https://otro.example/marcas">Marcas</a>');
    expect(pickLinks(home)).toEqual(["https://tienda.example/marcas", "https://tienda.example/tienda"]);
  });
});

describe("lectura prudente", () => {
  it("no entra en direcciones internas", () => {
    for (const ip of ["127.0.0.1", "10.1.2.3", "192.168.1.1", "169.254.169.254", "::1", "::ffff:127.0.0.1", "fd00::1"]) expect(isPublicAddress(ip)).toBe(false);
    expect(isPublicAddress("82.223.134.20")).toBe(true);
  });
  it("respeta robots.txt", () => {
    const robots = "User-agent: *\nDisallow: /privado\nAllow: /privado/abierto";
    expect(robotsAllows(robots, "/privado/x")).toBe(false);
    expect(robotsAllows(robots, "/privado/abierto")).toBe(true);
    expect(robotsAllows("User-agent: *\nDisallow: /", "/")).toBe(false);
  });
});
