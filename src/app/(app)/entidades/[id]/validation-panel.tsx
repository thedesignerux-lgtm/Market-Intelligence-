import { VALIDATION } from "@/lib/labels";
import { createClient } from "@/lib/supabase/server";
import { ValidationForm } from "./validation-form";

const TONE: Record<string, string> = {
  confirmada: "bg-pine-wash text-pine-strong",
  probable: "bg-paper text-warn",
  descartada: "bg-paper text-danger",
};

/** ¿Es de verdad una tienda de bicicletas? Estado, motivos y revisión manual. */
export async function ValidationSection({ entityId, canEdit }: { entityId: string; canEdit: boolean }) {
  const supabase = await createClient();
  const { data, error } = await supabase.from("store_validations").select("status, reasons, origin").eq("entity_id", entityId).maybeSingle();
  const v = data as { status: string; reasons: string[]; origin: string } | null;

  return (
    <section aria-labelledby="validacion" className="panel flex flex-col gap-3 p-4">
      <h2 id="validacion" className="text-[16px] font-semibold">
        Validación de tienda
      </h2>
      {error ? (
        <p className="text-[13px] text-danger">No se pudo cargar la validación. Recarga la página.</p>
      ) : (
        <>
          <div className="flex flex-wrap items-center gap-2">
            <span className={`tag ${v ? TONE[v.status] : "bg-paper text-ink-soft"}`}>{v ? VALIDATION[v.status] : "Sin validar"}</span>
            {v && <span className="text-[12px] text-ink-soft">{v.origin === "manual" ? "Revisada a mano" : "Automática"}</span>}
          </div>
          {v && v.reasons.some((r) => r !== "Revisada a mano") && (
            <ul className="text-[13px] text-ink-soft">
              {v.reasons.filter((r) => r !== "Revisada a mano").map((r) => (
                <li key={r}>{r}</li>
              ))}
            </ul>
          )}
          {canEdit && (
            <details className="border-t border-line pt-3">
              <summary className="cursor-pointer text-[13px] text-atlantic">Cambiar validación</summary>
              <div className="mt-3">
                <ValidationForm key={`${v?.status}|${v?.origin}`} entityId={entityId} current={v?.origin === "manual" ? v.status : "auto"} />
              </div>
            </details>
          )}
        </>
      )}
    </section>
  );
}
