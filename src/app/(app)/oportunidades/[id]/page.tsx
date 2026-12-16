import Link from "next/link";
import { notFound } from "next/navigation";
import { EmptyState, ErrorNote, PageHeader } from "@/components/ui";
import { DISCIPLINES, formatDay } from "@/lib/labels";
import { canEditCrm, getSession } from "@/lib/session";
import { createClient } from "@/lib/supabase/server";
import { setOpportunityStatus } from "../actions";

export const metadata = { title: "Oportunidad" };

interface Match {
  entity_id: string;
  name: string;
  municipality_name: string | null;
  distance_km: number;
  level: 1 | 2 | 3;
  has_brand: boolean;
  brand_confirmed: boolean;
  verified_seller: boolean;
  validation: string | null;
  rental_only: boolean;
  phone: string | null;
  email: string | null;
  website: string | null;
}

const LEVEL = { 1: "Vende la marca", 2: "Categoría y modalidad", 3: "Categoría" } as const;

export default async function OpportunityPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const session = await getSession();
  const supabase = await createClient();
  const { data: o } = await supabase
    .from("demand_opportunities")
    .select("id, product, units, deadline, status, discipline_id, club_id, club:entities(name), brand:brands(name), category:product_categories(name)")
    .eq("id", id)
    .eq("workspace_id", session.workspaceId!)
    .maybeSingle<{
      id: string;
      product: string;
      units: number | null;
      deadline: string | null;
      status: "abierta" | "cerrada";
      discipline_id: string | null;
      club_id: string;
      club: { name: string } | null;
      brand: { name: string } | null;
      category: { name: string } | null;
    }>();
  if (!o) notFound();
  const { data, error } = await supabase.rpc("match_stores", { p_opportunity: id });
  const rows = (data ?? []) as Match[];
  const next = o.status === "abierta" ? "cerrada" : "abierta";

  return (
    <main className="mx-auto max-w-[1280px] px-4 py-6 md:px-8">
      <PageHeader
        title={o.product}
        description={
          <>
            <Link href={`/entidades/${o.club_id}`} className="underline">
              {o.club?.name}
            </Link>
            {" · "}
            {[
              o.category?.name,
              o.brand?.name,
              o.discipline_id && (DISCIPLINES[o.discipline_id] ?? o.discipline_id),
              o.units && `${o.units} unidades`,
              o.deadline && `antes del ${formatDay(o.deadline)}`,
              o.status === "cerrada" && "Cerrada",
            ]
              .filter(Boolean)
              .join(" · ")}
          </>
        }
        actions={
          canEditCrm(session.role) ? (
            <form action={setOpportunityStatus.bind(null, o.id, next)}>
              <button className="btn-secondary">{o.status === "abierta" ? "Cerrar" : "Reabrir"}</button>
            </form>
          ) : undefined
        }
      />
      <div className="mt-5">
        {error ? (
          <ErrorNote>No se pudo calcular el ranking. Recarga la página.</ErrorNote>
        ) : rows.length === 0 ? (
          <EmptyState title="Ninguna tienda encaja">
            No hay tiendas a menos de 100 km del club con esa marca o categoría, o el club no tiene ubicación.
          </EmptyState>
        ) : (
          <div className="panel overflow-x-auto">
            <table className="w-full min-w-[820px] text-left">
              <thead className="border-b border-line text-[13px] text-ink-soft">
                <tr>
                  <th className="px-4 py-2.5 font-medium">#</th>
                  <th className="px-4 py-2.5 font-medium">Tienda</th>
                  <th className="px-4 py-2.5 font-medium">Por qué</th>
                  <th className="px-4 py-2.5 font-medium">Distancia</th>
                  <th className="px-4 py-2.5 font-medium">Contacto</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r, i) => (
                  <tr key={r.entity_id} className="border-b border-line align-top last:border-0">
                    <td className="px-4 py-2.5 text-ink-soft">{i + 1}</td>
                    <td className="px-4 py-2.5">
                      <Link href={`/entidades/${r.entity_id}`} className="font-medium hover:underline">
                        {r.name}
                      </Link>
                      {r.municipality_name && <div className="text-[12px] text-ink-soft">{r.municipality_name}</div>}
                    </td>
                    <td className="px-4 py-2.5">
                      <span className="tag bg-pine-wash text-pine-strong">{LEVEL[r.level]}</span>
                      <div className="mt-1 text-[12px] text-ink-soft">
                        {[
                          r.has_brand && !r.brand_confirmed && "marca sin confirmar (leída de su web)",
                          r.verified_seller && "vendedor verificado",
                          r.validation === "probable" && "tienda probable",
                        ]
                          .filter(Boolean)
                          .join(" · ")}
                      </div>
                      {r.rental_only && <div className="text-[12px] text-danger">La web parece de solo alquiler</div>}
                    </td>
                    <td className="whitespace-nowrap px-4 py-2.5">{Number(r.distance_km).toLocaleString("es-ES")} km</td>
                    <td className="px-4 py-2.5 text-[13px]">
                      {r.phone && <div>{r.phone}</div>}
                      {r.email && <div className="break-all">{r.email}</div>}
                      {r.website && /^https?:\/\//i.test(r.website) && (
                        <a href={r.website} target="_blank" rel="noreferrer noopener" className="text-atlantic underline">
                          Web
                        </a>
                      )}
                      {!r.phone && !r.email && !r.website && <span className="text-ink-faint">Sin contacto</span>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </main>
  );
}
