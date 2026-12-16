-- 0037 · Fase 4: oportunidades (demanda de un club, alta manual) y ranking de tiendas compatibles.
-- No envía nada. El catálogo de GROPO se enlazará en una migración posterior.

create table public.demand_opportunities (
  id             uuid primary key default gen_random_uuid(),
  workspace_id   uuid not null references public.workspaces(id) on delete cascade,
  club_id        uuid not null references public.entities(id) on delete cascade,
  product        text not null check (char_length(btrim(product)) between 3 and 200),
  brand_id       text references public.brands(id),
  category_id    text not null references public.product_categories(id),
  discipline_id  text references public.cycling_disciplines(id),
  units          int check (units between 1 and 10000),
  deadline       date,
  status         text not null default 'abierta' check (status in ('abierta', 'cerrada')),
  created_by     uuid references auth.users(id) on delete set null default auth.uid(),
  created_at     timestamptz not null default now()
);
create index demand_opportunities_ws_idx on public.demand_opportunities (workspace_id, status, created_at desc);

alter table public.demand_opportunities enable row level security;
create policy demand_opportunities_read on public.demand_opportunities for select to authenticated
  using ((select public.is_member(workspace_id)));
create policy demand_opportunities_insert on public.demand_opportunities for insert to authenticated
  with check ((select public.has_role(workspace_id, array['admin', 'editor', 'comercial']::public.app_role[])));
create policy demand_opportunities_update on public.demand_opportunities for update to authenticated
  using ((select public.has_role(workspace_id, array['admin', 'editor', 'comercial']::public.app_role[])))
  with check ((select public.has_role(workspace_id, array['admin', 'editor', 'comercial']::public.app_role[])));
revoke all on public.demand_opportunities from anon, authenticated;
grant select, insert, update on public.demand_opportunities to authenticated;

-- Ranking. Primero la marca exacta (nivel 1), después categoría y modalidad (2), después solo categoría (3).
-- Dentro de cada nivel: tramo de distancia, vendedor verificado, dato confirmado y distancia.
-- Se ejecuta con los permisos de quien consulta (RLS).
create or replace function public.match_stores(p_opportunity uuid, p_limit int default 50)
returns table (
  entity_id uuid, name text, municipality_name text, distance_km numeric, level int,
  has_brand boolean, brand_confirmed boolean, has_category boolean, has_discipline boolean,
  verified_seller boolean, validation text, rental_only boolean,
  phone text, email text, website text
)
language sql
stable
set search_path = ''
as $$
  with o as (
    select d.*, c.geom::extensions.geography as origin
      from public.demand_opportunities d
      join public.entities c on c.id = d.club_id
     where d.id = p_opportunity
  ),
  cand as (
    select e.id, e.name, e.municipality_code,
           extensions.st_distance(e.geom::extensions.geography, o.origin) / 1000.0 as km,
           eb.origin as brand_origin,
           exists (select 1 from public.entity_product_categories x where x.entity_id = e.id and x.category_id = o.category_id) as has_category,
           (o.discipline_id is not null and exists
             (select 1 from public.entity_disciplines x where x.entity_id = e.id and x.discipline_id = o.discipline_id)) as has_discipline,
           coalesce(r.seller_participant, false) as verified,
           v.status as validation,
           coalesce(w.business = 'solo_alquiler', false) as rental
      from o
      join public.entities e
        on e.entity_type = 'comercio' and e.merged_into is null and e.status = 'active' and e.geom is not null
       and (o.origin is null or extensions.st_dwithin(e.geom::extensions.geography, o.origin, 100000))
      left join public.entity_brands eb on eb.entity_id = e.id and eb.brand_id = o.brand_id
      left join public.entity_roles r on r.entity_id = e.id and r.workspace_id = o.workspace_id
      left join public.store_validations v on v.entity_id = e.id
      left join public.entity_web_reads w on w.entity_id = e.id
      left join public.entity_crm crm on crm.entity_id = e.id and crm.workspace_id = o.workspace_id
      left join public.crm_statuses s on s.id = crm.status_id
     where o.origin is not null
       and coalesce(v.status, '') <> 'descartada'
       and not coalesce(s.blocks_contact, false)
       and coalesce(s.slug, '') <> 'no_interesado'
  ),
  ranked as (
    select c.*,
           case when c.brand_origin is not null then 1
                when c.has_category and c.has_discipline then 2
                when c.has_category then 3 end as level
      from cand c
  )
  select k.id, k.name, a.name, round(k.km::numeric, 1), k.level,
         k.brand_origin is not null, coalesce(k.brand_origin = 'manual', false), k.has_category, k.has_discipline,
         k.verified, k.validation, k.rental,
         (select value from public.contact_points p where p.entity_id = k.id and p.kind = 'phone' order by p.id limit 1),
         (select value from public.contact_points p where p.entity_id = k.id and p.kind = 'email' order by p.id limit 1),
         (select value from public.contact_points p where p.entity_id = k.id and p.kind = 'website' order by p.id limit 1)
    from ranked k
    left join public.admin_areas a on a.code = k.municipality_code
   where k.level is not null
   order by k.level,
            case when k.km <= 25 then 1 when k.km <= 50 then 2 else 3 end,
            k.verified desc, k.rental, (k.brand_origin = 'manual') desc nulls last, k.km, k.id
   limit least(greatest(p_limit, 1), 200)
$$;
revoke all on function public.match_stores(uuid, int) from public, anon;
grant execute on function public.match_stores(uuid, int) to authenticated;
