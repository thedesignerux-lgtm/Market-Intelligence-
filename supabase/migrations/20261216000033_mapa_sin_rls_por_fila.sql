-- El mapa fallaba al alejarlo: con RLS, has_role_anywhere() se evaluaba fila a fila y map_features
-- superaba el statement_timeout de 8 s. Mismo remedio que en contact_queue: security definer con una
-- comprobación explícita de pertenencia al equipo (is_member). No amplía quién puede ver datos.
-- Misma firma: se conservan los permisos (solo authenticated).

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
           or ('sin_clasificar' = any (p_disciplines) and e.entity_type = 'club'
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
