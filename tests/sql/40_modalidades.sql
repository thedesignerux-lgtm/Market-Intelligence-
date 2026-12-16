-- Pruebas de las modalidades ciclistas (clasificación por evidencias, revisión manual y filtros).
-- DATOS DE PRUEBA: entidades y registros ficticios con nombre «PRUEBA …» y external_id «prueba-…».
-- No dependen de datos importados. Todo se deshace al final.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a4', 'admin-modalidades@test.local'),
  ('00000000-0000-0000-0000-0000000000c4', 'comercial-modalidades@test.local'),
  ('00000000-0000-0000-0000-0000000000b4', 'lector-modalidades@test.local');
insert into public.workspaces (id, name, slug) values ('40000000-0000-0000-0000-000000000001', 'Equipo modalidades', 'prueba-modalidades');
insert into public.memberships (workspace_id, user_id, role) values
  ('40000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a4', 'admin'),
  ('40000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000c4', 'comercial'),
  ('40000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000b4', 'lector');

create temp table t_results (name text, ok boolean, detail text) on commit drop;
grant all on t_results to authenticated, anon;
create or replace function pg_temp.check(p_name text, p_ok boolean, p_detail text default null) returns void
language sql as $$ insert into t_results values (p_name, coalesce(p_ok, false), p_detail) $$;

-- Fixtures: (entidad, tipo, nombre, fuente, payload)
create temp table t_fx (k text, id uuid, entity_type public.entity_type, name text, source_id text, payload jsonb) on commit drop;
insert into t_fx values
  ('galicia',   '41000000-0000-0000-0000-000000000001', 'club', 'PRUEBA Club Ciclista Galicia', 'red_galicia',
     '{"especialidades": ["CARRETEIRA", "BICICLETA MONTAÑA (BTT)"], "modalidades": ["CICLISMO", "TRÍATLON E PENTATLÓN MODERNO"]}'),
  ('cyl_full',  '41000000-0000-0000-0000-000000000002', 'club', 'PRUEBA Club Lista Completa', 'registro_castilla_leon',
     '{"Deportes": "CI001 CICLISMO - CARRETERA,CI002 CICLISMO - PISTA,CI003 CICLISMO - BICICLETA MONTAÑA (BTT),CI004 CICLISMO - BMX,CI005 CICLISMO - ADAPTADO CARRETERA,CI006 CICLISMO - ADAPTADO PISTA,CI007 CICLISMO - CICLO-CROSS,CI008 CICLISMO - TRIAL-BICI,CI009 CICLISMO - CICLISMO EN SALA,CI010 CICLISMO - CICLOTURISMO,CI012 CICLISMO - GRAVEL"}'),
  ('cyl_sub',   '41000000-0000-0000-0000-000000000003', 'club', 'PRUEBA Club Subconjunto', 'registro_castilla_leon',
     '{"Deportes": "CI003 CICLISMO - BICICLETA MONTAÑA (BTT),TR001 TRIATLÓN - TRIATLÓN"}'),
  ('nombre',    '41000000-0000-0000-0000-000000000004', 'club', 'PRUEBA Club BTT Solo Nombre', 'registro_andalucia',
     '{"Deporte": "CICLISMO", "Otros deportes": "[----]"}'),
  ('moto',      '41000000-0000-0000-0000-000000000005', 'club', 'PRUEBA Moto Club', 'red_galicia',
     '{"especialidades": ["ENDURO"], "modalidades": ["CICLISMO", "MOTOCICLISMO"]}'),
  ('enduro',    '41000000-0000-0000-0000-000000000006', 'club', 'PRUEBA Club Montaña Enduro', 'registro_andalucia',
     '{"Deporte": "CICLISMO", "Otros deportes": "[ENDURO, CICLOTURISMO]"}'),
  ('tienda',    '41000000-0000-0000-0000-000000000007', 'comercio', 'PRUEBA Tienda Electrica', 'osm',
     '{"tags": {"shop": "bicycle", "service:bicycle:ebike": "yes", "service:bicycle:mtb": "yes", "service:bicycle:repair": "yes"}}'),
  ('tienda_moto', '41000000-0000-0000-0000-000000000008', 'comercio', 'PRUEBA Tienda Motos', 'osm',
     '{"tags": {"shop": "motorcycle", "description": "Enduro, motos y algunas bicis"}}'),
  ('tienda_nombre', '41000000-0000-0000-0000-000000000009', 'comercio', 'PRUEBA E-Bike Centro', 'osm',
     '{"tags": {"shop": "bicycle"}}'),
  ('tienda_desc', '41000000-0000-0000-0000-000000000010', 'comercio', 'PRUEBA Tienda Plegables', 'osm',
     '{"tags": {"shop": "bicycle", "description": "Venta de bicicletas plegables y de carga"}}'),
  ('comunidad', '41000000-0000-0000-0000-000000000011', 'comunidad', 'PRUEBA Comunidad BTT', 'red_galicia',
     '{"especialidades": ["BICICLETA MONTAÑA (BTT)"]}');

insert into public.entities (id, entity_type, name, normalized_name)
select id, entity_type, name, lower(name) from t_fx;
insert into public.source_records (id, source_id, external_id, payload, payload_hash)
select id, source_id, 'prueba-' || k, payload, md5(payload::text) from t_fx;
insert into public.entity_sources (source_record_id, entity_id, link_method, confidence)
select id, id, 'created', 1 from t_fx;
-- Igual que la importación: refresh_entity() recalcula la entidad y su clasificación.
select public.refresh_entity(id) from t_fx;

create temp view v_disc as
select f.k, array_agg(d.discipline_id order by d.discipline_id) filter (where d.discipline_id is not null) as ds
  from t_fx f left join public.entity_disciplines d on d.entity_id = f.id group by f.k;
grant select on v_disc, t_fx to authenticated;

-- 1. Clasificación automática por evidencias ------------------------------------------
select pg_temp.check('Galicia: especialidades y modalidades → carretera, MTB y triatlón',
  (select ds = array['carretera', 'mtb', 'triatlon'] from v_disc where k = 'galicia'), (select ds::text from v_disc where k = 'galicia'));
select pg_temp.check('la evidencia guarda fuente, campo, texto y confianza',
  exists (select 1 from public.entity_discipline_evidence where entity_id = '41000000-0000-0000-0000-000000000001'
           and discipline_id = 'carretera' and method = 'fuente_oficial' and source_id = 'red_galicia'
           and source_field = 'especialidades' and matched_text = 'CARRETEIRA' and confidence = 0.90));
select pg_temp.check('Castilla y León con la lista completa de disciplinas: sin clasificar',
  (select ds is null from v_disc where k = 'cyl_full'), (select ds::text from v_disc where k = 'cyl_full'));
select pg_temp.check('Castilla y León con algunas disciplinas: MTB y triatlón',
  (select ds = array['mtb', 'triatlon'] from v_disc where k = 'cyl_sub'), (select ds::text from v_disc where k = 'cyl_sub'));
select pg_temp.check('solo el nombre: queda sin clasificar',
  (select ds is null from v_disc where k = 'nombre'));
select pg_temp.check('solo el nombre: se guarda como sugerencia de baja confianza',
  exists (select 1 from public.entity_discipline_evidence where entity_id = '41000000-0000-0000-0000-000000000004'
           and discipline_id = 'mtb' and method = 'nombre' and confidence = 0.30));
select pg_temp.check('«Enduro» con motociclismo en el mismo registro no cuenta',
  (select ds is null from v_disc where k = 'moto'), (select ds::text from v_disc where k = 'moto'));
select pg_temp.check('«Enduro» sin motor cuenta con confianza media; varias modalidades a la vez',
  (select ds = array['cicloturismo', 'enduro_dh'] from v_disc where k = 'enduro')
  and (select confidence = 0.60 from public.entity_disciplines where entity_id = '41000000-0000-0000-0000-000000000006' and discipline_id = 'enduro_dh'),
  (select ds::text from v_disc where k = 'enduro'));
select pg_temp.check('tienda: service:bicycle:ebike y :mtb de OpenStreetMap → E-bike y MTB',
  (select ds = array['ebike', 'mtb'] from v_disc where k = 'tienda'), (select ds::text from v_disc where k = 'tienda'));
select pg_temp.check('tienda: la evidencia muestra la etiqueta de OpenStreetMap',
  exists (select 1 from public.entity_discipline_evidence where entity_id = '41000000-0000-0000-0000-000000000007'
           and discipline_id = 'ebike' and method = 'osm' and matched_text = 'service:bicycle:ebike=yes'));
select pg_temp.check('tienda de motos: «enduro» en la descripción no cuenta',
  (select ds is null from v_disc where k = 'tienda_moto'), (select ds::text from v_disc where k = 'tienda_moto'));
select pg_temp.check('tienda: solo el nombre «E-Bike» → sin clasificar con sugerencia',
  (select ds is null from v_disc where k = 'tienda_nombre')
  and exists (select 1 from public.entity_discipline_evidence where entity_id = '41000000-0000-0000-0000-000000000009'
               and discipline_id = 'ebike' and method = 'nombre'));
select pg_temp.check('tienda: «plegables y de carga» en la descripción → ciclismo urbano',
  (select ds = array['urbano'] from v_disc where k = 'tienda_desc'), (select ds::text from v_disc where k = 'tienda_desc'));
select pg_temp.check('las comunidades no reciben modalidades',
  (select ds is null from v_disc where k = 'comunidad'));
select pg_temp.check('los datos importados no se modifican',
  (select bool_and(sr.payload = f.payload and sr.payload_hash = md5(f.payload::text))
     from t_fx f join public.source_records sr on sr.id = f.id));

-- 2. Reclasificación al cambiar la fuente ------------------------------------------------
update public.source_records set payload = payload || '{"Otros deportes": "[CICLOTURISMO]"}'
 where id = '41000000-0000-0000-0000-000000000004';
select public.refresh_entity('41000000-0000-0000-0000-000000000004');
select pg_temp.check('si la fuente añade una modalidad, la siguiente importación la asigna',
  (select ds = array['cicloturismo'] from v_disc where k = 'nombre'), (select ds::text from v_disc where k = 'nombre'));

-- 3. Revisión manual -----------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c4';
select public.set_entity_disciplines('41000000-0000-0000-0000-000000000004', array['mtb', 'gravel']);
select pg_temp.check('comercial corrige a mano: MTB y gravel, y cicloturismo descartado',
  (select ds = array['gravel', 'mtb'] from v_disc where k = 'nombre')
  and (select bool_and(origin = 'manual') from public.entity_disciplines where entity_id = '41000000-0000-0000-0000-000000000004'),
  (select ds::text from v_disc where k = 'nombre'));
reset role;
select pg_temp.check('la revisión queda en la auditoría',
  exists (select 1 from public.audit_log where action = 'entity.disciplines_reviewed' and target_id = '41000000-0000-0000-0000-000000000004'));
select public.refresh_entity('41000000-0000-0000-0000-000000000004');
select pg_temp.check('una nueva importación no pisa la revisión manual',
  (select ds = array['gravel', 'mtb'] from v_disc where k = 'nombre'));
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c4';
select public.reset_entity_disciplines('41000000-0000-0000-0000-000000000004');
select pg_temp.check('volver a la automática restaura la clasificación por evidencias',
  (select ds = array['cicloturismo'] from v_disc where k = 'nombre'));

set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b4';
do $$ begin
  perform public.set_entity_disciplines('41000000-0000-0000-0000-000000000001', array['bmx']);
  insert into t_results values ('un lector no puede clasificar', false, null);
exception when insufficient_privilege then
  insert into t_results values ('un lector no puede clasificar', true, null);
end $$;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c4';
select public.set_entity_disciplines('41000000-0000-0000-0000-000000000009', array['ebike', 'urbano']);
select pg_temp.check('comercial confirma a mano las modalidades de una tienda',
  (select ds = array['ebike', 'urbano'] from v_disc where k = 'tienda_nombre'));
do $$ begin
  perform public.set_entity_disciplines('41000000-0000-0000-0000-000000000011', array['mtb']);
  insert into t_results values ('una comunidad no se puede clasificar', false, null);
exception when others then
  insert into t_results values ('una comunidad no se puede clasificar', true, null);
end $$;

-- 4. Filtros y búsqueda ------------------------------------------------------------------
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b4';
select pg_temp.check('el lector ve las modalidades',
  (select count(*) from public.entity_disciplines where entity_id = '41000000-0000-0000-0000-000000000001') = 3);
select pg_temp.check('búsqueda por modalidad MTB devuelve los clubes con MTB',
  (select array_agg(name order by name) from public.search_entities('40000000-0000-0000-0000-000000000001', p_q => 'prueba', p_disciplines => array['mtb'], p_limit => 200) where name like 'PRUEBA %')
  = array['PRUEBA Club Ciclista Galicia', 'PRUEBA Club Subconjunto', 'PRUEBA Tienda Electrica']);
select pg_temp.check('«Sin clasificar» devuelve clubes y tiendas sin modalidades (no comunidades)',
  (select array_agg(name order by name) from public.search_entities('40000000-0000-0000-0000-000000000001', p_q => 'prueba', p_disciplines => array['sin_clasificar'], p_limit => 200, p_validation => 'todas') where name like 'PRUEBA %')
  = array['PRUEBA Club Lista Completa', 'PRUEBA Moto Club', 'PRUEBA Tienda Motos']);
select pg_temp.check('la búsqueda devuelve las modalidades de cada entidad',
  (select disciplines = array['carretera', 'mtb', 'triatlon'] from public.search_entities('40000000-0000-0000-0000-000000000001', p_q => 'prueba club ciclista galicia', p_limit => 50) where name = 'PRUEBA Club Ciclista Galicia'));

reset role;
select case when ok then ' OK    ' else ' FALLO ' end || name || coalesce(' (' || detail || ')', '') as resultado from t_results;
do $$ begin
  if exists (select 1 from t_results where not ok) then raise exception 'Hay pruebas que fallan'; end if;
end $$;
rollback;
