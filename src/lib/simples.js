// Regras do MODO SIMPLES (sem tela, testadas em testes/teste-lib.jsx). As chaves ficam em constantes.js.
import { DIAS_MAX_SIMPLES, INICIO_SIMPLES, MODO_SIMPLES, SETOR_FOLHA } from "./constantes";
import { diasRestantes, formatarData } from "./formatos";
import { eanValido } from "./produto";

/** Última data que dá para lançar hoje (aaaa-mm-dd). */
function ultimaDataSimples(hoje = new Date()) {
  const d = new Date(hoje.getFullYear(), hoje.getMonth(), hoje.getDate() + DIAS_MAX_SIMPLES);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}

/** Vencido = a data já passou. Vence hoje ainda conta como "a vencer". */
const ehVencido = (validade) => diasRestantes(validade) < 0;

const DIAS_ALERTA = [8, 7, 6, 5, 4, 3, 2, 1]; // botões "avisar quantos dias antes"
/** Avisos possíveis (dias antes) e os que já vêm marcados. */
function alertasSimples(validade) {
  const d = validade ? diasRestantes(validade) : DIAS_MAX_SIMPLES;
  const cabem = (l) => { const r = l.filter((n) => n < d); return r.length ? r : [1]; };
  return { opcoes: cabem(DIAS_ALERTA), padrao: cabem([5, 2, 1]) };
}

/** Dos dias escolhidos (null = padrão), os que cabem antes do vencimento; se nenhum couber, os padrões que cabem. */
function diasQueCabem(dias, validade) {
  const { opcoes, padrao } = alertasSimples(validade), f = (dias?.length ? dias : padrao).filter((n) => opcoes.includes(n));
  return (f.length ? f : padrao).slice().sort((a, b) => b - a);
}
/** Marca/desmarca um dia sobre a escolha INTEIRA. Devolve null se fosse ficar sem nenhum aviso. */
function alternarAlerta(dias, n, validade) {
  const todos = [...new Set([...(dias?.length ? dias : alertasSimples("").padrao), ...diasQueCabem(dias, validade)])];
  const novo = todos.includes(n) ? todos.filter((d) => d !== n) : [...todos, n], { opcoes } = alertasSimples(validade);
  return novo.some((d) => opcoes.includes(d)) ? novo.sort((a, b) => b - a) : null;
}

// a última escolha de dias da pessoa vale para os próximos lançamentos (só neste aparelho)
const CHAVE_ALERTA = "avdc_alerta_dias";
const limparDias = (v) => (Array.isArray(v) ? DIAS_ALERTA.filter((n) => v.includes(n)) : []);
function lerAlertaPreferido() { try { const v = limparDias(JSON.parse(localStorage.getItem(CHAVE_ALERTA))); return v.length ? v : null; } catch { return null; } }
function gravarAlertaPreferido(dias) { try { const v = limparDias(dias); if (v.length) localStorage.setItem(CHAVE_ALERTA, JSON.stringify(v)); } catch { /* sem espaço: usa o padrão */ } }

/** Texto do campo → número. Unidade: inteiro de 1 a 99999. Quilo: 0,001 a 9999, vírgula ou ponto, até 3 casas. Inválido = null. */
function lerQuantidade(texto, porPeso) {
  const t = String(texto ?? "").trim().replace(",", ".");
  if (!(porPeso ? /^\d{1,4}(\.\d{1,3})?$/ : /^\d{1,5}$/).test(t)) return null;
  const q = Number(t);
  return q >= (porPeso ? 0.001 : 1) ? q : null;
}
/** Troca unidade ↔ quilo sem deixar um valor que não vale na outra medida. */
const trocarMedida = (texto, paraPeso) => { const q = lerQuantidade(texto, !paraPeso); return q == null ? texto : String(paraPeso ? q : Math.max(1, Math.round(q))).replace(".", ","); };

/** Diz se dá para salvar e, se não der, por quê (o banco repete as mesmas regras). `aviso` não impede de lançar. */
function avaliarLancamentoSimples({ nome, quantidade, validade, validadeAnterior, porPeso }) {
  const nao = (motivo) => ({ ok: false, motivo, aviso: "" });
  if (!String(nome || "").trim()) return nao("Informe o nome do produto.");
  if (!validade) return nao("Informe a data de validade.");
  const d = diasRestantes(validade);
  if (!validadeAnterior || validade !== validadeAnterior) { // editar sem mexer na validade não esbarra na trava de data
    if (!(d >= -365) || d > 3650) return nao("Confira o ano da validade.");
    if (d > DIAS_MAX_SIMPLES) return nao(`Só dá para lançar o que vence em até ${DIAS_MAX_SIMPLES} dias (até ${formatarData(ultimaDataSimples())}).`);
  }
  const q = lerQuantidade(quantidade, porPeso);
  if (q == null) return nao(porPeso ? "Informe o peso em quilos, com até 3 casas (ex.: 1,250)." : "Informe a quantidade (de 1 a 99999).");
  return { ok: true, motivo: "", aviso: d < 0 ? "Produto vencido: retire da área de venda agora. Ele entra na folha de vencidos." : d <= 2 ? "Vence em até 2 dias: leve ao gerente ou encarregado para pedir o preço direto." : "" };
}

/** Item sem os campos desligados e com o setor da folha (só para MOSTRAR; o registro original nunca é alterado). */
function verSimples(item) {
  if (!MODO_SIMPLES || !item) return item;
  return { ...item, setor: SETOR_FOLHA, subsetor: null, tamanho: null, unidadeMedida: null, precoUnitario: 0, emPromocao: false, precoPromocional: null, lote: null, semLote: false, categoriaGiro: null, politicaTroca: null, familia: null, pedidoTipo: null, pedidoCampanha: null, pedidoValor: null };
}

/** Vencido há mais de 30 dias costuma ser ano digitado errado: a tela pede para tocar de novo. */
const dataSuspeita = (validade) => !!validade && diasRestantes(validade) < -30;

/** O que gravar no catálogo: produto já cadastrado só muda no que a pessoa trocou na tela (nome/foto); desconhecido só entra se ainda não existir. */
function catalogoSimples({ atual, antes, depois, chave }) {
  if (atual) {
    const muda = {};
    if ((depois.nome || "") !== (antes?.nome || "")) muda.nome = depois.nome;
    if ((depois.foto || null) !== (antes?.foto || null)) muda.foto = depois.foto || null;
    return Object.keys(muda).length ? { ...atual, ...muda, soSeNovo: false } : null;
  }
  const d = depois, nulo = (k) => d[k] ?? null;
  return { barcode: chave, nome: d.nome, setor: d.setor, subsetor: d.subsetor || null, foto: d.foto || null, porPeso: false, soSeNovo: true,
    precoUnitario: nulo("precoUnitario"), tamanho: nulo("tamanho"), unidadeMedida: nulo("unidadeMedida"), categoriaGiro: nulo("categoriaGiro"), politicaTroca: nulo("politicaTroca"), codigoBaseBalanca: nulo("codigoBaseBalanca") };
}

/** Coletor bipou com o cursor dentro de um campo: separa o código (EAN válido no fim) do que já estava escrito. */
function codigoNoFim(texto) {
  const t = String(texto || ""), dig = /\d+$/.exec(t)?.[0] || "";
  for (const n of [13, 12, 8]) if (dig.length >= n && eanValido(dig.slice(-n))) return { codigo: dig.slice(-n), resto: t.slice(0, -n) };
  return null;
}

/** Baixas de antes do recomeço ficam guardadas no banco, mas fora da tela. */
function historicoVisivel(lista) {
  if (!MODO_SIMPLES) return lista;
  const corte = Date.parse(INICIO_SIMPLES);
  return (lista || []).filter((h) => Date.parse(h.dataBaixa) >= corte).map((h) => ({ ...h, setor: SETOR_FOLHA, precoUnitario: 0, lote: null, semLote: false }));
}

export { alertasSimples, alternarAlerta, avaliarLancamentoSimples, catalogoSimples, codigoNoFim, dataSuspeita, DIAS_ALERTA, diasQueCabem, ehVencido, gravarAlertaPreferido, historicoVisivel, lerAlertaPreferido, lerQuantidade, trocarMedida, ultimaDataSimples, verSimples };
