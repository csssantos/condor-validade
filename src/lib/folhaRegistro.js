// Folha "Registro de Validade de Produtos" (FOR.GDR.PRV.001), A4, 30 itens por folha. Pedido do dono (2026-12-28): igual ao papel,
// sem corredor, EAN e valor. A folha é descrita UMA vez em formas simples (mm); a prévia (SVG) e o PDF desenham as mesmas formas.
import { SETOR_FOLHA } from "./constantes";
import { formatarData, textoQuantidade } from "./formatos";
import { LOGO_ZONTA } from "./logoZonta";

const FOLHA = { largura: 210, altura: 297, linhas: 30 };
const CODIGO = "Código: FOR.GDR.PRV.001", VERSAO = "Versão nº 01 | 12/03/2024";
const X = 10, LARG = 190, CINZA = "#595959";
const COLUNAS = [["Item", 10], ["Setor", 26], ["Descrição", 100], ["Vencimento", 28], ["Quantidade", 26]];

// largura aproximada (para mais) da Helvetica, em mm: letra larga conta mais que "i"
const LETRA = (c) => (/[WM@%]/.test(c) ? 0.95 : /[A-ZÀ-Þ]/.test(c) ? 0.75 : /[mw]/.test(c) ? 0.84 : /[ijl.,:;'| ]/.test(c) ? 0.3 : 0.57);
const larguraTexto = (t, tam) => [...t].reduce((s, c) => s + LETRA(c), 0) * tam * 0.3528;
const limpar = (t) => String(t || "").replace(/[^\x20-\x7E\u00A0-\u00FF]/g, " ").replace(/\s+/g, " ").trim(); // a fonte do PDF não tem emoji
function cortar(t, tam, mm) { if (larguraTexto(t, tam) <= mm) return t; let s = t; while (s && larguraTexto(s + "...", tam) > mm) s = s.slice(0, -1); return s.trimEnd() + "..."; }
/** Descrição sempre cabe na célula: uma linha se couber; senão, duas linhas menores. */
function linhasDescricao(nome) {
  const t = limpar(nome), mm = 97;
  if (larguraTexto(t, 9) <= mm) return { tam: 9, linhas: [t] };
  let max = t.length; while (larguraTexto(t.slice(0, max), 7) > mm) max--;
  if (max === t.length) return { tam: 7, linhas: [t] };
  let i = t.lastIndexOf(" ", max); if (i < 20) i = max;
  return { tam: 7, linhas: [t.slice(0, i).trim(), cortar(t.slice(i).trim(), 7, mm)] };
}

/** branco = folha vazia para preencher à mão (sem itens, X, auditor e data).
 * itens: [{nome, validade, quantidade}] já do mesmo tipo. Devolve uma lista de folhas; cada folha é uma lista de formas. */
function montarFolhas({ itens, vencido, auditor, data, logo, branco }) {
  const lista = [...((!branco && itens) || [])].sort((a, b) => String(a.validade).localeCompare(String(b.validade)) || String(a.nome).localeCompare(String(b.nome)));
  const total = Math.max(1, Math.ceil(lista.length / FOLHA.linhas));
  return Array.from({ length: total }, (_, p) => {
    const f = [];
    const ret = (x, y, w, h, fundo) => f.push({ t: "ret", x, y, w, h, fundo });
    const lin = (x1, y1, x2, y2, esp = 0.25) => f.push({ t: "lin", x1, y1, x2, y2, esp });
    const txt = (s, x, y, tam, o = {}) => f.push({ t: "txt", s: String(s), x, y, tam, neg: !!o.neg, al: o.al || "start", cor: o.cor || "#111111" });
    // cabeçalho
    ret(X, 10, LARG, 14); lin(X + 34, 10, X + 34, 24); lin(X + 149, 10, X + 149, 24); lin(X + 34, 16, X + LARG, 16);
    f.push({ t: "img", src: logo || LOGO_ZONTA, x: X + 2, y: 11, w: 30, h: 12 });
    txt("Formulário", X + 91.5, 14.2, 8, { al: "middle" });
    txt("REGISTRO DE VALIDADE DE PRODUTOS", X + 91.5, 21.4, 11, { neg: true, al: "middle" });
    txt(CODIGO, X + 169.5, 14.2, 7.5, { neg: true, al: "middle" });
    txt(VERSAO, X + 169.5, 21.2, 7.5, { neg: true, al: "middle" });
    // vencido / a vencer, auditor e data
    ret(X, 27, LARG, 15); lin(X + 78, 27, X + 78, 42); lin(X + 149, 27, X + 149, 42);
    [["VENCIDO", 6, vencido], ["A VENCER", 42, !vencido]].forEach(([r, dx, marcado]) => {
      txt("[", X + dx, 36, 11, { neg: true }); txt("]", X + dx + 7, 36, 11, { neg: true }); txt(r, X + dx + 10, 36, 11, { neg: true });
      if (marcado && !branco) txt("X", X + dx + 4.2, 36, 11, { neg: true, al: "middle" });
    });
    txt("Nome Auditor:", X + 79.5, 31.4, 8.5, { neg: true }); if (!branco) txt(cortar(limpar(auditor), 10, 68), X + 79.5, 38.4, 10);
    txt("Data:", X + 150.5, 31.4, 8.5, { neg: true }); if (!branco) txt(formatarData(data), X + 150.5, 38.4, 10);
    // tabela
    const y0 = 45, hc = 6, hl = 7;
    ret(X, y0, LARG, hc, CINZA);
    let x = X; const xs = COLUNAS.map(([nome, w]) => { const c = { x, w }; txt(nome, x + w / 2, y0 + 4.2, 8, { al: "middle", cor: "#FFFFFF" }); x += w; return c; });
    const fim = y0 + hc + hl * FOLHA.linhas;
    ret(X, y0 + hc, LARG, fim - y0 - hc); xs.slice(1).forEach((c) => lin(c.x, y0 + hc, c.x, fim));
    for (let i = 0; i < FOLHA.linhas; i++) {
      const y = y0 + hc + hl * i, it = lista[p * FOLHA.linhas + i], m = (c) => xs[c].x + xs[c].w / 2;
      if (i) lin(X, y, X + LARG, y);
      txt(p * FOLHA.linhas + i + 1, m(0), y + 4.6, 7.5, { neg: true, al: "middle" });
      if (!it) continue;
      txt(SETOR_FOLHA, m(1), y + 4.7, 9, { al: "middle" });
      const d = linhasDescricao(it.nome);
      d.linhas.forEach((l, k) => txt(l, xs[2].x + 1.5, d.linhas.length === 1 ? y + 4.7 : y + 3 + k * 2.9, d.tam));
      txt(formatarData(it.validade), m(3), y + 4.7, 9, { al: "middle" });
      txt(it.porPeso ? textoQuantidade(it) : it.quantidade || 1, m(4), y + 4.7, 9, { al: "middle" });
    }
    // assinaturas
    lin(X, 281, X + 58, 281, 0.5); txt("Encarregado Setor/ Gerência", X + 29, 285, 9.5, { neg: true, al: "middle" });
    lin(X + LARG - 63, 281, X + LARG, 281, 0.5); txt("Prevenção de Perdas", X + LARG - 31.5, 285, 9.5, { neg: true, al: "middle" });
    if (total > 1) txt(`Folha ${p + 1} de ${total}`, 105, 291, 7.5, { al: "middle" });
    return f;
  });
}

async function gerarPDFRegistro(dados) {
  const { default: jsPDF } = await import("jspdf");
  const doc = new jsPDF({ unit: "mm", format: "a4" });
  montarFolhas(dados).forEach((formas, i) => {
    if (i) doc.addPage();
    formas.forEach((o) => {
      if (o.t === "ret") { doc.setDrawColor("#333333"); doc.setLineWidth(0.25); if (o.fundo) doc.setFillColor(o.fundo); doc.rect(o.x, o.y, o.w, o.h, o.fundo ? "FD" : "S"); }
      else if (o.t === "lin") { doc.setDrawColor("#333333"); doc.setLineWidth(o.esp); doc.line(o.x1, o.y1, o.x2, o.y2); }
      else if (o.t === "img") { const p = doc.getImageProperties(o.src), k = Math.min(o.w / p.width, o.h / p.height); doc.addImage(o.src, o.x + (o.w - p.width * k) / 2, o.y + (o.h - p.height * k) / 2, p.width * k, p.height * k); }
      else { doc.setFont("helvetica", o.neg ? "bold" : "normal"); doc.setFontSize(o.tam); doc.setTextColor(o.cor); doc.text(o.s, o.x, o.y, { align: o.al === "middle" ? "center" : "left" }); }
    });
  });
  return doc;
}

export { FOLHA, gerarPDFRegistro, linhasDescricao, montarFolhas };
