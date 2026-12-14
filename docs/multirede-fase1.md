# Multirede — Fase 1 (fundação): desenho técnico

Status: **só desenho para revisão do dono**. Nenhum SQL aplicado, nenhuma linha do app alterada, nada na `main`.
Data: 2026-12-14. Base: banco de produção lido em modo leitura + Graphify (índice em da9c679).

## 1. Decisões assumidas (corrigir se discordar)
1. **Um banco compartilhado** (mesmo projeto Supabase) com isolamento por RLS. Banco dedicado só se uma rede grande exigir (Açaí), depois.
2. **Marca nível 1** (cores + logo + nome da rede). Subdomínio/ícone próprio ficam para a Fase 2.
3. **Catálogo por rede**, mas **fora da Fase 1**: hoje o catálogo é por loja (`catalogo` PK `(barcode, loja_id)`). A Fase 1 não mexe nisso; a Fase 3 cria o catálogo da rede com herança pela loja.
4. A Condor vira a **rede 1** sem mudar nada para quem já usa.

## 2. O que existe hoje (medido no banco)
- 54 tabelas; 30 têm `loja_id`; 67 policies, 24 usam `loja_ok()`; 159 funções, 28 usam `loja_ok`/`loja_do_usuario`, 15 usam `eh_gestao_global`.
- `loja_ok(l)` = logado **e** (`eh_gestao_global()` **ou** `l = loja_do_usuario()`).
- `eh_gestao_global()` = **nível ≤ 2** (DEV e Regional). **Este é o ponto crítico**: hoje Regional enxerga TODAS as lojas do banco.
- `lojas`: 2 linhas; `numero_loja` é **único no banco inteiro**. `cargos` (18) é global, sem rede.
- `usuarios.matricula` é única global; `funcionarios_pendentes` tem PK só em `matricula`.
- Sem `loja_id` (24 tabelas): umas são globais (`cargos`, `lojas`, `limite_uso`...), outras herdam do pai (`ronda_itens` via ronda, `config_loja` via `loja_numero`, `resumo_diario_*` via usuário).

## 3. Riscos que o multirede cria (e o que fazer)
| # | Risco | Gravidade | Tratamento |
|---|-------|-----------|-----------|
| R1 | Regional (nível 2) hoje vê todas as lojas → uma Regional da Condor veria o Açaí | **Crítica** | Nível 2 passa a valer só dentro da própria rede; só nível 1 (Bipi Labs) é global |
| R2 | `numero_loja` único global: "loja 12" da Condor colide com "loja 12" do Açaí | Alta | Único por `(rede_id, numero_loja)`; links `?loja=` passam a levar a rede |
| R3 | Matrícula única global: mesma matrícula em duas redes | Alta | Único por `(rede_id, matricula)`; cadastro por crachá precisa saber a rede |
| R4 | Funções SECURITY DEFINER (15 + 28) que ignoram RLS e filtram por loja à mão | Alta | Inventário completo + teste automático de vazamento entre redes |
| R5 | Reaplicar SQL antigo desfaz regras (já avisado no CLAUDE.md) | Média | Uma migração consolidada + manifesto do "Verificar banco" com checagens de rede |
| R6 | Edge Functions/crons (resumo diário, fotos-migrar, bot) iteram por loja sem rede | Média | Revisar cada uma; filtro por rede nos jobs |
| R7 | Telegram: um bot só, vínculo por chat | Baixa | Vínculo já aponta usuário → loja → rede; sem mudança de bot |

## 4. Desenho do banco
```
redes(id, nome, slug unique, ativo, tema jsonb, criado_em)         -- tema só na Fase 2
lojas.rede_id  bigint not null references redes(id)
usuarios.rede_id bigint not null references redes(id)             -- espelha a loja (mantido por trigger)
funcionarios_pendentes.rede_id, convites_promotor.rede_id          -- idem
unique (rede_id, numero_loja)      -- substitui lojas_numero_loja_key
unique (rede_id, matricula)        -- em usuarios e funcionarios_pendentes
```
Funções-chave (únicas fontes de verdade):
- `rede_do_usuario()` → rede do usuário ativo (null se não logado/inativo).
- `eh_dev_global()` → nível 1.
- `eh_gestao_da_rede()` → nível ≤ 2 **dentro** da rede.
- `loja_ok(l)` = logado **e** (`eh_dev_global()` **ou** (nível ≤ 2 **e** `lojas.rede_id = rede_do_usuario()`) **ou** `l = loja_do_usuario()`).
- `rede_ok(r)` para tabelas que passem a ter `rede_id` (Fase 3).

Como `loja_ok` já é o filtro de 24 policies, **trocar o corpo dela cobre a maioria das tabelas de uma vez** (sem reescrever policy). O trabalho de verdade está nas funções SECURITY DEFINER que não passam por `loja_ok` (R4) e nos 3 índices únicos (R2, R3).

## 5. Migração da Condor sem quebrar (ordem)
1. **Staging primeiro**: projeto `bipi-staging` restaurado do backup; tudo abaixo roda lá antes da produção.
2. Criar `redes` e inserir **Condor = rede 1**.
3. Adicionar `rede_id` **nulável**, preencher tudo com 1, só então `NOT NULL` (sem janela de erro).
4. Triggers que mantêm `usuarios.rede_id` = rede da loja.
5. Trocar índices únicos (R2/R3) criando o novo **antes** de remover o antigo.
6. Trocar `loja_ok`/`eh_gestao_global` (R1) — com 1 rede só, o comportamento visível é **idêntico** ao atual. Esta é a prova de que nada quebrou.
7. Estender `diagnostico_schema()` ("Verificar banco") com: toda loja/usuário tem rede; nenhuma policy/função usa `eh_gestao_global` sem escopo de rede; índices únicos novos existem.
8. **Teste de vazamento** (script que falha o deploy): cria 2ª rede de teste, usuários de cada nível nas duas, e tenta ler/gravar cruzado em todas as tabelas, RPCs e Storage. Qualquer resposta que não seja vazia/negada = reprovado.
9. Só então: produção, em horário calmo, com backup do dia conferido.

**Rollback**: antes do passo 6, basta `drop` das colunas novas; depois do 6, restaurar as duas funções antigas (guardadas no SQL de reversão) — por isso o 6 é um arquivo separado e pequeno.

## 6. App (Fase 1 mexe pouco)
- `lib/dados.js`: nenhuma consulta muda (RLS continua filtrando por loja).
- `AuthScreen`/crachá: `buscar_funcionario_pendente(p_matricula)` passa a receber a rede (por enquanto fixa = Condor, via `VITE_REDE_PADRAO`); a escolha real da rede entra com o subdomínio (Fase 2).
- `Gestao.jsx` (Lojas): "Nova loja" ganha a rede (para nível 1); nível 2 só cria na própria rede.
- Legal: antes de a 2ª rede entrar, atualizar Termos/Privacidade (cada rede = controladora; Bipi Labs = operadora) e trocar `TERMOS_VERSAO`. Na Fase 1, com só a Condor, **não** muda.

## 7. O que a Fase 1 NÃO faz
Tema/logo por rede, subdomínio, catálogo da rede, importação em massa, painel da rede com pré-cálculo, cobrança. Fica tudo para as fases 2–4.

## 8. Decisões que preciso de você
1. Aprova **banco compartilhado** como ponto de partida?
2. Hoje a Regional da Condor vê todas as lojas **do banco**; no novo modelo vê só as da rede dela. Confirma?
3. Quem é "Bipi Labs" no sistema: só o nível 1 (você), com acesso a todas as redes?
4. Matrícula repetida entre redes é aceitável (cada rede com sua numeração)?
5. Posso criar o `bipi-staging` (projeto Supabase novo, gratuito) para ensaiar?

## 9. Próximo passo se aprovado
Escrever `supabase-multirede-fase1.sql` + SQL de reversão + script de teste de vazamento, rodar no staging, banca (hacker/confuso/sênior/testador/chefe) e só então pedir autorização para produção.

## 10. Achados do ensaio (2026-12-14)
- Ensaio em produção dentro de transação desfeita: migração + teste de vazamento. Nada persistiu (conferido).
- O teste pegou um defeito real do desenho: o gatilho de "loja nova" bloqueava também inserção administrativa (sem usuário logado). Corrigido (só vale com usuário logado).
- `lojas.numero_loja` tem CHECK de 1 a 1000: serve ao Açaí (~900), mas uma rede maior exigirá ampliar.
- `bipi-staging` NÃO foi criado: a conta está no limite de 2 projetos gratuitos ativos. Opções: Pro (US$ 25/mês) ou apagar outro projeto gratuito pelo painel. Enquanto isso, o ensaio em transação desfeita cobre a migração e o teste.
- `matricula` e `numero_loja` continuam únicos GLOBAIS até a 2ª rede (os índices por rede já existem ao lado). Remover as unicidades globais é o 1º passo do onboarding da rede 2 (precisa revisar `on conflict (matricula)` nas RPCs).
- 2º achado do ensaio: `handle_new_user()` cria `usuarios` sem loja a cada cadastro/login anônimo. `usuarios.rede_id` NOT NULL derrubaria todo cadastro e todo convite de promotor. Decisão: `rede_id` nulável em usuarios/pendentes/convites (preenchido por gatilho a partir da loja); só `lojas.rede_id` é obrigatório. Conta sem vínculo = sem rede = sem acesso (nível nulo).
- Resultado final do ensaio (2026-12-14): migração + teste de vazamento APROVADOS em produção dentro de transação desfeita: Regional de uma rede não lê loja, usuário nem rede da outra; não cria loja na outra; nível 1 vê as duas; gatilho preenche a rede do usuário ao vincular a loja. Nada persistiu.
- Falta antes de produção: banca (5 revisores), ajustes de app (Fase 1 mínima), decisão sobre staging (Pro ou apagar projeto gratuito), backup do dia conferido.

## 11. Cada rede pode ter regras e sistemas diferentes (pedido do dono, 2026-12-14)
Hoje várias regras estão FIXAS no código e no banco, pensadas na Condor. Mapa do que provavelmente varia por rede:
| Área | Regra hoje (fixa) | Onde mora |
|------|-------------------|-----------|
| Campanha | só número, até 20 dígitos; obrigatória; só encarregado+; alerta com ≤10 dias | ProdutoDetalhe, `registrar_pedido_promocao`, `campanhaValida` |
| Prazo mínimo | validade ≤2 dias é barrada ("leve ao gerente") | `trg_produtos_prox`, `lancar_validade`, ExpiryView, bot |
| Lote | obrigatório; soma com teto max(10, 50%) | `lancar_validade`, `somar_ao_lote`, ExpiryView |
| Código de barras | EAN-8/UPC-A/EAN-13 | `ean_valido`, `eanValido`, bot |
| Cargos e permissões | 7 níveis; encarregado por setor | `cargos`, `_setor_ok`, `podeGerirProduto` |
| Setores/subsetores | listas padrão (Mercearia, Hortifruti...) | `SUBSETORES_PADRAO`, bot `SUBS_PADRAO` |
| Aprovação de produto novo | fila para encarregado+ | `aprovacoes_produto` |
| Rondas, recebimento | só ronda de validade; não existe recebimento | Rondas |

**Desenho:** `redes.config jsonb` (coluna já reservada no SQL da Fase 1, vazia = comportamento atual) com chaves validadas por um esquema fixo no servidor, por exemplo `campanha.formato` (numerico|alfanumerico|livre), `campanha.alerta_dias`, `validade.minimo_dias`, `lote.obrigatorio`, `modulos.recebimento`, `setores`. Regras:
1. **Regra vale no banco, não só na tela**: funções leem `public.cfg_rede(chave, padrao)` (security definer, rede do usuário); app lê o mesmo valor por RPC e só desenha.
2. **Padrão = Condor atual**; rede nova sem config se comporta como hoje. Nada muda para quem já usa.
3. **Config só altera nível 1** (Bipi Labs) no começo; rede grande pode ganhar tela própria depois. Toda mudança vai para a auditoria e tem versão.
4. **Módulos diferentes** (ex.: recebimento de mercadoria) entram como módulo ligável por rede (`modulos.<nome>`), com tabelas próprias já nascendo com `rede_id`/`loja_id` e RLS por `loja_ok`.
5. **Risco**: cada regra configurável multiplica casos de teste; por isso só se torna configurável o que uma rede real pedir (começar por prazo mínimo e campanha), nunca "tudo".
6. Bot do Telegram e Edge Functions precisam ler a mesma config (hoje as regras estão duplicadas em `voz.js`/bot); entra na revisão da Fase 2.5.

## 12. Banca (14/12): veredito e o que ficou para o GATE da 2ª rede
**Resumo para o dono: com UMA rede, a Fase 1 pode ser aplicada (depois da banca aprovar, do backup do dia e da sua autorização). ANTES da 2ª rede, os 9 itens abaixo são obrigatórios.** Depois de aplicar qualquer SQL antigo (principalmente `supabase-seguranca.sql`; também permissoes, convite-editar, revisao, telegram) rode `supabase-multirede-fase1.sql` de novo e "Verificar banco".
Banca de 5 revisores: REPROVADO na 1ª rodada. Corrigido para a Fase 1 (uma rede só): `loja_numero_ok` comparava `lojas.numero` (nº da rua) em vez de `numero_loja`; reaplicar o SQL não promove mais contas sem rede à Condor (backfill de quem não tem loja removido); reversão real (cópia das definições originais em `_multirede_defs_orig`, trava com 2+ redes, solta triggers e NOT NULL); teste de vazamento com controles positivos e só aceitando erro de permissão (42501/`sem_permissao`).
**PRÉ-REQUISITOS ESCRITOS ANTES DE CRIAR A 2ª REDE (nenhum afeta uma rede só):**
1. `editar_usuario`, `excluir_usuario`, `remover_telegram` (ramo nível<=2): exigir mesma rede.
2. `_rl_painel_rede`/`painel_rede` (nível<=3): filtrar lojas/produtos/perdas/rondas/ocorrências pela rede.
3. `enviar_aviso`/`_rl_enviar_aviso` e `enviar-push`: `loja_ok(p_loja)`; `p_loja` nulo = minha rede (não-dev).
4. `salvar_balanca`: `p_lojas` nulo só na minha rede; PKs de `config_loja`/`resumo_lojas_rede` por `loja_numero` viram `(rede_id, ...)`/`loja_id`; travar `lojas.numero_loja` (hoje a Regional edita).
5. Policies sem rede: `resumo_sel`, `ia_acoes_ver`, `lgpd_eventos_sel`, `solicitacoes_lgpd_select_resp`, `login_aud_sel`, `designacoes_antigas_ver`; RPCs LGPD (`listar_/responder_solicitacao_lgpd`).
6. Unicidades: `drop constraint` (não index) em `lojas_numero_loja_key` e `usuarios_matricula_key`; PK de `funcionarios_pendentes` por `(rede_id, matricula)`; rede em `buscar_funcionario_pendente` (anon), `_vincular_pendente`, `vincular_meu_cadastro`, `handle_new_user`/`bootstrap_admins`; CHECK de `numero_loja` 1..1000 ampliado.
7. RPC `atribuir_rede` (nível 1, auditada); nível 2 exige loja; trigger que impeça mudar `lojas.rede_id` com usuários vinculados e zere `rede_id` ao limpar `loja_id`.
8. App: seletor de rede em "Nova loja" (nível 1), rede visível nos seletores quando há 2+ redes, `?loja=` com rede; mensagem de matrícula sem citar outras redes.
9. `diagnostico_schema()` com checagens de rede; teste de vazamento ampliado (níveis 3–7, anon, RPCs acima, snapshot antes/depois); medir `loja_ok` com 900 lojas (initplan/`lojas_visiveis`).

**2ª rodada (14/12): REPROVADO e corrigido.** (a) Regional sem loja: com UMA rede `rede_do_usuario()` cai na única rede e `loja_ok(null)` vale para nível<=2 (comportamento de hoje); com 2+ redes fica fechado. (b) `_multirede_defs_orig` com RLS ligado e `redes` sem escrita para `authenticated`. (c) Reverter só restaura o que ainda está como a Fase 1 deixou (hash `md5_patch`), pula e avisa se mudou depois ou sumiu, e NÃO apaga a cópia; resíduos que ficam: tabela `redes`, colunas/índices/FKs `rede_id`, funções `rede_do_usuario`, `eh_dev_global`, `_rede_da_loja`. (d) Auto-teste da migração confere rede nula, permissões das funções e RLS. (e) Teste de vazamento com controles positivos, nível 1/4, Regional sem loja (1 e 2+ redes) e limpeza das credenciais simuladas entre papéis. (f) `loja_numero_ok` agora compara `numero_loja`: é CORREÇÃO com mudança de permissão (nível 3-4 em `config_loja`, nível 5 em `resumo_lojas_rede`, só na própria loja). (g) Mudança aceita: nível 2 com 2+ redes não vê linhas sem loja (só nível 1); `telegram_sessoes` passa a ser só nível 1.
**Ficou para o GATE / Fase 1.5:** estender `diagnostico_schema()` (funções, marcadores `loja_ok|rede_do_usuario`, `eh_gestao_global|eh_dev_global`, `loja_numero_ok|numero_loja`, triggers, colunas, deriva de rede); trigger de pendentes/convites forçar `rede_id` também sem `loja_id`; teste de regressão por persona e teste de vazamento com 2 redes ampliado (hoje reprovaria de propósito: é a trava). O doc §5 passo 7 (estender o diagnóstico) NÃO está no SQL da Fase 1.


**GATE itens 1 e 7 (parcial) — `supabase-multirede-gate1.sql` (14/12, NÃO aplicado; ensaio em transação desfeita OK):** `editar_usuario`, `excluir_usuario` exigem mesma rede (`_mesma_rede_usuario`), `remover_telegram` nível<=2 só na própria rede (`loja_ok`), e `lojas.rede_id` não muda se a loja tem usuários (`loja_com_usuarios`). Auto-teste cria 2 redes de teste e prova negativo (alheio recusado com `sem_permissao`) e positivo (próprio funciona). Com 1 rede o comportamento é idêntico. Falta: banca e autorização para aplicar; itens 2–6, 8, 9 do GATE seguem pendentes.

### Banca do gate1 (14/12) — resultado da 1ª rodada
Hacker: sem brecha entre redes. Sênior: não idempotente, reverter incompleto, `md5_patch` velho → corrigidos. Usuário confuso: com 1 rede nada muda; mensagem 403 do Telegram → `produto.js`. Testador: faltavam `remover_telegram`, positivo de `excluir_usuario`, mutação, órfão com 2+ redes → auto-teste ampliado. Ensaio feito em 14/12 (gate1 + bloco extra de mutação, descartável, NÃO versionado): GATE1_EXTRA_DESFEITO total=93 falhas=0; nada persistiu. O auto-teste do próprio SQL é a trava permanente.
Pendente no GATE: `listar/responder_solicitacao_lgpd` sem filtro de rede; `usuarios_matricula_key UNIQUE(matricula)` ainda existe (contradiz "matrícula repetida entre redes"); manifesto do `diagnostico_schema` sem os itens do multirede; fonte de `editar_usuario`/`excluir_usuario` só no banco (versionar).

Chefe (rodada 1): REPROVADO por 2 itens pequenos, corrigidos: (1) `supabase-multirede-teste-vazamento.sql` aceita `loja_com_usuarios` ao tentar mover loja (senão o teste de regressão quebrava depois do gate1); (2) o reverter só derruba `_mesma_rede_usuario` se nenhuma função ainda a usa.
Decisões/limites ACEITOS do gate1: conta sem rede com 2+ redes só o nível 1 administra (falha fechada); oráculo de existência (`usuario_nao_encontrado` x `sem_permissao`) só explorável com UUID v4; o gatilho de troca de rede cobre usuarios, funcionarios_pendentes, convites_promotor, telegram_vinculos e produtos (NÃO catalogo, auditoria, rondas: só o nível 1 move loja); vínculo do Telegram sem `loja_id` só o nível 1 remove com 2+ redes; o auto-teste consome números das sequences.
