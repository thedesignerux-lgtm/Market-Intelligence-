-- 0030 · Modalidades ciclistas también para las tiendas
--
-- Mismo modelo que los clubes (ADR-0017): evidencias con procedencia y confianza, el nombre
-- solo sugiere, la revisión manual manda y no se toca ningún dato importado. Las tiendas solo
-- vienen de OpenStreetMap, así que sus evidencias son:
--   · etiquetas service:bicycle:<modalidad>=yes (p. ej. service:bicycle:ebike=yes, …:mtb=yes)
--   · la descripción de OSM (description=*)
-- Novedades:
--   · discipline_scope(): qué tipos de entidad se clasifican (club y comercio). Lo usan la
--     clasificación, la revisión y los filtros «Sin clasificar», para cambiarlo en un solo sitio.
--   · exclude_if también se aplica a descripciones y nombres: «enduro» no cuenta en una tienda
--     de motos (shop=motorcycle) ni en un texto que habla de motos.

create or replace function public.discipline_scope(t public.entity_type)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select t in ('club'::public.entity_type, 'comercio'::public.entity_type)
$$;

-- Etiquetas de servicio de OpenStreetMap (token «SERVICE:BICYCLE:<X>» cuando vale «yes»).
insert into public.discipline_terms (scope, pattern, discipline_id, confidence, note) values
  ('osm', '^SERVICE:BICYCLE:(EBIKES?|E-BIKES?|ELECTRIC|ELECTRIC_BIKES?|ELECTRIC_BICYCLES?|PEDELEC)$', 'ebike',      0.80, 'Tienda/taller de bicicletas eléctricas'),
  ('osm', '^SERVICE:BICYCLE:(MTB|MOUNTAIN_?BIKES?|MOUNTAINBIKE)$',                                   'mtb',        0.80, null),
  ('osm', '^SERVICE:BICYCLE:(ROAD|ROAD_?BIKES?|RACING|RACING_BIKES?)$',                              'carretera',  0.80, null),
  ('osm', '^SERVICE:BICYCLE:BMX$',                                                                    'bmx',        0.80, null),
  ('osm', '^SERVICE:BICYCLE:GRAVEL$',                                                                 'gravel',     0.80, null),
  ('osm', '^SERVICE:BICYCLE:(CYCLOCROSS|CYCLO-CROSS)$',                                               'ciclocross', 0.80, null),
  ('osm', '^SERVICE:BICYCLE:(TRIATHLON|TRI)$',                                                        'triatlon',   0.80, null),
  ('osm', '^SERVICE:BICYCLE:(DOWNHILL|ENDURO)$',                                                      'enduro_dh',  0.80, null),
  ('osm', '^SERVICE:BICYCLE:(CARGO|CARGO_BIKES?|FOLDING|FOLDING_BIKES?|CITY|CITY_BIKES?|URBAN)$',     'urbano',     0.70, 'Bicis de carga, plegables o de ciudad'),
  -- Palabras clave nuevas (descripciones; en el nombre solo sugieren)
  ('clave', '\m(RACING BIKES?|BICIS? DE CARRETERA|BICICLETAS? DE CARRETERA)\M',              'carretera', 0.70, null),
  ('clave', '\m(MONTAIN ?BIKE|BICIS? DE MONTANA|BICICLETAS? DE MONTANA)\M',                  'mtb',       0.70, 'Incluye la falta de ortografía habitual «montain»'),
  ('clave', '\m(PLEGABLES?|BICIS? DE CARGA|BICICLETAS? DE CARGA|CARGO ?BIKES?|CICLOLOGISTICA)\M', 'urbano', 0.70, 'Plegables, de carga y ciclologística');

-- «Enduro/downhill» en texto libre no cuenta si el texto o la tienda hablan de motos.
update public.discipline_terms
   set exclude_if = '\m(MOTOS?|MOTOCICLETAS?|MOTORCYCLES?|MOTOCICLISMO|SHOP=MOTORCYCLE)\M'
 where scope = 'clave' and discipline_id = 'enduro_dh';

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

  perform public.recompute_entity_disciplines(p_entity);
end;
$$;

create or replace function public.set_entity_disciplines(p_entity uuid, p_disciplines text[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.has_role_anywhere(array['admin', 'editor', 'comercial']::public.app_role[]) then
    raise exception 'Permiso denegado: tu rol no permite clasificar' using errcode = '42501';
  end if;
  if not exists (select 1 from public.entities
                  where id = p_entity and public.discipline_scope(entity_type) and merged_into is null) then
    raise exception 'Solo se pueden clasificar clubes y tiendas activos';
  end if;
  if exists (select 1 from unnest(coalesce(p_disciplines, '{}')) d
              where d not in (select id from public.cycling_disciplines)) then
    raise exception 'Modalidad desconocida';
  end if;

  insert into public.entity_discipline_reviews (entity_id, discipline_id, assigned, decided_by, decided_at)
  select p_entity, d.id, d.id = any (coalesce(p_disciplines, '{}')), auth.uid(), now()
    from public.cycling_disciplines d
  on conflict (entity_id, discipline_id) do update
    set assigned = excluded.assigned, decided_by = excluded.decided_by, decided_at = excluded.decided_at;

  perform public.recompute_entity_disciplines(p_entity);

  insert into public.audit_log (actor_id, action, target_type, target_id, details)
  values (auth.uid(), 'entity.disciplines_reviewed', 'entity', p_entity::text,
          jsonb_build_object('disciplines', to_jsonb(coalesce(p_disciplines, '{}'))));
end;
$$;

revoke all on function public.discipline_scope(public.entity_type) from public, anon;
grant execute on function public.discipline_scope(public.entity_type) to authenticated;
revoke all on function public.classify_disciplines(uuid) from public, anon, authenticated;
revoke all on function public.set_entity_disciplines(uuid, text[]) from public, anon;
grant execute on function public.set_entity_disciplines(uuid, text[]) to authenticated;

-- Filtros «Sin clasificar» de búsqueda, mapa y cola de contacto: clubes y tiendas.
-- (Mismas funciones que en 0029; solo cambia el tipo de entidad, ahora vía discipline_scope().)
create or replace function public.search_entities(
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
  p_disciplines   text[] default null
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

revoke all on function public.search_entities(uuid, text, public.entity_type[], text, text, text, int, real, text, uuid, text, smallint, text, text, text[], text[], text[], text[], text[]) from public, anon;
grant execute on function public.search_entities(uuid, text, public.entity_type[], text, text, text, int, real, text, uuid, text, smallint, text, text, text[], text[], text[], text[], text[]) to authenticated;

create or replace function public.map_features(
  p_workspace uuid, p_west double precision, p_south double precision, p_east double precision, p_north double precision,
  p_zoom integer, p_types public.entity_type[] default null, p_category text default null, p_crm_status text default null,
  p_max_points integer default 1500, p_role text default null,
  -- Modalidades ciclistas (cualquiera de ellas). 'sin_clasificar' = clubes o tiendas sin ninguna modalidad.
  p_disciplines text[] default null
)
returns jsonb
language sql
stable
set search_path = public, extensions
as $$
  with f as (
    select e.id, e.geom, e.name, e.entity_type, e.category_id, s.slug as crm_status
    from entities e
    left join entity_crm c on c.entity_id = e.id and c.workspace_id = p_workspace
    left join crm_statuses s on s.id = c.status_id
    left join entity_roles r on r.entity_id = e.id and r.workspace_id = p_workspace
    where e.merged_into is null and e.geom is not null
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

revoke all on function public.map_features(uuid, double precision, double precision, double precision, double precision, integer, public.entity_type[], text, text, integer, text, text[]) from public, anon;
grant execute on function public.map_features(uuid, double precision, double precision, double precision, double precision, integer, public.entity_type[], text, text, integer, text, text[]) to authenticated;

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

revoke all on function public.contact_queue(uuid, public.entity_type, text, boolean, int, int, text[]) from public, anon;
grant execute on function public.contact_queue(uuid, public.entity_type, text, boolean, int, int, text[]) to authenticated;
