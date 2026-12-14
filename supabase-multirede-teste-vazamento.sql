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
  begin
    insert into public.lojas(numero_loja, rede_id, ativo) values (993, r_b, true);
    raise exception 'REPROVADO: Regional A criou loja na rede B';
  exception when others then
    if sqlerrm like 'REPROVADO%' then raise; end if;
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
