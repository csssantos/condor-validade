-- DESLIGA o modo simples no banco: lote no Telegram e gramagem/preço/subcategoria na aprovação voltam a ser exigidos.
-- Junto: MODO_SIMPLES = false em src/lib/constantes.js e em supabase/functions/telegram-bot/index.ts, e publicar os dois.
-- NÃO devolve os lançamentos antigos (para isso: supabase-modo-simples-restaurar.sql). Os feitos no modo simples continuam valendo.
create or replace function public.modo_simples() returns boolean language sql stable set search_path = public as $$ select false $$;
