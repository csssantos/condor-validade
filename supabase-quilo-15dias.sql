-- QUILO OU UNIDADE + ATÉ 15 DIAS (2026-12-28, pedidos do dono). Rodar DEPOIS de supabase-modo-simples.sql e ANTES de publicar bot e app.
--   1) produtos.quantidade passa a aceitar decimal (1,250 kg); unidade continua só número inteiro;
--   2) no modo simples dá para lançar o que vence em até 15 dias (antes 10) ou já venceu;
--   3) Telegram: no modo simples p_unidade = 'KG' sem p_tamanho quer dizer "a quantidade é em quilos".
-- Pode rodar de novo. Se parar com erro, NADA foi alterado (transação). Se reaplicar SQL antigo de lancar_validade ou _produtos_regras, rode este de novo.
begin;
do $a$
begin
  if (select data_type from information_schema.columns where table_schema = 'public' and table_name = 'produtos' and column_name = 'quantidade') = 'integer' then
    alter table public.produtos alter column quantidade type numeric;
    alter table public.produtos_aumento alter column base type numeric, alter column total type numeric;
  end if;
end $a$;

create or replace function public._simples_data(p date) returns void language plpgsql stable set search_path = public as $$
begin
  if p > public.hoje_br() + 15 then raise exception 'validade_longe'; end if;
  if p < public.hoje_br() - 365 then raise exception 'validade_invalida'; end if;
end $$;

do $g$
declare d text; d2 text;
begin
  d := pg_get_functiondef('public._produtos_regras()'::regprocedure);
  if strpos(d, 'unidade só inteira') = 0 then
    d2 := replace(d, 'if not ex or new.validade is distinct from v_ant then', E'-- unidade só inteira; quilo com até 3 casas (e até 500 kg no modo simples)\n  if new.quantidade <> (case when coalesce(new.por_peso, false) then round(new.quantidade, 3) else trunc(new.quantidade) end) or (public.modo_simples() and coalesce(new.por_peso, false) and new.quantidade > 500 and new.quantidade is distinct from q_ant) then raise exception ''quantidade_invalida''; end if;\n  if not ex or new.validade is distinct from v_ant then');
    if d2 = d then raise exception 'quilo: _produtos_regras não casou'; end if;
    execute d2;
  end if;
  select pg_get_functiondef(p.oid) into strict d from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'lancar_validade';
  if strpos(d, 'p_tamanho is null and upper') = 0 then
    d2 := replace(d, 'if found and public.modo_simples() then c.por_peso := false; end if;', $q$if found and public.modo_simples() then c.por_peso := (p_tamanho is null and upper(coalesce(p_unidade, '')) = 'KG'); end if;$q$);
    if d2 = d then raise exception 'quilo: lancar_validade (peso) não casou'; end if; d := d2;
    d2 := replace(d, 'if lt is null and not coalesce(c.por_peso, false)', 'if lt is null and (public.modo_simples() or not coalesce(c.por_peso, false))');
    if d2 = d then raise exception 'quilo: lancar_validade (repetido) não casou'; end if; d := d2;
    d2 := replace(d, 'v_qtd := p_quantidade;', 'v_qtd := trim_scale(round(p_quantidade, 3));');
    if d2 = d then raise exception 'quilo: lancar_validade (casas) não casou'; end if; d := d2;
    d2 := replace(d, 'v_qtd::int, coalesce(c.preco_unitario, 0)', 'v_qtd, coalesce(c.preco_unitario, 0)');
    if d2 = d then raise exception 'quilo: lancar_validade (insert) não casou'; end if; d := d2;
    d2 := replace(d, $q$coalesce(nullif(trim(p_unidade), ''), c.unidade_medida)$q$, $q$case when public.modo_simples() and p_tamanho is null then c.unidade_medida else coalesce(nullif(trim(p_unidade), ''), c.unidade_medida) end$q$);
    if d2 = d then raise exception 'quilo: lancar_validade (unidade) não casou'; end if; d := d2;
    d2 := replace(d, $q$' · qtd ' || v_qtd::text ||$q$, $q$' · qtd ' || trim_scale(v_qtd)::text || case when coalesce(c.por_peso, false) then ' kg' else '' end ||$q$);
    if d2 = d then raise exception 'quilo: lancar_validade (auditoria) não casou'; end if;
    execute d2;
  end if;
  -- resumo diário: diz se é quilo
  select pg_get_functiondef(p.oid) into strict d from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'resumo_diario_calcular';
  if strpos(d, 'por_peso') = 0 then
    d2 := replace(d, 'pr.quantidade, pr.pedido_tipo', 'pr.quantidade, pr.por_peso, pr.pedido_tipo');
    if d2 = d then raise exception 'quilo: resumo_diario_calcular (colunas) não casou'; end if; d := d2;
    d2 := replace(d, $q$'quantidade', t.quantidade,$q$, $q$'quantidade', t.quantidade, 'por_peso', coalesce(t.por_peso, false),$q$);
    if d2 = d then raise exception 'quilo: resumo_diario_calcular (json) não casou'; end if;
    execute d2;
  end if;
end $g$;
commit;
