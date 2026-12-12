-- 0027 · Cola de primer contacto («A quién contacto hoy»)
-- Ordena las entidades pendientes de primer contacto por oportunidad, solo con datos reales
-- y explicables: qué canales de contacto tienen, si están en una zona prioritaria, si son un
-- canal de difusión y si alguien ya las marcó como «Pendiente». No hay estimaciones de tamaño,
-- facturación ni encaje: no tenemos esos datos y no se inventan.
--
-- Elegibles (igual que «primer contacto» en dashboard_kpis, más los canales de difusión):
--   rol potencial (comprador, vendedor o canal), sin participación verificada en GROPO,
--   al menos un contacto, sin estado o en Nuevo/Pendiente, sin próxima acción y no bloqueada.
--
-- Puntuación (máximo 90):
--   email institucional +25 · teléfono institucional +12 · web +8 · WhatsApp/Telegram +5
--   solo contacto personal (sin canal institucional) +8 y se marca como personal
--   zona prioritaria (Galicia, Madrid, Barcelona) +20 · canal de difusión +10 · estado Pendiente +10
--
-- p_zone: null = toda España · 'prioritaria' · código de provincia de 2 cifras ('15', '08'…)
create or replace function public.contact_queue(
  p_workspace uuid,
  p_type public.entity_type default null,
  p_zone text default null,
  p_only_org boolean default false,
  p_limit int default 25,
  p_offset int default 0
)
returns table (
  entity_id uuid,
  name text,
  entity_type public.entity_type,
  municipality_name text,
  province_name text,
  score int,
  reasons text[],
  email text,
  phone text,
  website text,
  chat text,
  personal_only boolean,
  crm_status text,
  total bigint
)
language sql
stable
-- security definer con comprobación explícita de pertenencia al equipo (is_member) en lugar de RLS
-- fila a fila: con RLS, has_role_anywhere() se evaluaba >15.000 veces y la consulta tardaba ~5 s.
-- Equivale a las políticas: cualquier miembro lee entidades y contactos; CRM y roles, solo de su equipo.
security definer
set search_path = public, extensions, pg_temp
as $$
  with contacts as (
    -- Una sola pasada por los contactos: mejor valor de cada canal, primero el institucional.
    select q.entity_id,
      (array_agg(q.value order by q.is_personal_data, q.id) filter (where q.kind = 'email'))[1] as email,
      coalesce(bool_or(q.kind = 'email' and not q.is_personal_data), false)                as email_org,
      (array_agg(q.value order by q.is_personal_data, q.id) filter (where q.kind = 'phone'))[1] as phone,
      coalesce(bool_or(q.kind = 'phone' and not q.is_personal_data), false)                as phone_org,
      (array_agg(q.value order by q.id) filter (where q.kind = 'website'))[1]                  as website,
      (array_agg(q.kind || ': ' || q.value order by q.id) filter (where q.kind in ('whatsapp', 'telegram')))[1] as chat
    from contact_points q
    group by q.entity_id
  ),
  base as (
    select e.id, e.name, e.entity_type, e.municipality_code, left(e.municipality_code, 2) as prov,
           coalesce(r.channel_potential, public.default_channel(e.entity_type)) as chan,
           s.slug, k.email, k.email_org, k.phone, k.phone_org, k.website, k.chat,
           left(e.municipality_code, 2) in ('15', '27', '32', '36', '28', '08') as priority_zone
      from entities e
      join contacts k on k.entity_id = e.id
      left join entity_roles r on r.entity_id = e.id and r.workspace_id = p_workspace
      left join entity_crm c on c.entity_id = e.id and c.workspace_id = p_workspace
      left join crm_statuses s on s.id = c.status_id
     where public.is_member(p_workspace)
       and e.merged_into is null
       and e.status = 'active'
       and (coalesce(r.buyer_potential, public.default_buyer(e.entity_type))
            or coalesce(r.seller_potential, public.default_seller(e.entity_type))
            or coalesce(r.channel_potential, public.default_channel(e.entity_type)))
       and not coalesce(r.buyer_participant, false)
       and not coalesce(r.seller_participant, false)
       and (s.slug is null or s.slug in ('nuevo', 'pendiente'))
       and c.next_action_at is null
       and not coalesce(s.blocks_contact, false)
       and (p_type is null or e.entity_type = p_type)
       and (p_zone is null
            or (p_zone = 'prioritaria' and left(e.municipality_code, 2) in ('15', '27', '32', '36', '28', '08'))
            or left(e.municipality_code, 2) = p_zone)
  ),
  final as (
    select b.*,
      (not b.email_org and not b.phone_org and b.website is null and b.chat is null) as personal_only_flag
    from base b
    where not p_only_org or b.email_org or b.phone_org or b.website is not null or b.chat is not null
  )
  select f.id, f.name, f.entity_type, m.name, pa.name,
    ( case when f.email_org then 25 else 0 end
    + case when f.phone_org then 12 else 0 end
    + case when f.website is not null then 8 else 0 end
    + case when f.chat is not null then 5 else 0 end
    + case when f.personal_only_flag then 8 else 0 end
    + case when f.priority_zone then 20 else 0 end
    + case when f.chan then 10 else 0 end
    + case when f.slug = 'pendiente' then 10 else 0 end )::int as score,
    array_remove(array[
      case when f.slug = 'pendiente' then 'Marcada como pendiente' end,
      case when f.email_org then 'Email de la entidad' end,
      case when f.phone_org then 'Teléfono de la entidad' end,
      case when f.website is not null then 'Web' end,
      case when f.chat is not null then 'WhatsApp o Telegram' end,
      case when f.personal_only_flag then 'Solo contacto personal' end,
      case when f.priority_zone then 'Zona prioritaria' end,
      case when f.chan then 'Canal de difusión' end
    ], null) as reasons,
    f.email, f.phone, f.website, f.chat, f.personal_only_flag, f.slug,
    count(*) over () as total
  from final f
  left join admin_areas m on m.level = 'municipio' and m.code = f.municipality_code
  left join admin_areas pa on pa.level = 'provincia' and pa.code = f.prov
  order by 6 desc, f.name, f.id
  limit least(greatest(p_limit, 1), 100) offset greatest(p_offset, 0)
$$;

revoke all on function public.contact_queue(uuid, public.entity_type, text, boolean, int, int) from public, anon;
grant execute on function public.contact_queue(uuid, public.entity_type, text, boolean, int, int) to authenticated;
