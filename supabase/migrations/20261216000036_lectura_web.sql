-- 0036 · Fase 3 del motor de matching: sugerencias leídas de la web de cada tienda.
--
-- La lectura se guarda aparte (entity_web_reads) y de ahí salen las sugerencias. En cuanto una persona
-- revisa a mano las marcas y productos de una tienda, lo automático deja de aplicarse a esa tienda.
-- El aviso de alquiler es solo informativo: no cambia la validación de la tienda.

insert into public.brands (id, name, key)
select replace(public.brand_key(n), ' ', '_'), n, public.brand_key(n)
  from unnest(array['Inverse','Kross','eCoBike','IGP Sport','Wolfbike','Norco','Pivot','Cinzia','Amat','Jane Llorente','Gurpil','El Gallo','Macario Llorente','Spiuk','GES','O''Neal','Teambike','Sturmey Archer','Hope','Bafang','Shiro','Camelbak','226ERS']) as n
on conflict do nothing;

create table public.entity_web_reads (
  entity_id   uuid primary key references public.entities(id) on delete cascade,
  url         text not null,
  status      text not null check (status in ('leida', 'error')),
  error       text,
  business    text check (business in ('venta', 'venta_y_alquiler', 'solo_alquiler')),
  brands      jsonb not null default '[]' check (jsonb_typeof(brands) = 'array'),
  categories  jsonb not null default '[]' check (jsonb_typeof(categories) = 'array'),
  disciplines jsonb not null default '[]' check (jsonb_typeof(disciplines) = 'array'),
  read_at     timestamptz not null default now()
);
alter table public.entity_web_reads enable row level security;
create policy entity_web_reads_read on public.entity_web_reads for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));
revoke all on public.entity_web_reads from anon, authenticated;
grant select on public.entity_web_reads to authenticated;

-- Marcas y categorías finales: la revisión manual manda; sin ella, lo sugerido por la web.
create or replace function public.recompute_entity_products(p_entity uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_reviewed boolean := exists (select 1 from public.entity_brand_reviews where entity_id = p_entity)
                     or exists (select 1 from public.entity_product_category_reviews where entity_id = p_entity);
begin
  delete from public.entity_brands where entity_id = p_entity;
  delete from public.entity_product_categories where entity_id = p_entity;

  insert into public.entity_brands (entity_id, brand_id, origin)
  select entity_id, brand_id, 'manual' from public.entity_brand_reviews where entity_id = p_entity and assigned;
  insert into public.entity_product_categories (entity_id, category_id, origin)
  select entity_id, category_id, 'manual' from public.entity_product_category_reviews where entity_id = p_entity and assigned;

  if v_reviewed then
    return;
  end if;

  insert into public.entity_brands (entity_id, brand_id, origin, confidence)
  select distinct p_entity, b.id, 'auto', 0.90
    from public.entity_web_reads w
    cross join lateral jsonb_array_elements(w.brands) as x
    join public.brands b on b.id = x ->> 'id'
   where w.entity_id = p_entity;
  insert into public.entity_product_categories (entity_id, category_id, origin, confidence)
  select distinct p_entity, c.id, 'auto', 0.80
    from public.entity_web_reads w
    cross join lateral jsonb_array_elements(w.categories) as x
    join public.product_categories c on c.id = x ->> 'id'
   where w.entity_id = p_entity;
end;
$$;

-- Modalidades: igual que en 0030, más las que sugiere la web.
create or replace function public.classify_disciplines(p_entity uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_type public.entity_type;
  v_name text;
begin
  select entity_type, public.discipline_normalize(name) into v_type, v_name
    from public.entities where id = p_entity;

  delete from public.entity_discipline_evidence where entity_id = p_entity;

  if v_type is null or not public.discipline_scope(v_type) then
    perform public.recompute_entity_disciplines(p_entity);
    return;
  end if;

  -- 1 · Campos de modalidades de los registros oficiales.
  insert into public.entity_discipline_evidence
    (entity_id, discipline_id, method, source_id, source_record_id, source_field, matched_text, confidence)
  with items as (
    select sr.id as rec_id, sr.source_id, f.field, f.complete_set, f.complete_prefix, i.item
      from public.entity_sources es
      join public.source_records sr on sr.id = es.source_record_id
      join public.discipline_source_fields f on f.source_id = sr.source_id and f.method = 'fuente_oficial'
      cross join lateral public.discipline_items(sr.payload, f.field) as i(item)
     where es.entity_id = p_entity and jsonb_typeof(sr.payload) = 'object'
  ),
  per_rec as (
    select rec_id, array_agg(item) as all_items, array_agg(substring(item from '^(\S+)')) as first_tokens
      from items group by rec_id
  ),
  usable as (
    select i.*, pr.all_items
      from items i join per_rec pr on pr.rec_id = i.rec_id
     where not (i.complete_set is not null
                and i.complete_set <@ pr.first_tokens
                and i.item ~ i.complete_prefix)
  )
  select distinct on (t.discipline_id, u.rec_id, u.field)
         p_entity, t.discipline_id, 'fuente_oficial'::public.discipline_method, u.source_id, u.rec_id, u.field, u.item, t.confidence
    from usable u
    join public.discipline_terms t on t.scope = 'fuente' and u.item ~ t.pattern
   where t.exclude_if is null
      or not exists (select 1 from unnest(u.all_items) x where x ~ t.exclude_if)
   order by t.discipline_id, u.rec_id, u.field, t.confidence desc;

  -- 2 · Descripciones y textos libres de las fuentes.
  insert into public.entity_discipline_evidence
    (entity_id, discipline_id, method, source_id, source_record_id, source_field, matched_text, confidence)
  select distinct on (t.discipline_id, sr.id, f.field)
         p_entity, t.discipline_id, 'descripcion', sr.source_id, sr.id, f.field,
         left(sr.payload ->> f.field, 200), t.confidence
    from public.entity_sources es
    join public.source_records sr on sr.id = es.source_record_id
    join public.discipline_source_fields f on f.source_id = sr.source_id and f.method = 'descripcion'
    cross join lateral (select public.discipline_normalize(sr.payload ->> f.field) as txt) d
    join public.discipline_terms t on t.scope = 'clave' and d.txt ~ t.pattern
   where es.entity_id = p_entity and jsonb_typeof(sr.payload) = 'object'
     and (t.exclude_if is null or d.txt !~ t.exclude_if)
   order by t.discipline_id, sr.id, f.field, t.confidence desc;

  -- 3 · OpenStreetMap: sport=* (valores separados por «;») y service:bicycle:<x>=yes.
  insert into public.entity_discipline_evidence
    (entity_id, discipline_id, method, source_id, source_record_id, source_field, matched_text, confidence)
  select distinct on (t.discipline_id, sr.id)
         p_entity, t.discipline_id, 'osm', sr.source_id, sr.id, v.field, v.shown, t.confidence
    from public.entity_sources es
    join public.source_records sr on sr.id = es.source_record_id and sr.source_id = 'osm'
    cross join lateral (
      select 'sport' as field, s.val as token, 'sport=' || lower(s.val) as shown
        from regexp_split_to_table(upper(coalesce(sr.payload -> 'tags' ->> 'sport', '')), '\s*;\s*') as s(val)
      union all
      select kv.key, upper(kv.key), kv.key || '=' || kv.value
        from jsonb_each_text(coalesce(sr.payload -> 'tags', '{}'::jsonb)) as kv
       where kv.key ilike 'service:bicycle:%' and lower(kv.value) = 'yes'
    ) v
    join public.discipline_terms t on t.scope = 'osm' and v.token ~ t.pattern
   where es.entity_id = p_entity
   order by t.discipline_id, sr.id, t.confidence desc;

  insert into public.entity_discipline_evidence
    (entity_id, discipline_id, method, source_id, source_record_id, source_field, matched_text, confidence)
  select distinct on (t.discipline_id, sr.id)
         p_entity, t.discipline_id, 'descripcion', sr.source_id, sr.id, 'description',
         left(sr.payload -> 'tags' ->> 'description', 200), t.confidence
    from public.entity_sources es
    join public.source_records sr on sr.id = es.source_record_id and sr.source_id = 'osm'
    cross join lateral (
      select public.discipline_normalize(sr.payload -> 'tags' ->> 'description') as txt,
             public.discipline_normalize(sr.payload -> 'tags' ->> 'description')
               || ' SHOP=' || upper(coalesce(sr.payload -> 'tags' ->> 'shop', '')) as ctx
    ) d
    join public.discipline_terms t on t.scope = 'clave' and d.txt ~ t.pattern
   where es.entity_id = p_entity
     and (t.exclude_if is null or d.ctx !~ t.exclude_if)
   order by t.discipline_id, sr.id, t.confidence desc;

  -- 4 · Nombre: solo sugerencia (0,30). recompute_entity_disciplines() nunca lo asigna.
  if v_name is not null then
    insert into public.entity_discipline_evidence
      (entity_id, discipline_id, method, source_field, matched_text, confidence)
    select distinct on (t.discipline_id) p_entity, t.discipline_id, 'nombre', 'nombre', v_name, 0.30
      from public.discipline_terms t
     where t.scope = 'clave' and v_name ~ t.pattern
       and (t.exclude_if is null or v_name !~ t.exclude_if)
     order by t.discipline_id;
  end if;

  -- 5 · Web de la tienda: solo sugerencia (0,50), hasta que alguien la confirme.
  insert into public.entity_discipline_evidence
    (entity_id, discipline_id, method, source_field, matched_text, confidence, observed_at)
  select p_entity, x ->> 'id', 'web', 'web', left(x ->> 'evidence', 200), 0.50, w.read_at
    from public.entity_web_reads w
    cross join lateral jsonb_array_elements(w.disciplines) as x
   where w.entity_id = p_entity
     and exists (select 1 from public.cycling_disciplines d where d.id = x ->> 'id');

  perform public.recompute_entity_disciplines(p_entity);
end;
$$;

-- Guarda una lectura. Solo la usa el worker (conexión de servidor).
create or replace function public.apply_web_read(
  p_entity uuid, p_url text, p_error text, p_business text,
  p_brands jsonb, p_categories jsonb, p_disciplines jsonb
)
returns void
language plpgsql
set search_path = ''
as $$
begin
  if not exists (select 1 from public.entities
                  where id = p_entity and entity_type = 'comercio' and merged_into is null) then
    return;
  end if;
  insert into public.entity_web_reads as w (entity_id, url, status, error, business, brands, categories, disciplines, read_at)
  values (p_entity, p_url, case when p_error is null then 'leida' else 'error' end, p_error, p_business,
          coalesce(p_brands, '[]'), coalesce(p_categories, '[]'), coalesce(p_disciplines, '[]'), now())
  on conflict (entity_id) do update
    set url = excluded.url, status = excluded.status, error = excluded.error, business = excluded.business,
        brands = excluded.brands, categories = excluded.categories, disciplines = excluded.disciplines, read_at = excluded.read_at
    -- Un fallo pasajero no borra lo que ya se había leído.
    where excluded.status = 'leida' or w.status = 'error';
  perform public.recompute_entity_products(p_entity);
  perform public.classify_disciplines(p_entity);
end;
$$;

revoke all on function public.recompute_entity_products(uuid) from public, anon, authenticated;
revoke all on function public.classify_disciplines(uuid) from public, anon, authenticated;
revoke all on function public.apply_web_read(uuid, text, text, text, jsonb, jsonb, jsonb) from public, anon, authenticated;
