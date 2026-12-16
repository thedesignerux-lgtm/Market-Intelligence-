import Link from "next/link";
import { EmptyState, ErrorNote, PageHeader } from "@/components/ui";
import { formatDay } from "@/lib/labels";
import { canEditCrm, getSession } from "@/lib/session";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Oportunidades" };

interface Row {
  id: string;
  product: string;
  units: number | null;
  deadline: string | null;
  status: "abierta" | "cerrada";
  club: { name: string } | null;
}

export default async function OpportunitiesPage() {
  const session = await getSession();
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("demand_opportunities")
    .select("id, product, units, deadline, status, club:entities(name)")
    .eq("workspace_id", session.workspaceId!)
    .order("status")
    .order("created_at", { ascending: false })
    .limit(200)
    .returns<Row[]>();
  const rows = data ?? [];
  const create = canEditCrm(session.role) ? (
    <Link href="/oportunidades/nueva" className="btn-secondary">
      Nueva oportunidad
    </Link>
  ) : undefined;

  return (
    <main className="mx-auto max-w-[1280px] px-4 py-6 md:px-8">
      <PageHeader title="Oportunidades" description="Demanda de clubes y las tiendas que podrían atenderla. Desde aquí no se envía nada." actions={create} />
      <div className="mt-5">
        {error ? (
          <ErrorNote>No se pudieron cargar las oportunidades. Recarga la página.</ErrorNote>
        ) : rows.length === 0 ? (
          <EmptyState title="Todavía no hay oportunidades">Da de alta lo que pide un club para ver qué tiendas encajan.</EmptyState>
        ) : (
          <div className="panel overflow-x-auto">
            <table className="w-full min-w-[640px] text-left">
              <thead className="border-b border-line text-[13px] text-ink-soft">
                <tr>
                  <th className="px-4 py-2.5 font-medium">Producto</th>
                  <th className="px-4 py-2.5 font-medium">Club</th>
                  <th className="px-4 py-2.5 font-medium">Unidades</th>
                  <th className="px-4 py-2.5 font-medium">Plazo</th>
                  <th className="px-4 py-2.5 font-medium">Estado</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.id} className="border-b border-line last:border-0">
                    <td className="px-4 py-2.5">
                      <Link href={`/oportunidades/${r.id}`} className="font-medium hover:underline">
                        {r.product}
                      </Link>
                    </td>
                    <td className="px-4 py-2.5">{r.club?.name ?? "—"}</td>
                    <td className="px-4 py-2.5">{r.units ?? "—"}</td>
                    <td className="px-4 py-2.5">{formatDay(r.deadline)}</td>
                    <td className="px-4 py-2.5 text-ink-soft">{r.status === "abierta" ? "Abierta" : "Cerrada"}</td>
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
