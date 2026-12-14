-- REVERSÃO da Fase 1 do multirede. Restaura loja_ok/eh_gestao_global/loja_numero_ok antigas.
-- As funções/policies ajustadas por regex (seção 5/6 do SQL principal) precisam ser restauradas do BACKUP DIÁRIO
-- (pg_dump) ou reaplicando os SQLs de origem (permissoes/seguranca/convite-editar); por isso a Fase 1 só vai a
-- produção depois de um backup conferido no mesmo dia. Os dados novos (redes, rede_id) são inofensivos se ficarem.
begin;
create or replace function public.eh_gestao_global() returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.nivel_do_usuario() <= 2, false) $$;
create or replace function public.loja_ok(l bigint) returns boolean language sql stable security definer set search_path = public as $$
  select public.nivel_do_usuario() is not null and (public.eh_gestao_global() or l = public.loja_do_usuario()) $$;
create or replace function public.loja_numero_ok(n text) returns boolean language sql stable security definer set search_path = public as $$
  select public.nivel_do_usuario() is not null and (public.eh_gestao_global() or n = (select numero::text from public.lojas where id = public.loja_do_usuario())) $$;
drop trigger if exists trg_a_loja_rede on public.lojas;
commit;
