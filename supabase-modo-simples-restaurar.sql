-- DEVOLVE os lançamentos arquivados em 2026-12-28 (supabase-modo-simples.sql). Só rodar se o dono pedir.
-- Não apaga nada do que foi lançado depois. Pula o que já existe (mesmo id, ou mesmo lote do mesmo produto) e pedidos de aprovação repetidos.
-- O arquivo NÃO é apagado, então dá para conferir o que ficou de fora.
begin;
do $r$
declare cols text; n int; m int;
begin
  if to_regclass('public.produtos_arquivo') is null then raise exception 'não há arquivo para restaurar'; end if;
  select string_agg(quote_ident(column_name), ', ' order by ordinal_position) into cols from information_schema.columns
    where table_schema = 'public' and table_name = 'produtos' and is_generated = 'NEVER';
  -- sem avisar ninguém por push: marca como já notificado (o alerta continua aparecendo na tela)
  update public.produtos_arquivo set notificado_10d = true, notificado_alerta = true, notificado_vencido = true, alertas_extras_notificados = coalesce(dias_alerta_extras, '{}');
  execute format('insert into public.produtos (%1$s) select %1$s from public.produtos_arquivo x where x.restaurado_em is null and not exists (select 1 from public.produtos p where p.id = x.id or (x.lote is not null and p.loja_id = x.loja_id and p.barcode = x.barcode and p.lote = x.lote)) on conflict do nothing', cols);
  get diagnostics n = row_count;
  select string_agg(quote_ident(column_name), ', ' order by ordinal_position) into cols from information_schema.columns
    where table_schema = 'public' and table_name = 'aprovacoes_produto' and is_generated = 'NEVER';
  execute format('insert into public.aprovacoes_produto (%1$s) select %1$s from public.aprovacoes_arquivo x where x.restaurado_em is null and not exists (select 1 from public.aprovacoes_produto p where p.id = x.id or (p.loja_id = x.loja_id and p.barcode = x.barcode and p.status = ''pendente'')) on conflict do nothing', cols);
  get diagnostics m = row_count;
  -- marca os que voltaram: rodar de novo não ressuscita o que já teve baixa
  update public.produtos_arquivo x set restaurado_em = now() where x.restaurado_em is null and exists (select 1 from public.produtos p where p.id = x.id);
  update public.aprovacoes_arquivo x set restaurado_em = now() where x.restaurado_em is null and exists (select 1 from public.aprovacoes_produto p where p.id = x.id);
  raise notice 'restaurados: % lançamento(s) e % pedido(s) de aprovação', n, m;
end $r$;
commit;
