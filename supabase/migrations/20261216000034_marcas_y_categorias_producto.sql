-- 0034 · Fase 1 del motor de matching: taxonomía de marcas y categorías de producto
--
-- Mismo patrón que las modalidades ciclistas (ADR-0017): la revisión manual manda y el resultado
-- se guarda aparte, para que la clasificación automática (fase 3) no pise lo decidido a mano.
-- Solo añade; no cambia ningún dato existente.

-- Qué tipos de entidad venden producto (y por tanto tienen marcas y categorías).
create or replace function public.product_scope(t public.entity_type)
returns boolean language sql immutable set search_path = '' as $$
  select t in ('comercio'::public.entity_type, 'distribuidor'::public.entity_type)
$$;

-- «Lapierre / BH » → «lapierre bh»: clave para no repetir marcas por mayúsculas, acentos o signos.
create or replace function public.brand_key(p_name text)
returns text language sql stable set search_path = public, extensions as $$
  select btrim(regexp_replace(lower(public.search_normalize(coalesce(p_name, ''))), '[^a-z0-9]+', ' ', 'g'))
$$;

create table public.brands (
  id         text primary key check (id ~ '^[a-z0-9_]{1,60}$'),
  name       text not null check (char_length(btrim(name)) between 1 and 60),
  key        text not null unique,
  -- Otras formas de escribirla (ya normalizadas con brand_key).
  aliases    text[] not null default '{}',
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create table public.product_categories (
  id   text primary key check (id ~ '^[a-z_]{2,30}$'),
  name text not null,
  sort int not null
);

insert into public.product_categories (id, name, sort) values
  ('bicicletas',   'Bicicletas',                     10),
  ('ebikes',       'Bicicletas eléctricas',          20),
  ('componentes',  'Componentes y transmisión',      30),
  ('ruedas',       'Ruedas',                         40),
  ('neumaticos',   'Neumáticos y cámaras',           50),
  ('cascos',       'Cascos',                         60),
  ('gafas',        'Gafas',                          70),
  ('ropa',         'Ropa',                           80),
  ('calzado',      'Zapatillas',                     90),
  ('accesorios',   'Accesorios',                    100),
  ('bolsas',       'Bolsas y bikepacking',          110),
  ('electronica',  'GPS y electrónica',             120),
  ('rodillos',     'Rodillos y entrenamiento',      130),
  ('nutricion',    'Nutrición',                     140),
  ('herramientas', 'Herramientas y mantenimiento',  150);

-- Marcas habituales del ciclismo (vocabulario de referencia, no se asigna a ninguna tienda).
-- Se pueden añadir más desde la ficha.
insert into public.brands (id, name, key)
select replace(public.brand_key(n), ' ', '_'), n, public.brand_key(n)
  from unnest(array[
    'Abus','BH','Bianchi','Bontrager','Brompton','BMC','Campagnolo','Cannondale','Canyon','Cervélo',
    'Colnago','Conor','Continental','Cube','Dahon','DMT','DT Swiss','Elite','Factor','Fizik',
    'Focus','Fox','Garmin','Geosmina','Ghost','Giant','Giro','Kask','Lapierre','Lezyne',
    'Liv','Look','Maxxis','Megamo','Merida','MMR','Mondraker','MSC','Northwave','Oakley',
    'Orbea','Pinarello','Pirelli','Prologo','Rapha','Ridley','Riese & Müller','RockShox','Santa Cruz','Santini',
    'Schwalbe','Scott','Selle Italia','Shimano','Sidi','Specialized','SRAM','Trek','Vittoria','Wahoo',
    'Wilier','Zipp'
  ]) as n;
update public.brands set aliases = array['bmc switzerland'] where id = 'bmc';
update public.brands set aliases = array['s works','sworks','roval'] where id = 'specialized';
update public.brands set aliases = array['dtswiss'] where id = 'dt_swiss';
update public.brands set aliases = array['riese muller','riese und muller'] where id = 'riese_muller';

create table public.entity_brand_reviews (
  entity_id  uuid not null references public.entities(id) on delete cascade,
  brand_id   text not null references public.brands(id) on delete cascade,
  assigned   boolean not null,
  decided_by uuid references auth.users(id) on delete set null,
  decided_at timestamptz not null default now(),
  primary key (entity_id, brand_id)
);
create table public.entity_brands (
  entity_id  uuid not null references public.entities(id) on delete cascade,
  brand_id   text not null references public.brands(id) on delete cascade,
  origin     text not null check (origin in ('manual', 'auto')),
  confidence numeric(3,2) not null default 1 check (confidence between 0 and 1),
  primary key (entity_id, brand_id)
);
create index entity_brands_brand_idx on public.entity_brands (brand_id, entity_id);
create index entity_brand_reviews_brand_idx on public.entity_brand_reviews (brand_id);

create table public.entity_product_category_reviews (
  entity_id   uuid not null references public.entities(id) on delete cascade,
  category_id text not null references public.product_categories(id) on delete cascade,
  assigned    boolean not null,
  decided_by  uuid references auth.users(id) on delete set null,
  decided_at  timestamptz not null default now(),
  primary key (entity_id, category_id)
);
create table public.entity_product_categories (
  entity_id   uuid not null references public.entities(id) on delete cascade,
  category_id text not null references public.product_categories(id) on delete cascade,
  origin      text not null check (origin in ('manual', 'auto')),
  confidence  numeric(3,2) not null default 1 check (confidence between 0 and 1),
  primary key (entity_id, category_id)
);
create index entity_product_categories_category_idx on public.entity_product_categories (category_id, entity_id);

alter table public.brands                          enable row level security;
alter table public.product_categories              enable row level security;
alter table public.entity_brand_reviews            enable row level security;
alter table public.entity_brands                   enable row level security;
alter table public.entity_product_category_reviews enable row level security;
alter table public.entity_product_categories       enable row level security;

create policy brands_read on public.brands for select to authenticated using (true);
create policy product_categories_read on public.product_categories for select to authenticated using (true);
-- (select …): la comprobación de rol se evalúa una vez por consulta, no por fila.
create policy entity_brand_reviews_read on public.entity_brand_reviews for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));
create policy entity_brands_read on public.entity_brands for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));
create policy entity_product_category_reviews_read on public.entity_product_category_reviews for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));
create policy entity_product_categories_read on public.entity_product_categories for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));

-- Sin escritura directa: solo a través de las funciones, que validan permisos.
revoke all on public.brands, public.product_categories, public.entity_brand_reviews, public.entity_brands,
  public.entity_product_category_reviews, public.entity_product_categories from anon, authenticated;
grant select on public.brands, public.product_categories, public.entity_brand_reviews, public.entity_brands,
  public.entity_product_category_reviews, public.entity_product_categories to authenticated;

-- Revisión manual de una tienda: las marcas y categorías que se envían son exactamente las que vende.
-- p_new_brand da de alta (o reutiliza) una marca que no está en la lista y la marca para la tienda.
create or replace function public.set_entity_products(
  p_entity uuid, p_brands text[], p_categories text[], p_new_brand text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_brands text[] := coalesce(p_brands, '{}');
  v_cats   text[] := coalesce(p_categories, '{}');
  v_name   text := nullif(btrim(coalesce(p_new_brand, '')), '');
  v_key    text;
  v_id     text;
begin
  if not public.has_role_anywhere(array['admin', 'editor', 'comercial']::public.app_role[]) then
    raise exception 'Permiso denegado: tu rol no permite clasificar' using errcode = '42501';
  end if;
  if not exists (select 1 from public.entities
                  where id = p_entity and public.product_scope(entity_type) and merged_into is null) then
    raise exception 'Solo las tiendas y distribuidores tienen marcas y productos' using errcode = '22023';
  end if;
  if exists (select 1 from unnest(v_brands) b where b not in (select id from public.brands))
     or exists (select 1 from unnest(v_cats) c where c not in (select id from public.product_categories)) then
    raise exception 'Marca o categoría desconocida' using errcode = '22023';
  end if;

  if v_name is not null then
    v_key := public.brand_key(v_name);
    if v_key = '' or char_length(v_name) > 60 then
      raise exception 'Nombre de marca no válido' using errcode = '22023';
    end if;
    select id into v_id from public.brands where key = v_key or v_key = any (aliases) limit 1;
    if v_id is null then
      v_id := left(replace(v_key, ' ', '_'), 60);
      insert into public.brands (id, name, key, created_by) values (v_id, v_name, v_key, auth.uid());
      insert into public.audit_log (actor_id, action, target_type, target_id, details)
      values (auth.uid(), 'brand.created', 'brand', v_id, jsonb_build_object('name', v_name));
    end if;
    v_brands := v_brands || v_id;
  end if;

  -- Lo marcado queda asignado; lo que estaba asignado y se ha quitado queda como «no» revisado.
  insert into public.entity_brand_reviews (entity_id, brand_id, assigned, decided_by, decided_at)
  select p_entity, x.id, x.id = any (v_brands), auth.uid(), now()
    from (select unnest(v_brands) as id
          union select brand_id from public.entity_brands where entity_id = p_entity
          union select brand_id from public.entity_brand_reviews where entity_id = p_entity) x
  on conflict (entity_id, brand_id) do update
    set assigned = excluded.assigned, decided_by = excluded.decided_by, decided_at = excluded.decided_at;

  insert into public.entity_product_category_reviews (entity_id, category_id, assigned, decided_by, decided_at)
  select p_entity, c.id, c.id = any (v_cats), auth.uid(), now()
    from public.product_categories c
  on conflict (entity_id, category_id) do update
    set assigned = excluded.assigned, decided_by = excluded.decided_by, decided_at = excluded.decided_at;

  delete from public.entity_brands where entity_id = p_entity;
  insert into public.entity_brands (entity_id, brand_id, origin)
  select entity_id, brand_id, 'manual' from public.entity_brand_reviews where entity_id = p_entity and assigned;
  delete from public.entity_product_categories where entity_id = p_entity;
  insert into public.entity_product_categories (entity_id, category_id, origin)
  select entity_id, category_id, 'manual' from public.entity_product_category_reviews where entity_id = p_entity and assigned;

  insert into public.audit_log (actor_id, action, target_type, target_id, details)
  values (auth.uid(), 'entity.products_reviewed', 'entity', p_entity::text,
          jsonb_build_object('brands', to_jsonb(v_brands), 'categories', to_jsonb(v_cats)));
end;
$$;

revoke all on function public.product_scope(public.entity_type) from public, anon;
grant execute on function public.product_scope(public.entity_type) to authenticated;
revoke all on function public.brand_key(text) from public, anon;
grant execute on function public.brand_key(text) to authenticated;
revoke all on function public.set_entity_products(uuid, text[], text[], text) from public, anon;
grant execute on function public.set_entity_products(uuid, text[], text[], text) to authenticated;

-- Búsqueda del directorio: dos filtros nuevos (marca y categoría de producto). La firma cambia,
-- así que se sustituye la función; los parámetros anteriores se mantienen.
drop function public.search_entities(uuid, text, public.entity_type[], text, text, text, int, real, text, uuid, text, smallint, text, text, text[], text[], text[], text[], text[]);
create function public.search_entities(
  p_workspace     uuid,
  p_q             text default null,
  p_types         public.entity_type[] default null,
  p_category      text default null,
  p_municipality  text default null,
  p_crm_status    text default null,
  p_limit         int default 50,
  p_after_score   real default null,
  p_after_key     text default null,
  p_after_id      uuid default null,
  p_province      text default null,
  p_priority      smallint default null,
  p_role          text default null,
  p_follow        text default null,
  -- Selección territorial nueva. p_province y p_municipality se mantienen por compatibilidad:
  -- los enlaces antiguos y cualquier despliegue anterior siguen funcionando.
  p_provinces     text[] default null,
  p_municipalities text[] default null,
  p_exclude_municipalities text[] default null,
  -- Varias categorías. p_category se mantiene por compatibilidad y se suma a la lista.
  p_categories    text[] default null,
  -- Modalidades ciclistas (cualquiera de ellas). 'sin_clasificar' = clubes o tiendas sin ninguna modalidad.
  p_disciplines   text[] default null,
  -- Marcas y categorías de producto (cualquiera de las elegidas en cada lista).
  p_brands        text[] default null,
  p_product_categories text[] default null
)
returns table (
  id                 uuid,
  entity_type        public.entity_type,
  name               text,
  category_id        text,
  category_name      text,
  address            text,
  postal_code        text,
  municipality_code  text,
  municipality_name  text,
  province_name      text,
  lat                float8,
  lon                float8,
  location_precision public.location_precision,
  status             public.entity_status,
  crm_status         text,
  crm_status_label   text,
  priority           smallint,
  next_action        text,
  next_action_at     date,
  buyer_potential    boolean,
  seller_potential   boolean,
  buyer_participant  boolean,
  seller_participant boolean,
  has_contact        boolean,
  contact_blocked    boolean,
  sources            text[],
  score              real,
  sort_key           text,
  disciplines text[]
)
language plpgsql
stable
set search_path = public, extensions
as $$
declare
  qn text := nullif(public.search_normalize(coalesce(p_q, '')), '');
  lim int := least(greatest(coalesce(p_limit, 50), 1), 200);
  today date := public.today_madrid();
  provs text[] := coalesce(p_provinces, '{}'::text[])
                  || case when p_province is null then '{}'::text[] else array[p_province] end;
  munis text[] := coalesce(p_municipalities, '{}'::text[])
                  || case when p_municipality is null then '{}'::text[] else array[p_municipality] end;
  excl  text[] := coalesce(p_exclude_municipalities, '{}'::text[]);
  discs text[] := coalesce(p_disciplines, '{}'::text[]);
  cats  text[] := coalesce(p_categories, '{}'::text[])
                  || case when p_category is null then '{}'::text[] else array[p_category] end;
begin
  if qn is not null then
    perform set_config('pg_trgm.word_similarity_threshold', '0.35', true);
  end if;

  return query
  with base as (
    select e.*,
           case when qn is null then null::real
                else greatest(similarity(e.search_text, qn), word_similarity(qn, e.search_text))::real end as sc,
           coalesce(r.buyer_potential, public.default_buyer(e.entity_type))   as r_bp,
           coalesce(r.seller_potential, public.default_seller(e.entity_type)) as r_sp,
           coalesce(r.buyer_participant, false)  as r_bpart,
           coalesce(r.seller_participant, false) as r_spart,
           exists (select 1 from contact_points cp where cp.entity_id = e.id) as r_contact,
           c.status_id as c_status, c.priority as c_priority, c.next_action as c_action, c.next_action_at as c_at,
           s.slug as s_slug, s.label as s_label, coalesce(s.blocks_contact, false) as s_blocks
    from entities e
    left join entity_roles r on r.entity_id = e.id and r.workspace_id = p_workspace
    left join entity_crm c on c.entity_id = e.id and c.workspace_id = p_workspace
    left join crm_statuses s on s.id = c.status_id
    where e.merged_into is null
      and (qn is null or qn <% e.search_text or e.search_text like '%' || qn || '%')
      and (p_types is null or e.entity_type = any (p_types))
      -- Territorio: las provincias y los municipios sueltos se suman; los municipios
      -- excluidos se restan. Sin nada seleccionado no filtra: el ámbito es toda España.
      and (
        (cardinality(provs) = 0 and cardinality(munis) = 0)
        or left(e.municipality_code, 2) = any (provs)
        or e.municipality_code = any (munis)
      )
      and (
        cardinality(excl) = 0
        or e.municipality_code is null
        or not (e.municipality_code = any (excl))
      )
      -- Modalidades ciclistas: cualquiera de las elegidas, o clubes y tiendas sin ninguna («sin_clasificar»).
      and (cardinality(discs) = 0
           or exists (select 1 from entity_disciplines ed where ed.entity_id = e.id and ed.discipline_id = any (discs))
           or ('sin_clasificar' = any (discs) and public.discipline_scope(e.entity_type)
               and not exists (select 1 from entity_disciplines ed where ed.entity_id = e.id)))
      -- Marca y categoría de producto que vende.
      and (cardinality(coalesce(p_brands, '{}'::text[])) = 0
           or exists (select 1 from entity_brands eb where eb.entity_id = e.id and eb.brand_id = any (p_brands)))
      and (cardinality(coalesce(p_product_categories, '{}'::text[])) = 0
           or exists (select 1 from entity_product_categories epc where epc.entity_id = e.id and epc.category_id = any (p_product_categories)))
      -- Categoría: seleccionar una madre sigue incluyendo a sus hijas.
      and (cardinality(cats) = 0 or exists (
            select 1 from entity_categories ec join categories cg on cg.id = ec.category_id
            where ec.entity_id = e.id and (cg.id = any (cats) or cg.parent_id = any (cats))))
      and (p_crm_status is null or (case when p_crm_status = 'sin_estado' then c.status_id is null else s.slug = p_crm_status end))
      and (p_priority is null or c.priority = p_priority)
  ),
  filtered as (
    select b.* from base b
    where (p_role is null or case p_role
             when 'comprador_potencial'    then b.r_bp and not b.r_bpart
             when 'vendedor_potencial'     then b.r_sp and not b.r_spart
             when 'participante'           then b.r_bpart or b.r_spart
             when 'comprador_participante' then b.r_bpart
             when 'vendedor_participante'  then b.r_spart
             when 'sin_rol'                then not (b.r_bp or b.r_sp or b.r_bpart or b.r_spart)
             else false end)
      and (p_follow is null or case p_follow
             when 'primer_contacto' then (b.r_bp or b.r_sp) and not (b.r_bpart or b.r_spart) and b.r_contact
                                         and (b.s_slug is null or b.s_slug in ('nuevo', 'pendiente'))
                                         and b.c_at is null and not b.s_blocks
             when 'seguimiento'     then b.c_at is not null and not b.s_blocks
             when 'vencido'         then b.c_at is not null and b.c_at < today and not b.s_blocks
             when 'pendiente'       then not b.s_blocks and (b.c_at is not null or (
                                           (b.r_bp or b.r_sp) and not (b.r_bpart or b.r_spart) and b.r_contact
                                           and (b.s_slug is null or b.s_slug in ('nuevo', 'pendiente'))))
             else false end)
  )
  select b.id, b.entity_type, b.name, b.category_id, cat.name, b.address, b.postal_code,
         b.municipality_code, aa.name, prov.name,
         st_y(b.geom), st_x(b.geom), b.location_precision, b.status,
         b.s_slug, b.s_label, b.c_priority, b.c_action, b.c_at,
         b.r_bp, b.r_sp, b.r_bpart, b.r_spart, b.r_contact, b.s_blocks,
         (select array_agg(distinct sr.source_id order by sr.source_id) from entity_sources es
            join source_records sr on sr.id = es.source_record_id where es.entity_id = b.id),
         b.sc, b.normalized_name,
         (select array_agg(ed.discipline_id order by cd.sort) from entity_disciplines ed
            join cycling_disciplines cd on cd.id = ed.discipline_id where ed.entity_id = b.id)
  from filtered b
  left join categories cat on cat.id = b.category_id
  left join admin_areas aa on aa.code = b.municipality_code
  left join admin_areas prov on prov.code = left(b.municipality_code, 2)
  where case
    when qn is not null and p_after_id is not null then (b.sc < p_after_score or (b.sc = p_after_score and b.id > p_after_id))
    when qn is null and p_after_id is not null then (b.normalized_name > p_after_key or (b.normalized_name = p_after_key and b.id > p_after_id))
    else true end
  order by
    case when qn is not null then b.sc end desc nulls last,
    case when qn is null then b.normalized_name end asc,
    b.id asc
  limit lim;
end;
$$;

revoke all on function public.search_entities(uuid, text, public.entity_type[], text, text, text, int, real, text, uuid, text, smallint, text, text, text[], text[], text[], text[], text[], text[], text[]) from public, anon;
grant execute on function public.search_entities(uuid, text, public.entity_type[], text, text, text, int, real, text, uuid, text, smallint, text, text, text[], text[], text[], text[], text[], text[], text[]) to authenticated;
