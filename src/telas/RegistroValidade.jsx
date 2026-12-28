// Pasta "Registro": exporta os lançamentos na folha oficial de registro de validade (ver lib/folhaRegistro.js).
import { useEffect, useMemo, useRef, useState } from "react";
import { Download, ImagePlus, Loader2, PenLine, Share2 } from "lucide-react";
import { BLUE, BLUE_DARK, RED, RED_DARK } from "../lib/constantes";
import { FOLHA, gerarPDFRegistro, montarFolhas } from "../lib/folhaRegistro";
import { hojeISOLocal } from "../lib/formatos";
import { ehVencido } from "../lib/simples";
import { compressImage, sanitizarTexto } from "../lib/utilidades";

const CHAVE_LOGO = "avdc_logo_folha"; // logo da empresa escolhida pela pessoa, só neste aparelho
const lerLogo = () => { try { const v = localStorage.getItem(CHAVE_LOGO) || ""; return /^data:image\//.test(v) ? v : ""; } catch { return ""; } };

function Folha({ formas }) {
  return (
    <svg viewBox={`0 0 ${FOLHA.largura} ${FOLHA.altura}`} role="img" aria-label="Prévia da folha de registro de validade" className="w-full h-auto block bg-white rounded-lg shadow-lg shadow-black/10" fontFamily="Helvetica, Arial, sans-serif">
      {formas.map((o, i) => o.t === "ret" ? <rect key={i} x={o.x} y={o.y} width={o.w} height={o.h} fill={o.fundo || "none"} stroke="#333" strokeWidth={0.25} />
        : o.t === "lin" ? <line key={i} x1={o.x1} y1={o.y1} x2={o.x2} y2={o.y2} stroke="#333" strokeWidth={o.esp} />
        : o.t === "img" ? <image key={i} href={o.src} x={o.x} y={o.y} width={o.w} height={o.h} preserveAspectRatio="xMidYMid meet" />
        : <text key={i} x={o.x} y={o.y} fontSize={o.tam * 0.3528} fontWeight={o.neg ? 700 : 400} textAnchor={o.al} fill={o.cor}>{o.s}</text>)}
    </svg>
  );
}

function RegistroValidadeView({ T, items, nomeUsuario, showToast }) {
  const [data, setData] = useState(hojeISOLocal);
  useEffect(() => { // virou o dia com a tela aberta: refaz as listas e a data da folha
    const conferir = () => setData(hojeISOLocal());
    const t = setInterval(conferir, 30000);
    document.addEventListener("visibilitychange", conferir);
    return () => { clearInterval(t); document.removeEventListener("visibilitychange", conferir); };
  }, []);
  const vencidos = useMemo(() => items.filter((i) => i.validade && ehVencido(i.validade)), [items, data]);
  const aVencer = useMemo(() => items.filter((i) => i.validade && !ehVencido(i.validade)), [items, data]);
  const [tipo, setTipo] = useState(null); // null = o app escolhe
  const branco = tipo === "branco";
  const vencido = (tipo ?? (aVencer.length || !vencidos.length ? "a_vencer" : "vencido")) === "vencido";
  const itens = vencido ? vencidos : aVencer;
  const [auditor, setAuditor] = useState(nomeUsuario || "");
  const [logo, setLogo] = useState(lerLogo);
  const [gerando, setGerando] = useState(false);
  const logoRef = useRef(null);
  const dados = { itens, vencido, auditor, data, logo, branco };
  const pronto = branco || itens.length > 0;
  const folhas = montarFolhas(dados);
  const podeCompartilhar = typeof navigator !== "undefined" && !!navigator.canShare && (() => { try { return navigator.canShare({ files: [new File(["x"], "x.pdf", { type: "application/pdf" })] }); } catch { return false; } })();

  async function exportar(compartilhar) {
    if (gerando || !pronto) return;
    setGerando(true);
    try {
      const doc = await gerarPDFRegistro(dados);
      const nome = branco ? "registro-validade-em-branco.pdf" : `registro-validade-${vencido ? "vencidos" : "a-vencer"}-${data}.pdf`;
      if (compartilhar) {
        try { await navigator.share({ files: [new File([doc.output("blob")], nome, { type: "application/pdf" })] }); setGerando(false); return; }
        catch (e) { if (e && e.name === "AbortError") { setGerando(false); return; } } // não deu para compartilhar: baixa
      }
      doc.save(nome);
      showToast?.("Folha pronta em PDF.", "ok");
    } catch (e) { console.error("registro PDF", e); showToast?.("Não foi possível gerar a folha. Confira a internet e tente de novo.", "erro"); }
    setGerando(false);
  }
  async function escolherLogo(e) {
    const arq = e.target.files && e.target.files[0]; e.target.value = "";
    if (!arq) return;
    try { const d = await compressImage(arq, 600, 0.85); setLogo(d); try { localStorage.setItem(CHAVE_LOGO, d); } catch { /* sem espaço: vale só agora */ } }
    catch { showToast?.("Não foi possível ler essa imagem.", "erro"); }
  }
  const tirarLogo = () => { setLogo(""); try { localStorage.removeItem(CHAVE_LOGO); } catch { /* ok */ } };

  return (
    <div className="px-4 pt-4 pb-6 lg:px-0 flex flex-col gap-4 lg:grid lg:grid-cols-[360px_minmax(0,1fr)] lg:gap-6 lg:items-start">
      <section style={{ background: T.card }} className="rounded-[24px] p-4 shadow-lg shadow-black/5 flex flex-col gap-4">
        <div>
          <h2 className="text-[1.125rem] font-extrabold leading-tight">Registro de validade</h2>
          <p style={{ color: T.subtext }} className="text-[0.8125rem] mt-1">{branco ? "Folha vazia para imprimir e preencher à mão." : "Os lançamentos já saem na folha, separados pela data de hoje."}</p>
        </div>
        <div className="grid grid-cols-2 gap-2" role="group" aria-label="Tipo de folha">
          {[["a_vencer", "A vencer", aVencer.length, BLUE], ["vencido", "Vencidos", vencidos.length, RED_DARK]].map(([id, r, n, cor]) => {
            const ativo = !branco && vencido === (id === "vencido");
            return <button key={id} type="button" aria-pressed={ativo} onClick={() => setTipo(id)} style={ativo ? { background: cor, color: "#fff" } : { background: T.chipBg, color: T.text }} className="min-h-[3.5rem] rounded-2xl text-sm font-bold active:scale-[.98] transition-transform"><span className="block text-xl font-extrabold leading-none tabular-nums">{n}</span>{r}</button>;
          })}
          <button type="button" aria-pressed={branco} onClick={() => setTipo("branco")} style={branco ? { background: BLUE_DARK, color: "#fff" } : { background: T.chipBg, color: T.text }} className="col-span-2 min-h-[3rem] rounded-2xl text-sm font-bold flex items-center justify-center gap-2 active:scale-[.98] transition-transform"><PenLine size={16} /> Em branco, para anotar</button>
        </div>
        {branco ? <p style={{ color: T.subtext }} className="text-[0.8125rem]">Sai com 30 linhas. Para mais folhas, escolha o número de cópias na impressora.</p> : <label className="block">
          <span className="text-[0.8125rem] font-bold mb-2 block">Nome do auditor</span>
          <input value={auditor} maxLength={32} onChange={(e) => setAuditor(sanitizarTexto(e.target.value, 32))} style={{ background: T.inputBg, color: T.text, borderColor: T.inputBorder }} className="w-full border rounded-xl px-3.5 py-3 text-base outline-none focus:ring-2" />
        </label>}
        <div className="flex gap-2">
          <button type="button" disabled={gerando || !pronto} onClick={() => exportar(false)} style={{ background: `linear-gradient(135deg, ${RED} 0%, ${RED_DARK} 100%)` }} className="flex-1 min-h-[3.25rem] rounded-2xl text-white text-base font-extrabold flex items-center justify-center gap-2 disabled:opacity-45 active:scale-[.98] transition-transform">
            {gerando ? <Loader2 size={18} className="animate-spin" /> : <Download size={18} />} Baixar PDF
          </button>
          {podeCompartilhar && <button type="button" disabled={gerando || !pronto} onClick={() => exportar(true)} aria-label="Compartilhar folha" style={{ background: BLUE_DARK, color: "#fff" }} className="w-14 min-h-[3.25rem] rounded-2xl flex items-center justify-center disabled:opacity-45 active:scale-[.98] transition-transform"><Share2 size={18} /></button>}
        </div>
        {!pronto && <p role="status" style={{ color: T.subtext }} className="text-[0.8125rem] font-semibold">Nenhum produto {vencido ? "vencido" : "a vencer"} lançado ainda.</p>}
        <div className="flex flex-wrap items-center gap-x-3 text-[0.8125rem] font-bold">
          <button type="button" onClick={() => logoRef.current?.click()} style={{ color: BLUE }} className="min-h-[2.5rem] flex items-center gap-1.5"><ImagePlus size={15} /> {logo ? "Trocar logo" : "Usar outra logo"}</button>
          {logo && <button type="button" onClick={tirarLogo} style={{ color: T.subtext }} className="min-h-[2.5rem]">Voltar para a do Grupo Zonta</button>}
          <input ref={logoRef} type="file" accept="image/*" className="hidden" onChange={escolherLogo} />
        </div>
      </section>
      <div className="flex flex-col gap-4 max-w-[820px]">{folhas.map((f, i) => <Folha key={i} formas={f} />)}</div>
    </div>
  );
}

export { RegistroValidadeView };
