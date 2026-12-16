-- 0035 · Fase 2, saneamiento del motor de matching.
--   1. Validación de tiendas (confirmada, probable o descartada) con motivos. La revisión manual manda.
--   2. Las descartadas se ocultan del directorio, el mapa y «Contactar hoy» (no se borra nada).
--   3. Las fusiones y su reversión conservan también revisiones, marcas, categorías e historial.
--   4. Mapa: «Sin clasificar» vuelve a incluir las tiendas.

create table public.store_validation_reviews (
  entity_id   uuid primary key references public.entities(id) on delete cascade,
  status      text not null check (status in ('confirmada', 'probable', 'descartada')),
  reason      text check (reason is null or char_length(btrim(reason)) between 3 and 300),
  decided_by  uuid references auth.users(id) on delete set null,
  decided_at  timestamptz not null default now()
);

create table public.store_validations (
  entity_id   uuid primary key references public.entities(id) on delete cascade,
  status      text not null check (status in ('confirmada', 'probable', 'descartada')),
  reasons     text[] not null default '{}',
  origin      text not null check (origin in ('auto', 'manual')),
  updated_at  timestamptz not null default now()
);
create index store_validations_status_idx on public.store_validations (status);

alter table public.store_validation_reviews enable row level security;
alter table public.store_validations enable row level security;
create policy store_validation_reviews_read on public.store_validation_reviews for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));
create policy store_validations_read on public.store_validations for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));
revoke all on public.store_validation_reviews, public.store_validations from anon, authenticated;
grant select on public.store_validation_reviews, public.store_validations to authenticated;

-- Reglas automáticas. Solo usan datos declarados por las fuentes; ante la duda, «probable».
create or replace function public.recompute_store_validation(p_entity uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_type    public.entity_type;
  v_name    text;
  r         public.store_validation_reviews;
  o         record;
  bikeword  boolean;
  v_status  text;
  v_reasons text[] := '{}';
begin
  select entity_type, public.search_normalize(name) into v_type, v_name
    from public.entities where id = p_entity;
  if v_type is distinct from 'comercio'::public.entity_type then
    delete from public.store_validations where entity_id = p_entity;
    return;
  end if;

  select * into r from public.store_validation_reviews where entity_id = p_entity;
  if found then
    v_status := r.status;
    v_reasons := array[coalesce(r.reason, 'Revisada a mano')];
  else
    select count(*) as n,
           coalesce(bool_or(t ->> 'shop' = 'bicycle'), false) as shop_bike,
           coalesce(bool_or(t ->> 'shop' is not null and t ->> 'shop' not in ('bicycle', 'bicycle rental', 'sports', 'rental')), false) as shop_other,
           coalesce(bool_or(t ->> 'amenity' in ('restaurant', 'bar', 'fast_food', 'pub')), false) as food,
           coalesce(bool_or(t ->> 'amenity' = 'bicycle_repair_station'), false) as station,
           coalesce(bool_or(t ->> 'service:bicycle:retail' = 'yes'), false) as sells,
           coalesce(bool_or(t ->> 'service:bicycle:retail' = 'no'), false) as sells_not,
           coalesce(bool_and(missing_since is not null), false) as gone
      into o
      from (select coalesce(sr.payload -> 'tags', '{}'::jsonb) as t, sr.missing_since
              from public.entity_sources es
              join public.source_records sr on sr.id = es.source_record_id and sr.source_id = 'osm'
             where es.entity_id = p_entity) x;
    bikeword := v_name ~ '(bici|bike|cicl|cycl|velo|pedal|mtb|btt)';

    if o.n = 0 then
      v_status := 'probable';
      v_reasons := array['Sin datos de OpenStreetMap que lo confirmen'];
    elsif not o.shop_bike then
      if o.food then
        v_status := 'descartada'; v_reasons := array['Es un bar o restaurante, no una tienda de bicicletas'];
      elsif v_name ~ '\m(hotel|hostal|hostel|apartamentos?|apartaments?|suites|camping|resort)\M' then
        v_status := 'descartada'; v_reasons := array['Es un alojamiento, no una tienda de bicicletas'];
      elsif o.station and not o.sells and not bikeword then
        v_status := 'descartada'; v_reasons := array['Punto de autorreparación, no una tienda'];
      elsif o.shop_other and not bikeword then
        v_status := 'descartada'; v_reasons := array['Negocio de otro sector'];
      else
        v_status := 'probable'; v_reasons := array['No está etiquetada como tienda de bicicletas'];
      end if;
    else
      if o.food then v_reasons := v_reasons || 'También figura como bar o restaurante'::text; end if;
      if v_name ~ '\m(motos?|motor|motorista|motocicletas|motorsports?)\M' and not bikeword then
        v_reasons := v_reasons || 'El nombre apunta a motos'::text;
      end if;
      if o.sells_not then v_reasons := v_reasons || 'Declara que no vende bicicletas'::text; end if;
      if not o.sells and v_name ~ '\m(rent|rental|rentals|alquiler|lloguer|tours?)\M' then
        v_reasons := v_reasons || 'El nombre apunta a alquiler o rutas'::text;
      end if;
      if cardinality(v_reasons) = 0 then
        v_status := 'confirmada'; v_reasons := array['Etiquetada como tienda de bicicletas en OpenStreetMap'];
      else
        v_status := 'probable';
      end if;
    end if;
    if o.gone then
      v_reasons := v_reasons || 'Ya no aparece en su fuente'::text;
      if v_status = 'confirmada' then v_status := 'probable'; end if;
    end if;
  end if;

  insert into public.store_validations (entity_id, status, reasons, origin, updated_at)
  values (p_entity, v_status, v_reasons, case when r.entity_id is null then 'auto' else 'manual' end, now())
  on conflict (entity_id) do update
    set status = excluded.status, reasons = excluded.reasons, origin = excluded.origin, updated_at = excluded.updated_at;
end;
$$;

-- Revisión manual. p_status null = volver a la validación automática.
create or replace function public.set_store_validation(p_entity uuid, p_status text, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.has_role_anywhere(array['admin', 'editor', 'comercial']::public.app_role[]) then
    raise exception 'Permiso denegado: tu rol no permite validar' using errcode = '42501';
  end if;
  if not exists (select 1 from public.entities where id = p_entity and entity_type = 'comercio' and merged_into is null) then
    raise exception 'Solo se validan tiendas activas' using errcode = '22023';
  end if;
  if p_status is null then
    delete from public.store_validation_reviews where entity_id = p_entity;
  else
    insert into public.store_validation_reviews (entity_id, status, reason, decided_by, decided_at)
    values (p_entity, p_status, nullif(btrim(coalesce(p_reason, '')), ''), auth.uid(), now())
    on conflict (entity_id) do update
      set status = excluded.status, reason = excluded.reason, decided_by = excluded.decided_by, decided_at = excluded.decided_at;
  end if;
  perform public.recompute_store_validation(p_entity);
  insert into public.audit_log (actor_id, action, target_type, target_id, details)
  values (auth.uid(), 'entity.store_validated', 'entity', p_entity::text,
          jsonb_build_object('status', p_status, 'reason', p_reason));
end;
$$;

-- Marcas y categorías finales a partir de la revisión manual.
create or replace function public.recompute_entity_products(p_entity uuid)
returns void
language plpgsql
set search_path = ''
as $$
begin
  delete from public.entity_brands where entity_id = p_entity and origin = 'manual';
  insert into public.entity_brands (entity_id, brand_id, origin)
  select entity_id, brand_id, 'manual' from public.entity_brand_reviews where entity_id = p_entity and assigned
  on conflict (entity_id, brand_id) do update set origin = 'manual', confidence = excluded.confidence;
  delete from public.entity_product_categories where entity_id = p_entity and origin = 'manual';
  insert into public.entity_product_categories (entity_id, category_id, origin)
  select entity_id, category_id, 'manual' from public.entity_product_category_reviews where entity_id = p_entity and assigned
  on conflict (entity_id, category_id) do update set origin = 'manual', confidence = excluded.confidence;
end;
$$;

revoke all on function public.recompute_store_validation(uuid) from public, anon, authenticated;
revoke all on function public.recompute_entity_products(uuid) from public, anon, authenticated;
revoke all on function public.set_store_validation(uuid, text, text) from public, anon;
grant execute on function public.set_store_validation(uuid, text, text) to authenticated;

-- Cada vez que se recalcula una entidad (importación incluida) se revalida.


create or replace function public.refresh_entity(p_entity_id uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v record;
begin
  update public.field_values set is_selected = false where entity_id = p_entity_id and is_selected;

  update public.field_values fv set is_selected = true
  from (
    select distinct on (field) id
    from public.field_values
    where entity_id = p_entity_id
    order by field,
             case method when 'manual' then 4 when 'verified' then 3 when 'found' then 2 else 1 end desc,
             confidence desc,
             observed_at desc,
             id desc
  ) best
  where fv.id = best.id;

  for v in select field, value from public.field_values where entity_id = p_entity_id and is_selected loop
    if v.field = 'name' then
      update public.entities set name = v.value #>> '{}' where id = p_entity_id;
    elsif v.field = 'address' then
      update public.entities
        set address = v.value ->> 'text',
            address_is_personal = coalesce((v.value ->> 'is_personal')::boolean, false)
        where id = p_entity_id;
    elsif v.field = 'postal_code' then
      update public.entities set postal_code = v.value #>> '{}' where id = p_entity_id;
    elsif v.field = 'municipality_code' then
      update public.entities set municipality_code = v.value #>> '{}' where id = p_entity_id;
    elsif v.field = 'location' then
      update public.entities
        set geom = extensions.st_setsrid(extensions.st_makepoint((v.value ->> 'lon')::float8, (v.value ->> 'lat')::float8), 4326),
            location_precision = (v.value ->> 'precision')::public.location_precision
        where id = p_entity_id;
    end if;
  end loop;

  update public.entities e set
    last_seen_at = coalesce((
      select max(sr.last_seen_at) from public.entity_sources es
      join public.source_records sr on sr.id = es.source_record_id
      where es.entity_id = e.id), e.last_seen_at),
    status = case
      when e.status = 'closed' then 'closed'
      when exists (select 1 from public.entity_sources es join public.source_records sr on sr.id = es.source_record_id
                   where es.entity_id = e.id and sr.missing_since is null) then 'active'
      when exists (select 1 from public.entity_sources es where es.entity_id = e.id) then 'unverified'
      else e.status end
  where e.id = p_entity_id;

  begin
    perform public.classify_disciplines(p_entity_id);
  exception when others then
    raise warning 'classify_disciplines(%) falló: %', p_entity_id, sqlerrm;
  end;

  begin
    perform public.recompute_store_validation(p_entity_id);
  exception when others then
    raise warning 'recompute_store_validation(%) falló: %', p_entity_id, sqlerrm;
  end;
end;
$$;

create or replace function public.merge_entities(p_survivor uuid, p_merged uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_event uuid;
  v_records uuid[];
  v_values bigint[];
  v_contacts bigint[];
  v_identifiers jsonb;
  v_categories jsonb;
  v_notes uuid[];
  v_crm jsonb;
  v_roles jsonb;
  v_disc text[];
  v_brands text[];
  v_cats text[];
  v_validation boolean;
  v_events bigint[];
  a uuid := least(p_survivor, p_merged);
  b uuid := greatest(p_survivor, p_merged);
begin
  perform public.assert_curator();
  if p_survivor = p_merged then
    raise exception 'No se puede fusionar una entidad consigo misma';
  end if;
  perform 1 from public.entities where id in (p_survivor, p_merged) for update;
  if (select count(*) from public.entities where id in (p_survivor, p_merged) and merged_into is null) <> 2 then
    raise exception 'Alguna de las entidades no existe o ya está fusionada';
  end if;
  if (select count(distinct entity_type) from public.entities where id in (p_survivor, p_merged)) <> 1 then
    raise exception 'No se pueden fusionar entidades de distinto tipo';
  end if;

  with m as (
    update public.entity_sources set entity_id = p_survivor
    where entity_id = p_merged returning source_record_id
  ) select coalesce(array_agg(source_record_id), '{}') into v_records from m;

  with m as (
    update public.field_values fv set entity_id = p_survivor, is_selected = false
    where fv.entity_id = p_merged
      and not exists (select 1 from public.field_values x where x.entity_id = p_survivor and x.field = fv.field
                      and x.source_id = fv.source_id and x.source_record_id is not distinct from fv.source_record_id)
    returning fv.id
  ) select coalesce(array_agg(id), '{}') into v_values from m;

  with m as (
    update public.contact_points cp set entity_id = p_survivor
    where cp.entity_id = p_merged
      and not exists (select 1 from public.contact_points x where x.entity_id = p_survivor and x.kind = cp.kind and x.normalized = cp.normalized)
    returning cp.id
  ) select coalesce(array_agg(id), '{}') into v_contacts from m;

  with m as (
    update public.entity_identifiers ei set entity_id = p_survivor
    where ei.entity_id = p_merged
      and not exists (select 1 from public.entity_identifiers x where x.entity_id = p_survivor and x.scheme = ei.scheme and x.value = ei.value)
    returning ei.scheme, ei.value
  ) select coalesce(jsonb_agg(jsonb_build_object('scheme', scheme, 'value', value)), '[]') into v_identifiers from m;

  with m as (
    update public.entity_categories ec set entity_id = p_survivor
    where ec.entity_id = p_merged
      and not exists (select 1 from public.entity_categories x where x.entity_id = p_survivor and x.category_id = ec.category_id and x.source_id = ec.source_id)
    returning ec.category_id, ec.source_id
  ) select coalesce(jsonb_agg(jsonb_build_object('category_id', category_id, 'source_id', source_id)), '[]') into v_categories from m;

  with m as (
    update public.entity_notes set entity_id = p_survivor where entity_id = p_merged returning id
  ) select coalesce(array_agg(id), '{}') into v_notes from m;

  -- CRM: si la superviviente no tiene estado en ese espacio, hereda el de la fusionada.
  with m as (
    update public.entity_crm c set entity_id = p_survivor
    where c.entity_id = p_merged
      and not exists (select 1 from public.entity_crm x where x.entity_id = p_survivor and x.workspace_id = c.workspace_id)
    returning c.workspace_id
  ) select coalesce(jsonb_agg(workspace_id), '[]') into v_crm from m;

  -- Roles comerciales: como el CRM, la superviviente hereda los de la fusionada si no tiene propios.
  with m as (
    update public.entity_roles x set entity_id = p_survivor
    where x.entity_id = p_merged
      and not exists (select 1 from public.entity_roles y where y.entity_id = p_survivor and y.workspace_id = x.workspace_id)
    returning x.workspace_id
  ) select coalesce(jsonb_agg(workspace_id), '[]') into v_roles from m;

  -- Revisiones manuales: la superviviente conserva las suyas y recibe las que no tenía.
  with m as (
    update public.entity_discipline_reviews x set entity_id = p_survivor
    where x.entity_id = p_merged
      and not exists (select 1 from public.entity_discipline_reviews y where y.entity_id = p_survivor and y.discipline_id = x.discipline_id)
    returning x.discipline_id
  ) select coalesce(array_agg(discipline_id), '{}') into v_disc from m;

  with m as (
    update public.entity_brand_reviews x set entity_id = p_survivor
    where x.entity_id = p_merged
      and not exists (select 1 from public.entity_brand_reviews y where y.entity_id = p_survivor and y.brand_id = x.brand_id)
    returning x.brand_id
  ) select coalesce(array_agg(brand_id), '{}') into v_brands from m;

  with m as (
    update public.entity_product_category_reviews x set entity_id = p_survivor
    where x.entity_id = p_merged
      and not exists (select 1 from public.entity_product_category_reviews y where y.entity_id = p_survivor and y.category_id = x.category_id)
    returning x.category_id
  ) select coalesce(array_agg(category_id), '{}') into v_cats from m;

  update public.store_validation_reviews set entity_id = p_survivor
  where entity_id = p_merged
    and not exists (select 1 from public.store_validation_reviews y where y.entity_id = p_survivor);
  v_validation := found;

  -- Historial comercial: se ve entero en la superviviente.
  with m as (
    update public.crm_events set entity_id = p_survivor where entity_id = p_merged returning id
  ) select coalesce(array_agg(id), '{}') into v_events from m;

  update public.entities set merged_into = p_survivor where id = p_merged;

  insert into public.merge_events (survivor_id, merged_id, moved, performed_by)
  values (p_survivor, p_merged, jsonb_build_object(
            'source_records', to_jsonb(v_records), 'field_values', to_jsonb(v_values),
            'contact_points', to_jsonb(v_contacts), 'identifiers', v_identifiers,
            'categories', v_categories, 'notes', to_jsonb(v_notes), 'crm_workspaces', v_crm,
            'role_workspaces', v_roles,
            'discipline_reviews', to_jsonb(v_disc), 'brand_reviews', to_jsonb(v_brands),
            'category_reviews', to_jsonb(v_cats), 'validation_review', v_validation,
            'crm_events', to_jsonb(v_events)),
          auth.uid())
  returning id into v_event;

  update public.duplicate_candidates set status = 'same', reviewed_at = now(), reviewed_by = auth.uid()
  where entity_a = a and entity_b = b;

  insert into public.audit_log (actor_id, action, target_type, target_id, details)
  values (auth.uid(), 'entity.merge', 'entity', p_survivor::text, jsonb_build_object('merged_id', p_merged, 'merge_event', v_event));

  perform public.refresh_entity(p_survivor);
  perform public.recompute_entity_products(p_survivor);
  perform public.recompute_entity_products(p_merged);
  return v_event;
end;
$$;

create or replace function public.revert_merge(p_event uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  ev public.merge_events;
  x jsonb;
begin
  perform public.assert_curator();
  select * into ev from public.merge_events where id = p_event for update;
  if not found or ev.reverted_at is not null then
    raise exception 'La fusión no existe o ya se deshizo';
  end if;

  update public.entity_sources set entity_id = ev.merged_id
    where source_record_id in (select (jsonb_array_elements_text(ev.moved -> 'source_records'))::uuid);
  update public.field_values set entity_id = ev.merged_id, is_selected = false
    where id in (select (jsonb_array_elements_text(ev.moved -> 'field_values'))::bigint);
  update public.contact_points set entity_id = ev.merged_id
    where id in (select (jsonb_array_elements_text(ev.moved -> 'contact_points'))::bigint);
  for x in select * from jsonb_array_elements(ev.moved -> 'identifiers') loop
    update public.entity_identifiers set entity_id = ev.merged_id
      where entity_id = ev.survivor_id and scheme = x ->> 'scheme' and value = x ->> 'value';
  end loop;
  for x in select * from jsonb_array_elements(ev.moved -> 'categories') loop
    update public.entity_categories set entity_id = ev.merged_id
      where entity_id = ev.survivor_id and category_id = x ->> 'category_id' and source_id = x ->> 'source_id';
  end loop;
  update public.entity_notes set entity_id = ev.merged_id
    where id in (select (jsonb_array_elements_text(ev.moved -> 'notes'))::uuid);
  update public.entity_crm set entity_id = ev.merged_id
    where entity_id = ev.survivor_id
      and workspace_id in (select (jsonb_array_elements_text(ev.moved -> 'crm_workspaces'))::uuid);
  update public.entity_roles set entity_id = ev.merged_id
    where entity_id = ev.survivor_id
      and workspace_id in (select (jsonb_array_elements_text(coalesce(ev.moved -> 'role_workspaces', '[]'::jsonb)))::uuid);

  -- Las fusiones anteriores a esta versión no guardaron estas claves: no hay nada que devolver.
  update public.entity_discipline_reviews set entity_id = ev.merged_id
    where entity_id = ev.survivor_id
      and discipline_id in (select jsonb_array_elements_text(coalesce(ev.moved -> 'discipline_reviews', '[]')));
  update public.entity_brand_reviews set entity_id = ev.merged_id
    where entity_id = ev.survivor_id
      and brand_id in (select jsonb_array_elements_text(coalesce(ev.moved -> 'brand_reviews', '[]')));
  update public.entity_product_category_reviews set entity_id = ev.merged_id
    where entity_id = ev.survivor_id
      and category_id in (select jsonb_array_elements_text(coalesce(ev.moved -> 'category_reviews', '[]')));
  if coalesce((ev.moved ->> 'validation_review')::boolean, false) then
    update public.store_validation_reviews set entity_id = ev.merged_id where entity_id = ev.survivor_id;
  end if;
  update public.crm_events set entity_id = ev.merged_id
    where id in (select (jsonb_array_elements_text(coalesce(ev.moved -> 'crm_events', '[]')))::bigint);

  update public.entities set merged_into = null where id = ev.merged_id;
  update public.merge_events set reverted_at = now(), reverted_by = auth.uid() where id = p_event;
  update public.duplicate_candidates set status = 'pending', reviewed_at = null, reviewed_by = null
    where entity_a = least(ev.survivor_id, ev.merged_id) and entity_b = greatest(ev.survivor_id, ev.merged_id);

  insert into public.audit_log (actor_id, action, target_type, target_id, details)
  values (auth.uid(), 'entity.merge_revert', 'entity', ev.survivor_id::text, jsonb_build_object('merge_event', p_event));

  perform public.refresh_entity(ev.survivor_id);
  perform public.refresh_entity(ev.merged_id);
  perform public.recompute_entity_products(ev.survivor_id);
  perform public.recompute_entity_products(ev.merged_id);
end;
$$;

drop function public.search_entities(uuid, text, public.entity_type[], text, text, text, int, real, text, uuid, text, smallint, text, text, text[], text[], text[], text[], text[], text[], text[]);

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
  p_product_categories text[] default null,
  -- Validación de tiendas. null = todo menos las descartadas; 'todas' = sin filtrar.
  p_validation    text default null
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
  disciplines text[],
  validation         text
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
      and case
            when p_validation = 'todas' then true
            -- Las descartadas con seguimiento comercial siguen a la vista: no se pierde una gestión.
            when p_validation is null then c.status_id is not null
              or not exists (select 1 from store_validations sv where sv.entity_id = e.id and sv.status = 'descartada')
            else exists (select 1 from store_validations sv where sv.entity_id = e.id and sv.status = p_validation)
          end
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
            join cycling_disciplines cd on cd.id = ed.discipline_id where ed.entity_id = b.id),
         (select sv.status from store_validations sv where sv.entity_id = b.id)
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

revoke all on function public.search_entities(uuid, text, public.entity_type[], text, text, text, int, real, text, uuid, text, smallint, text, text, text[], text[], text[], text[], text[], text[], text[], text) from public, anon;
grant execute on function public.search_entities(uuid, text, public.entity_type[], text, text, text, int, real, text, uuid, text, smallint, text, text, text[], text[], text[], text[], text[], text[], text[], text) to authenticated;

create or replace function public.map_features(
  p_workspace uuid, p_west double precision, p_south double precision, p_east double precision, p_north double precision,
  p_zoom integer, p_types public.entity_type[] default null, p_category text default null, p_crm_status text default null,
  p_max_points integer default 1500, p_role text default null,
  -- Modalidades ciclistas (cualquiera de ellas). 'sin_clasificar' = clubes sin ninguna modalidad.
  p_disciplines text[] default null
)
returns jsonb
language sql
stable
security definer
set search_path = public, extensions, pg_temp
as $$
  with f as (
    select e.id, e.geom, e.name, e.entity_type, e.category_id, s.slug as crm_status
    from entities e
    left join entity_crm c on c.entity_id = e.id and c.workspace_id = p_workspace
    left join crm_statuses s on s.id = c.status_id
    left join entity_roles r on r.entity_id = e.id and r.workspace_id = p_workspace
    where public.is_member(p_workspace)
      and e.merged_into is null and e.geom is not null
      and not exists (select 1 from store_validations sv where sv.entity_id = e.id and sv.status = 'descartada')
      and e.geom && st_makeenvelope(p_west, p_south, p_east, p_north, 4326)
      and (p_types is null or e.entity_type = any (p_types))
      and (p_category is null or exists (
            select 1 from entity_categories ec join categories cg on cg.id = ec.category_id
            where ec.entity_id = e.id and (cg.id = p_category or cg.parent_id = p_category)))
      and (p_crm_status is null or (case when p_crm_status = 'sin_estado' then s.slug is null else s.slug = p_crm_status end))
      and (p_role is null or case p_role
             when 'comprador_potencial'    then coalesce(r.buyer_potential, public.default_buyer(e.entity_type)) and not coalesce(r.buyer_participant, false)
             when 'vendedor_potencial'     then coalesce(r.seller_potential, public.default_seller(e.entity_type)) and not coalesce(r.seller_participant, false)
             when 'participante'           then coalesce(r.buyer_participant, false) or coalesce(r.seller_participant, false)
             when 'comprador_participante' then coalesce(r.buyer_participant, false)
             when 'vendedor_participante'  then coalesce(r.seller_participant, false)
             when 'canal_potencial'        then coalesce(r.channel_potential, public.default_channel(e.entity_type))
             else false end)
      and (p_disciplines is null or cardinality(p_disciplines) = 0
           or exists (select 1 from entity_disciplines ed where ed.entity_id = e.id and ed.discipline_id = any (p_disciplines))
           or ('sin_clasificar' = any (p_disciplines) and public.discipline_scope(e.entity_type)
               and not exists (select 1 from entity_disciplines ed where ed.entity_id = e.id)))
  ),
  n as (select count(*)::int as total from f),
  points as (
    select jsonb_agg(jsonb_build_object(
             'type', 'Feature',
             'geometry', st_asgeojson(geom, 6)::jsonb,
             'properties', jsonb_build_object('id', id, 'name', name, 'entity_type', entity_type,
                                              'category_id', category_id, 'crm_status', crm_status))) as features
    from (select * from f limit least(p_max_points, 5000)) x
  ),
  clusters as (
    select jsonb_agg(jsonb_build_object(
             'type', 'Feature',
             'geometry', st_asgeojson(center, 6)::jsonb,
             'properties', case when cnt = 1
               then jsonb_build_object('id', one_id, 'name', one_name, 'entity_type', one_type,
                                       'category_id', one_cat, 'crm_status', one_status)
               else jsonb_build_object('cluster', true, 'count', cnt,
                      'bbox', jsonb_build_array(st_xmin(ext), st_ymin(ext), st_xmax(ext), st_ymax(ext))) end)) as features
    from (
      select count(*) as cnt, st_centroid(st_collect(geom)) as center, st_extent(geom)::geometry as ext,
             (array_agg(id))[1] as one_id, (array_agg(name))[1] as one_name, (array_agg(entity_type))[1] as one_type,
             (array_agg(category_id))[1] as one_cat, (array_agg(crm_status))[1] as one_status
      from f
      group by st_snaptogrid(geom, (360.0 / power(2, greatest(p_zoom, 0))) * (60.0 / 256.0))
    ) g
  )
  select case
    when p_east - p_west > 30 or p_north - p_south > 30 or p_east <= p_west or p_north <= p_south
      then jsonb_build_object('type', 'FeatureCollection', 'error', 'bbox_invalid', 'features', '[]'::jsonb)
    when p_zoom >= 15 or (select total from n) <= p_max_points
      then jsonb_build_object('type', 'FeatureCollection', 'total', (select total from n), 'clustered', false,
                              'features', coalesce((select features from points), '[]'::jsonb))
    else jsonb_build_object('type', 'FeatureCollection', 'total', (select total from n), 'clustered', true,
                            'features', coalesce((select features from clusters), '[]'::jsonb))
  end
$$;

create or replace function public.contact_queue(
  p_workspace uuid,
  p_type public.entity_type default null,
  p_zone text default null,
  p_only_org boolean default false,
  p_limit int default 25,
  p_offset int default 0,
  p_disciplines text[] default null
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
       and not exists (select 1 from store_validations sv where sv.entity_id = e.id and sv.status = 'descartada')
       and (coalesce(r.buyer_potential, public.default_buyer(e.entity_type))
            or coalesce(r.seller_potential, public.default_seller(e.entity_type))
            or coalesce(r.channel_potential, public.default_channel(e.entity_type)))
       and not coalesce(r.buyer_participant, false)
       and not coalesce(r.seller_participant, false)
       and (s.slug is null or s.slug in ('nuevo', 'pendiente'))
       and c.next_action_at is null
       and not coalesce(s.blocks_contact, false)
       and (p_type is null or e.entity_type = p_type)
       and (p_disciplines is null or cardinality(p_disciplines) = 0
            or exists (select 1 from entity_disciplines ed where ed.entity_id = e.id and ed.discipline_id = any (p_disciplines))
            or ('sin_clasificar' = any (p_disciplines) and public.discipline_scope(e.entity_type)
                and not exists (select 1 from entity_disciplines ed where ed.entity_id = e.id)))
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

-- Validación inicial de todas las tiendas existentes.
select public.recompute_store_validation(id) from public.entities where entity_type = 'comercio' and merged_into is null;
