import { describe, expect, it } from "vitest";
import { findBrands, classifyBusiness, looksLikeRental, findCategories, findDisciplines, parsePage, pickLinks } from "../../src/lib/domain/enriquecimiento";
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

describe("ajustes tras la revisión manual", () => {
  const brands = [{ id: "scott", name: "Scott" }, { id: "santini", name: "Santini" }, { id: "cervelo", name: "Cervélo" }];
  const ids = (html: string, url: string) => findBrands([parsePage(html, url)], brands).filter((b) => b.confidence === "alta").map((b) => b.id);

  it("reconoce un logotipo con el color y el tamaño en el nombre del fichero", () => {
    expect(ids('<img src="/SCOTT_LOGO_WHITE-1-350x227.webp">', "https://t.es/")).toEqual(["scott"]);
  });
  it("toma la marca de la ruta que sigue a «marcas»", () => {
    expect(ids('<a href="/tienda/constructores-marcas/cervelo/caledonia-5/">ver</a>', "https://t.es/")).toEqual(["cervelo"]);
  });
  it("da por buena una mención en la página de marcas, pero no en otra", () => {
    expect(ids("<p>Santini</p>", "https://t.es/marcas/index.html")).toEqual(["santini"]);
    expect(ids("<p>Santini</p>", "https://t.es/blog/")).toEqual([]);
  });
  it("avisa de un posible alquiler", () => {
    const p = parsePage("<title>Alquiler de bicicletas en Málaga</title>", "https://t.es/");
    expect(looksLikeRental(p, p.url)).toBe(true);
  });
});

describe("cobertura de marcas y alquiler", () => {
  const brands = [{ id: "trek", name: "Trek" }, { id: "ridley", name: "Ridley" }, { id: "kross", name: "Kross" }];
  const ids = (html: string, url = "https://t.es/") => findBrands([parsePage(html, url)], brands).filter((b) => b.confidence === "alta").map((b) => b.id);

  it("toma la marca del menú, de un filtro o del título de una imagen", () => {
    expect(ids('<a href="/c/12">Trek</a><select><option>Ridley (4)</option></select><img src="/a.png" title="Kross">')).toEqual(["trek", "ridley", "kross"]);
  });
  it("no toma una palabra dudosa que solo aparece dentro de una frase", () => {
    expect(ids('<a href="/blog">Rutas trek por la sierra</a>', "https://t.es/marcas/")).not.toContain("trek");
  });
  it("separa solo alquiler de tienda con alquiler", () => {
    const rent = "<title>Alquiler de bicicletas</title>";
    expect(classifyBusiness([parsePage(rent, "https://t.es/")])).toBe("solo_alquiler");
    expect(classifyBusiness([parsePage(`${rent}<p>Venta de bicicletas y alquiler</p>`, "https://t.es/")])).toBe("venta_y_alquiler");
  });
});
