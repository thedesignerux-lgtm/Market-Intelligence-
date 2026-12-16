-- Ranking de tiendas para una oportunidad y permisos.
begin;
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a8', 'admin-oport@test.local'), ('00000000-0000-0000-0000-0000000000b8', 'lector-oport@test.local');
insert into public.workspaces (id, name, slug) values ('83000000-0000-0000-0000-000000000000', 'Equipo oportunidades', 'prueba-oportunidades');
insert into public.memberships (workspace_id, user_id, role) values
  ('83000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-0000000000a8', 'admin'),
  ('83000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-0000000000b8', 'lector');
-- Club y tiendas al norte de él: 0,1º de latitud son unos 11 km.
insert into public.entities (id, entity_type, name, normalized_name, geom)
select ('83000000-0000-0000-0000-00000000000' || n)::uuid, t::public.entity_type, nom, lower(nom), extensions.st_setsrid(extensions.st_makepoint(-8, lat), 4326)
  from (values (1, 'club', 'PRUEBA Club', 42.0), (2, 'comercio', 'PRUEBA marca lejos', 42.7),
               (3, 'comercio', 'PRUEBA categoria cerca', 42.05), (4, 'comercio', 'PRUEBA marca cerca', 42.1),
               (5, 'comercio', 'PRUEBA fuera de radio', 44.0), (6, 'comercio', 'PRUEBA sin nada', 42.01),
               (7, 'comercio', 'PRUEBA descartada', 42.02)) as v(n, t, nom, lat);
insert into public.entity_brands (entity_id, brand_id, origin)
select ('83000000-0000-0000-0000-00000000000' || n)::uuid, 'orbea', 'auto' from unnest(array[2, 4, 5, 7]) n;
insert into public.entity_product_categories (entity_id, category_id, origin) values ('83000000-0000-0000-0000-000000000003', 'bicicletas', 'auto');
delete from public.store_validations where entity_id::text like '83000000%';
insert into public.store_validations (entity_id, status, origin) values ('83000000-0000-0000-0000-000000000007', 'descartada', 'manual');

create temp table t_results (name text, ok boolean);
grant all on t_results to authenticated;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a8';
insert into public.demand_opportunities (id, workspace_id, club_id, product, brand_id, category_id)
values ('84000000-0000-0000-0000-000000000001', '83000000-0000-0000-0000-000000000000', '83000000-0000-0000-0000-000000000001', 'Orbea Orca', 'orbea', 'bicicletas');
insert into t_results
select 'Marca primero, luego categoría; fuera descartadas, lejanas y sin coincidencia',
       array_agg(right(entity_id::text, 1) order by ord) = array['4', '2', '3']
  from public.match_stores('84000000-0000-0000-0000-000000000001') with ordinality as m(entity_id, name, municipality_name, distance_km, level, has_brand, brand_confirmed, has_category, has_discipline, verified_seller, validation, rental_only, phone, email, website, ord);

set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b8';
do $$ begin
  insert into public.demand_opportunities (workspace_id, club_id, product, category_id)
  values ('83000000-0000-0000-0000-000000000000', '83000000-0000-0000-0000-000000000001', 'Cascos', 'cascos');
  insert into t_results values ('Un lector no puede dar de alta', false);
exception when insufficient_privilege then
  insert into t_results values ('Un lector no puede dar de alta', true);
end $$;
reset role;
insert into t_results select 'Anónimo sin acceso', not has_function_privilege('anon', 'public.match_stores(uuid,int)', 'execute') and not has_table_privilege('anon', 'public.demand_opportunities', 'select');
-- Sin punto propio, se mide desde el municipio del club.
insert into public.admin_areas (code, level, name, geom) values ('99999', 'municipality', 'Municipio de prueba',
  extensions.st_multi(extensions.st_makeenvelope(-8.01, 41.99, -7.99, 42.01, 4326))) on conflict do nothing;
update public.entities set geom = null, municipality_code = '99999' where id = '83000000-0000-0000-0000-000000000001';
insert into t_results select 'Club sin punto: mide desde el municipio',
  (select count(*) = 3 from public.match_stores('84000000-0000-0000-0000-000000000001'));
select case when ok then 'OK   ' else 'FALLO' end as r, name from t_results;
rollback;
