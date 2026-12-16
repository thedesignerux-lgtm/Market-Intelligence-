"use server";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { z } from "zod";
import { canEditCrm, getSession } from "@/lib/session";
import { createClient } from "@/lib/supabase/server";

const uuid = z.string().uuid();
const slug = z.string().regex(/^[a-z0-9_]{1,60}$/);
const optional = <T extends z.ZodTypeAny>(s: T) => z.preprocess((v) => (v === "" || v === null ? undefined : v), s.optional());

const schema = z.object({
  club: uuid,
  product: z.string().trim().min(3).max(200),
  brand: optional(slug),
  category: optional(slug),
  discipline: optional(slug),
  units: optional(z.coerce.number().int().min(1).max(10000)),
  deadline: optional(z.string().regex(/^\d{4}-\d{2}-\d{2}$/)),
});

/** Alta manual de la demanda de un club. */
export async function createOpportunity(formData: FormData): Promise<void> {
  const session = await getSession();
  if (!canEditCrm(session.role)) redirect("/oportunidades");
  const parsed = schema.safeParse(Object.fromEntries(formData));
  const back = `/oportunidades/nueva?club=${encodeURIComponent(String(formData.get("club") ?? ""))}`;
  if (!parsed.success) redirect(`${back}&error=datos`);
  const d = parsed.data;
  const supabase = await createClient();
  // Si el nombre es el de un producto del catálogo de GROPO, se enlaza y completa marca y categoría.
  const { data: item } = await supabase.from("catalog_products").select("id, brand_id, category_id").eq("name", d.product).limit(1).maybeSingle();
  const category = d.category ?? item?.category_id;
  if (!category) redirect(`${back}&error=categoria`);
  const { data, error } = await supabase
    .from("demand_opportunities")
    .insert({
      workspace_id: session.workspaceId!,
      club_id: d.club,
      product: d.product,
      brand_id: d.brand ?? item?.brand_id ?? null,
      category_id: category,
      catalog_product_id: item?.id ?? null,
      discipline_id: d.discipline ?? null,
      units: d.units ?? null,
      deadline: d.deadline ?? null,
    })
    .select("id")
    .single();
  if (error) redirect(`${back}&error=guardar`);
  revalidatePath("/oportunidades");
  redirect(`/oportunidades/${data.id}`);
}

export async function setOpportunityStatus(id: string, status: "abierta" | "cerrada"): Promise<void> {
  const session = await getSession();
  if (!canEditCrm(session.role) || !uuid.safeParse(id).success) return;
  const supabase = await createClient();
  await supabase.from("demand_opportunities").update({ status }).eq("id", id);
  revalidatePath("/oportunidades");
  revalidatePath(`/oportunidades/${id}`);
}
