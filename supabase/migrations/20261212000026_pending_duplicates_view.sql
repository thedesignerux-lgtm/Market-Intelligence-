-- 0026 · Parejas de duplicados pendientes y vigentes
-- Al fusionar dos fichas, otras parejas pendientes pueden seguir apuntando a la ficha que ya
-- se unió a otra. Esas parejas ya no se pueden decidir (la fusión falla) y además inflaban el
-- contador del menú. Esta vista deja solo las parejas cuyas dos fichas siguen vivas.
-- security_invoker: se aplican las políticas RLS de quien consulta, igual que en las tablas.
create or replace view public.pending_duplicates with (security_invoker = true) as
select d.*
  from public.duplicate_candidates d
  join public.entities a on a.id = d.entity_a and a.merged_into is null
  join public.entities b on b.id = d.entity_b and b.merged_into is null
 where d.status = 'pending';

revoke all on public.pending_duplicates from public, anon;
grant select on public.pending_duplicates to authenticated;
