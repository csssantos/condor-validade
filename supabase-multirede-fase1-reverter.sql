-- REVERSÃO da Fase 1 do multirede: reexecuta as definições ORIGINAIS gravadas por supabase-multirede-fase1.sql
-- em public._multirede_defs_orig (funções e policies tocadas) e solta o que a fase criou.
-- TRAVA: só reverte com UMA rede ativa (com 2+ redes a Regional voltaria a ser global e vazaria entre redes).
-- Se um SQL antigo foi reaplicado DEPOIS da Fase 1, a cópia pode estar velha: confira o resultado com "Verificar banco".
begin;
do $r$
declare x record; n int := 0;
begin
  if to_regclass('public._multirede_defs_orig') is null then raise exception 'reversão: cópia das definições originais não existe (a Fase 1 não foi aplicada?)'; end if;
  if (select count(*) from public.redes) > 1 then raise exception 'reversão bloqueada: existe mais de uma rede'; end if;
  -- funções base primeiro (eh_gestao_global, loja_ok, loja_numero_ok), depois as demais
  for x in select * from public._multirede_defs_orig where tipo='funcao'
           order by (nome like 'eh_gestao_global%' or nome like 'loja_ok%' or nome like 'loja_numero_ok%') desc, nome
  loop execute x.defn; n := n + 1; end loop;
  for x in select * from public._multirede_defs_orig where tipo='policy' order by nome
  loop execute x.defn; n := n + 1; end loop;
  raise notice 'reversão: % definições restauradas', n;
end $r$;
drop trigger if exists trg_a_loja_rede on public.lojas;
drop trigger if exists trg_a_rede_loja on public.usuarios;
drop trigger if exists trg_a_rede_loja on public.funcionarios_pendentes;
drop trigger if exists trg_a_rede_loja on public.convites_promotor;
drop function if exists public._loja_rede_padrao();
drop policy if exists redes_sel on public.redes;
alter table public.lojas alter column rede_id drop not null;
-- colunas/índices/tabela redes ficam (inofensivos); para removê-los: drop da cópia só depois de conferir
drop table if exists public._multirede_defs_orig;
commit;
