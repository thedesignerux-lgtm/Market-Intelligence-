-- Borrado definitivo de una ficha con notas y CRM: se borra todo y queda en la lista de exclusión.
begin;
insert into auth.users(id,email) values ('00000000-0000-0000-0000-00000000d001','del@t');
insert into public.workspaces(name,slug) values ('MI','market-intelligence') on conflict do nothing;
insert into public.memberships(workspace_id,user_id,role) select id,'00000000-0000-0000-0000-00000000d001','admin' from public.workspaces where slug='market-intelligence';
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-00000000d001',true);
do $$
declare v_ws uuid; v_e uuid; v_r uuid; v_run uuid; v_n int;
begin
  select id into v_ws from public.workspaces where slug='market-intelligence';
  insert into public.entities(name,normalized_name,entity_type) values ('Club Motor','club motor','club') returning id into v_e;
  insert into public.source_records(source_id,external_id,payload,payload_hash) values ('osm','test/borrado','{}','x') returning id into v_r;
  insert into public.entity_sources(source_record_id,entity_id,link_method,confidence) values (v_r,v_e,'created',1);
  insert into public.entity_notes(workspace_id,entity_id,body) values (v_ws,v_e,'nota');
  v_n := public.delete_entities_permanently(array[v_e],'prueba');
  assert v_n = 1, 'debe borrar 1';
  assert not exists (select 1 from public.entities where id=v_e), 'la entidad sigue';
  assert not exists (select 1 from public.source_records where id=v_r), 'el registro sigue';
  assert exists (select 1 from public.excluded_source_records where source_id='osm' and external_id='test/borrado'), 'falta la exclusión';
end $$;
rollback;
