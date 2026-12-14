-- MULTIREDE — GATE item 1 e 7 (parcial): administração de usuários só dentro da própria rede.
-- Rodar DEPOIS de supabase-multirede-fase1.sql. Com UMA rede o comportamento é IDÊNTICO ao atual (mesma rede sempre).
-- O que muda só com 2+ redes: Regional (nível 2) deixa de editar/excluir usuário e de remover vínculo do Telegram de OUTRA rede;
--   uma loja com usuários vinculados não troca mais de rede.
-- Guarda as definições originais em _multirede_defs_orig (reverter da Fase 1 também desfaz estas) e confere com auto-teste.
-- Se parar com erro, NADA foi alterado (transação): chame o desenvolvedor.
begin;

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
on conflict do nothing;

-- 3) Patches por substituição (se o texto não casar, erra: nada foi alterado)
do $g$
declare d text; d2 text; oid_ oid;
begin
  -- editar_usuario / excluir_usuario: depois de achar o alvo, exigir mesma rede
  for oid_ in select p.oid from pg_proc p where p.pronamespace='public'::regnamespace and p.proname in ('editar_usuario','excluir_usuario') loop
    d := pg_get_functiondef(oid_);
    d2 := replace(d, 'raise exception ''usuario_nao_encontrado''; end if;',
                     'raise exception ''usuario_nao_encontrado''; end if;' || E'\n  ' || 'if not public._mesma_rede_usuario(p_id) then raise exception ''sem_permissao''; end if;');
    if d2 = d then raise exception 'gate1: % não casou o padrão — nada foi alterado; chame o desenvolvedor', oid_::regprocedure; end if;
    execute d2;
  end loop;
  -- remover_telegram: nível <= 2 só na própria rede
  d := pg_get_functiondef('public.remover_telegram(uuid,uuid)'::regprocedure);
  d2 := replace(d, 'elsif v_nivel is not null and v_nivel <= 2 then ok := true;',
                   'elsif v_nivel is not null and v_nivel <= 2 then ok := coalesce(public.eh_dev_global() or public.loja_ok(v.loja_id), false);');
  if d2 = d then raise exception 'gate1: remover_telegram não casou o padrão — nada foi alterado; chame o desenvolvedor'; end if;
  execute d2;
end $g$;

-- hash da versão corrigida (o reverter só restaura se estiver assim)
update public._multirede_defs_orig o set md5_patch = md5(pg_get_functiondef(to_regprocedure(o.nome)))
 where o.tipo='funcao' and o.md5_patch is null and to_regprocedure(o.nome) is not null;

-- 4) Loja com usuários vinculados não troca de rede
create or replace function public._loja_rede_imutavel() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.rede_id is distinct from old.rede_id and exists (select 1 from public.usuarios where loja_id = old.id) then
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
        t_a uuid := gen_random_uuid(); t_b uuid := gen_random_uuid(); v int; falhou boolean;
begin
  if (select count(*) from public.redes) <> 1 then raise exception 'teste: precisa começar com 1 rede'; end if;
  select id into c2 from public.cargos where nivel=2 order by id limit 1;
  select id into c4 from public.cargos where nivel=4 order by id limit 1;
  select id into c6 from public.cargos where nivel=6 order by id limit 1;
  if c2 is null or c6 is null then raise exception 'teste: faltam cargos nível 2/6'; end if;
  begin
    insert into public.redes(nome,slug) values ('Teste A','gate1-a') returning id into r_a;
    insert into public.redes(nome,slug) values ('Teste B','gate1-b') returning id into r_b;
    insert into public.lojas(numero_loja,rede_id,ativo) values (981,r_a,true) returning id into l_a;
    insert into public.lojas(numero_loja,rede_id,ativo) values (982,r_b,true) returning id into l_b;
    insert into auth.users(id,aud,role,email) values (u_a,'authenticated','authenticated','a@gate1.invalid'),(u_b,'authenticated','authenticated','b@gate1.invalid'),
      (t_a,'authenticated','authenticated','ta@gate1.invalid'),(t_b,'authenticated','authenticated','tb@gate1.invalid');
    update public.usuarios set nome='Reg A',cargo_id=c2,loja_id=l_a,ativo=true where id=u_a;
    update public.usuarios set nome='Reg B',cargo_id=c2,loja_id=l_b,ativo=true where id=u_b;
    update public.usuarios set nome='Alvo A',cargo_id=c6,loja_id=l_a,ativo=true where id=t_a;
    update public.usuarios set nome='Alvo B',cargo_id=c6,loja_id=l_b,ativo=true where id=t_b;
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
    reset role; perform set_config('request.jwt.claims','',true);
    if (select nome from public.usuarios where id=t_b) <> 'Alvo B' then raise exception 'REPROVADO: alvo B foi alterado'; end if;
    if (select nome from public.usuarios where id=t_a) <> 'Alvo A2' then raise exception 'teste: controle positivo não gravou'; end if;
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
  if (select count(*) from public.redes) <> 1 then raise exception 'teste: sobrou rede de teste'; end if;
  if exists (select 1 from auth.users where email like '%@gate1.invalid') then raise exception 'teste: sobrou usuário de teste'; end if;
end $t$;

commit;
