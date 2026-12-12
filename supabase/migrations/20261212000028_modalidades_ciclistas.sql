-- 0028 · Modalidades ciclistas de los clubes
--
-- Cada club puede tener una o varias modalidades (Carretera, MTB/BTT, Gravel…). La clasificación
-- se basa en EVIDENCIAS con procedencia y confianza, y nunca modifica los datos importados:
--
--   entity_discipline_evidence  qué se encontró, dónde (fuente, registro, campo, texto) y con qué confianza
--   entity_discipline_reviews   decisiones de una persona (asignada / descartada); mandan sobre lo automático
--   entity_disciplines          resultado final (lo que usan directorio, filtros, mapa y búsqueda)
--
-- Reglas:
--   · Se asigna una modalidad automáticamente con evidencia de una fuente (registro oficial,
--     OpenStreetMap o descripción) con confianza ≥ 0,60.
--   · El NOMBRE del club solo genera sugerencias (confianza 0,30): nunca asigna por sí solo.
--   · Sin evidencia suficiente, el club queda «Sin clasificar».
--   · Castilla y León marca a la mayoría de clubes con TODAS las disciplinas del ciclismo
--     (CI001–CI010): esa lista completa no se considera evidencia de ninguna modalidad.
--   · «Enduro» y «Descenso» no cuentan si el mismo registro incluye motociclismo o automovilismo.
--
-- Las reglas de mapeo viven en tablas (discipline_terms, discipline_source_fields): se amplían
-- con un INSERT, sin tocar código. La clasificación se recalcula sola en refresh_entity(), que ya
-- llaman la importación y las fusiones.

-- Catálogo ---------------------------------------------------------------------------------
create table public.cycling_disciplines (
  id    text primary key,
  label text not null,
  sort  int  not null
);
insert into public.cycling_disciplines (id, label, sort) values
  ('carretera',    'Carretera',                  10),
  ('mtb',          'MTB / BTT',                  20),
  ('gravel',       'Gravel',                     30),
  ('ebike',        'Ciclismo eléctrico (E-bike)', 40),
  ('bmx',          'BMX',                        50),
  ('ciclocross',   'Ciclocross',                 60),
  ('enduro_dh',    'Enduro / Descenso (DH)',     70),
  ('cicloturismo', 'Cicloturismo',               80),
  ('triatlon',     'Triatlón',                   90),
  ('urbano',       'Ciclismo urbano',           100);

create type public.discipline_method as enum ('fuente_oficial', 'osm', 'descripcion', 'web', 'nombre');

-- Qué campos de cada fuente contienen modalidades (fuente_oficial) o texto libre (descripcion).
create table public.discipline_source_fields (
  source_id   text not null references public.sources(id),
  field       text not null,
  method      public.discipline_method not null default 'fuente_oficial',
  -- Lista «por defecto» de la fuente: si un registro trae TODOS estos códigos, los términos que
  -- empiezan por complete_prefix no se consideran evidencia (p. ej. Castilla y León).
  complete_set    text[],
  complete_prefix text,
  primary key (source_id, field)
);
insert into public.discipline_source_fields (source_id, field, method, complete_set, complete_prefix)
select v.source_id, v.field, v.method::public.discipline_method, v.complete_set, v.complete_prefix
from (values
  ('red_galicia',                 'especialidades',   'fuente_oficial', null::text[], null),
  ('red_galicia',                 'modalidades',      'fuente_oficial', null, null),
  ('registro_andalucia',          'Deporte',          'fuente_oficial', null, null),
  ('registro_andalucia',          'Otros deportes',   'fuente_oficial', null, null),
  ('registro_aragon',             'modalidades',      'fuente_oficial', null, null),
  ('registro_asturias',           'modalidades',      'fuente_oficial', null, null),
  ('registro_canarias',           'modalidades',      'fuente_oficial', null, null),
  ('registro_castilla_la_mancha', 'modalidad',        'fuente_oficial', null, null),
  ('registro_castilla_leon',      'Deportes',         'fuente_oficial',
     array['CI001','CI002','CI003','CI004','CI005','CI006','CI007','CI008','CI009','CI010'], '^CI0'),
  ('registro_cataluna',           'Modalitats',       'fuente_oficial', null, null),
  ('registro_euskadi',            'modalidadprincipal', 'fuente_oficial', null, null),
  ('registro_euskadi',            'otrasmodalidades', 'fuente_oficial', null, null),
  ('registro_navarra',            'actividades',      'fuente_oficial', null, null),
  ('investigacion_comunidades',   'tematica',         'descripcion', null, null),
  ('investigacion_comunidades',   'actividad',        'descripcion', null, null),
  ('investigacion_comunidades',   'descripcion',      'descripcion', null, null)
) as v(source_id, field, method, complete_set, complete_prefix)
where exists (select 1 from public.sources s where s.id = v.source_id);
-- Registro de Madrid: no trae modalidades (su «modalidad_inferida» la dedujo el importador del
-- nombre), así que no se usa como evidencia.

-- Términos → modalidad. Los patrones se comparan con el texto normalizado (mayúsculas, sin acentos).
--   fuente: término completo de un campo de modalidades (patrón anclado)
--   osm:    valor de la etiqueta sport=* de OpenStreetMap
--   clave:  palabra clave en texto libre (descripción) o en el nombre (solo sugerencia)
create table public.discipline_terms (
  id            int generated always as identity primary key,
  scope         text not null check (scope in ('fuente', 'osm', 'clave')),
  pattern       text not null,
  discipline_id text not null references public.cycling_disciplines(id),
  confidence    numeric(3,2) not null check (confidence > 0 and confidence <= 1),
  exclude_if    text,
  note          text
);
insert into public.discipline_terms (scope, pattern, discipline_id, confidence, exclude_if, note) values
  -- Registros oficiales
  ('fuente', '^(CARRETEIRA|CARRETERA|CICLISME EN CARRETERA|CICLISMO CARRETERA|RUTA \(CICLISME\))$', 'carretera', 0.90, null, null),
  ('fuente', '^CI001\M',                                                     'carretera',    0.85, null, 'Castilla y León, solo si no trae la lista completa'),
  ('fuente', '^(BICICLETA (DE )?MONTANA \(BTT\)|EN BICICLETA DE MONTANA|BTT \(CICLISME EN BICICLETA TOT TERRENY\)|MOUNTAIN BIKE|B\.?T\.?T\.?|CICLISME DE MUNTANYA SORDS \(MOUNTAIN BIKE\))$', 'mtb', 0.90, null, null),
  ('fuente', '^CI003\M',                                                     'mtb',          0.85, null, 'Castilla y León'),
  ('fuente', '^GRAVEL$',                                                     'gravel',       0.90, null, null),
  ('fuente', '^CI012\M',                                                     'gravel',       0.85, null, 'Castilla y León'),
  ('fuente', '^(BMX|BMX \(CICLISME\)|BICI-CROSS \( ?CICLISME\))$',           'bmx',          0.90, null, null),
  ('fuente', '^CI004\M',                                                     'bmx',          0.85, null, 'Castilla y León'),
  ('fuente', '^(CICLO-?CROSS|CICLOCROS)$',                                   'ciclocross',   0.90, null, null),
  ('fuente', '^CI007\M',                                                     'ciclocross',   0.85, null, 'Castilla y León'),
  ('fuente', '^(ENDURO|DESCENSO)$',                                          'enduro_dh',    0.60,
     '^(MOTOCICLISMO|MOTOCICLISME|MOTO ?CROS+|AUTOMOVILISMO|AUTOMOBILISMO|AUTOMOBILISME)', 'Ambiguo: también es una especialidad de motor'),
  ('fuente', '^(CICLOTURISMO|CICLOTURISME)$',                                'cicloturismo', 0.90, null, null),
  ('fuente', '^CI010\M',                                                     'cicloturismo', 0.85, null, 'Castilla y León'),
  ('fuente', '^(TRIATLON|TRIATLO|TRIATLON E PENTATLON MODERNO|TRIATLON Y PENTATLON MODERNO)$', 'triatlon', 0.90, null, null),
  ('fuente', '^TR001\M',                                                     'triatlon',     0.90, null, 'Castilla y León'),
  ('fuente', '^(DUATLON|DUATLO \(TRIATLO\))$',                               'triatlon',     0.60, null, 'Duatlón: misma federación'),
  ('fuente', '^TR003\M',                                                     'triatlon',     0.60, null, 'Castilla y León, duatlón'),
  ('fuente', '^(E-?BIKE|BICICLETA ELECTRICA|CICLISMO ELECTRICO)$',          'ebike',        0.90, null, null),
  ('fuente', '^(CICLISMO URBANO|CICLISME URBA)$',                            'urbano',       0.90, null, null),
  -- OpenStreetMap (sport=*)
  ('osm', '^(MTB|MOUNTAIN_BIKING|MOUNTAINBIKING)$', 'mtb',        0.80, null, null),
  ('osm', '^BMX$',                                  'bmx',        0.80, null, null),
  ('osm', '^(CYCLOCROSS|CYCLO-CROSS)$',             'ciclocross', 0.80, null, null),
  ('osm', '^(ROAD_CYCLING|ROAD_BIKING)$',           'carretera',  0.80, null, null),
  ('osm', '^(TRIATHLON|DUATHLON)$',                 'triatlon',   0.80, null, null),
  ('osm', '^(DOWNHILL|ENDURO_MTB)$',                'enduro_dh',  0.80, null, null),
  -- Palabras clave (descripción: 0,70 · nombre: solo sugerencia)
  ('clave', '\m(CARRETERA|CARRETEIRA|ROAD ?BIKE|CICLISMO EN RUTA)\M',                  'carretera',    0.70, null, null),
  ('clave', '\m(BTT|MTB|MOUNTAIN ?BIKE|TOT ?TERRENY|BICI(CLETA)? DE MONTANA)\M',       'mtb',          0.70, null, null),
  ('clave', '\mGRAVEL\M',                                                              'gravel',       0.70, null, null),
  ('clave', '\m(E-?BIKES?|BICI(CLETA)?S? ELECTRICAS?|CICLISMO ELECTRICO)\M',           'ebike',        0.70, null, null),
  ('clave', '\m(BMX|BICICROSS|BICI-CROSS)\M',                                          'bmx',          0.70, null, null),
  ('clave', '\m(CICLO-?CROSS|CYCLO-?CROSS|CICLOCROS)\M',                               'ciclocross',   0.70, null, null),
  ('clave', '\m(ENDURO|DOWNHILL|DH|FREERIDE)\M',                                       'enduro_dh',    0.70, null, null),
  ('clave', '\m(CICLOTURIS[A-Z]*)\M',                                                  'cicloturismo', 0.70, null, null),
  ('clave', '\m(TRIATL[A-Z]*|TRIATHL[A-Z]*|DUATL[A-Z]*)\M',                            'triatlon',     0.70, null, null),
  ('clave', '\m(CICLISMO URBANO|BICI(CLETA)? URBANA|URBAN BIKE)\M',                    'urbano',       0.70, null, null);

-- Evidencias, decisiones manuales y resultado ---------------------------------------------
create table public.entity_discipline_evidence (
  id               bigint generated always as identity primary key,
  entity_id        uuid not null references public.entities(id) on delete cascade,
  discipline_id    text not null references public.cycling_disciplines(id),
  method           public.discipline_method not null,
  source_id        text references public.sources(id),
  source_record_id uuid references public.source_records(id) on delete cascade,
  source_field     text,
  matched_text     text,
  confidence       numeric(3,2) not null check (confidence > 0 and confidence <= 1),
  observed_at      timestamptz not null default now()
);
create index entity_discipline_evidence_entity_idx on public.entity_discipline_evidence (entity_id);

create table public.entity_discipline_reviews (
  entity_id     uuid not null references public.entities(id) on delete cascade,
  discipline_id text not null references public.cycling_disciplines(id),
  assigned      boolean not null,
  decided_by    uuid references auth.users(id),
  decided_at    timestamptz not null default now(),
  primary key (entity_id, discipline_id)
);

create table public.entity_disciplines (
  entity_id     uuid not null references public.entities(id) on delete cascade,
  discipline_id text not null references public.cycling_disciplines(id),
  confidence    numeric(3,2) not null,
  origin        text not null check (origin in ('auto', 'manual')),
  primary key (entity_id, discipline_id)
);
create index entity_disciplines_discipline_idx on public.entity_disciplines (discipline_id);

-- Funciones -------------------------------------------------------------------------------
create or replace function public.discipline_normalize(t text)
returns text
language sql
stable
set search_path = ''
as $$
  select nullif(regexp_replace(upper(public.immutable_unaccent(trim(coalesce(t, '')))), '\s+', ' ', 'g'), '')
$$;

-- Términos de un campo: admite listas JSON (["A","B"]) o texto separado por comas («A, B», «[A, B]»).
create or replace function public.discipline_items(p_payload jsonb, p_field text)
returns setof text
language sql
stable
set search_path = ''
as $$
  select n from (
    select public.discipline_normalize(x) as n
    from (
      select jsonb_array_elements_text(p_payload -> p_field) as x
       where jsonb_typeof(p_payload -> p_field) = 'array'
      union all
      select regexp_split_to_table(trim(both '[]' from p_payload ->> p_field), '\s*,\s*')
       where jsonb_typeof(p_payload -> p_field) = 'string'
    ) s
  ) t
  where n is not null and n !~ '^-+$'
$$;

-- Resultado final de un club: decisiones manuales + evidencias automáticas suficientes.
create or replace function public.recompute_entity_disciplines(p_entity uuid)
returns void
language sql
set search_path = ''
as $$
  delete from public.entity_disciplines where entity_id = p_entity;
  insert into public.entity_disciplines (entity_id, discipline_id, confidence, origin)
  select p_entity, r.discipline_id, 1, 'manual'
    from public.entity_discipline_reviews r
   where r.entity_id = p_entity and r.assigned
  union all
  select p_entity, ev.discipline_id, max(ev.confidence), 'auto'
    from public.entity_discipline_evidence ev
   where ev.entity_id = p_entity
     and ev.method <> 'nombre'
     and ev.confidence >= 0.60
     and not exists (select 1 from public.entity_discipline_reviews r
                      where r.entity_id = p_entity and r.discipline_id = ev.discipline_id)
   group by ev.discipline_id;
$$;

-- Recalcula las evidencias automáticas de un club a partir de sus registros de origen y su nombre.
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

  if v_type is distinct from 'club'::public.entity_type then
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
    join public.discipline_terms t on t.scope = 'clave'
                                  and public.discipline_normalize(sr.payload ->> f.field) ~ t.pattern
   where es.entity_id = p_entity and jsonb_typeof(sr.payload) = 'object'
   order by t.discipline_id, sr.id, f.field, t.confidence desc;

  -- 3 · OpenStreetMap: etiqueta sport=* (valores separados por «;») y descripción.
  insert into public.entity_discipline_evidence
    (entity_id, discipline_id, method, source_id, source_record_id, source_field, matched_text, confidence)
  select distinct on (t.discipline_id, sr.id)
         p_entity, t.discipline_id, 'osm', sr.source_id, sr.id, 'sport', v.val, t.confidence
    from public.entity_sources es
    join public.source_records sr on sr.id = es.source_record_id and sr.source_id = 'osm'
    cross join lateral regexp_split_to_table(upper(coalesce(sr.payload -> 'tags' ->> 'sport', '')), '\s*;\s*') as v(val)
    join public.discipline_terms t on t.scope = 'osm' and v.val ~ t.pattern
   where es.entity_id = p_entity
   order by t.discipline_id, sr.id, t.confidence desc;

  insert into public.entity_discipline_evidence
    (entity_id, discipline_id, method, source_id, source_record_id, source_field, matched_text, confidence)
  select distinct on (t.discipline_id, sr.id)
         p_entity, t.discipline_id, 'descripcion', sr.source_id, sr.id, 'description',
         left(sr.payload -> 'tags' ->> 'description', 200), t.confidence
    from public.entity_sources es
    join public.source_records sr on sr.id = es.source_record_id and sr.source_id = 'osm'
    join public.discipline_terms t on t.scope = 'clave'
                                  and public.discipline_normalize(sr.payload -> 'tags' ->> 'description') ~ t.pattern
   where es.entity_id = p_entity
   order by t.discipline_id, sr.id, t.confidence desc;

  -- 4 · Nombre: solo sugerencia (0,30). recompute_entity_disciplines() nunca lo asigna.
  if v_name is not null then
    insert into public.entity_discipline_evidence
      (entity_id, discipline_id, method, source_field, matched_text, confidence)
    select distinct on (t.discipline_id) p_entity, t.discipline_id, 'nombre', 'nombre', v_name, 0.30
      from public.discipline_terms t
     where t.scope = 'clave' and v_name ~ t.pattern
     order by t.discipline_id;
  end if;

  perform public.recompute_entity_disciplines(p_entity);
end;
$$;

-- Revisión manual: la persona marca exactamente qué modalidades tiene el club. Se guarda una
-- decisión por modalidad (asignada o descartada), que manda sobre lo automático.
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
  if not exists (select 1 from public.entities where id = p_entity and entity_type = 'club' and merged_into is null) then
    raise exception 'Solo se pueden clasificar clubes activos';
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

-- Deshace la revisión manual: el club vuelve a la clasificación automática.
create or replace function public.reset_entity_disciplines(p_entity uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.has_role_anywhere(array['admin', 'editor', 'comercial']::public.app_role[]) then
    raise exception 'Permiso denegado: tu rol no permite clasificar' using errcode = '42501';
  end if;
  delete from public.entity_discipline_reviews where entity_id = p_entity;
  perform public.recompute_entity_disciplines(p_entity);
  insert into public.audit_log (actor_id, action, target_type, target_id, details)
  values (auth.uid(), 'entity.disciplines_reset', 'entity', p_entity::text, '{}'::jsonb);
end;
$$;

-- refresh_entity(): igual que antes + clasificación de modalidades al final. Un fallo al
-- clasificar se registra como aviso y NUNCA interrumpe la importación ni la fusión.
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
end;
$$;

-- Seguridad -------------------------------------------------------------------------------
alter table public.cycling_disciplines        enable row level security;
alter table public.discipline_source_fields   enable row level security;
alter table public.discipline_terms           enable row level security;
alter table public.entity_discipline_evidence enable row level security;
alter table public.entity_discipline_reviews  enable row level security;
alter table public.entity_disciplines         enable row level security;

create policy cycling_disciplines_read on public.cycling_disciplines for select to authenticated using (true);
create policy discipline_source_fields_read on public.discipline_source_fields for select to authenticated using (true);
create policy discipline_terms_read on public.discipline_terms for select to authenticated using (true);
-- (select …): la comprobación de rol se evalúa una vez por consulta, no por fila.
create policy entity_discipline_evidence_read on public.entity_discipline_evidence for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));
create policy entity_discipline_reviews_read on public.entity_discipline_reviews for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));
create policy entity_disciplines_read on public.entity_disciplines for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));

revoke all on public.cycling_disciplines, public.discipline_source_fields, public.discipline_terms,
              public.entity_discipline_evidence, public.entity_discipline_reviews, public.entity_disciplines
  from public, anon;
grant select on public.cycling_disciplines, public.discipline_source_fields, public.discipline_terms,
                public.entity_discipline_evidence, public.entity_discipline_reviews, public.entity_disciplines
  to authenticated;

revoke all on function public.discipline_normalize(text) from public, anon;
revoke all on function public.discipline_items(jsonb, text) from public, anon;
revoke all on function public.recompute_entity_disciplines(uuid) from public, anon, authenticated;
revoke all on function public.classify_disciplines(uuid) from public, anon, authenticated;
revoke all on function public.refresh_entity(uuid) from public, anon, authenticated;
revoke all on function public.set_entity_disciplines(uuid, text[]) from public, anon;
revoke all on function public.reset_entity_disciplines(uuid) from public, anon;
grant execute on function public.set_entity_disciplines(uuid, text[]) to authenticated;
grant execute on function public.reset_entity_disciplines(uuid) to authenticated;
