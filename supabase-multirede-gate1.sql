-- MULTIREDE — GATE item 1 e 7 (parcial): administração de usuários só dentro da própria rede.
-- Rodar DEPOIS de supabase-multirede-fase1.sql. Com UMA rede o comportamento é IDÊNTICO ao atual (mesma rede sempre).
-- O que muda só com 2+ redes: Regional (nível 2) deixa de editar/excluir usuário e de remover vínculo do Telegram de OUTRA rede;
--   uma loja com usuários vinculados não troca mais de rede.
-- Guarda as definições originais em _multirede_defs_orig (o reverter da Fase 1 também desfaz estas funções, o gatilho e o auxiliar) e confere com auto-teste.
-- Pode ser rodado de novo (idempotente): o que já está aplicado é pulado, nada é duplicado.
-- SE REAPLICAR SQL ANTIGO (supabase-telegram.sql recria remover_telegram, etc.): rode a Fase 1 E ESTE de novo (a Fase 1 sozinha NÃO restaura estas guardas).
-- Efeito colateral inofensivo do auto-teste: consome números das sequences de redes/lojas (a 2ª rede real pode não ter id 2).
-- Se parar com erro, NADA foi alterado (transação): chame o desenvolvedor.
-- DECISÕES REGISTRADAS: conta SEM rede (rede_id nulo) com 2+ redes só o nível 1 administra (falha fechada); o erro de existência
--   (usuario_nao_encontrado x sem_permissao) é distinguível por quem chama, mas só com UUID v4 (não adivinhável).
begin;

-- 0) Pré-condições (mensagem clara em vez de "relation does not exist")
do $p$ begin
  if to_regclass('public._multirede_defs_orig') is null or to_regprocedure('public.rede_do_usuario()') is null
     or to_regprocedure('public.eh_dev_global()') is null then
    raise exception 'gate1: a Fase 1 do multirede não está aplicada — rode supabase-multirede-fase1.sql antes';
  end if;
end $p$;

-- 1) Auxiliar: o usuário-alvo é da minha rede? (nível 1 sempre; com 1 rede só, conta sem rede vale a única rede)
create or replace function public._mesma_rede_usuario(p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.eh_dev_global() or coalesce((
    select coalesce(u.rede_id, case when (select count(*) from public.redes) = 1 then (select r.id from public.redes r) end)
    from public.usuarios u where u.id = p_id) = public.rede_do_usuario(), false)
$$;
revoke all on function public._mesma_rede_usuario(uuid) from public, anon, authenticated;

-- 2) Guarda das definições originais (antes de mexer)
insert into public._multirede_defs_orig(tipo, nome, defn)
select 'funcao', p.oid::regprocedure::text, pg_get_functiondef(p.oid)
from pg_proc p where p.pronamespace='public'::regnamespace and p.proname in ('editar_usuario','excluir_usuario','remover_telegram')
on conflict (tipo, nome) do update set defn = excluded.defn
  where excluded.defn not like '%_mesma_rede_usuario%' and excluded.defn not like '%loja_ok(v.loja_id)%';

-- 3) Patches por substituição (se o texto não casar, erra: nada foi alterado)
do $g$
declare d text; d2 text; oid_ oid;
begin
  -- editar_usuario / excluir_usuario: depois de achar o alvo, exigir mesma rede
  for oid_ in select p.oid from pg_proc p where p.pronamespace='public'::regnamespace and p.proname in ('editar_usuario','excluir_usuario') loop
    d := pg_get_functiondef(oid_);
    if d like '%_mesma_rede_usuario%' then raise notice 'gate1: % já tem a guarda — pulada', oid_::regprocedure; continue; end if;
    d2 := replace(d, 'raise exception ''usuario_nao_encontrado''; end if;',
                     'raise exception ''usuario_nao_encontrado''; end if;' || E'\r\n  ' || 'if not public._mesma_rede_usuario(p_id) then raise exception ''sem_permissao''; end if;');
    if d2 = d then raise exception 'gate1: % não casou o padrão — nada foi alterado; chame o desenvolvedor', oid_::regprocedure; end if;
    execute d2;
  end loop;
  -- remover_telegram: nível <= 2 só na própria rede
  d := pg_get_functiondef('public.remover_telegram(uuid,uuid)'::regprocedure);
  if d like '%loja_ok(v.loja_id)%' then
    raise notice 'gate1: remover_telegram já tem a guarda — pulada';
  else
    d2 := replace(d, 'elsif v_nivel is not null and v_nivel <= 2 then ok := true;',
                     'elsif v_nivel is not null and v_nivel <= 2 then ok := coalesce(public.eh_dev_global() or public.loja_ok(v.loja_id), false);');
    if d2 = d then raise exception 'gate1: remover_telegram não casou o padrão — nada foi alterado; chame o desenvolvedor'; end if;
    execute d2;
  end if;
end $g$;

-- hash da versão corrigida (o reverter só restaura se estiver assim)
update public._multirede_defs_orig o set md5_patch = md5(pg_get_functiondef(to_regprocedure(o.nome)))
 where o.tipo='funcao' and o.nome ~ '^(editar_usuario|excluir_usuario|remover_telegram)\(' and to_regprocedure(o.nome) is not null;

-- 4) Loja com usuários vinculados não troca de rede
create or replace function public._loja_rede_imutavel() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.rede_id is distinct from old.rede_id and (exists (select 1 from public.usuarios where loja_id = old.id)
        or exists (select 1 from public.funcionarios_pendentes where loja_id = old.id)
        or exists (select 1 from public.convites_promotor where loja_id = old.id)
        or exists (select 1 from public.telegram_vinculos where loja_id = old.id)
        or exists (select 1 from public.produtos where loja_id = old.id)) then
    raise exception 'loja_com_usuarios';
  end if;
  return new;
end $$;
revoke all on function public._loja_rede_imutavel() from public, anon, authenticated;
drop trigger if exists trg_a_loja_rede_imut on public.lojas;
create trigger trg_a_loja_rede_imut before update of rede_id on public.lojas for each row execute function public._loja_rede_imutavel();

-- 5) AUTO-TESTE (tudo dentro de uma subtransação que é desfeita)
do $t$
declare c2 int; c4 int; c6 int; r_a bigint; r_b bigint; l_a bigint; l_b bigint; u_a uuid := gen_random_uuid(); u_b uuid := gen_random_uuid();
        t_a uuid := gen_random_uuid(); t_b uuid := gen_random_uuid(); c1 int; u_d uuid := gen_random_uuid(); t_x uuid := gen_random_uuid(); l_c bigint; v int; falhou boolean; n0 int;
begin
  select count(*) into n0 from public.redes;
  select id into c2 from public.cargos where nivel=2 order by id limit 1;
  select id into c4 from public.cargos where nivel=4 order by id limit 1;
  select id into c6 from public.cargos where nivel=6 order by id limit 1;
  select id into c1 from public.cargos where nivel=1 order by id limit 1;
  if c1 is null or c2 is null or c6 is null then raise exception 'teste: faltam cargos nível 1/2/6'; end if;
  begin
    insert into public.redes(nome,slug) values ('Teste A','gate1-a') returning id into r_a;
    insert into public.redes(nome,slug) values ('Teste B','gate1-b') returning id into r_b;
    insert into public.lojas(numero_loja,rede_id,ativo) values (981,r_a,true) returning id into l_a;
    insert into public.lojas(numero_loja,rede_id,ativo) values (982,r_b,true) returning id into l_b;
    insert into auth.users(id,aud,role,email) values (u_a,'authenticated','authenticated','a@gate1.invalid'),(u_b,'authenticated','authenticated','b@gate1.invalid'),
      (t_a,'authenticated','authenticated','ta@gate1.invalid'),(t_b,'authenticated','authenticated','tb@gate1.invalid'),
      (u_d,'authenticated','authenticated','d@gate1.invalid'),(t_x,'authenticated','authenticated','tx@gate1.invalid');
    update public.usuarios set nome='Reg A',cargo_id=c2,loja_id=l_a,ativo=true where id=u_a;
    update public.usuarios set nome='Reg B',cargo_id=c2,loja_id=l_b,ativo=true where id=u_b;
    update public.usuarios set nome='Alvo A',cargo_id=c6,loja_id=l_a,ativo=true where id=t_a;
    update public.usuarios set nome='Alvo B',cargo_id=c6,loja_id=l_b,ativo=true where id=t_b;
    update public.usuarios set nome='Alvo X',cargo_id=c6,loja_id=l_a,ativo=true where id=t_x;
    update public.usuarios set nome='Dev T',cargo_id=c1,loja_id=l_a,ativo=true where id=u_d;
    insert into public.telegram_vinculos(chat_id,tipo,usuario_id,loja_id,nome) values (990000001,'funcionario',t_a,l_a,'Vinc A'),(990000002,'funcionario',t_b,l_b,'Vinc B');
    -- a função auxiliar não pode ser chamada por quem está logado nem por anônimo
    if has_function_privilege('anon','public._mesma_rede_usuario(uuid)','execute') or has_function_privilege('authenticated','public._mesma_rede_usuario(uuid)','execute') then
      raise exception 'REPROVADO: _mesma_rede_usuario executável por anon/authenticated'; end if;
    perform set_config('request.jwt.claims', json_build_object('sub',u_a,'role','authenticated')::text, true);
    set local role authenticated;
    -- positivo: edita alvo da própria rede
    perform public.editar_usuario(t_a,'Alvo A2',c6,null,null,null);
    -- negativo: alvo de outra rede
    falhou := false;
    begin perform public.editar_usuario(t_b,'Invasor',c6,null,null,null); exception when others then
      if sqlerrm <> 'sem_permissao' then raise exception 'teste: editar alheio falhou por outro motivo: %', sqlerrm; end if; falhou := true; end;
    if not falhou then raise exception 'REPROVADO: Regional A editou usuário da rede B'; end if;
    falhou := false;
    begin perform public.excluir_usuario(t_b); exception when others then
      if sqlerrm <> 'sem_permissao' then raise exception 'teste: excluir alheio falhou por outro motivo: %', sqlerrm; end if; falhou := true; end;
    if not falhou then raise exception 'REPROVADO: Regional A excluiu usuário da rede B'; end if;
    -- remover Telegram: alheio barrado, da própria rede passa
    falhou := false;
    begin perform public.remover_telegram(t_b, null); exception when others then
      if sqlerrm <> 'sem_permissao' then raise exception 'teste: remover Telegram alheio falhou por outro motivo: %', sqlerrm; end if; falhou := true; end;
    if not falhou then raise exception 'REPROVADO: Regional A removeu Telegram da rede B'; end if;
    perform public.remover_telegram(t_a, null);
    perform public.excluir_usuario(t_x);
    reset role;
    if exists (select 1 from public.usuarios where id=t_x) then raise exception 'teste: controle positivo de excluir não apagou'; end if; perform set_config('request.jwt.claims','',true);
    if not exists (select 1 from public.telegram_vinculos where chat_id=990000002) then raise exception 'REPROVADO: vínculo B foi removido'; end if;
    if exists (select 1 from public.telegram_vinculos where chat_id=990000001) then raise exception 'teste: controle positivo do Telegram não removeu'; end if;
    if (select nome from public.usuarios where id=t_b) <> 'Alvo B' then raise exception 'REPROVADO: alvo B foi alterado'; end if;
    if (select nome from public.usuarios where id=t_a) <> 'Alvo A2' then raise exception 'teste: controle positivo não gravou'; end if;
    -- alvo sem rede (com 2+ redes) fica fora do alcance da Regional
    update public.usuarios set rede_id = null where id = t_a;
    if (select rede_id from public.usuarios where id = t_a) is not null then raise exception 'teste: não consegui zerar a rede do alvo'; end if;
    perform set_config('request.jwt.claims', json_build_object('sub',u_a,'role','authenticated')::text, true);
    set local role authenticated;
    falhou := false;
    begin perform public.editar_usuario(t_a,'Sem rede',c6,null,null,null); exception when others then
      if sqlerrm <> 'sem_permissao' then raise exception 'teste: editar alvo sem rede falhou por outro motivo: %', sqlerrm; end if; falhou := true; end;
    if not falhou then raise exception 'REPROVADO: Regional editou usuário sem rede'; end if;
    reset role; perform set_config('request.jwt.claims','',true);
    -- nível 1 (dono) passa em qualquer rede
    perform set_config('request.jwt.claims', json_build_object('sub',u_d,'role','authenticated')::text, true);
    set local role authenticated;
    perform public.editar_usuario(t_b,'Alvo B pelo dono',c6,null,null,null);
    perform public.excluir_usuario(t_b);
    reset role; perform set_config('request.jwt.claims','',true);
    if exists (select 1 from public.usuarios where id=t_b) then raise exception 'teste: dono não excluiu alvo de outra rede'; end if;
    -- loja SEM usuários troca de rede normalmente (o gatilho não atrapalha)
    insert into public.lojas(numero_loja,rede_id,ativo) values (983,r_a,true) returning id into l_c;
    update public.lojas set rede_id = r_b where id = l_c;
    if (select rede_id from public.lojas where id = l_c) <> r_b then raise exception 'REPROVADO: loja vazia não trocou de rede'; end if;
    -- loja com usuários não troca de rede
    falhou := false;
    begin update public.lojas set rede_id = r_b where id = l_a; exception when others then
      if sqlerrm <> 'loja_com_usuarios' then raise exception 'teste: troca de rede falhou por outro motivo: %', sqlerrm; end if; falhou := true; end;
    if not falhou then raise exception 'REPROVADO: loja com usuários trocou de rede'; end if;
    raise exception 'GATE1_TESTE_OK';
  exception when others then
    if sqlerrm <> 'GATE1_TESTE_OK' then raise; end if;
  end;
  reset role; perform set_config('request.jwt.claims','',true);
  if (select count(*) from public.redes) <> n0 then raise exception 'teste: sobrou rede de teste'; end if;
  if exists (select 1 from auth.users where email like '%@gate1.invalid') then raise exception 'teste: sobrou usuário de teste'; end if;
end $t$;

commit;
