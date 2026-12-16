-- Sugerencias leídas de la web: se aplican, no pisan lo manual y no cambian la validación.
begin;
insert into public.entities (id, entity_type, name, normalized_name, geom) values
  ('81000000-0000-0000-0000-000000000001', 'comercio', 'PRUEBA Web Uno', 'prueba web uno', extensions.st_setsrid(extensions.st_makepoint(-8.5, 42.8), 4326));
select public.refresh_entity('81000000-0000-0000-0000-000000000001');
create temp table t_results (name text, ok boolean) on commit drop;
create temp table t_before on commit drop as select status from public.store_validations where entity_id = '81000000-0000-0000-0000-000000000001';

select public.apply_web_read('81000000-0000-0000-0000-000000000001', 'https://ejemplo.test/', null, 'solo_alquiler',
  '[{"id":"orbea"},{"id":"kross"},{"id":"no_existe"}]', '[{"id":"ruedas"}]', '[{"id":"gravel","evidence":"«Gravel»"}]');
insert into t_results select 'Marcas sugeridas como auto', (select count(*) = 2 and bool_and(origin = 'auto') from public.entity_brands where entity_id = '81000000-0000-0000-0000-000000000001');
insert into t_results select 'La modalidad de la web queda como sugerencia', exists (select 1 from public.entity_discipline_evidence where entity_id = '81000000-0000-0000-0000-000000000001' and method = 'web')
  and not exists (select 1 from public.entity_disciplines where entity_id = '81000000-0000-0000-0000-000000000001');
insert into t_results select 'El aviso de alquiler no cambia la validación', (select status from public.store_validations where entity_id = '81000000-0000-0000-0000-000000000001') is not distinct from (select status from t_before);

select public.apply_web_read('81000000-0000-0000-0000-000000000001', 'https://ejemplo.test/', 'HTTP 500', null, null, null, null);
insert into t_results select 'Un fallo no borra lo leído', (select count(*) = 2 from public.entity_brands where entity_id = '81000000-0000-0000-0000-000000000001');

insert into public.entity_brand_reviews (entity_id, brand_id, assigned) values
  ('81000000-0000-0000-0000-000000000001', 'bh', true), ('81000000-0000-0000-0000-000000000001', 'orbea', false);
select public.apply_web_read('81000000-0000-0000-0000-000000000001', 'https://ejemplo.test/', null, 'venta', '[{"id":"orbea"},{"id":"kross"}]', '[{"id":"ruedas"}]', '[]');
insert into t_results select 'La revisión manual no se pisa', (select array_agg(brand_id || ':' || origin) = array['bh:manual'] from public.entity_brands where entity_id = '81000000-0000-0000-0000-000000000001');
insert into t_results select 'Sin permiso de ejecución para usuarios', not has_function_privilege('authenticated', 'public.apply_web_read(uuid,text,text,text,jsonb,jsonb,jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.apply_web_read(uuid,text,text,text,jsonb,jsonb,jsonb)', 'execute');

select case when ok then 'OK   ' else 'FALLO' end as r, name from t_results;
rollback;
