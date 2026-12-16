-- 0039 · Fase 4: copia de solo lectura del catálogo publicado de GROPO (llega por su API, ADR-0001).

create table public.catalog_products (
  id           text primary key,
  external_id  text not null,
  name         text not null,
  brand_id     text not null references public.brands(id),
  categories   text[] not null default '{}',
  category_id  text references public.product_categories(id),
  slug         text,
  synced_at    timestamptz not null default now()
);
create index catalog_products_name_idx on public.catalog_products (name);

create table public.catalog_sync_runs (
  id        bigint generated always as identity primary key,
  products  int not null,
  removed   int not null,
  run_at    timestamptz not null default now()
);

alter table public.catalog_products enable row level security;
alter table public.catalog_sync_runs enable row level security;
create policy catalog_products_read on public.catalog_products for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));
create policy catalog_sync_runs_read on public.catalog_sync_runs for select to authenticated
  using ((select public.has_role_anywhere(array['admin', 'editor', 'comercial', 'lector']::public.app_role[])));
revoke all on public.catalog_products, public.catalog_sync_runs from anon, authenticated;
grant select on public.catalog_products, public.catalog_sync_runs to authenticated;

alter table public.demand_opportunities
  add column catalog_product_id text references public.catalog_products(id) on delete set null;

-- Sustituye la copia por lo recibido, en una sola transacción. Solo la usa el worker.
create or replace function public.apply_catalog(p_products jsonb)
returns int
language plpgsql
set search_path = ''
as $$
declare
  v_new int;
  v_old int := (select count(*) from public.catalog_products);
  v_removed int;
begin
  create temporary table incoming on commit drop as
  select distinct on (brand_key, x.id)
         brand_key || ':' || x.id as id, x.id as external_id, x.name, x.brand, brand_key,
         coalesce(x.categories, '{}') as categories, x.category_id, x.slug
    from jsonb_to_recordset(p_products) as x(id text, name text, brand text, categories text[], category_id text, slug text)
    cross join lateral (select public.brand_key(x.brand) as brand_key) k
   where x.id <> '' and btrim(x.name) <> '' and brand_key <> ''
   order by brand_key, x.id;

  select count(*) into v_new from incoming;
  -- Una respuesta vacía o muy recortada es un fallo, no un catálogo nuevo.
  if v_new = 0 or v_new < v_old / 2 then
    raise exception 'Catálogo recibido sospechoso: % productos frente a % guardados', v_new, v_old;
  end if;

  insert into public.brands (id, name, key)
  select distinct on (i.brand_key) replace(i.brand_key, ' ', '_'), left(initcap(i.brand), 60), i.brand_key
    from incoming i
   where not exists (select 1 from public.brands b where b.key = i.brand_key or i.brand_key = any (b.aliases))
  on conflict do nothing;

  insert into public.catalog_products as c (id, external_id, name, brand_id, categories, category_id, slug, synced_at)
  select i.id, i.external_id, i.name, b.id, i.categories, i.category_id, i.slug, now()
    from incoming i
    cross join lateral (
      select id from public.brands b where b.key = i.brand_key or i.brand_key = any (b.aliases) order by (b.key = i.brand_key) desc limit 1
    ) b
  on conflict (id) do update
    set name = excluded.name, brand_id = excluded.brand_id, categories = excluded.categories,
        category_id = excluded.category_id, slug = excluded.slug, synced_at = excluded.synced_at;

  delete from public.catalog_products c where not exists (select 1 from incoming i where i.id = c.id);
  get diagnostics v_removed = row_count;
  insert into public.catalog_sync_runs (products, removed) values (v_new, v_removed);
  drop table incoming;
  return v_new;
end;
$$;
revoke all on function public.apply_catalog(jsonb) from public, anon, authenticated;
