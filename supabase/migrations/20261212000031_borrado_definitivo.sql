-- Ya aplicada en producción el 12-dic (borrado_definitivo). Borrado definitivo con lista de exclusión
-- para que la importación no vuelva a crear lo borrado.

create table public.excluded_source_records (
  source_id    text not null,
  external_id  text not null,
  entity_name  text,
  reason       text not null,
  excluded_by  uuid references auth.users(id) on delete set null,
  excluded_at  timestamptz not null default now(),
  primary key (source_id, external_id)
);

alter table public.excluded_source_records enable row level security;

create policy excluded_source_records_read on public.excluded_source_records
  for select to authenticated
  using (public.has_role_anywhere(array['admin', 'editor']::public.app_role[]));

revoke all on public.excluded_source_records from anon;
grant select on public.excluded_source_records to authenticated;

create or replace function public.delete_entities_permanently(p_ids uuid[], p_reason text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids     uuid[];
  v_records uuid[];
  v_count   integer;
begin
  if auth.uid() is not null and not public.has_role_anywhere(array['admin']::public.app_role[]) then
    raise exception 'Solo un administrador puede borrar entidades definitivamente' using errcode = '42501';
  end if;
  if coalesce(trim(p_reason), '') = '' then
    raise exception 'Indica el motivo del borrado' using errcode = '22023';
  end if;

  select array_agg(distinct e.id) into v_ids
  from public.entities e
  where e.id = any(p_ids) or e.merged_into = any(p_ids);

  if v_ids is null then
    return 0;
  end if;

  select array_agg(distinct es.source_record_id) into v_records
  from public.entity_sources es
  where es.entity_id = any(v_ids)
    and not exists (
      select 1 from public.entity_sources o
      where o.source_record_id = es.source_record_id and not (o.entity_id = any(v_ids)));

  insert into public.excluded_source_records (source_id, external_id, entity_name, reason, excluded_by)
  select sr.source_id, sr.external_id, e.name, p_reason, auth.uid()
  from public.source_records sr
  join public.entity_sources es on es.source_record_id = sr.id
  join public.entities e on e.id = es.entity_id
  where sr.id = any(coalesce(v_records, '{}'))
  on conflict (source_id, external_id) do nothing;

  insert into public.audit_log (actor_id, action, target_type, target_id, details)
  select auth.uid(), 'entity.delete_permanently', 'entity', e.id::text,
         jsonb_build_object(
           'reason', p_reason,
           'name', e.name,
           'entity_type', e.entity_type,
           'municipality_code', e.municipality_code,
           'merged_into', e.merged_into,
           'source_records', (
             select coalesce(jsonb_agg(sr.source_id || ':' || sr.external_id), '[]'::jsonb)
             from public.entity_sources es join public.source_records sr on sr.id = es.source_record_id
             where es.entity_id = e.id),
           'crm', (select to_jsonb(c) - 'entity_id' from public.entity_crm c where c.entity_id = e.id),
           'notes', (select count(*) from public.entity_notes n where n.entity_id = e.id))
  from public.entities e
  where e.id = any(v_ids);

  delete from public.merge_events
  where survivor_id = any(v_ids) or merged_id = any(v_ids);

  delete from public.entities where id = any(v_ids);
  get diagnostics v_count = row_count;

  delete from public.source_records where id = any(coalesce(v_records, '{}'));
  return v_count;
end;
$$;

revoke all on function public.delete_entities_permanently(uuid[], text) from public, anon;
grant execute on function public.delete_entities_permanently(uuid[], text) to authenticated;
