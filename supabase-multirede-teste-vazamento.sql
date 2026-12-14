-- TESTE DE VAZAMENTO ENTRE REDES (rode DEPOIS de supabase-multirede-fase1.sql, no mesmo ensaio ou no staging).
-- Cria uma 2ª rede de teste, uma loja e um usuário nível 2 (Regional) em cada rede, tenta ler a rede alheia
-- e termina SEMPRE com erro 'TESTE_VAZAMENTO_OK_DESFEITO' (nada fica gravado). Qualquer outro erro = REPROVADO.
do $teste$
declare
  r_a bigint; r_b bigint; l_a bigint; l_b bigint; c2 int;
  u_a uuid := gen_random_uuid(); u_b uuid := gen_random_uuid(); u_dev uuid := gen_random_uuid();
  c1 int; v int;
begin
  select id into c2 from public.cargos where nivel = 2 order by id limit 1;
  select id into c1 from public.cargos where nivel = 1 order by id limit 1;
  if c2 is null or c1 is null then raise exception 'REPROVADO: faltam cargos nível 1/2'; end if;
  insert into public.redes(nome, slug) values ('Rede Teste A','teste-a') returning id into r_a;
  insert into public.redes(nome, slug) values ('Rede Teste B','teste-b') returning id into r_b;
  insert into public.lojas(numero_loja, rede_id, ativo) values (991, r_a, true) returning id into l_a;
  insert into public.lojas(numero_loja, rede_id, ativo) values (992, r_b, true) returning id into l_b;
  insert into auth.users(id, aud, role, email) values (u_a,'authenticated','authenticated','a@teste.invalid'),(u_b,'authenticated','authenticated','b@teste.invalid'),(u_dev,'authenticated','authenticated','d@teste.invalid');
  -- handle_new_user() já criou as linhas em usuarios (inativas, sem loja): completar
  update public.usuarios set nome='Regional A', cargo_id=c2, loja_id=l_a, ativo=true where id=u_a;
  update public.usuarios set nome='Regional B', cargo_id=c2, loja_id=l_b, ativo=true where id=u_b;
  update public.usuarios set nome='Dev', cargo_id=c1, loja_id=l_a, ativo=true where id=u_dev;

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
  -- negativos: só vale se o erro for de PERMISSÃO (outro erro = o teste não testou a regra)
  begin
    insert into public.lojas(numero_loja, rede_id, ativo) values (993, r_b, true);
    raise exception 'REPROVADO: Regional A criou loja na rede B';
  exception when others then
    if sqlerrm like 'REPROVADO%' then raise; end if;
    if sqlstate <> '42501' and sqlerrm not like 'sem_permissao%' then raise exception 'REPROVADO: insert em loja alheia falhou por outro motivo: % %', sqlstate, sqlerrm; end if;
  end;
  begin
    update public.lojas set rede_id = r_b where id = l_a;
    get diagnostics v = row_count;
    if v > 0 then raise exception 'REPROVADO: Regional A moveu a própria loja para a rede B'; end if;
  exception when others then
    if sqlerrm like 'REPROVADO%' then raise; end if;
    if sqlstate <> '42501' and sqlerrm not like 'sem_permissao%' then raise exception 'REPROVADO: mover loja falhou por outro motivo: % %', sqlstate, sqlerrm; end if;
  end;
  begin
    update public.usuarios set rede_id = r_b where id = u_a;
    get diagnostics v = row_count;
    if v > 0 then raise exception 'REPROVADO: Regional A mudou a própria rede'; end if;
  exception when others then
    if sqlerrm like 'REPROVADO%' then raise; end if;
    if sqlstate <> '42501' then raise exception 'REPROVADO: mudar rede do usuário falhou por outro motivo: % %', sqlstate, sqlerrm; end if;
  end;
  reset role;

  -- Regional B (simétrico)
  perform set_config('request.jwt.claims', json_build_object('sub',u_b,'role','authenticated')::text, true);
  set local role authenticated;
  if public.loja_ok(l_a) is true then raise exception 'REPROVADO: Regional B passa em loja_ok da rede A'; end if;
  select count(*) into v from public.lojas where id = l_a; if v > 0 then raise exception 'REPROVADO: Regional B lê loja da rede A'; end if;
  reset role;

  -- Nível 1 enxerga as duas
  perform set_config('request.jwt.claims', json_build_object('sub',u_dev,'role','authenticated')::text, true);
  set local role authenticated;
  if public.loja_ok(l_a) is not true or public.loja_ok(l_b) is not true then raise exception 'REPROVADO: nível 1 deveria ver as duas redes'; end if;
  reset role;

  raise exception 'TESTE_VAZAMENTO_OK_DESFEITO';
end $teste$;
