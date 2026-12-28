-- MULTIREDE — GATE itens 2 e 5: pedidos LGPD, histórico de login, ações da IA, resumo da rede e designações antigas
-- passam a respeitar a REDE. Rodar DEPOIS de supabase-multirede-fase1.sql e supabase-multirede-gate1.sql.
-- Com UMA rede o comportamento é IDÊNTICO ao atual (todo mundo é da mesma rede). Só com 2+ redes muda:
--   * Regional (nível 2) deixa de ver/responder pedido LGPD, login e ação da IA de usuário de OUTRA rede;
--   * Gerente geral (nível 3) e Regional deixam de ler lojas, perdas e totais de OUTRA rede no painel "Rede" (RPC painel_rede) e a
--     TABELA resumo_lojas_rede;
--   * designações antigas de ronda (tabela vazia/legada) só da própria rede.
-- Nível 1 (dono) continua vendo tudo. Conta SEM rede com 2+ redes fica fora do alcance de todos menos do nível 1 (falha fechada).
-- Guarda as definições originais em _multirede_defs_orig (o reverter da Fase 1 restaura e derruba os 3 auxiliares se ninguém os usa).
-- Idempotente. SE REAPLICAR SQL ANTIGO (supabase-lgpd-respostas.sql, supabase-seguranca.sql...) rode a Fase 1, o gate1 E ESTE de novo.
-- Efeito colateral inofensivo do auto-teste: consome números das sequences. Se parar com erro, NADA foi alterado (transação).
-- DECISÕES REGISTRADAS: os 3 auxiliares são executáveis por quem está logado (as policies rodam como o usuário) e funcionam como oráculo
--   "este UUID/loja é da minha rede" — só vale com UUID/ID conhecido (UUID v4 não é adivinhável); aceito.
begin;

do $p$ begin
  if to_regclass('public._multirede_defs_orig') is null or to_regprocedure('public._mesma_rede_usuario(uuid)') is null then
    raise exception 'gate2: a Fase 1 e o gate1 do multirede não estão aplicados — rode supabase-multirede-fase1.sql e supabase-multirede-gate1.sql antes';
  end if;
end $p$;

-- 1) Auxiliares. _rede_ok_usuario é só uma passagem para _mesma_rede_usuario (uma regra só); precisa ser executável por quem está logado.
create or replace function public._rede_ok_usuario(p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$ select public._mesma_rede_usuario(p_id) $$;
create or replace function public._loja_na_rede(p_loja bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select public.nivel_do_usuario() is not null and (public.eh_dev_global() or coalesce(exists (
    select 1 from public.lojas x where x.id = p_loja and x.rede_id = public.rede_do_usuario()), false))
$$;
create or replace function public._loja_numero_na_rede(p_numero text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.nivel_do_usuario() is not null and (public.eh_dev_global() or coalesce(exists (
    select 1 from public.lojas x where x.numero_loja::text = p_numero and x.rede_id = public.rede_do_usuario()), false))
$$;
revoke all on function public._rede_ok_usuario(uuid), public._loja_na_rede(bigint), public._loja_numero_na_rede(text) from public, anon;
grant execute on function public._rede_ok_usuario(uuid), public._loja_na_rede(bigint), public._loja_numero_na_rede(text) to authenticated;

-- 2) Guarda das definições originais (nunca guarda uma versão já corrigida como se fosse a original)
insert into public._multirede_defs_orig(tipo, nome, defn)
select 'funcao', p.oid::regprocedure::text, pg_get_functiondef(p.oid)
from pg_proc p where p.pronamespace='public'::regnamespace and p.proname in ('listar_solicitacoes_lgpd','responder_solicitacao_lgpd','_rl_painel_rede')
  and strpos(pg_get_functiondef(p.oid), '_rede_ok_usuario') = 0 and strpos(pg_get_functiondef(p.oid), 'rede_do_usuario') = 0
on conflict (tipo, nome) do update set defn = excluded.defn where strpos(excluded.defn, '_rede_ok_usuario') = 0 and strpos(excluded.defn, 'rede_do_usuario') = 0;

insert into public._multirede_defs_orig(tipo, nome, defn)
select 'policy', schemaname||'.'||tablename||'.'||policyname,
  format('alter policy %I on %I.%I %s %s', policyname, schemaname, tablename,
    case when qual is not null then 'using ('||qual||')' else '' end,
    case when with_check is not null then 'with check ('||with_check||')' else '' end)
from pg_policies where schemaname='public' and policyname in
  ('solicitacoes_lgpd_select_resp','lgpd_eventos_sel','ia_acoes_ver','login_aud_sel','resumo_sel','designacoes_antigas_ver')
  and strpos(coalesce(qual,''), '_rede_ok_usuario') = 0 and strpos(coalesce(qual,''), '_loja_na_rede') = 0
  and strpos(coalesce(qual,''), '_loja_numero_na_rede') = 0
on conflict (tipo, nome) do nothing;

-- 3) RPCs do LGPD: só pedidos de usuários da própria rede (padrões aceitam fim de linha LF ou CRLF)
do $g$
declare d text; d2 text;
begin
  d := pg_get_functiondef('public.listar_solicitacoes_lgpd()'::regprocedure);
  if strpos(d, '_rede_ok_usuario') > 0 then raise notice 'gate2: listar_solicitacoes_lgpd já filtra por rede — pulada';
  else
    d2 := regexp_replace(d, '(left join public\.usuarios r on r\.id = s\.respondido_por)(\r?\n)',
                            E'\\1\\2    where public._rede_ok_usuario(s.usuario_id)\\2');
    if d2 = d then raise exception 'gate2: listar_solicitacoes_lgpd não casou o padrão — nada foi alterado; chame o desenvolvedor'; end if;
    execute d2;
  end if;
  d := pg_get_functiondef('public.responder_solicitacao_lgpd(uuid,text,text)'::regprocedure);
  if strpos(d, '_rede_ok_usuario') > 0 then raise notice 'gate2: responder_solicitacao_lgpd já filtra por rede — pulada';
  else
    d2 := replace(d, 'if v_atual is null then raise exception ''pedido_nao_encontrado''; end if;',
                     'if v_atual is null or not public._rede_ok_usuario(v_dono) then raise exception ''pedido_nao_encontrado''; end if;');
    if d2 = d then raise exception 'gate2: responder_solicitacao_lgpd não casou o padrão — nada foi alterado; chame o desenvolvedor'; end if;
    execute d2;
  end if;
  -- painel da rede: só lojas (e perdas) da própria rede; nível 1 vê tudo
  d := pg_get_functiondef('public._rl_painel_rede(integer)'::regprocedure);
  if strpos(d, 'rede_do_usuario') > 0 then raise notice 'gate2: _rl_painel_rede já filtra por rede — pulada';
  else
    d2 := replace(d, 'from public.lojas where ativo),',
                     'from public.lojas where ativo and (public.eh_dev_global() or rede_id = public.rede_do_usuario())),');
    if d2 = d then raise exception 'gate2: _rl_painel_rede não casou o padrão das lojas — nada foi alterado; chame o desenvolvedor'; end if;
    d := d2;
    d2 := replace(d2, 'per as (select * from public.v_perdas where data >= now() - make_interval(days => 2 * d)),',
                      'per as (select * from public.v_perdas where data >= now() - make_interval(days => 2 * d)'
                      || ' and loja_id in (select x.id from public.lojas x where public.eh_dev_global() or x.rede_id = public.rede_do_usuario())),');
    if d2 = d then raise exception 'gate2: _rl_painel_rede não casou o padrão das perdas — nada foi alterado; chame o desenvolvedor'; end if;
    d := d2;
    d2 := replace(d2, 'from public.v_perdas where data >= now() - interval ''13 weeks'' group by 1) a on a.wk = s.w),',
                      'from public.v_perdas where data >= now() - interval ''13 weeks'''
                      || ' and loja_id in (select x.id from public.lojas x where public.eh_dev_global() or x.rede_id = public.rede_do_usuario()) group by 1) a on a.wk = s.w),');
    if d2 = d then raise exception 'gate2: _rl_painel_rede não casou o padrão da série — nada foi alterado; chame o desenvolvedor'; end if;
    execute d2;
  end if;
end $g$;

-- 4) Policies
alter policy solicitacoes_lgpd_select_resp on public.solicitacoes_lgpd
  using (coalesce(public.nivel_do_usuario(), 99) <= 2 and public._rede_ok_usuario(usuario_id));
alter policy lgpd_eventos_sel on public.lgpd_eventos
  using (coalesce(public.nivel_do_usuario(), 99) <= 2
         and exists (select 1 from public.solicitacoes_lgpd s where s.id = solicitacao_id and public._rede_ok_usuario(s.usuario_id)));
alter policy ia_acoes_ver on public.ia_acoes
  using (usuario_id = auth.uid() or (public.nivel_do_usuario() <= 2 and (public._rede_ok_usuario(usuario_id) or public.loja_ok(loja_id))));
alter policy login_aud_sel on public.login_auditoria
  using (usuario_id = auth.uid()
         or (public.nivel_do_usuario() <= 2 and (public._rede_ok_usuario(usuario_id) or public.loja_ok(loja_id)))
         or (public.nivel_do_usuario() <= 4 and public.loja_ok(loja_id)));
alter policy resumo_sel on public.resumo_lojas_rede
  using ((public.nivel_do_usuario() <= 3 and public._loja_numero_na_rede(loja_numero))
         or (public.nivel_do_usuario() <= 5 and public.loja_numero_ok(loja_numero)));
alter policy designacoes_antigas_ver on public.designacoes_ronda
  using (public.nivel_do_usuario() <= 5 and public._loja_na_rede(loja_id));

-- hash da versão corrigida (o reverter só restaura se estiver assim)
update public._multirede_defs_orig o set md5_patch = md5(pg_get_functiondef(to_regprocedure(o.nome)))
 where o.tipo='funcao' and o.nome ~ '^(listar_solicitacoes_lgpd|responder_solicitacao_lgpd|_rl_painel_rede)\(' and to_regprocedure(o.nome) is not null;
update public._multirede_defs_orig o set md5_patch = md5(coalesce(p.qual,'')||'|'||coalesce(p.with_check,''))
  from pg_policies p
 where o.tipo = 'policy' and p.schemaname||'.'||p.tablename||'.'||p.policyname = o.nome
   and p.policyname in ('solicitacoes_lgpd_select_resp','lgpd_eventos_sel','ia_acoes_ver','login_aud_sel','resumo_sel','designacoes_antigas_ver');
-- os 9 originais precisam existir COM hash (senão a reversão não funcionaria)
do $o$ begin
  if (select count(*) from public._multirede_defs_orig where md5_patch is not null and
        (nome ~ '^(listar_solicitacoes_lgpd|responder_solicitacao_lgpd|_rl_painel_rede)\(' or
         nome ~ '\.(solicitacoes_lgpd_select_resp|lgpd_eventos_sel|ia_acoes_ver|login_aud_sel|resumo_sel|designacoes_antigas_ver)$')) <> 9 then
    raise exception 'gate2: os 9 originais não ficaram guardados — a reversão não funcionaria; chame o desenvolvedor';
  end if;
end $o$;

-- 5) AUTO-TESTE (subtransação desfeita). Números de loja livres (a rede real pode ter 1..1000 ocupados parcialmente).
do $t$
declare c1 int; c2 int; c3 int; c5 int; c6 int; r_a bigint; r_b bigint; l_a bigint; l_a2 bigint; l_b bigint; n0 int; v int; falhou boolean;
        nums int[]; o record;
        u_a uuid := gen_random_uuid(); u_b uuid := gen_random_uuid(); u_g uuid := gen_random_uuid(); u_d uuid := gen_random_uuid(); u_e uuid := gen_random_uuid();
        t_a uuid := gen_random_uuid(); t_a2 uuid := gen_random_uuid(); t_b uuid := gen_random_uuid();
        u_sr uuid := gen_random_uuid(); t_sr uuid := gen_random_uuid(); u_s1 uuid := gen_random_uuid(); t_s1 uuid := gen_random_uuid();
        s_a uuid; s_a2 uuid; s_b uuid; s_ra uuid; s_sr uuid; s_s1 uuid;
begin
  select count(*) into n0 from public.redes;
  select id into c1 from public.cargos where nivel=1 order by id limit 1;
  select id into c2 from public.cargos where nivel=2 order by id limit 1;
  select id into c3 from public.cargos where nivel=3 order by id limit 1;
  select id into c5 from public.cargos where nivel=5 order by id limit 1;
  select id into c6 from public.cargos where nivel=6 order by id limit 1;
  if c1 is null or c2 is null or c3 is null or c5 is null or c6 is null then raise exception 'teste: faltam cargos nível 1/2/3/5/6'; end if;
  select array_agg(n) into nums from (select n from generate_series(1,1000) n where not exists (select 1 from public.lojas where numero_loja = n) order by n desc limit 3) s;
  if coalesce(array_length(nums,1),0) < 3 then raise exception 'teste: sem 3 números de loja livres'; end if;
  if (select is_nullable from information_schema.columns where table_schema='public' and table_name='solicitacoes_lgpd' and column_name='usuario_id') <> 'NO' then
    raise exception 'teste: solicitacoes_lgpd.usuario_id virou anulável — policies/RPC precisam tratar'; end if;
  begin
    -- (A) com UMA rede: Regional sem loja continua vendo tudo (comportamento idêntico ao de antes)
    if n0 = 1 then
      insert into auth.users(id,aud,role,email) values (u_s1,'authenticated','authenticated','s1@gate2.invalid'),(t_s1,'authenticated','authenticated','ts1@gate2.invalid');
      update public.usuarios set nome='Reg SemLoja1',cargo_id=c2,loja_id=null,ativo=true where id=u_s1;
      update public.usuarios set nome='Func SemLoja1',cargo_id=c6,loja_id=null,ativo=true where id=t_s1;
      insert into public.solicitacoes_lgpd(usuario_id,tipo,detalhe) values (t_s1,'acesso','pedido de teste uma rede') returning id into s_s1;
      insert into public.ia_acoes(usuario_id,usuario_nome,loja_id,tipo) values (t_s1,'Func SemLoja1',null,'teste');
      insert into public.login_auditoria(usuario_id,loja_id) values (t_s1,null);
      perform set_config('request.jwt.claims', json_build_object('sub',u_s1,'role','authenticated')::text, true);
      set local role authenticated;
      if not exists (select 1 from public.listar_solicitacoes_lgpd() where nome='Func SemLoja1') or not exists (select 1 from public.solicitacoes_lgpd where id=s_s1)
         or not exists (select 1 from public.ia_acoes where usuario_id=t_s1) or not exists (select 1 from public.login_auditoria where usuario_id=t_s1) then
        raise exception 'REPROVADO: com UMA rede a Regional deixou de ver conta sem loja (comportamento mudou)'; end if;
      perform public.responder_solicitacao_lgpd(s_s1,'em_analise',null);
      reset role; perform set_config('request.jwt.claims','',true);
      delete from public.usuarios where id in (u_s1,t_s1);
    end if;

    insert into public.redes(nome,slug) values ('Teste A','gate2-a') returning id into r_a;
    insert into public.redes(nome,slug) values ('Teste B','gate2-b') returning id into r_b;
    insert into public.lojas(numero_loja,rede_id,ativo) values (nums[1],r_a,true) returning id into l_a;
    insert into public.lojas(numero_loja,rede_id,ativo) values (nums[2],r_b,true) returning id into l_b;
    insert into public.lojas(numero_loja,rede_id,ativo) values (nums[3],r_a,true) returning id into l_a2;
    insert into auth.users(id,aud,role,email) values (u_a,'authenticated','authenticated','a@gate2.invalid'),(u_b,'authenticated','authenticated','b@gate2.invalid'),
      (u_g,'authenticated','authenticated','g@gate2.invalid'),(u_d,'authenticated','authenticated','d@gate2.invalid'),(u_e,'authenticated','authenticated','e@gate2.invalid'),
      (t_a,'authenticated','authenticated','ta@gate2.invalid'),(t_a2,'authenticated','authenticated','ta2@gate2.invalid'),(t_b,'authenticated','authenticated','tb@gate2.invalid'),
      (u_sr,'authenticated','authenticated','sr@gate2.invalid'),(t_sr,'authenticated','authenticated','tsr@gate2.invalid');
    update public.usuarios set nome='Reg A',cargo_id=c2,loja_id=l_a,ativo=true where id=u_a;
    update public.usuarios set nome='Reg B',cargo_id=c2,loja_id=l_b,ativo=true where id=u_b;
    update public.usuarios set nome='Ger A',cargo_id=c3,loja_id=l_a,ativo=true where id=u_g;
    update public.usuarios set nome='Dev T',cargo_id=c1,loja_id=l_a,ativo=true where id=u_d;
    update public.usuarios set nome='Enc A',cargo_id=c5,loja_id=l_a,ativo=true where id=u_e;
    update public.usuarios set nome='Func A',cargo_id=c6,loja_id=l_a,ativo=true where id=t_a;
    update public.usuarios set nome='Func A2',cargo_id=c6,loja_id=l_a2,ativo=true where id=t_a2;
    update public.usuarios set nome='Func B',cargo_id=c6,loja_id=l_b,ativo=true where id=t_b;
    update public.usuarios set nome='Reg SemRede',cargo_id=c2,loja_id=null,rede_id=null,ativo=true where id=u_sr;
    update public.usuarios set nome='Func SemRede',cargo_id=c6,loja_id=null,rede_id=null,ativo=true where id=t_sr;
    if (select rede_id from public.usuarios where id=u_sr) is not null or (select rede_id from public.usuarios where id=t_sr) is not null then
      raise exception 'teste: não consegui deixar as contas de teste sem rede'; end if;
    insert into public.solicitacoes_lgpd(usuario_id,tipo,detalhe) values (t_a,'acesso','pedido de teste A') returning id into s_a;
    insert into public.solicitacoes_lgpd(usuario_id,tipo,detalhe) values (t_a2,'acesso','pedido de teste A2') returning id into s_a2;
    insert into public.solicitacoes_lgpd(usuario_id,tipo,detalhe) values (t_b,'acesso','pedido de teste B') returning id into s_b;
    insert into public.solicitacoes_lgpd(usuario_id,tipo,detalhe) values (u_a,'acesso','pedido do proprio regional A') returning id into s_ra;
    insert into public.solicitacoes_lgpd(usuario_id,tipo,detalhe) values (t_sr,'acesso','pedido de teste sem rede') returning id into s_sr;
    insert into public.lgpd_eventos(solicitacao_id,acao,por) values (s_a,'criou',t_a),(s_b,'criou',t_b);
    insert into public.ia_acoes(usuario_id,usuario_nome,loja_id,tipo) values (t_a,'Func A',l_a,'teste'),(t_a2,'Func A2',null,'teste'),(t_b,'Func B',l_b,'teste'),(t_sr,'Func SemRede',null,'teste');
    insert into public.login_auditoria(usuario_id,loja_id) values (t_a,l_a),(t_a2,null),(t_b,l_b),(t_sr,null);
    insert into public.designacoes_ronda(loja_id,setor,usuario_designado) values (l_a,'T','x'),(l_a2,'T','x'),(l_b,'T','x');
    insert into public.resumo_lojas_rede(loja_numero,loja_nome) values (nums[1]::text,'A'),(nums[2]::text,'B'),(nums[3]::text,'A2');
    if has_function_privilege('anon','public._rede_ok_usuario(uuid)','execute') or has_function_privilege('anon','public._loja_na_rede(bigint)','execute')
       or has_function_privilege('anon','public._loja_numero_na_rede(text)','execute') then raise exception 'REPROVADO: auxiliar executável por anon'; end if;
    if not has_function_privilege('authenticated','public._rede_ok_usuario(uuid)','execute') or not has_function_privilege('authenticated','public._loja_na_rede(bigint)','execute')
       or not has_function_privilege('authenticated','public._loja_numero_na_rede(text)','execute') then raise exception 'REPROVADO: auxiliar não executável por authenticated (policies quebrariam)'; end if;

    -- (B) Regional A: vê a própria rede (inclusive 2ª loja e conta sem loja), nada da rede B nem de conta sem rede
    perform set_config('request.jwt.claims', json_build_object('sub',u_a,'role','authenticated')::text, true);
    set local role authenticated;
    if not exists (select 1 from public.solicitacoes_lgpd where id=s_a) or not exists (select 1 from public.solicitacoes_lgpd where id=s_a2)
       or exists (select 1 from public.solicitacoes_lgpd where id in (s_b,s_sr)) then raise exception 'REPROVADO: policy de solicitações (Regional A)'; end if;
    if not exists (select 1 from public.listar_solicitacoes_lgpd() where nome='Func A') or not exists (select 1 from public.listar_solicitacoes_lgpd() where nome='Func A2')
       or exists (select 1 from public.listar_solicitacoes_lgpd() where nome in ('Func B','Func SemRede')) then raise exception 'REPROVADO: listar LGPD (Regional A)'; end if;
    if not exists (select 1 from public.lgpd_eventos where solicitacao_id=s_a) or exists (select 1 from public.lgpd_eventos where solicitacao_id=s_b) then raise exception 'REPROVADO: lgpd_eventos (Regional A)'; end if;
    if not exists (select 1 from public.ia_acoes where usuario_id=t_a) or not exists (select 1 from public.ia_acoes where usuario_id=t_a2)
       or exists (select 1 from public.ia_acoes where usuario_id in (t_b,t_sr)) then raise exception 'REPROVADO: ia_acoes (Regional A)'; end if;
    if not exists (select 1 from public.login_auditoria where usuario_id=t_a) or not exists (select 1 from public.login_auditoria where usuario_id=t_a2)
       or exists (select 1 from public.login_auditoria where usuario_id in (t_b,t_sr)) then raise exception 'REPROVADO: login_auditoria (Regional A)'; end if;
    if not exists (select 1 from public.designacoes_ronda where loja_id=l_a) or not exists (select 1 from public.designacoes_ronda where loja_id=l_a2)
       or exists (select 1 from public.designacoes_ronda where loja_id=l_b) then raise exception 'REPROVADO: designações (Regional A)'; end if;
    if not exists (select 1 from public.resumo_lojas_rede where loja_numero=nums[1]::text) or exists (select 1 from public.resumo_lojas_rede where loja_numero=nums[2]::text) then
      raise exception 'REPROVADO: resumo (Regional A)'; end if;
    falhou := false;
    begin perform public.responder_solicitacao_lgpd(s_b,'respondida','resposta indevida de teste'); exception when others then
      if sqlerrm <> 'pedido_nao_encontrado' then raise exception 'teste: responder alheio falhou por outro motivo: %', sqlerrm; end if; falhou := true; end;
    if not falhou then raise exception 'REPROVADO: Regional A respondeu pedido da rede B'; end if;
    falhou := false;
    begin perform public.responder_solicitacao_lgpd(s_sr,'em_analise',null); exception when others then
      if sqlerrm <> 'pedido_nao_encontrado' then raise exception 'teste: responder sem-rede falhou por outro motivo: %', sqlerrm; end if; falhou := true; end;
    if not falhou then raise exception 'REPROVADO: Regional A mexeu em pedido de conta sem rede'; end if;
    falhou := false;
    begin perform public.responder_solicitacao_lgpd(s_ra,'respondida','autoresposta indevida de teste'); exception when others then
      if sqlerrm <> 'nao_responde_o_proprio' then raise exception 'teste: autoresposta falhou por outro motivo: %', sqlerrm; end if; falhou := true; end;
    if not falhou then raise exception 'REPROVADO: Regional respondeu o próprio pedido'; end if;
    if not exists (select 1 from public.listar_solicitacoes_lgpd() where id=s_ra and eh_meu) then raise exception 'REPROVADO: Regional A não vê o próprio pedido'; end if;
    if not exists (select 1 from jsonb_array_elements(public.painel_rede(30)->'lojas') e where (e->>'numero_loja')::int = nums[1]) then
      raise exception 'REPROVADO: painel_rede da Regional A não traz a própria loja'; end if;
    if not exists (select 1 from jsonb_array_elements(public.painel_rede(30)->'lojas') e where (e->>'numero_loja')::int = nums[3]) then
      raise exception 'REPROVADO: painel_rede da Regional A não traz a 2ª loja da própria rede'; end if;
    if exists (select 1 from jsonb_array_elements(public.painel_rede(30)->'lojas') e where (e->>'numero_loja')::int = nums[2]) then
      raise exception 'REPROVADO: painel_rede da Regional A trouxe loja da rede B'; end if;
    reset role; perform set_config('request.jwt.claims','',true);

    -- (C) Regional B (simétrico), ANTES de qualquer resposta válida
    perform set_config('request.jwt.claims', json_build_object('sub',u_b,'role','authenticated')::text, true);
    set local role authenticated;
    if not exists (select 1 from public.solicitacoes_lgpd where id=s_b) or exists (select 1 from public.solicitacoes_lgpd where id in (s_a,s_a2,s_sr)) then raise exception 'REPROVADO: policy de solicitações (Regional B)'; end if;
    if not exists (select 1 from public.listar_solicitacoes_lgpd() where nome='Func B') or exists (select 1 from public.listar_solicitacoes_lgpd() where nome in ('Func A','Func A2')) then
      raise exception 'REPROVADO: listar LGPD (Regional B)'; end if;
    if exists (select 1 from public.ia_acoes where usuario_id in (t_a,t_a2)) or exists (select 1 from public.login_auditoria where usuario_id in (t_a,t_a2))
       or exists (select 1 from public.designacoes_ronda where loja_id in (l_a,l_a2)) or exists (select 1 from public.resumo_lojas_rede where loja_numero in (nums[1]::text,nums[3]::text)) then
      raise exception 'REPROVADO: Regional B viu dado da rede A'; end if;
    if not exists (select 1 from public.ia_acoes where usuario_id=t_b) or not exists (select 1 from public.resumo_lojas_rede where loja_numero=nums[2]::text) then
      raise exception 'REPROVADO: Regional B não vê o próprio'; end if;
    falhou := false;
    begin perform public.responder_solicitacao_lgpd(s_a2,'em_analise',null); exception when others then
      if sqlerrm <> 'pedido_nao_encontrado' then raise exception 'teste: B->A falhou por outro motivo: %', sqlerrm; end if; falhou := true; end;
    if not falhou then raise exception 'REPROVADO: Regional B mexeu em pedido da rede A'; end if;
    if exists (select 1 from jsonb_array_elements(public.painel_rede(30)->'lojas') e where (e->>'numero_loja')::int in (nums[1],nums[3])) or
       not exists (select 1 from jsonb_array_elements(public.painel_rede(30)->'lojas') e where (e->>'numero_loja')::int = nums[2]) then
      raise exception 'REPROVADO: painel_rede da Regional B'; end if;
    reset role; perform set_config('request.jwt.claims','',true);

    -- (D) Regional A responde pedido da própria rede (controle positivo) e nada de B mudou
    perform set_config('request.jwt.claims', json_build_object('sub',u_a,'role','authenticated')::text, true);
    set local role authenticated;
    perform public.responder_solicitacao_lgpd(s_a,'respondida','resposta válida de teste');
    reset role; perform set_config('request.jwt.claims','',true);
    if (select status from public.solicitacoes_lgpd where id=s_a) <> 'respondida' then raise exception 'teste: controle positivo não gravou'; end if;
    if (select status from public.solicitacoes_lgpd where id=s_b) <> 'aberta' or (select status from public.solicitacoes_lgpd where id=s_a2) <> 'aberta' then raise exception 'REPROVADO: pedido alheio foi alterado'; end if;

    -- (E) Regional SEM rede (2+ redes): falha fechada
    perform set_config('request.jwt.claims', json_build_object('sub',u_sr,'role','authenticated')::text, true);
    set local role authenticated;
    if public.rede_do_usuario() is not null then raise exception 'teste: premissa — Regional sem rede deveria ter rede nula'; end if;
    if exists (select 1 from public.listar_solicitacoes_lgpd() where nome in ('Func A','Func A2','Func B','Func SemRede'))
       or exists (select 1 from public.ia_acoes where usuario_id in (t_a,t_a2,t_b,t_sr)) or exists (select 1 from public.login_auditoria where usuario_id in (t_a,t_a2,t_b,t_sr))
       or exists (select 1 from public.resumo_lojas_rede where loja_numero in (nums[1]::text,nums[2]::text,nums[3]::text))
       or exists (select 1 from public.designacoes_ronda where loja_id in (l_a,l_a2,l_b)) then raise exception 'REPROVADO: Regional SEM rede viu dado de alguma rede'; end if;
    reset role; perform set_config('request.jwt.claims','',true);

    -- (F) Gerente geral A (nível 3)
    perform set_config('request.jwt.claims', json_build_object('sub',u_g,'role','authenticated')::text, true);
    set local role authenticated;
    if not exists (select 1 from public.resumo_lojas_rede where loja_numero=nums[1]::text) or not exists (select 1 from public.resumo_lojas_rede where loja_numero=nums[3]::text) then
      raise exception 'REPROVADO: nível 3 não vê o resumo da própria rede (_loja_numero_na_rede quebrada)'; end if;
    if exists (select 1 from public.resumo_lojas_rede where loja_numero=nums[2]::text) then raise exception 'REPROVADO: nível 3 viu resumo de outra rede'; end if;
    if exists (select 1 from public.ia_acoes where usuario_id in (t_a,t_a2,t_b)) then raise exception 'REPROVADO: nível 3 viu ia_acoes'; end if;
    if not exists (select 1 from public.login_auditoria where usuario_id=t_a) or exists (select 1 from public.login_auditoria where usuario_id in (t_b,t_a2)) then
      raise exception 'REPROVADO: login_auditoria do nível 3 (só a própria loja)'; end if;
    falhou := false; begin perform public.listar_solicitacoes_lgpd(); exception when others then falhou := (sqlstate='42501'); end;
    if not falhou then raise exception 'REPROVADO: nível 3 listou pedidos LGPD'; end if;
    reset role; perform set_config('request.jwt.claims','',true);

    -- (G) Encarregado (nível 5) e titular (nível 6)
    perform set_config('request.jwt.claims', json_build_object('sub',u_e,'role','authenticated')::text, true);
    set local role authenticated;
    if exists (select 1 from public.ia_acoes where usuario_id in (t_a,t_a2)) or exists (select 1 from public.login_auditoria where usuario_id in (t_a,t_a2)) then raise exception 'REPROVADO: nível 5 viu ia/login alheios'; end if;
    if not exists (select 1 from public.resumo_lojas_rede where loja_numero=nums[1]::text) or exists (select 1 from public.resumo_lojas_rede where loja_numero in (nums[2]::text,nums[3]::text)) then
      raise exception 'REPROVADO: nível 5 deve ver o resumo só da própria loja'; end if;
    falhou := false; begin perform public.listar_solicitacoes_lgpd(); exception when others then falhou := (sqlstate='42501'); end;
    if not falhou then raise exception 'REPROVADO: nível 5 listou pedidos LGPD'; end if;
    reset role; perform set_config('request.jwt.claims','',true);
    perform set_config('request.jwt.claims', json_build_object('sub',t_a,'role','authenticated')::text, true);
    set local role authenticated;
    if not exists (select 1 from public.solicitacoes_lgpd where id=s_a) or exists (select 1 from public.solicitacoes_lgpd where id in (s_a2,s_b)) then raise exception 'REPROVADO: titular não vê só o próprio pedido'; end if;
    if exists (select 1 from public.lgpd_eventos where solicitacao_id in (s_a,s_b)) then raise exception 'REPROVADO: nível 6 viu eventos'; end if;
    if not exists (select 1 from public.ia_acoes where usuario_id=t_a) or exists (select 1 from public.ia_acoes where usuario_id in (t_b,t_a2)) then raise exception 'REPROVADO: ia_acoes do titular'; end if;
    reset role; perform set_config('request.jwt.claims','',true);

    -- (H) Dono (nível 1): vê todas as redes, inclusive conta sem rede, e responde em qualquer rede
    perform set_config('request.jwt.claims', json_build_object('sub',u_d,'role','authenticated')::text, true);
    set local role authenticated;
    if not exists (select 1 from public.listar_solicitacoes_lgpd() where nome='Func A') or not exists (select 1 from public.listar_solicitacoes_lgpd() where nome='Func B')
       or not exists (select 1 from public.listar_solicitacoes_lgpd() where nome='Func SemRede') then raise exception 'REPROVADO: dono não vê todas as redes no LGPD'; end if;
    if (select count(*) from public.ia_acoes where usuario_id in (t_a,t_a2,t_b,t_sr)) <> 4 or (select count(*) from public.login_auditoria where usuario_id in (t_a,t_a2,t_b,t_sr)) <> 4 then
      raise exception 'REPROVADO: dono não vê ia_acoes/login de todas as redes'; end if;
    if (select count(*) from public.resumo_lojas_rede where loja_numero in (nums[1]::text,nums[2]::text,nums[3]::text)) <> 3
       or (select count(*) from public.designacoes_ronda where loja_id in (l_a,l_a2,l_b)) <> 3 then raise exception 'REPROVADO: dono não vê resumo/designações de todas as redes'; end if;
    if (select count(*) from jsonb_array_elements(public.painel_rede(30)->'lojas') e where (e->>'numero_loja')::int in (nums[1],nums[2],nums[3])) <> 3 then
      raise exception 'REPROVADO: painel_rede do dono não traz todas as redes'; end if;
    perform public.responder_solicitacao_lgpd(s_b,'respondida','resposta do dono em outra rede');
    reset role; perform set_config('request.jwt.claims','',true);
    if (select status from public.solicitacoes_lgpd where id=s_b) <> 'respondida' then raise exception 'teste: dono não respondeu pedido de outra rede'; end if;

    -- (I) MUTAÇÃO: com os originais restaurados o vazamento APARECE (prova que o teste acima detectaria a falta do patch)
    for o in select tipo, nome, defn from public._multirede_defs_orig
             where (tipo='policy' and nome in ('public.solicitacoes_lgpd.solicitacoes_lgpd_select_resp','public.lgpd_eventos.lgpd_eventos_sel','public.ia_acoes.ia_acoes_ver',
                                                 'public.login_auditoria.login_aud_sel','public.resumo_lojas_rede.resumo_sel','public.designacoes_ronda.designacoes_antigas_ver'))
                or (tipo='funcao' and nome ~ '^(listar_solicitacoes_lgpd|responder_solicitacao_lgpd|_rl_painel_rede)\(')
             order by tipo loop
      execute o.defn;
    end loop;
    perform set_config('request.jwt.claims', json_build_object('sub',u_a,'role','authenticated')::text, true);
    set local role authenticated;
    if not exists (select 1 from public.solicitacoes_lgpd where id=s_b) then raise exception 'MUTAÇÃO: o teste não detectaria solicitacoes_lgpd_select_resp original'; end if;
    if not exists (select 1 from public.lgpd_eventos where solicitacao_id=s_b) then raise exception 'MUTAÇÃO: lgpd_eventos_sel'; end if;
    if not exists (select 1 from public.ia_acoes where usuario_id=t_b) then raise exception 'MUTAÇÃO: ia_acoes_ver'; end if;
    if not exists (select 1 from public.login_auditoria where usuario_id=t_b) then raise exception 'MUTAÇÃO: login_aud_sel'; end if;
    if not exists (select 1 from public.resumo_lojas_rede where loja_numero=nums[2]::text) then raise exception 'MUTAÇÃO: resumo_sel'; end if;
    if not exists (select 1 from public.designacoes_ronda where loja_id=l_b) then raise exception 'MUTAÇÃO: designacoes_antigas_ver'; end if;
    if not exists (select 1 from public.listar_solicitacoes_lgpd() where nome='Func B') then raise exception 'MUTAÇÃO: listar_solicitacoes_lgpd'; end if;
    if not exists (select 1 from jsonb_array_elements(public.painel_rede(30)->'lojas') e where (e->>'numero_loja')::int = nums[2]) then raise exception 'MUTAÇÃO: _rl_painel_rede'; end if;
    reset role; perform set_config('request.jwt.claims','',true);
    raise exception 'GATE2_TESTE_OK';
  exception when others then
    if sqlerrm <> 'GATE2_TESTE_OK' then raise; end if;
  end;
  reset role; perform set_config('request.jwt.claims','',true);
  if (select count(*) from public.redes) <> n0 then raise exception 'teste: sobrou rede de teste'; end if;
  if exists (select 1 from auth.users where email like '%@gate2.invalid') or exists (select 1 from public.usuarios where nome in ('Reg A','Reg B','Ger A','Dev T','Enc A','Func A','Func A2','Func B','Reg SemRede','Func SemRede','Reg SemLoja1','Func SemLoja1')) then
    raise exception 'teste: sobrou usuário de teste'; end if;
  if exists (select 1 from public.solicitacoes_lgpd where detalhe like 'pedido de teste%' or detalhe like 'pedido do proprio regional A') or exists (select 1 from public.designacoes_ronda where setor='T' and usuario_designado='x')
     or exists (select 1 from public.ia_acoes where tipo='teste' and usuario_nome like 'Func %') or exists (select 1 from public.resumo_lojas_rede where loja_nome in ('A','B','A2')) then
    raise exception 'teste: sobrou dado de teste'; end if;
end $t$;

commit;
