-- REVERSÃO da Fase 1 do multirede: reexecuta as definições ORIGINAIS gravadas por supabase-multirede-fase1.sql
-- em public._multirede_defs_orig (funções e policies tocadas) e solta os gatilhos/policy que a fase criou.
-- TRAVA: só reverte com UMA rede (com 2+ redes a Regional voltaria a ser global e vazaria entre redes).
-- SEGURANÇA DA REVERSÃO: só restaura um objeto se ele ainda estiver EXATAMENTE como a Fase 1 o deixou (hash md5_patch).
--   Se alguém trocou a função/policy depois (SQL legítimo posterior), ela é PULADA e listada em NOTICE: nada é desfeito em silêncio.
--   Se um SQL antigo foi reaplicado depois da Fase 1, a cópia original pode estar velha: rode "Verificar banco" depois.
-- O gate1 e o gate2 (se aplicados) também são desfeitos aqui (o gate2: LGPD, painel da rede e 6 policies; seus 3 auxiliares caem se ninguém os usa). Gate1: editar_usuario/excluir_usuario/remover_telegram voltam ao original, e o gatilho e o auxiliar dele são removidos.
-- RESÍDUOS que ficam de propósito (inofensivos com uma rede): tabela redes, colunas/índices/FKs rede_id e as funções
--   rede_do_usuario, eh_dev_global, _rede_da_loja. A cópia _multirede_defs_orig NÃO é apagada (permite reverter/ensaiar de novo;
--   para apagar depois de conferir tudo: drop table public._multirede_defs_orig;).
-- Se esta reversão parar com erro, NADA foi alterado (transação): chame o desenvolvedor.
begin;
do $r$
declare x record; n int := 0; pulados int := 0; cur text;
begin
  if to_regclass('public._multirede_defs_orig') is null then raise exception 'reversão: cópia das definições originais não existe (a Fase 1 não foi aplicada?) — chame o desenvolvedor'; end if;
  if (select count(*) from public.redes) > 1 then raise exception 'reversão bloqueada: existe mais de uma rede — chame o desenvolvedor'; end if;
  -- funções base primeiro (eh_gestao_global, loja_ok, loja_numero_ok), depois as demais
  for x in select * from public._multirede_defs_orig where tipo='funcao'
           order by (nome like 'eh_gestao_global%' or nome like 'loja_ok%' or nome like 'loja_numero_ok%') desc, nome
  loop
    if to_regprocedure(x.nome) is null then
      if x.nome ~ '^(eh_gestao_global|loja_ok|loja_numero_ok)\(' then raise exception 'reversão: função base % ausente — chame o desenvolvedor', x.nome; end if;
      raise notice 'reversão: função % não existe mais — pulada', x.nome; pulados := pulados + 1; continue;
    end if;
    if x.md5_patch is null or md5(pg_get_functiondef(to_regprocedure(x.nome))) is distinct from x.md5_patch then
      if x.nome ~ '^(eh_gestao_global|loja_ok|loja_numero_ok)\(' then raise exception 'reversão: função base % alterada depois da Fase 1 — chame o desenvolvedor', x.nome; end if;
      raise notice 'reversão: função % foi alterada depois da Fase 1 — pulada (confira à mão)', x.nome; pulados := pulados + 1; continue;
    end if;
    execute x.defn; n := n + 1;
  end loop;
  for x in select * from public._multirede_defs_orig where tipo='policy' order by nome
  loop
    select md5(coalesce(p.qual,'')||'|'||coalesce(p.with_check,'')) into cur
      from pg_policies p where p.schemaname||'.'||p.tablename||'.'||p.policyname = x.nome;
    if cur is null then
      raise notice 'reversão: policy % não existe mais — pulada', x.nome; pulados := pulados + 1; continue;
    end if;
    if x.md5_patch is null or cur is distinct from x.md5_patch then
      raise notice 'reversão: policy % foi alterada depois da Fase 1 — pulada (confira à mão)', x.nome; pulados := pulados + 1; continue;
    end if;
    execute x.defn; n := n + 1;
  end loop;
  raise notice 'reversão: % definições restauradas, % puladas', n, pulados;
end $r$;
drop trigger if exists trg_a_loja_rede on public.lojas;
drop trigger if exists trg_a_rede_loja on public.usuarios;
drop trigger if exists trg_a_rede_loja on public.funcionarios_pendentes;
drop trigger if exists trg_a_rede_loja on public.convites_promotor;
drop function if exists public._loja_rede_padrao();
-- itens do gate2 (supabase-multirede-gate2.sql), se aplicado: funções (LGPD e painel da rede) e policies já voltaram ao original acima
do $h2$
declare f record; usado boolean;
begin
  for f in select * from (values ('_rede_ok_usuario','uuid'),('_loja_na_rede','bigint'),('_loja_numero_na_rede','text')) v(nome, args) loop
    select exists (select 1 from pg_proc p where p.pronamespace='public'::regnamespace and p.proname <> f.nome and strpos(p.prosrc, f.nome) > 0)
        or exists (select 1 from pg_policies q where q.schemaname='public'
                    and (strpos(coalesce(q.qual,''), f.nome) > 0 or strpos(coalesce(q.with_check,''), f.nome) > 0))
      into usado;
    if usado then raise notice 'reversão: % mantida — ainda é usada (confira à mão)', f.nome;
    else execute format('drop function if exists public.%I(%s)', f.nome, f.args); end if;
  end loop;
end $h2$;
-- itens do gate1 (supabase-multirede-gate1.sql), se aplicado: as 3 funções já voltaram ao original acima
drop trigger if exists trg_a_loja_rede_imut on public.lojas;
drop function if exists public._loja_rede_imutavel();
do $h$ begin
  -- o auxiliar só cai se nenhuma função ainda o usa (se alguma foi pulada acima por ter sido alterada, derrubá-lo a quebraria para todos)
  if exists (select 1 from pg_proc where pronamespace='public'::regnamespace and prosrc like '%_mesma_rede_usuario%' and proname <> '_mesma_rede_usuario') then
    raise notice 'reversão: _mesma_rede_usuario mantida — ainda é usada por alguma função (confira à mão)';
  else
    drop function if exists public._mesma_rede_usuario(uuid);
  end if;
end $h$;
drop policy if exists redes_sel on public.redes;
alter table public.lojas alter column rede_id drop not null;
commit;
