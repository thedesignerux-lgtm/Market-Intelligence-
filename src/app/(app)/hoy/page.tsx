import Link from "next/link";
import { EmptyState, ErrorNote, PageHeader } from "@/components/ui";
import { DISCIPLINE_FILTER, ENTITY_TYPE } from "@/lib/labels";
import { canEditCrm, getSession } from "@/lib/session";
import { createClient } from "@/lib/supabase/server";
import { quickStatus } from "./actions";

export const metadata = { title: "A quién contactar hoy" };

const PAGE_SIZE = 25;
const TYPES = { club: "Clubes", comercio: "Tiendas", comunidad: "Comunidades", asociacion: "Asociaciones" } as const;

interface Row {
  entity_id: string;
  name: string;
  entity_type: string;
  municipality_name: string | null;
  province_name: string | null;
  score: number;
  reasons: string[];
  email: string | null;
  phone: string | null;
  website: string | null;
  chat: string | null;
  personal_only: boolean;
  crm_status: string | null;
  total: number;
}

type Params = Record<string, string | string[] | undefined>;
/** Solo enlaces http(s): el dato viene de fuentes externas. */
const safeUrl = (v: string) => (/^https?:\/\//i.test(v) ? v : /^[\w.-]+\.[a-z]{2,}/i.test(v) ? `https://${v}` : null);

const one = (v: string | string[] | undefined) => (Array.isArray(v) ? v[0] : v)?.trim() || undefined;

export default async function TodayPage({ searchParams }: { searchParams: Promise<Params> }) {
  const session = await getSession();
  const editable = canEditCrm(session.role);
  const sp = await searchParams;
  const tipoRaw = one(sp.tipo);
  const tipo = tipoRaw && tipoRaw in TYPES ? (tipoRaw as keyof typeof TYPES) : undefined;
  // Por defecto, las zonas prioritarias (Galicia, Madrid y Barcelona).
  const zonaRaw = one(sp.zona) ?? "prioritaria";
  const zona = zonaRaw === "todas" ? undefined : zonaRaw === "prioritaria" || /^\d{2}$/.test(zonaRaw) ? zonaRaw : "prioritaria";
  const institucional = one(sp.institucional) === "1";
  const modalidadRaw = one(sp.modalidad);
  const modalidad = modalidadRaw && modalidadRaw in DISCIPLINE_FILTER ? modalidadRaw : undefined;
  const pageNum = Math.max(1, Number.parseInt(one(sp.pagina) ?? "1", 10) || 1);

  const supabase = await createClient();
  const [{ data, error }, { data: provinces }] = await Promise.all([
    supabase
      .rpc("contact_queue", {
        p_workspace: session.workspaceId!,
        p_type: tipo,
        p_zone: zona,
        p_only_org: institucional,
        p_limit: PAGE_SIZE,
        p_offset: (pageNum - 1) * PAGE_SIZE,
        p_disciplines: modalidad ? [modalidad] : undefined,
      }),
    supabase.from("admin_areas").select("code, name").eq("level", "provincia").order("name"),
  ]);
  const rows = (data as Row[] | null) ?? [];
  const total = rows[0]?.total ?? 0;
  const pages = Math.max(1, Math.ceil(total / PAGE_SIZE));
  const href = (patch: Record<string, string | undefined>) => {
    const base = { tipo, zona: zona ?? "todas", institucional: institucional ? "1" : undefined, modalidad, ...patch };
    const p = new URLSearchParams(
      Object.entries(base).filter((e): e is [string, string] => Boolean(e[1]) && !(e[0] === "zona" && e[1] === "prioritaria")),
    );
    return p.size ? `/hoy?${p}` : "/hoy";
  };

  return (
    <main className="mx-auto max-w-[1280px] px-4 py-6 md:px-8">
      <PageHeader
        title="A quién contactar hoy"
        description="Entidades pendientes de primer contacto, de mayor a menor oportunidad. Cada fila dice por qué está arriba. Al marcarla, sale de la lista."
      />

      <form action="/hoy" className="mt-5 flex flex-wrap items-end gap-2">
        <label className="flex flex-col gap-1">
          <span className="label">Tipo</span>
          <select name="tipo" defaultValue={tipo ?? ""} className="field">
            <option value="">Todos</option>
            {Object.entries(TYPES).map(([k, v]) => (
              <option key={k} value={k}>
                {v}
              </option>
            ))}
          </select>
        </label>
        <label className="flex flex-col gap-1">
          <span className="label">Modalidad</span>
          <select name="modalidad" defaultValue={modalidad ?? ""} className="field">
            <option value="">Todas</option>
            {Object.entries(DISCIPLINE_FILTER).map(([k, v]) => (
              <option key={k} value={k}>
                {v}
              </option>
            ))}
          </select>
        </label>
        <label className="flex flex-col gap-1">
          <span className="label">Zona</span>
          <select name="zona" defaultValue={zona ?? "todas"} className="field">
            <option value="prioritaria">Galicia, Madrid y Barcelona</option>
            <option value="todas">Toda España</option>
            {(provinces ?? []).map((p) => (
              <option key={p.code} value={p.code}>
                {p.name}
              </option>
            ))}
          </select>
        </label>
        <label className="flex h-9 items-center gap-2 text-[14px]">
          <input type="checkbox" name="institucional" value="1" defaultChecked={institucional} />
          Solo con canal de la entidad
        </label>
        <button className="btn-secondary">Filtrar</button>
      </form>

      <p className="mt-4 text-[13px] text-ink-soft">
        {total > 0
          ? `${total.toLocaleString("es-ES")} ${total === 1 ? "entidad pendiente" : "entidades pendientes"} de primer contacto.${pages > 1 ? ` Página ${pageNum} de ${pages}.` : ""}`
          : null}
      </p>

      <div className="mt-3">
        {error ? (
          <ErrorNote>No se pudo cargar la lista. Recarga la página.</ErrorNote>
        ) : rows.length === 0 ? (
          <EmptyState title="No queda nadie por contactar con estos filtros">Prueba con otra zona o con otro tipo de entidad.</EmptyState>
        ) : (
          <ol className="flex flex-col gap-3">
            {rows.map((r, i) => (
              <li key={r.entity_id} className="panel flex flex-wrap items-start justify-between gap-4 p-4">
                <div className="min-w-0 flex-1">
                  <div className="flex flex-wrap items-baseline gap-x-3 gap-y-1">
                    <span className="text-[13px] text-ink-faint">{(pageNum - 1) * PAGE_SIZE + i + 1}.</span>
                    <Link href={`/entidades/${r.entity_id}`} className="font-medium hover:underline">
                      {r.name}
                    </Link>
                    <span className="text-[13px] text-ink-soft">
                      {ENTITY_TYPE[r.entity_type]}
                      {r.municipality_name ? ` en ${r.municipality_name}` : ""}
                      {r.province_name && r.province_name !== r.municipality_name ? ` (${r.province_name})` : ""}
                    </span>
                  </div>
                  <ul className="mt-2 flex flex-wrap gap-1.5" aria-label="Por qué está en la lista">
                    {r.reasons.map((reason) => (
                      <li
                        key={reason}
                        className={`tag ${reason === "Solo contacto personal" ? "bg-warn-wash text-warn" : "bg-pine-wash text-pine-strong"}`}
                        title={reason === "Solo contacto personal" ? "Es un dato de una persona: úsalo con cuidado (protección de datos)." : undefined}
                      >
                        {reason}
                      </li>
                    ))}
                  </ul>
                  <ul className="mt-2 flex flex-wrap gap-x-4 gap-y-1 text-[13px]">
                    {r.email && (
                      <li className="break-all">
                        <a className="text-atlantic hover:underline" href={`mailto:${r.email}`}>
                          {r.email}
                        </a>
                      </li>
                    )}
                    {r.phone && (
                      <li>
                        <a className="text-atlantic hover:underline" href={`tel:${r.phone.replace(/\s+/g, "")}`}>
                          {r.phone}
                        </a>
                      </li>
                    )}
                    {r.website && safeUrl(r.website) && (
                      <li className="break-all">
                        <a className="text-atlantic hover:underline" href={safeUrl(r.website)!} target="_blank" rel="noopener noreferrer">
                          {r.website.replace(/^https?:\/\//, "").replace(/\/$/, "")}
                        </a>
                      </li>
                    )}
                    {r.chat && <li className="break-all text-ink-soft">{r.chat}</li>}
                  </ul>
                </div>
                <div className="flex flex-col items-end gap-2">
                  <span className="text-[12px] text-ink-soft" title="Puntos de oportunidad (máximo 90)">
                    <span className="text-[20px] font-semibold text-ink">{r.score}</span> puntos
                  </span>
                  {editable && (
                    <div className="flex gap-2">
                      <form action={quickStatus.bind(null, r.entity_id, "contactado")}>
                        <button className="btn-primary">Contactado</button>
                      </form>
                      <form action={quickStatus.bind(null, r.entity_id, "no_interesado")}>
                        <button className="btn-secondary">Descartar</button>
                      </form>
                    </div>
                  )}
                </div>
              </li>
            ))}
          </ol>
        )}
      </div>

      {pages > 1 && (
        <nav aria-label="Páginas" className="mt-6 flex items-center gap-3">
          {pageNum > 1 && (
            <Link className="btn-secondary" href={href({ pagina: String(pageNum - 1) })}>
              Anteriores
            </Link>
          )}
          {pageNum < pages && (
            <Link className="btn-secondary" href={href({ pagina: String(pageNum + 1) })}>
              Siguientes
            </Link>
          )}
        </nav>
      )}

      <details className="mt-8 text-[13px] text-ink-soft">
        <summary className="cursor-pointer">Cómo se calcula la puntuación</summary>
        <p className="mt-2 max-w-[75ch]">
          Solo con datos que tenemos, sin estimaciones: email de la entidad +25, teléfono de la entidad +12, web +8, WhatsApp o Telegram +5, solo
          contacto personal +8, zona prioritaria (Galicia, Madrid o Barcelona) +20, canal de difusión +10 y marcada como «Pendiente» +10. Entran las
          entidades con algún contacto, sin participación en GROPO, sin estado o en Nuevo/Pendiente, sin próxima acción y que no estén en «No
          contactar».
        </p>
      </details>
    </main>
  );
}
