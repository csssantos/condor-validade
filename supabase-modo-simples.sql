-- MODO SIMPLES (2026-12-28, pedido do dono): app e bot só com código de barras, foto, nome, quantidade e validade.
-- O QUE FAZ:
--   1) cria a chave modo_simples() = true (o app e o bot têm a própria chave no código; as três mudam juntas);
--   2) ARQUIVA os lançamentos atuais: copia produtos e pedidos de aprovação PENDENTES para tabelas de arquivo e tira das tabelas em uso.
--      Nada é perdido: supabase-modo-simples-restaurar.sql devolve tudo. Catálogo, histórico, auditoria e usuários NÃO mudam;
--   3) com a chave ligada, o lançamento pelo Telegram não exige lote e a aprovação de produto novo não exige gramagem, preço e subcategoria.
--      O lançamento passa a aceitar produto vencido e a barrar o que vence em mais de 15 dias (validade_longe).
--      Com a chave desligada (supabase-modo-simples-desligar.sql) as exigências antigas voltam sozinhas.
-- Rodar ANTES de publicar o bot e o app novos. Pode rodar de novo: as funções já ajustadas são puladas e só arquiva na PRIMEIRA vez.
-- Se reaplicar SQL antigo que recria lancar_validade, telegram_enviar_aprovacao, aprovar_produto_novo, _produtos_regras ou _produtos_prox, rode este de novo.
-- ATENÇÃO: rodar de novo depois de desligar LIGA o modo simples outra vez. Só o controle de "aviso de campanha já enviado" (pedido_avisos) não é copiado.
-- Se parar com erro, NADA foi alterado (transação).
begin;

create or replace function public.modo_simples() returns boolean language sql stable set search_path = public as $$ select true $$;
-- Data permitida no modo simples: já vencido (até 1 ano) ou vence em até 15 dias.
create or replace function public._simples_data(p date) returns void language plpgsql stable set search_path = public as $$
begin
  if p > public.hoje_br() + 15 then raise exception 'validade_longe'; end if;
  if p < public.hoje_br() - 365 then raise exception 'validade_invalida'; end if;
end $$;
revoke all on function public.modo_simples(), public._simples_data(date) from public, anon;
grant execute on function public.modo_simples(), public._simples_data(date) to authenticated, service_role; -- o gatilho _produtos_regras roda como a pessoa; só devolvem sim/não

-- 1) Arquivo (fechado: RLS ligada e sem policy, só o dono do banco lê)
do $a$
declare primeira boolean := to_regclass('public.produtos_arquivo') is null; n1 int; n2 int; a1 int; a2 int;
begin
  if not primeira then raise notice 'modo simples: arquivo já existe, nenhum lançamento foi mexido'; return; end if;
  lock table public.produtos, public.aprovacoes_produto in share row exclusive mode;
  create table public.produtos_arquivo as select p.*, now() as arquivado_em, null::timestamptz as restaurado_em from public.produtos p;
  create table public.aprovacoes_arquivo as select a.*, now() as arquivado_em, null::timestamptz as restaurado_em from public.aprovacoes_produto a where a.status = 'pendente';
  alter table public.produtos_arquivo add primary key (id);
  alter table public.aprovacoes_arquivo add primary key (id);
  alter table public.produtos_arquivo enable row level security;
  alter table public.aprovacoes_arquivo enable row level security;
  revoke all on public.produtos_arquivo, public.aprovacoes_arquivo from anon, authenticated;
  select count(*) into n1 from public.produtos; select count(*) into a1 from public.produtos_arquivo;
  select count(*) into n2 from public.aprovacoes_produto where status = 'pendente'; select count(*) into a2 from public.aprovacoes_arquivo;
  if n1 <> a1 or n2 <> a2 then raise exception 'modo simples: a cópia não bateu (% de %, % de %)', a1, n1, a2, n2; end if;
  delete from public.produtos p using public.produtos_arquivo x where x.id = p.id;
  delete from public.aprovacoes_produto p using public.aprovacoes_arquivo x where x.id = p.id;
  if exists (select 1 from public.produtos) then raise exception 'modo simples: sobrou lançamento'; end if;
  insert into public.auditoria (usuario, acao, detalhe, produto_barcode, loja_id)
    select 'Sistema', 'arquivou lançamentos (modo simples)', count(*) || ' lançamento(s) guardado(s) no arquivo, a pedido do dono', null, loja_id from public.produtos_arquivo group by loja_id;
  raise notice 'modo simples: % lançamento(s) e % pedido(s) arquivados', a1, a2;
end $a$;

-- 2) Funções: exigências antigas só quando modo_simples() = false
do $g$
declare d text; d2 text;
  venc_p text := $q$if p_validade < public.hoje_br() then raise exception 'validade_vencida'; end if;$q$;
  venc_p2 text := $q$if public.modo_simples() then perform public._simples_data(p_validade); elsif p_validade < public.hoje_br() then raise exception 'validade_vencida'; end if;$q$;
  audit text := $q$ || ' · ' || sub || ' · ' || tam || ' ' || uni || ' · R$ ' || replace(to_char(preco, 'FM9990.00'), '.', ',')$q$;
begin
  -- lancar_validade: sem lote pelo Telegram; e tudo em unidades (o "por peso" do cadastro não é usado)
  select pg_get_functiondef(p.oid) into strict d from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'lancar_validade';
  if strpos(d, 'modo_simples()') = 0 then
    d2 := replace(d, $q$if p_origem = 'telegram' and lt is null and not coalesce(c.por_peso, false) then$q$, $q$if p_origem = 'telegram' and lt is null and not coalesce(c.por_peso, false) and not (public.modo_simples() and coalesce(p_sem_lote, false)) then$q$);
    if d2 = d then raise exception 'modo simples: lancar_validade (lote) não casou'; end if; d := d2;
    d2 := replace(d, $q$select * into c from public.catalogo where barcode = p_barcode and loja_id = p_loja;$q$ , $q$select * into c from public.catalogo where barcode = p_barcode and loja_id = p_loja;
  if found and public.modo_simples() then c.por_peso := false; end if;$q$);
    if d2 = d then raise exception 'modo simples: lancar_validade (peso) não casou'; end if; d := d2;
    d2 := replace(d, venc_p, venc_p2); if d2 = d then raise exception 'modo simples: lancar_validade (vencida) não casou'; end if; d := d2;
    d2 := replace(d, $q$if p_origem = 'telegram' and p_validade <= public.hoje_br() + 2 then$q$, $q$if p_origem = 'telegram' and p_validade <= public.hoje_br() + 2 and not public.modo_simples() then$q$);
    if d2 = d then raise exception 'modo simples: lancar_validade (2 dias) não casou'; end if;
    execute d2;
  end if;
  -- telegram_enviar_aprovacao: sem lote
  select pg_get_functiondef(p.oid) into strict d from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'telegram_enviar_aprovacao';
  if strpos(d, 'modo_simples()') = 0 then
    d2 := replace(d, $q$if lt is null then raise exception 'lote_obrigatorio'; end if;$q$, $q$if lt is null and not (public.modo_simples() and coalesce(p_sem_lote, false)) then raise exception 'lote_obrigatorio'; end if;$q$);
    if d2 = d then raise exception 'modo simples: telegram_enviar_aprovacao não casou'; end if; d := d2;
    d2 := replace(d, venc_p, venc_p2); if d2 = d then raise exception 'modo simples: telegram_enviar_aprovacao (vencida) não casou'; end if; d := d2;
    d2 := replace(d, 'if p_validade <= public.hoje_br() + 2 then', 'if p_validade <= public.hoje_br() + 2 and not public.modo_simples() then');
    if d2 = d then raise exception 'modo simples: telegram_enviar_aprovacao (2 dias) não casou'; end if;
    execute d2;
  end if;
  -- aprovar_produto_novo: gramagem, preço e subcategoria deixam de ser exigidos quando os três vêm vazios
  select pg_get_functiondef(p.oid) into strict d from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'aprovar_produto_novo';
  if strpos(d, 'modo_simples()') = 0 then
    d2 := replace(d, '-- campos obrigatórios', '-- campos obrigatórios (menos no modo simples, quando não vêm)' || E'\n  if not (public.modo_simples() and p_tamanho is null and p_preco is null and p_subsetor is null) then');
    if d2 = d then raise exception 'modo simples: aprovar_produto_novo (início) não casou'; end if; d := d2;
    d2 := replace(d, 'foto_final := case when p_trocar_foto', E'end if;\n  foto_final := case when p_trocar_foto');
    if d2 = d then raise exception 'modo simples: aprovar_produto_novo (fim) não casou'; end if; d := d2;
    d2 := replace(d, audit, ' || coalesce(' || substr(audit, 5) || $q$, '')$q$);
    if (length(d) - length(replace(d, audit, ''))) / length(audit) <> 2 then raise exception 'modo simples: aprovar_produto_novo (auditoria) não casou'; end if;
    execute d2;
  end if;
  -- gatilhos do lançamento pelo app: mesma regra de data
  d := pg_get_functiondef('public._produtos_regras()'::regprocedure);
  if strpos(d, 'modo_simples()') = 0 then
    d2 := replace(d, $q$if new.validade < public.hoje_br() then raise exception 'validade_vencida'; end if;$q$, $q$if public.modo_simples() then perform public._simples_data(new.validade); elsif new.validade < public.hoje_br() then raise exception 'validade_vencida'; end if;$q$);
    if d2 = d then raise exception 'modo simples: _produtos_regras não casou'; end if;
    execute d2;
  end if;
  d := pg_get_functiondef('public._produtos_prox()'::regprocedure);
  if strpos(d, 'modo_simples()') = 0 then
    d2 := replace(d, 'if new.validade > public.hoje_br() + 2 then return new; end if;', 'if public.modo_simples() or new.validade > public.hoje_br() + 2 then return new; end if;');
    if d2 = d then raise exception 'modo simples: _produtos_prox não casou'; end if;
    execute d2;
  end if;
end $g$;

commit;
