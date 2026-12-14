-- TESTE DE VAZAMENTO ENTRE REDES (rode DEPOIS de supabase-multirede-fase1.sql, no mesmo ensaio ou no staging).
-- Parte 1: com UMA rede só, a Regional SEM loja continua com acesso (comportamento de hoje).
-- Parte 2: cria 2 redes de teste, uma loja e uma Regional em cada, e prova que A não vê/escreve em B (com controles positivos).
-- Termina SEMPRE com erro 'TESTE_VAZAMENTO_OK_DESFEITO' (nada fica gravado). Qualquer outro erro = REPROVADO.
do $teste$
declare
  r_a bigint; r_b bigint; l_a bigint; l_b bigint; l_cond bigint; r_cond bigint; c2 int; c4 int;
  u_a uuid := gen_random_uuid(); u_b uuid := gen_random_uuid(); u_dev uuid := gen_random_uuid();
  u_sem uuid := gen_random_uuid(); u_n4 uuid := gen_random_uuid();
  c1 int; v int; v2 int; n_sem_loja int;
begin
  select id into c2 from public.cargos where nivel = 2 order by id limit 1;
  select id into c1 from public.cargos where nivel = 1 order by id limit 1;
  select id into c4 from public.cargos where nivel = 4 order by id limit 1;
  if c2 is null or c1 is null then raise exception 'REPROVADO: faltam cargos nível 1/2'; end if;
  select count(*) into v from public.redes;
  if v <> 1 then raise exception 'REPROVADO: precondição — o teste começa com exatamente 1 rede (há %)', v; end if;
  select id into r_cond from public.redes;
  select id into l_cond from public.lojas order by id limit 1;
  if l_cond is null then raise exception 'REPROVADO: precondição — não há loja'; end if;

  ---------------------------------------------------------------- PARTE 1: uma rede só
  insert into auth.users(id, aud, role, email) values (u_sem,'authenticated','authenticated','sem@teste.invalid');
  update public.usuarios set nome='Regional sem loja', cargo_id=c2, loja_id=null, ativo=true where id=u_sem;
  get diagnostics v = row_count; if v <> 1 then raise exception 'REPROVADO: setup — usuário sem loja não existe'; end if;
  select count(*) into n_sem_loja from public.avisos where loja_id is null;
  perform set_config('request.jwt.claims', json_build_object('sub',u_sem,'role','authenticated')::text, true);
  set local role authenticated;
  if public.rede_do_usuario() is distinct from r_cond then raise exception 'REPROVADO: Regional sem loja não herda a única rede'; end if;
  if public.loja_ok(l_cond) is not true then raise exception 'REPROVADO: Regional sem loja não vê a loja (1 rede)'; end if;
  if public.loja_ok(null::bigint) is not true then raise exception 'REPROVADO: Regional não vê linhas sem loja (1 rede)'; end if;
  select count(*) into v from public.avisos where loja_id is null;
  if v <> n_sem_loja then raise exception 'REPROVADO: Regional vê % de % avisos sem loja', v, n_sem_loja; end if;
  reset role; perform set_config('request.jwt.claims','',true);

  ---------------------------------------------------------------- PARTE 2: duas redes
  insert into public.redes(nome, slug) values ('Rede Teste A','teste-a') returning id into r_a;
  insert into public.redes(nome, slug) values ('Rede Teste B','teste-b') returning id into r_b;
  insert into public.lojas(numero_loja, rede_id, ativo) values (991, r_a, true) returning id into l_a;
  insert into public.lojas(numero_loja, rede_id, ativo) values (992, r_b, true) returning id into l_b;
  insert into auth.users(id, aud, role, email) values (u_a,'authenticated','authenticated','a@teste.invalid'),(u_b,'authenticated','authenticated','b@teste.invalid'),(u_dev,'authenticated','authenticated','d@teste.invalid');
  -- handle_new_user() já criou as linhas em usuarios (inativas, sem loja): completar (e CONFERIR que o update pegou)
  update public.usuarios set nome='Regional A', cargo_id=c2, loja_id=l_a, ativo=true where id=u_a;
  get diagnostics v = row_count; if v <> 1 then raise exception 'REPROVADO: setup — Regional A não existe em usuarios'; end if;
  update public.usuarios set nome='Regional B', cargo_id=c2, loja_id=l_b, ativo=true where id=u_b;
  get diagnostics v = row_count; if v <> 1 then raise exception 'REPROVADO: setup — Regional B não existe em usuarios'; end if;
  update public.usuarios set nome='Dev', cargo_id=c1, loja_id=l_a, ativo=true where id=u_dev;
  get diagnostics v = row_count; if v <> 1 then raise exception 'REPROVADO: setup — Dev não existe em usuarios'; end if;
  if (select rede_id from public.usuarios where id=u_a) is distinct from r_a or (select rede_id from public.usuarios where id=u_b) is distinct from r_b then
    raise exception 'REPROVADO: a trigger não copiou a rede da loja para o usuário'; end if;
  if c4 is not null then
    insert into auth.users(id, aud, role, email) values (u_n4,'authenticated','authenticated','n4@teste.invalid');
    update public.usuarios set nome='Nivel 4', cargo_id=c4, loja_id=l_a, ativo=true where id=u_n4;
  end if;

  -- sem loja e com 2+ redes: fechado (não herda rede nenhuma)
  perform set_config('request.jwt.claims', json_build_object('sub',u_sem,'role','authenticated')::text, true);
  set local role authenticated;
  if public.rede_do_usuario() is not null then raise exception 'REPROVADO: Regional sem loja herdou rede com 2+ redes'; end if;
  if public.loja_ok(l_a) is true or public.loja_ok(l_b) is true or public.loja_ok(null::bigint) is true then
    raise exception 'REPROVADO: Regional sem loja passa em loja_ok com 2+ redes'; end if;
  reset role; perform set_config('request.jwt.claims','',true);

  -- Regional A
  perform set_config('request.jwt.claims', json_build_object('sub',u_a,'role','authenticated')::text, true);
  set local role authenticated;
  if public.loja_ok(l_a) is not true then raise exception 'REPROVADO: Regional A não vê a própria loja'; end if;
  if public.loja_ok(l_b) is true then raise exception 'REPROVADO: Regional A passa em loja_ok da rede B'; end if;
  select count(*) into v from public.lojas where id = l_b; if v > 0 then raise exception 'REPROVADO: Regional A lê loja da rede B'; end if;
  select count(*) into v from public.usuarios where id = u_b; if v > 0 then raise exception 'REPROVADO: Regional A lê usuário da rede B'; end if;
  select count(*) into v from public.redes where id = r_b; if v > 0 then raise exception 'REPROVADO: Regional A lê a rede B'; end if;
  -- controles positivos (provam que o teste não passa só porque tudo foi negado)
  select count(*) into v from public.lojas where id = l_a; if v <> 1 then raise exception 'REPROVADO: Regional A não lê a própria loja'; end if;
  select count(*) into v from public.usuarios where id = u_a; if v <> 1 then raise exception 'REPROVADO: Regional A não lê o próprio usuário'; end if;
  select count(*) into v from public.redes where id = r_a; if v <> 1 then raise exception 'REPROVADO: Regional A não lê a própria rede'; end if;
  insert into public.lojas(numero_loja, ativo) values (994, true);  -- sem rede informada: cai na rede da Regional A
  select count(*) into v from public.lojas where numero_loja = 994 and rede_id = r_a; if v <> 1 then raise exception 'REPROVADO: Regional A não criou loja na própria rede'; end if;
  if public.loja_numero_ok('991') is not true then raise exception 'REPROVADO: Regional A não passa em loja_numero_ok da própria rede'; end if;
  if public.loja_numero_ok('992') is true then raise exception 'REPROVADO: Regional A passa em loja_numero_ok da rede B'; end if;
  update public.lojas set ativo = ativo where id = l_a;
  get diagnostics v = row_count; if v <> 1 then raise exception 'REPROVADO: controle — Regional A não consegue atualizar a própria loja (row_count=%)', v; end if;
  -- negativos: só vale se o erro for a RLS/permissão da regra (outro erro = o teste não testou a regra)
  begin
    insert into public.lojas(numero_loja, rede_id, ativo) values (993, r_b, true);
    raise exception 'REPROVADO: Regional A criou loja na rede B';
  exception when others then
    if sqlerrm like 'REPROVADO%' then raise; end if;
    if sqlerrm not like 'sem_permissao%' and sqlerrm not like 'new row violates row-level security%' then
      raise exception 'REPROVADO: insert em loja alheia falhou por outro motivo: % %', sqlstate, sqlerrm; end if;
  end;
  update public.lojas set ativo = ativo where id = l_b;
  get diagnostics v = row_count; if v <> 0 then raise exception 'REPROVADO: Regional A atualizou loja da rede B (%)', v; end if;
  begin
    update public.lojas set rede_id = r_b where id = l_a;
    get diagnostics v = row_count;
    if v > 0 then raise exception 'REPROVADO: Regional A moveu a própria loja para a rede B'; end if;
  exception when others then
    if sqlerrm like 'REPROVADO%' then raise; end if;
    if sqlerrm not like 'sem_permissao%' and sqlerrm not like 'new row violates row-level security%' and sqlerrm not like 'loja_com_usuarios%' then
      raise exception 'REPROVADO: mover loja falhou por outro motivo: % %', sqlstate, sqlerrm; end if;
  end;
  reset role; perform set_config('request.jwt.claims','',true);
  if (select rede_id from public.lojas where id = l_a) is distinct from r_a then raise exception 'REPROVADO: a rede da loja A mudou'; end if;
  -- usuarios não tem escrita direta para o app (a rede só muda pela loja, via RPC): prova por permissão, não por tentativa
  if has_table_privilege('authenticated','public.usuarios','update') or has_table_privilege('authenticated','public.usuarios','insert') then
    raise exception 'REPROVADO: authenticated escreve direto em usuarios (rede_id poderia ser trocado)'; end if;

  -- nível 4 (se existir o cargo): só a própria loja
  if c4 is not null then
    perform set_config('request.jwt.claims', json_build_object('sub',u_n4,'role','authenticated')::text, true);
    set local role authenticated;
    if public.loja_numero_ok('991') is not true then raise exception 'REPROVADO: nível 4 não passa em loja_numero_ok da própria loja'; end if;
    if public.loja_numero_ok('992') is true then raise exception 'REPROVADO: nível 4 passa em loja_numero_ok de outra loja'; end if;
    if public.loja_ok(l_b) is true then raise exception 'REPROVADO: nível 4 passa em loja_ok da rede B'; end if;
    reset role; perform set_config('request.jwt.claims','',true);
  end if;

  -- Regional B (simétrico, com controles positivos)
  perform set_config('request.jwt.claims', json_build_object('sub',u_b,'role','authenticated')::text, true);
  set local role authenticated;
  if public.loja_ok(l_b) is not true then raise exception 'REPROVADO: Regional B não vê a própria loja'; end if;
  select count(*) into v from public.lojas where id = l_b; if v <> 1 then raise exception 'REPROVADO: Regional B não lê a própria loja'; end if;
  select count(*) into v from public.redes where id = r_b; if v <> 1 then raise exception 'REPROVADO: Regional B não lê a própria rede'; end if;
  update public.lojas set ativo = ativo where id = l_b;
  get diagnostics v = row_count; if v <> 1 then raise exception 'REPROVADO: controle — Regional B não atualiza a própria loja'; end if;
  if public.loja_ok(l_a) is true then raise exception 'REPROVADO: Regional B passa em loja_ok da rede A'; end if;
  select count(*) into v from public.lojas where id = l_a; if v > 0 then raise exception 'REPROVADO: Regional B lê loja da rede A'; end if;
  select count(*) into v from public.usuarios where id = u_a; if v > 0 then raise exception 'REPROVADO: Regional B lê usuário da rede A'; end if;
  select count(*) into v from public.redes where id = r_a; if v > 0 then raise exception 'REPROVADO: Regional B lê a rede A'; end if;
  update public.lojas set ativo = ativo where id = l_a;
  get diagnostics v = row_count; if v <> 0 then raise exception 'REPROVADO: Regional B atualizou loja da rede A (%)', v; end if;
  reset role; perform set_config('request.jwt.claims','',true);

  -- Nível 1 enxerga e acessa as duas
  perform set_config('request.jwt.claims', json_build_object('sub',u_dev,'role','authenticated')::text, true);
  set local role authenticated;
  if public.loja_ok(l_a) is not true or public.loja_ok(l_b) is not true then raise exception 'REPROVADO: nível 1 deveria ver as duas redes'; end if;
  select count(*) into v from public.lojas where id in (l_a, l_b); if v <> 2 then raise exception 'REPROVADO: nível 1 lê % de 2 lojas de teste', v; end if;
  select count(*) into v from public.redes where id in (r_a, r_b); if v <> 2 then raise exception 'REPROVADO: nível 1 lê % de 2 redes de teste', v; end if;
  select count(*) into v from public.usuarios where id in (u_a, u_b); if v <> 2 then raise exception 'REPROVADO: nível 1 lê % de 2 usuários de teste', v; end if;
  insert into public.lojas(numero_loja, rede_id, ativo) values (995, r_b, true);  -- nível 1 cria em qualquer rede
  reset role; perform set_config('request.jwt.claims','',true);

  raise exception 'TESTE_VAZAMENTO_OK_DESFEITO';
end $teste$;
