"use server";
// Acciones rápidas de la cola «A quién contactar hoy»: cambian solo el estado comercial
// (no tocan prioridad ni próxima acción) y la entidad sale de la cola.
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { canEditCrm, getSession } from "@/lib/session";
import { createClient } from "@/lib/supabase/server";

const QUICK = ["contactado", "no_interesado"] as const;

export async function quickStatus(entityId: string, slug: (typeof QUICK)[number]): Promise<void> {
  const session = await getSession();
  if (!canEditCrm(session.role) || !session.workspaceId) return;
  if (!z.string().uuid().safeParse(entityId).success || !QUICK.includes(slug)) return;
  const supabase = await createClient();
  const { data: status } = await supabase
    .from("crm_statuses")
    .select("id")
    .eq("workspace_id", session.workspaceId)
    .eq("slug", slug)
    .maybeSingle();
  if (!status) return;
  // upsert solo con estas columnas: si ya había seguimiento, se conserva la prioridad y la próxima acción.
  await supabase
    .from("entity_crm")
    .upsert({ workspace_id: session.workspaceId, entity_id: entityId, status_id: status.id }, { onConflict: "workspace_id,entity_id" });
  revalidatePath("/hoy");
  revalidatePath("/seguimiento");
  revalidatePath(`/entidades/${entityId}`);
}
