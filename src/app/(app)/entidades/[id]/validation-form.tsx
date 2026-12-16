"use client";
import { useActionState } from "react";
import { VALIDATION } from "@/lib/labels";
import { setValidation, type ActionResult } from "./actions";

export function ValidationForm({ entityId, current }: { entityId: string; current: string }) {
  const [state, action, pending] = useActionState<ActionResult, FormData>(setValidation.bind(null, entityId), { ok: false, error: null });
  return (
    <form action={action} className="flex flex-col gap-3">
      <label className="flex flex-col gap-1">
        <span className="label">Estado</span>
        <select name="status" defaultValue={current} className="field">
          <option value="auto">Automática</option>
          {Object.entries(VALIDATION).map(([k, v]) => (
            <option key={k} value={k}>
              {v}
            </option>
          ))}
        </select>
      </label>
      <label className="flex flex-col gap-1">
        <span className="label">Motivo (opcional)</span>
        <input name="reason" maxLength={300} className="field" />
      </label>
      <div className="flex flex-wrap items-center gap-3">
        <button className="btn-primary" disabled={pending}>
          {pending ? "Guardando…" : "Guardar validación"}
        </button>
        <span aria-live="polite" className="text-[13px]">
          {state.error ? <span className="text-danger">{state.error}</span> : state.ok ? <span className="text-pine">Guardado</span> : null}
        </span>
      </div>
    </form>
  );
}
