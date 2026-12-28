// MODO SIMPLES (2026-12-28, pedido do dono): uma tela só para lançar. Código de barras, foto, nome, quantidade e validade.
// Liga/desliga em lib/constantes.js (MODO_SIMPLES). As telas completas (Confirmar.jsx e Lancamento.jsx) continuam intactas.
import { useState, useEffect, useMemo, useRef } from "react";
import { Barcode, Bell, Camera, Check, Images, Loader2, Minus, Plus, ShieldAlert } from "lucide-react";
import { CampoData } from "../componentes/CampoData";
import { Thumb } from "../componentes/ItemCards";
import { BLUE, BLUE_DARK, BLUE_SOFT, RED, RED_DARK, RED_SOFT, SETOR_PADRAO_SIMPLES } from "../lib/constantes";
import { diasRestantes, formatarData } from "../lib/formatos";
import { guardaVoltar } from "../lib/gestos";
import { buscarProdutoPorCodigo } from "../lib/notificacoes";
import { alertasSimples, alternarAlerta, avaliarLancamentoSimples, codigoNoFim, dataSuspeita, DIAS_ALERTA, diasQueCabem, ehVencido, gravarAlertaPreferido, lerAlertaPreferido, lerQuantidade, trocarMedida } from "../lib/simples";
import { codigoVisivel, compressImage, formatarNomeProfissional, sanitizarTexto } from "../lib/utilidades";

function LancamentoSimples({ T, product, barcode, conhecido, editing, items, setorDaPessoa, onBipar, onCancel, onSave }) {
  const [nome, setNome] = useState(product.nome || "");
  const [foto, setFoto] = useState(product.foto || null);
  const pesoInicial = !!(editing || items.find((i) => i.barcode === barcode))?.porPeso; // o mesmo produto já lançado em quilo volta em quilo
  const [porPeso, setPorPeso] = useState(pesoInicial);
  const qtdInicial = editing ? String(editing.quantidade || 1).replace(".", ",") : "1";
  const [base, setBase] = useState({ nome: product.nome || "", foto: product.foto || null }); // o que veio pronto (cadastro ou internet), para saber se a pessoa mexeu
  const [quantidade, setQuantidade] = useState(qtdInicial);
  const [validade, setValidade] = useState(editing ? editing.validade || "" : "");
  const [dias, setDias] = useState(editing ? [editing.diasAlerta, ...(editing.diasAlertaExtras || [])].filter(Boolean) : lerAlertaPreferido()); // null = automático
  const [mexeuAlerta, setMexeuAlerta] = useState(false);
  const [confirmarDup, setConfirmarDup] = useState(false);
  const [carregandoFoto, setCarregandoFoto] = useState(false);
  const [erroFoto, setErroFoto] = useState(false);
  const interno = /^(int|bal):/.test(String(barcode || ""));
  const [buscando, setBuscando] = useState(!conhecido && !editing && !product.nome && !interno);
  const salvandoRef = useRef(false);
  const cameraRef = useRef(null), galeriaRef = useRef(null);

  // produto que ainda não está no app: tenta achar nome e foto pelo código (sem apagar o que a pessoa já digitou)
  useEffect(() => {
    if (!buscando) return undefined;
    let vivo = true;
    const limite = setTimeout(() => { if (vivo) setBuscando(false); }, 8000); // rede lenta não prende a tela
    buscarProdutoPorCodigo(barcode).then((r) => {
      if (!vivo) return;
      if (r) { const n0 = formatarNomeProfissional(r.nome); setBase({ nome: n0, foto: r.foto || null }); setNome((n) => n || n0); if (r.foto) setFoto((f) => f || r.foto); }
      setBuscando(false);
    });
    return () => { vivo = false; clearTimeout(limite); };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const { opcoes } = useMemo(() => alertasSimples(validade), [validade]);
  // `dias` guarda a escolha inteira; o que não cabe antes do vencimento só fica de fora deste lançamento (não se perde da preferência)
  const manterDias = !!editing && !mexeuAlerta && validade === editing.validade && dias.length > 0; // editou outra coisa: os avisos ficam como estavam
  const diasEf = manterDias ? [...dias].sort((a, b) => b - a) : diasQueCabem(dias, validade);
  const alternarDia = (n) => { const novo = alternarAlerta(dias, n, validade); if (novo) { setMexeuAlerta(true); setDias(novo); } };
  const semAlerta = !!validade && (ehVencido(validade) || diasRestantes(validade) === 0); // vencido ou vence hoje: não há o que avisar antes

  const av = avaliarLancamentoSimples({ nome, quantidade, porPeso, validade, validadeAnterior: editing?.validade });
  const repetido = !editing && !!validade && items.some((i) => i.barcode === barcode && i.validade === validade);
  const suspeita = dataSuspeita(validade) && validade !== editing?.validade;
  useEffect(() => { setConfirmarDup(false); }, [validade, quantidade, porPeso]);

  const sujo = validade !== (editing?.validade || "") || nome !== base.nome || (foto || null) !== base.foto || quantidade !== qtdInicial || porPeso !== pesoInicial || (!!editing && mexeuAlerta);
  useEffect(() => {
    guardaVoltar.fn = () => salvandoRef.current || !sujo || window.confirm("Sair e perder o que você digitou?");
    return () => { guardaVoltar.fn = null; };
  }, [sujo]);
  const cancelar = () => { if (sujo && !window.confirm("Descartar o que você digitou?")) return; onCancel(); };

  async function escolherFoto(e) {
    const arq = e.target.files && e.target.files[0]; e.target.value = "";
    if (!arq) return;
    setCarregandoFoto(true); setErroFoto(false);
    try { setFoto(await compressImage(arq)); } catch { setErroFoto(true); }
    setCarregandoFoto(false);
  }
  const passo = (n) => setQuantidade((t) => {
    const q = lerQuantidade(t, porPeso) || 0;
    return porPeso ? String(Math.min(9999, Math.max(0.1, Math.round((q + n * 0.1) * 1000) / 1000))).replace(".", ",") : String(Math.min(99999, Math.max(1, q + n)));
  });
  const escolherMedida = (peso) => { if (peso === porPeso) return; setQuantidade((t) => trocarMedida(t, peso)); setPorPeso(peso); };

  // coletor com o cursor num campo: o código não vira quantidade nem nome
  const campoRef = useRef({ timer: null, antes: "" });
  useEffect(() => () => clearTimeout(campoRef.current.timer), []);
  function aoDigitar(texto, anterior, gravar) {
    const c = campoRef.current;
    if (!c.timer || texto.length <= anterior.length || (texto.length - anterior.length > 6 && codigoNoFim(texto))) c.antes = anterior; // começou agora, trocou o campo inteiro ou o código entrou de uma vez
    gravar(texto);
    clearTimeout(c.timer);
    const inteiro = (codigoNoFim(texto)?.codigo.length || 0) === 13; // código menor pode ser só o começo de um EAN-13 que ainda está chegando
    c.timer = setTimeout(() => { c.timer = null; const lido = codigoNoFim(texto); if (lido && texto.length - c.antes.length >= 7) { gravar(lido.resto || c.antes); onBipar(lido.codigo); } }, inteiro ? 160 : 700);
  }

  function salvar() {
    if (!av.ok || carregandoFoto || salvandoRef.current) return;
    if (campoRef.current.timer && codigoNoFim(nome)) return; // acabou de bipar com o cursor no nome: o código ainda vai sair do campo
    if ((repetido || suspeita) && !confirmarDup) { setConfirmarDup(true); return; }
    salvandoRef.current = true;
    if (mexeuAlerta && !editing && !semAlerta) gravarAlertaPreferido(dias);
    onSave({
      produto: { nome: nome.trim() === (product.nome || "").trim() ? product.nome : formatarNomeProfissional(nome.trim()), foto, setor: product.setor || setorDaPessoa || SETOR_PADRAO_SIMPLES, subsetor: product.subsetor || null },
      dados: { validade, quantidade: lerQuantidade(quantidade, porPeso), porPeso, diasAlerta: diasEf[0], diasAlertaExtras: diasEf.slice(1) },
    });
  }

  const rotulo = "text-[0.8125rem] font-bold mb-2 block";
  const caixa = { background: T.inputBg, color: T.text, borderColor: T.inputBorder };
  const cartao = { background: T.card };
  return (
    <div className="px-4 pt-4 flex flex-col gap-3">
      <section style={cartao} className="rounded-[24px] p-4 shadow-lg shadow-black/5">
        <div className="flex gap-3.5">
          <Thumb foto={foto} size={92} rounded="rounded-[20px]" />
          <div className="min-w-0 flex-1 flex flex-col justify-center gap-2">
            <p style={{ color: T.subtext }} className="text-[0.8125rem] font-mono font-semibold flex items-center gap-1.5 break-all"><Barcode size={14} className="shrink-0" /> {codigoVisivel(barcode)}</p>
            <div className="flex gap-2">
              <button type="button" onClick={() => cameraRef.current?.click()} disabled={carregandoFoto} style={{ background: BLUE_SOFT, color: BLUE_DARK }} className="flex-1 min-h-[2.75rem] rounded-xl text-[0.8125rem] font-bold flex items-center justify-center gap-1.5 active:scale-[.97] transition-transform">
                {carregandoFoto ? <Loader2 size={15} className="animate-spin" /> : <Camera size={15} />} {foto ? "Trocar foto" : "Tirar foto"}
              </button>
              <button type="button" onClick={() => galeriaRef.current?.click()} disabled={carregandoFoto} aria-label="Escolher foto da galeria" style={{ background: T.chipBg, color: T.text }} className="w-11 min-h-[2.75rem] rounded-xl flex items-center justify-center active:scale-[.97] transition-transform"><Images size={16} /></button>
            </div>
          </div>
        </div>
        {erroFoto && <p role="alert" style={{ color: RED_DARK }} className="text-[0.75rem] font-semibold mt-2">Não consegui usar essa foto. Tente de novo.</p>}
        <input ref={cameraRef} type="file" accept="image/*" capture="environment" className="hidden" onChange={escolherFoto} />
        <input ref={galeriaRef} type="file" accept="image/*" className="hidden" onChange={escolherFoto} />
        <label className="block mt-4">
          <span className={rotulo}>Nome do produto</span>
          <input value={nome} maxLength={120} onChange={(e) => aoDigitar(sanitizarTexto(e.target.value, 120), nome, setNome)} placeholder={buscando ? "Procurando o nome…" : "Ex.: Iogurte Batavo morango"} enterKeyHint="done"
            style={caixa} className="w-full border rounded-xl px-3.5 py-3 text-base outline-none focus:ring-2" />
        </label>
      </section>

      <section style={cartao} className="rounded-[24px] p-4 shadow-lg shadow-black/5 flex flex-col gap-4">
        <div>
          <span className={rotulo}>Quando vence</span>
          <CampoData T={T} value={validade} onChange={setValidade} style={{ ...caixa, boxSizing: "border-box", maxWidth: "100%" }} className="w-full min-w-0 border rounded-xl px-3.5 py-3 text-base outline-none focus:ring-2" />
        </div>
        <div>
          <div className="flex items-center justify-between gap-3 mb-2">
            <label htmlFor="qtd-simples" className="text-[0.8125rem] font-bold">{porPeso ? "Peso (kg)" : "Quantidade"}</label>
            <div role="group" aria-label="Medida" style={{ background: T.chipBg }} className="flex p-1 rounded-xl">
              {[[false, "Unidade"], [true, "Quilo (kg)"]].map(([p, r]) => <button key={r} type="button" aria-pressed={porPeso === p} onClick={() => escolherMedida(p)} style={porPeso === p ? { background: BLUE, color: "#fff" } : { color: T.text }} className="min-h-[2.5rem] px-3.5 rounded-[0.625rem] text-[0.8125rem] font-bold transition-colors">{r}</button>)}
            </div>
          </div>
          <div className="flex items-stretch gap-2">
            <button type="button" onClick={() => passo(-1)} aria-label="Diminuir" style={{ background: T.chipBg, color: T.text }} className="w-14 rounded-xl flex items-center justify-center active:scale-[.97] transition-transform"><Minus size={18} /></button>
            <input id="qtd-simples" value={quantidade} inputMode={porPeso ? "decimal" : "numeric"} maxLength={18} onFocus={(e) => e.target.select()} onChange={(e) => aoDigitar(e.target.value.replace(porPeso ? /[^\d.,]/g : /\D/g, "").slice(0, 18), quantidade, setQuantidade)}
              style={caixa} className="flex-1 min-w-0 border rounded-xl px-3 py-3 text-xl font-extrabold text-center tabular-nums outline-none focus:ring-2" />
            <button type="button" onClick={() => passo(1)} aria-label="Aumentar" style={{ background: T.chipBg, color: T.text }} className="w-14 rounded-xl flex items-center justify-center active:scale-[.97] transition-transform"><Plus size={18} /></button>
          </div>
        </div>
        {!semAlerta && (
          <div role="group" aria-label="Avisar quantos dias antes de vencer">
            <span className={`${rotulo} flex items-center gap-1.5`}><Bell size={15} color={T.subtext} className="shrink-0" /> Avisar quantos dias antes</span>
            <div className="grid grid-cols-4 gap-2">
              {DIAS_ALERTA.map((n) => {
                const cabe = opcoes.includes(n), ativo = diasEf.includes(n);
                return <button key={n} type="button" disabled={!cabe} aria-pressed={ativo} aria-label={`${n} dia${n === 1 ? "" : "s"} antes`} onClick={() => alternarDia(n)} style={ativo ? { background: BLUE, color: "#fff" } : { background: T.chipBg, color: T.text }} className="min-h-[2.75rem] rounded-xl text-sm font-bold disabled:opacity-35 active:scale-[.97] transition-transform">{n} dia{n === 1 ? "" : "s"}</button>;
              })}
            </div>
            <p style={{ color: T.subtext }} className="text-[0.75rem] mt-2">{opcoes.length < DIAS_ALERTA.length ? "Os dias apagados não cabem antes do vencimento." : "Pode marcar mais de um."}{editing ? "" : " O app lembra a sua escolha."}</p>
          </div>
        )}
      </section>

      {av.aviso && <p role="alert" style={{ background: RED_SOFT, color: RED_DARK }} className="rounded-2xl px-4 py-3 text-[0.8125rem] font-semibold flex gap-2"><ShieldAlert size={17} className="shrink-0 mt-0.5" /> {av.aviso}</p>}
      {repetido && <p role="alert" style={{ background: "#FFF4E0", color: "#7A4B00" }} className="rounded-2xl px-4 py-3 text-[0.8125rem] font-semibold">Este produto já está lançado com a validade {formatarData(validade)}. {confirmarDup ? "Toque de novo para lançar mais um mesmo assim." : "Confira se não é o mesmo."}</p>}
      {suspeita && av.ok && <p role="alert" style={{ background: "#FFF4E0", color: "#7A4B00" }} className="rounded-2xl px-4 py-3 text-[0.8125rem] font-semibold">Essa data é de {Math.abs(diasRestantes(validade))} dias atrás. Confira o ano. {confirmarDup ? "Se está certo, toque de novo." : ""}</p>}
      {!av.ok && <p role="status" style={{ color: T.subtext }} className="text-[0.8125rem] font-semibold text-center">{av.motivo}</p>}

      <div className="flex gap-2">
        <button type="button" onClick={cancelar} style={{ color: T.subtext, background: T.card }} className="flex-1 min-h-[3.25rem] rounded-2xl text-sm font-bold">Cancelar</button>
        <button type="button" disabled={!av.ok || carregandoFoto} onClick={salvar} style={{ background: av.ok && !carregandoFoto ? `linear-gradient(135deg, ${RED} 0%, ${RED_DARK} 100%)` : "#8A94A6" }} className="flex-[2] min-h-[3.25rem] rounded-2xl text-base font-extrabold text-white flex items-center justify-center gap-2 active:scale-[.98] transition-transform">
          <Check size={18} /> {editing && !confirmarDup ? "Salvar" : confirmarDup && editing ? "Salvar mesmo assim" : confirmarDup ? "Lançar mesmo assim" : "Lançar"}
        </button>
      </div>
    </div>
  );
}

export { LancamentoSimples };
