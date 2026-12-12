-- Pruebas de la cola «A quién contactar hoy» (contact_queue).
-- Requiere datos importados (clubes del RED y comercios de OSM). Se deshace al final.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a2', 'admin-cola@test.local'),
  ('00000000-0000-0000-0000-0000000000f2', 'ajeno-cola@test.local');
insert into public.workspaces (id, name, slug) values
  ('30000000-0000-0000-0000-000000000001', 'Equipo cola', 'prueba-cola'),
  ('30000000-0000-0000-0000-000000000002', 'Otro equipo cola', 'otro-cola');
insert into public.memberships (workspace_id, user_id, role) values
  ('30000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a2', 'admin'),
  ('30000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000f2', 'admin');

create temp table t_results (name text, ok boolean, detail text) on commit drop;
grant all on t_results to authenticated, anon;
create or replace function pg_temp.check(p_name text, p_ok boolean, p_detail text default null) returns void
language sql as $$ insert into t_results values (p_name, coalesce(p_ok, false), p_detail) $$;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a2';

create temp table t_q on commit drop as
select * from public.contact_queue('30000000-0000-0000-0000-000000000001', p_zone => null, p_limit => 100);

select pg_temp.check('la cola devuelve entidades con contacto', (select count(*) > 0 from t_q));
select pg_temp.check('ordenada por puntuación de mayor a menor',
  (select bool_and(score <= coalesce(prev, score)) from (select q.score, lag(q.score) over (order by q.ordinality) prev
     from public.contact_queue('30000000-0000-0000-0000-000000000001', p_limit => 100) with ordinality q) z));
select pg_temp.check('cada fila explica su puntuación', (select bool_and(cardinality(reasons) > 0) from t_q));
select pg_temp.check('nadie supera el máximo de 90 puntos', (select max(score) <= 90 from t_q));
select pg_temp.check('solo canal de la entidad excluye los contactos solo personales',
  (select bool_and(not personal_only) from public.contact_queue('30000000-0000-0000-0000-000000000001', p_only_org => true, p_limit => 100)));
select pg_temp.check('el límite se respeta y se acota a 100',
  (select count(*) = 100 from public.contact_queue('30000000-0000-0000-0000-000000000001', p_limit => 5000)));

-- Al marcarla como contactada, sale de la cola.
create temp table t_first on commit drop as select entity_id from t_q limit 1;
grant select on t_first to authenticated;
insert into public.entity_crm (workspace_id, entity_id, status_id)
select '30000000-0000-0000-0000-000000000001', (select entity_id from t_first),
       (select id from public.crm_statuses where workspace_id = '30000000-0000-0000-0000-000000000001' and slug = 'contactado');
select pg_temp.check('una entidad contactada sale de la cola',
  not exists (select 1 from public.contact_queue('30000000-0000-0000-0000-000000000001', p_limit => 100)
               where entity_id = (select entity_id from t_first)));

-- Otro equipo no ve la cola de este equipo.
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000f2';
select pg_temp.check('quien no es miembro del equipo no ve nada',
  not exists (select 1 from public.contact_queue('30000000-0000-0000-0000-000000000001')));

-- Sin sesión no se puede ejecutar.
reset role;
set local role anon;
do $$ begin
  perform public.contact_queue('30000000-0000-0000-0000-000000000001');
  insert into t_results values ('un visitante sin sesión no puede ejecutarla', false, null);
exception when insufficient_privilege then
  insert into t_results values ('un visitante sin sesión no puede ejecutarla', true, null);
end $$;

reset role;
select case when ok then ' OK    ' else ' FALLO ' end || name || coalesce(' (' || detail || ')', '') as resultado from t_results;
do $$ begin
  if exists (select 1 from t_results where not ok) then raise exception 'Hay pruebas que fallan'; end if;
end $$;
rollback;
