// Confere as CÓPIAS que o bot de Telegram usa (rodar via npm test). Esquecer de recopiar = o bot aceita o que o app/banco recusam.
//  1) src/voz.js  ==  supabase/functions/telegram-bot/voz.js (byte a byte)
//  2) SUBSETORES_PADRAO (src/lib/constantes.js)  ==  SUBS_PADRAO (supabase/functions/telegram-bot/index.ts)
import fs from "node:fs";
const ler = (p) => fs.readFileSync(p, "utf8");
let falhas = 0;
const ruim = (m) => { falhas++; console.error("✖ " + m); };

if (ler("src/voz.js") !== ler("supabase/functions/telegram-bot/voz.js")) ruim("supabase/functions/telegram-bot/voz.js difere de src/voz.js (recopie: cp src/voz.js supabase/functions/telegram-bot/voz.js)");
else console.log("ok: voz.js do bot idêntico ao do app");

function objeto(texto, nome) {
  const i = texto.search(new RegExp(`(?:const|let)\\s+${nome}\\b[^=]*=\\s*\\{`));
  if (i < 0) return null;
  const ini = texto.indexOf("{", texto.indexOf("=", i));
  let prof = 0, j = ini;
  for (; j < texto.length; j++) { const c = texto[j]; if (c === "{") prof++; else if (c === "}" && --prof === 0) break; }
  try { return new Function(`return (${texto.slice(ini, j + 1)});`)(); } catch { return null; }
}
const app = objeto(ler("src/lib/constantes.js"), "SUBSETORES_PADRAO");
const bot = objeto(ler("supabase/functions/telegram-bot/index.ts"), "SUBS_PADRAO");
if (!app || !bot) ruim("não consegui ler SUBSETORES_PADRAO (app) ou SUBS_PADRAO (bot)");
else if (JSON.stringify(app) !== JSON.stringify(bot)) ruim("SUBS_PADRAO do bot difere de SUBSETORES_PADRAO do app (mantenha igual)");
else console.log(`ok: subcategorias do bot idênticas às do app (${Object.keys(app).length} setores)`);
// 3) MODO_SIMPLES e os setores perecíveis iguais no app e no bot
const chave = (t) => /const MODO_SIMPLES = (true|false);/.exec(t)?.[1], per = (t) => /const SETORES_PERECIVEIS = (\[[^\]]*\]);/.exec(t)?.[1];
const tApp = ler("src/lib/constantes.js"), tBot = ler("supabase/functions/telegram-bot/index.ts");
if (!chave(tApp) || chave(tApp) !== chave(tBot)) ruim("MODO_SIMPLES do bot difere do app (ligue/desligue nos dois)");
else if (!/DIAS_MAX_SIMPLES = 10;/.test(tApp) || !/DIAS_MAX_SIMPLES = 10;/.test(tBot) || !/hoje_br\(\) \+ 10/.test(ler("supabase-modo-simples.sql"))) ruim("DIAS_MAX_SIMPLES difere entre app, bot e supabase-modo-simples.sql");
else if (!per(tApp) || per(tApp) !== per(tBot)) ruim("SETORES_PERECIVEIS do bot difere do app");
else console.log(`ok: modo simples igual no app e no bot (${chave(tApp)})`);
// 4) regra da etiqueta de balança igual no app e no bot
const etq = (t) => /const codigoDaEtiqueta = \(codigo(?:: string)?\) => (.*);/.exec(t)?.[1];
if (!etq(ler("src/lib/utilidades.js")) || etq(ler("src/lib/utilidades.js")) !== etq(tBot)) ruim("codigoDaEtiqueta do bot difere do app");
else console.log("ok: etiqueta de balança igual no app e no bot");
process.exit(falhas ? 1 : 0);
