-- Marcas y categorías de producto: revisión manual, permisos y filtros del directorio.
-- DATOS DE PRUEBA ficticios («PRUEBA …»). Todo se deshace al final.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000c6', 'comercial-productos@test.local'),
  ('00000000-0000-0000-0000-0000000000b6', 'lector-productos@test.local');
insert into public.workspaces (id, name, slug) values ('60000000-0000-0000-0000-000000000001', 'Equipo productos', 'prueba-productos');
insert into public.memberships (workspace_id, user_id, role) values
  ('60000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000c6', 'comercial'),
  ('60000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000b6', 'lector');
insert into public.entities (id, entity_type, name, normalized_name) values
  ('61000000-0000-0000-0000-000000000001', 'comercio', 'PRUEBA Tienda Marcas', 'prueba tienda marcas'),
  ('61000000-0000-0000-0000-000000000002', 'club', 'PRUEBA Club Marcas', 'prueba club marcas');

create temp table t_results (name text, ok boolean) on commit drop;
grant all on t_results to authenticated, anon;
create or replace function pg_temp.check(p_name text, p_ok boolean) returns void
language sql as $$ insert into t_results values (p_name, coalesce(p_ok, false)) $$;
create or replace function pg_temp.fails(p_sql text, p_code text) returns boolean language plpgsql as $$
begin execute p_sql; return false; exception when others then return sqlstate = p_code; end $$;
create or replace function pg_temp.found(p_brands text[], p_cats text[]) returns bigint language sql as $$
  select count(*) from public.search_entities('60000000-0000-0000-0000-000000000001', p_brands => p_brands, p_product_categories => p_cats)
$$;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c6';
select public.set_entity_products('61000000-0000-0000-0000-000000000001', array['orbea','shimano'], array['ruedas']);
select pg_temp.check('comercial asigna marcas', (select count(*) = 2 from public.entity_brands where entity_id = '61000000-0000-0000-0000-000000000001'));
select pg_temp.check('filtro por marca', pg_temp.found(array['orbea'], null) = 1);
select pg_temp.check('filtro por categoría', pg_temp.found(null, array['ruedas']) = 1);
select pg_temp.check('marca y categoría se combinan con Y', pg_temp.found(array['orbea'], array['cascos']) = 0);
select pg_temp.check('marca sin tiendas no devuelve nada', pg_temp.found(array['trek'], null) = 0);

select public.set_entity_products('61000000-0000-0000-0000-000000000001', array['shimano'], '{}', '  Marca Ñandú ');
select pg_temp.check('marca nueva creada y asignada', exists (select 1 from public.entity_brands where brand_id = 'marca_nandu'));
select pg_temp.check('quitada queda revisada como no', exists (select 1 from public.entity_brand_reviews where brand_id = 'orbea' and not assigned));
select pg_temp.check('categorías quitadas', pg_temp.found(null, array['ruedas']) = 0);
select public.set_entity_products('61000000-0000-0000-0000-000000000001', '{}', '{}', 'S-Works');
select pg_temp.check('un alias reutiliza la marca', exists (select 1 from public.entity_brands where brand_id = 'specialized')
  and not exists (select 1 from public.brands where id = 's_works'));

select pg_temp.check('un club no admite marcas', pg_temp.fails(
  $q$select public.set_entity_products('61000000-0000-0000-0000-000000000002', '{orbea}', '{}')$q$, '22023'));
select pg_temp.check('marca desconocida rechazada', pg_temp.fails(
  $q$select public.set_entity_products('61000000-0000-0000-0000-000000000001', '{nada}', '{}')$q$, '22023'));
select pg_temp.check('sin escritura directa', pg_temp.fails(
  $q$insert into public.entity_brands values ('61000000-0000-0000-0000-000000000001', 'orbea', 'manual', 1)$q$, '42501'));

set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b6';
select pg_temp.check('lector no puede editar', pg_temp.fails(
  $q$select public.set_entity_products('61000000-0000-0000-0000-000000000001', '{orbea}', '{}')$q$, '42501'));
select pg_temp.check('lector puede leer', exists (select 1 from public.entity_brands));

set local role anon;
select pg_temp.check('anon no lee', pg_temp.fails('select 1 from public.entity_brands', '42501'));
select pg_temp.check('anon no ejecuta', pg_temp.fails(
  $q$select public.set_entity_products('61000000-0000-0000-0000-000000000001', '{}', '{}')$q$, '42501'));

reset role;
select case when ok then 'OK' else 'FALLO' end as r, name from t_results order by ok, name;
do $$ begin if exists (select 1 from t_results where not ok) then raise exception 'Hay pruebas fallidas'; end if; end $$;
rollback;
