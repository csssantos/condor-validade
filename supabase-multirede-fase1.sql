-- MULTIREDE FASE 1 — fundação (desenho em docs/multirede-fase1.md)
-- NÃO aplicar sem autorização do dono. Com UMA rede (Condor) o comportamento visível é idêntico ao atual.
-- Reversão: supabase-multirede-fase1-reverter.sql. Teste: supabase-multirede-teste-vazamento.sql.
-- ATENÇÃO: reaplicar SQL antigo (seguranca/permissoes/convite...) recria funções/policies SEM rede. Rode este de novo depois.
-- GATE: ANTES de criar a 2ª rede, remover lojas_numero_loja_key e a unicidade global de matricula (ver docs, "Onboarding da rede 2").

begin;

-- 1) Redes ---------------------------------------------------------------
create table if not exists public.redes (
  id bigint generated always as identity primary key,
  nome text not null check (char_length(nome) between 2 and 60),
  slug text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,38}$'),
  ativo boolean not null default true,
  tema jsonb not null default '{}'::jsonb,   -- Fase 2 (cores/logo); sem uso agora
  config jsonb not null default '{}'::jsonb, -- Fase 2.5: regras da rede (campanha, prazos, módulos); vazio = comportamento atual da Condor
  criado_em timestamptz not null default now()
);
alter table public.redes enable row level security;
revoke all on public.redes from anon, public;
grant select on public.redes to authenticated;

insert into public.redes (nome, slug) select 'Condor', 'condor'
where not exists (select 1 from public.redes where slug = 'condor');

-- 2) rede_id: nulável -> preenche -> NOT NULL -----------------------------
alter table public.lojas add column if not exists rede_id bigint references public.redes(id);
alter table public.usuarios add column if not exists rede_id bigint references public.redes(id);
alter table public.funcionarios_pendentes add column if not exists rede_id bigint references public.redes(id);
alter table public.convites_promotor add column if not exists rede_id bigint references public.redes(id);

update public.lojas set rede_id = (select id from public.redes where slug='condor') where rede_id is null;
update public.usuarios u set rede_id = l.rede_id from public.lojas l where l.id = u.loja_id and u.rede_id is null;
update public.funcionarios_pendentes f set rede_id = l.rede_id from public.lojas l where l.id = f.loja_id and f.rede_id is null;
update public.convites_promotor c set rede_id = l.rede_id from public.lojas l where l.id = c.loja_id and c.rede_id is null;
-- (sem backfill 'condor' para quem não tem loja: reaplicar este SQL NUNCA pode promover conta sem rede à Condor; rede de quem não tem loja só pelo atribuir_rede, nível 1)

alter table public.lojas alter column rede_id set not null;
-- usuarios.rede_id fica NULÁVEL: handle_new_user() cria a conta sem loja (cadastro e login anônimo de promotor quebrariam). null = conta sem vínculo.
-- pendentes/convites: rede_id também nulável (preenchido pelo gatilho a partir da loja)

create index if not exists idx_lojas_rede on public.lojas(rede_id);
create index if not exists idx_usuarios_rede on public.usuarios(rede_id);
-- novas unicidades por rede (as globais antigas ficam até a 2ª rede: ver GATE)
create unique index if not exists lojas_rede_numero_uniq on public.lojas(rede_id, numero_loja);
create unique index if not exists usuarios_rede_matricula_uniq on public.usuarios(rede_id, matricula) where matricula is not null;

-- 2b) Cópia das definições ORIGINAIS (base da reversão). Só grava na 1ª execução (on conflict do nothing) ------
create table if not exists public._multirede_defs_orig (tipo text not null, nome text not null, defn text not null, primary key (tipo, nome));
revoke all on public._multirede_defs_orig from public, anon, authenticated;
insert into public._multirede_defs_orig(tipo, nome, defn)
select 'funcao', p.oid::regprocedure::text, pg_get_functiondef(p.oid)
from pg_proc p join pg_namespace s on s.oid = p.pronamespace
where s.nspname='public' and p.prokind='f'
  and (p.proname in ('eh_gestao_global','loja_ok','loja_numero_ok') or pg_get_functiondef(p.oid) ilike '%eh_gestao_global%')
  and not exists (select 1 from public._multirede_defs_orig o where o.tipo='funcao' and o.nome = p.oid::regprocedure::text)
on conflict do nothing;
insert into public._multirede_defs_orig(tipo, nome, defn)
select 'policy', schemaname||'.'||tablename||'.'||policyname,
  format('alter policy %I on %I.%I %s %s', policyname, schemaname, tablename,
    case when qual is not null then 'using ('||qual||')' else '' end,
    case when with_check is not null then 'with check ('||with_check||')' else '' end)
from pg_policies where schemaname='public' and (qual ilike '%eh_gestao_global%' or with_check ilike '%eh_gestao_global%' or tablename in ('lojas','telegram_sessoes'))
on conflict do nothing;

-- 3) rede acompanha a loja (triggers) ---------------------------------------
create or replace function public._rede_da_loja() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.loja_id is not null then
    select rede_id into new.rede_id from public.lojas where id = new.loja_id;
  end if;
  return new;
end $$;
revoke all on function public._rede_da_loja() from public, anon, authenticated;

drop trigger if exists trg_a_rede_loja on public.usuarios;
create trigger trg_a_rede_loja before insert or update of loja_id on public.usuarios
  for each row execute function public._rede_da_loja();
drop trigger if exists trg_a_rede_loja on public.funcionarios_pendentes;
create trigger trg_a_rede_loja before insert or update of loja_id on public.funcionarios_pendentes
  for each row execute function public._rede_da_loja();
drop trigger if exists trg_a_rede_loja on public.convites_promotor;
create trigger trg_a_rede_loja before insert or update of loja_id on public.convites_promotor
  for each row execute function public._rede_da_loja();

-- 4) Funções-chave -----------------------------------------------------------
create or replace function public.rede_do_usuario() returns bigint
language sql stable security definer set search_path = public as $$
  select u.rede_id from public.usuarios u
  where u.id = auth.uid() and u.ativo and (u.acesso_expira_em is null or u.acesso_expira_em > now())
$$;
create or replace function public.eh_dev_global() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.nivel_do_usuario() = 1, false)
$$;
-- nível <= 2 (Regional) vale SÓ dentro da própria rede; nível 1 (Bipi Labs) vale em todas
create or replace function public.loja_ok(l bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select public.nivel_do_usuario() is not null and (
    public.nivel_do_usuario() = 1
    or l = public.loja_do_usuario()
    or (public.nivel_do_usuario() <= 2 and exists (
          select 1 from public.lojas x where x.id = l and x.rede_id = public.rede_do_usuario()))
  )
$$;
-- mantida para compatibilidade: agora só o nível 1 é "global" de verdade
create or replace function public.eh_gestao_global() returns boolean
language sql stable security definer set search_path = public as $$
  select public.eh_dev_global()
$$;
revoke all on function public.rede_do_usuario(), public.eh_dev_global() from public, anon;
grant execute on function public.rede_do_usuario(), public.eh_dev_global() to authenticated;

create or replace function public.loja_numero_ok(n text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.nivel_do_usuario() is not null and (
    public.eh_dev_global()
    or n = (select numero_loja::text from public.lojas where id = public.loja_do_usuario())
    or (public.nivel_do_usuario() <= 2 and exists (
          select 1 from public.lojas x where x.numero_loja::text = n and x.rede_id = public.rede_do_usuario()))
  )
$$;

-- 5) Funções que filtravam "global OU mesma loja" à mão -> loja_ok --------------
do $mig$
declare r record; d text; d2 text; n int := 0;
begin
  for r in
    select p.oid, p.proname from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname='public' and p.prokind='f'
      and p.proname not in ('eh_gestao_global','loja_ok','loja_numero_ok')
      and pg_get_functiondef(p.oid) ilike '%eh_gestao_global%'
  loop
    d := pg_get_functiondef(r.oid); d2 := d;
    -- (X is distinct from loja_do_usuario() and not eh_gestao_global())
    d2 := regexp_replace(d2, '([A-Za-z_][A-Za-z0-9_.]*) is distinct from public\.loja_do_usuario\(\) and not public\.eh_gestao_global\(\)', 'not coalesce(public.loja_ok(\1), false)', 'g');
    -- (not eh_gestao_global() and X is distinct from / <> loja_do_usuario())
    d2 := regexp_replace(d2, 'not public\.eh_gestao_global\(\) and ([A-Za-z_][A-Za-z0-9_.]*) (is distinct from|<>) public\.loja_do_usuario\(\)', 'not coalesce(public.loja_ok(\1), false)', 'g');
    -- pode_gerir_setor
    d2 := replace(d2, '(public.eh_gestao_global() or p_loja = public.loja_do_usuario())', 'coalesce(public.loja_ok(p_loja), false)');
    if d2 like '%eh_gestao_global%' then
      raise exception 'multirede: % ainda usa eh_gestao_global depois do patch — revisar a mão', r.proname;
    end if;
    if d2 is distinct from d then execute d2; n := n + 1; end if;
  end loop;
  raise notice 'multirede: % funções ajustadas', n;
end $mig$;

-- 6) Policies com "global OU mesma loja" -> loja_ok ----------------------------------
do $mig$
declare r record; q text; w text; n int := 0;
begin
  for r in select schemaname, tablename, policyname, qual, with_check from pg_policies
           where schemaname='public' and (qual ilike '%eh_gestao_global%' or with_check ilike '%eh_gestao_global%')
  loop
    q := r.qual; w := r.with_check;
    q := replace(q, '(eh_gestao_global() OR (loja_id = loja_do_usuario()))', 'loja_ok(loja_id)');
    w := replace(w, '(eh_gestao_global() OR (loja_id = loja_do_usuario()))', 'loja_ok(loja_id)');
    if r.tablename = 'lojas' then
      q := replace(replace(q, '(eh_gestao_global() OR (id = loja_do_usuario()) OR loja_ok(id))', 'loja_ok(id)'), 'eh_gestao_global()', 'loja_ok(id) and nivel_do_usuario() <= 2');
      w := replace(w, 'eh_gestao_global()', '(eh_dev_global() OR (nivel_do_usuario() <= 2 AND rede_id = rede_do_usuario()))');
    end if;
    if r.tablename = 'telegram_sessoes' then
      q := replace(q, 'eh_gestao_global()', 'eh_dev_global()');
    end if;
    if coalesce(q,'') like '%eh_gestao_global%' or coalesce(w,'') like '%eh_gestao_global%' then
      raise exception 'multirede: policy %.% ainda usa eh_gestao_global — revisar a mão', r.tablename, r.policyname;
    end if;
    execute format('alter policy %I on %I.%I %s %s', r.policyname, r.schemaname, r.tablename,
      case when q is not null then 'using ('||q||')' else '' end,
      case when w is not null then 'with check ('||w||')' else '' end);
    n := n + 1;
  end loop;
  raise notice 'multirede: % policies ajustadas', n;
end $mig$;

-- policy de leitura das redes: só a própria (nível 1 vê todas)
drop policy if exists redes_sel on public.redes;
create policy redes_sel on public.redes for select to authenticated
  using (public.eh_dev_global() or id = public.rede_do_usuario());

-- loja nova: rede padrão = a do criador (nível 2); nível 1 informa
create or replace function public._loja_rede_padrao() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.rede_id is null then new.rede_id := public.rede_do_usuario(); end if;
  if auth.uid() is not null and not public.eh_dev_global() and new.rede_id is distinct from public.rede_do_usuario() then
    raise exception 'sem_permissao';
  end if;
  return new;
end $$;
revoke all on function public._loja_rede_padrao() from public, anon, authenticated;
drop trigger if exists trg_a_loja_rede on public.lojas;
create trigger trg_a_loja_rede before insert on public.lojas for each row execute function public._loja_rede_padrao();

-- 7) AUTO-TESTE (sem escrita permanente) ----------------------------------------
do $t$
declare v int;
begin
  select count(*) into v from public.lojas where rede_id is null; if v > 0 then raise exception 'teste: loja sem rede'; end if;
  select count(*) into v from pg_proc p join pg_namespace s on s.oid=p.pronamespace
    where s.nspname='public' and p.prokind='f' and p.proname not in ('eh_gestao_global')
      and pg_get_functiondef(p.oid) ilike '%eh_gestao_global()%';
  if v > 0 then raise exception 'teste: % função(ões) ainda chamam eh_gestao_global', v; end if;
  select count(*) into v from pg_policies where schemaname='public' and (qual ilike '%eh_gestao_global%' or with_check ilike '%eh_gestao_global%');
  if v > 0 then raise exception 'teste: % policy(ies) ainda usam eh_gestao_global', v; end if;
  if (select count(*) from pg_indexes where indexname in ('lojas_rede_numero_uniq','usuarios_rede_matricula_uniq')) <> 2 then
    raise exception 'teste: índices por rede ausentes'; end if;
end $t$;

commit;
