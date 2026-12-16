-- Copia del catálogo: alta, actualización, borrado y protección ante respuestas vacías.
begin;
create temp table t_results (name text, ok boolean);
select public.apply_catalog('[{"id":"p1","name":"Uno","brand":"shimano","categories":["Componentes"],"category_id":"componentes"},{"id":"p1","name":"Uno repetido","brand":"Shimano"},{"id":"p2","name":"Dos","brand":"marca nueva de prueba"}]');
insert into t_results select 'Alta sin duplicar y con marca nueva', (select count(*) = 2 from public.catalog_products) and exists (select 1 from public.brands where id = 'marca_nueva_de_prueba');
select public.apply_catalog('[{"id":"p1","name":"Uno bis","brand":"shimano"}]');
insert into t_results select 'Actualiza y retira lo que ya no llega', (select array_agg(name) = array['Uno bis'] from public.catalog_products);
do $$ begin
  perform public.apply_catalog('[]');
  insert into t_results values ('Una respuesta vacía no borra la copia', false);
exception when others then
  insert into t_results values ('Una respuesta vacía no borra la copia', (select count(*) = 1 from public.catalog_products));
end $$;
insert into t_results select 'Sin permiso de ejecución para usuarios', not has_function_privilege('authenticated', 'public.apply_catalog(jsonb)', 'execute') and not has_function_privilege('anon', 'public.apply_catalog(jsonb)', 'execute');
select case when ok then 'OK   ' else 'FALLO' end as r, name from t_results;
rollback;
