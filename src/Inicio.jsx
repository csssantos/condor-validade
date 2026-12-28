// Palco da tela inicial (celular), no mesmo estilo da tela de carregamento: degradê azul da marca, anel de status,
// vidro e animações. Só aparência: os números vêm prontos do HomeView (App.jsx).
import React, { useEffect, useMemo, useRef, useState } from "react";
import { motion, useReducedMotion } from "framer-motion";
import { AlertTriangle, Bell, BellOff, CheckCircle2, RefreshCw } from "lucide-react";
import { FUNDO_MARCA } from "./TelasEntrada";

const VERM = "#E31E24", AMBAR = "#F5A524", VERDE = "#34C77B";
const FUNDO_EMERGENCIA = "radial-gradient(120% 85% at 50% 0%, #D6262B 0%, #8E1418 45%, #3A070A 100%)";
const VIDRO = { background: "rgba(255,255,255,.13)", backdropFilter: "blur(14px)", WebkitBackdropFilter: "blur(14px)", border: "1px solid rgba(255,255,255,.22)" };

// número que "sobe" até o valor final
function useContagem(alvo, ms = 900) {
  const reduzir = useReducedMotion();
  const [v, setV] = useState(reduzir ? alvo : 0);
  const ant = useRef(reduzir ? alvo : 0);
  useEffect(() => {
    if (reduzir) { setV(alvo); ant.current = alvo; return; }
    const de = ant.current, ini = performance.now();
    let raf;
    const passo = (t) => {
      const p = Math.min(1, (t - ini) / ms);
      const e = 1 - Math.pow(1 - p, 3);
      setV(de + (alvo - de) * e);
      if (p < 1) raf = requestAnimationFrame(passo); else ant.current = alvo;
    };
    raf = requestAnimationFrame(passo);
    return () => cancelAnimationFrame(raf);
  }, [alvo, ms, reduzir]);
  return v;
}

function Anel({ vencidos, alerta, ok, total, children }) {
  const R = 100, C = 2 * Math.PI * R, GAP = total > 0 ? 7 : 0;
  const segs = useMemo(() => {
    if (!total) return [];
    const partes = [[vencidos, VERM], [alerta, AMBAR], [ok, VERDE]].filter(([n]) => n > 0);
    let inicio = 0;
    return partes.map(([n, cor]) => {
      const len = Math.max(2, (n / total) * C - (partes.length > 1 ? GAP : 0));
      const seg = { len, cor, inicio };
      inicio += (n / total) * C;
      return seg;
    });
  }, [vencidos, alerta, ok, total, C, GAP]);
  return (
    <div className="relative h-[250px] w-[250px] mx-auto flex items-center justify-center">
      {/* régua de dias girando devagar, como na tela de carregamento */}
      <motion.svg aria-hidden viewBox="0 0 250 250" className="absolute inset-0" animate={{ rotate: -360 }} transition={{ duration: 60, repeat: Infinity, ease: "linear" }}>
        <circle cx="125" cy="125" r="121" fill="none" stroke="rgba(255,255,255,.26)" strokeWidth="5" strokeDasharray="1.4 8.6" />
      </motion.svg>
      <svg aria-hidden viewBox="0 0 250 250" className="absolute inset-0" style={{ transform: "rotate(-90deg)" }}>
        <circle cx="125" cy="125" r={R} fill="none" stroke="rgba(255,255,255,.14)" strokeWidth="13" />
        {segs.map((s, k) => (
          <motion.circle key={k} cx="125" cy="125" r={R} fill="none" stroke={s.cor} strokeWidth="13" strokeLinecap="round"
            strokeDasharray={`${s.len} ${C - s.len}`} strokeDashoffset={-s.inicio} style={{ filter: `drop-shadow(0 0 6px ${s.cor}88)` }}
            initial={{ strokeDasharray: `0 ${C}` }} animate={{ strokeDasharray: `${s.len} ${C - s.len}` }} transition={{ duration: 1.1, delay: 0.25 + k * 0.18, ease: "easeOut" }} />
        ))}
      </svg>
      <div className="relative text-center px-5 max-w-[190px]">{children}</div>
    </div>
  );
}

function Pilula({ rotulo, valor, cor, atraso }) {
  const n = useContagem(valor, 800);
  return (
    <motion.div initial={{ opacity: 0, y: 14 }} animate={{ opacity: 1, y: 0 }} transition={{ type: "spring", stiffness: 300, damping: 22, delay: atraso }}
      style={VIDRO} className="rounded-[22px] py-3 px-2 text-center">
      <p className="text-[1.5rem] font-extrabold leading-none tabular-nums">{Math.round(n)}</p>
      <p className="text-[0.75rem] font-semibold mt-1.5 flex items-center justify-center gap-1.5 text-white/85">
        <span className="h-2 w-2 rounded-full" style={{ background: cor, boxShadow: `0 0 8px ${cor}` }} />{rotulo}
      </p>
    </motion.div>
  );
}

export function PalcoInicio({
  simples, logo, nome, loja, valorNum, formatarMoeda, vencidos, alerta, total, emergencia, onEmergencia, notifOk, onNotif, dark, onTema, atualizacaoPendente, onAtualizacao,
}) {
  const reduzir = useReducedMotion();
  const conteudoRef = useRef(null);
  // ao rolar, o topo (anel e saudação) fica parado, encolhe e esmaece enquanto a parte de baixo (cards e produtos) desliza por cima dele
  useEffect(() => {
    const rolagem = document.getElementById("root"), el = conteudoRef.current;
    if (reduzir || !rolagem || !el) return undefined;
    let quadro = 0;
    const aplicar = () => {
      quadro = 0;
      const p = Math.min(1, Math.max(0, rolagem.scrollTop) / 320);
      el.style.transform = p > 0 ? `translate3d(0, ${(-p * 28).toFixed(1)}px, 0) scale(${(1 - p * 0.1).toFixed(3)})` : "";
      el.style.opacity = p > 0 ? String((1 - p * 0.9).toFixed(3)) : "";
      el.style.pointerEvents = p > 0.5 ? "none" : ""; // coberto pela folha: não recebe toque
      // totalmente atrás: sai do foco/leitor de tela. NÃO usar visibility:hidden aqui: no Safari do iPhone a camada não é
      // repintada ao voltar (o círculo sumia por ~10 s ao subir). inert + aria-hidden fazem o mesmo sem tirar a camada da tela.
      const oculto = p >= 1;
      if ("inert" in el && el.inert !== oculto) el.inert = oculto;
      if (oculto) el.setAttribute("aria-hidden", "true"); else el.removeAttribute("aria-hidden");
    };
    const aoRolar = () => { if (!quadro) quadro = requestAnimationFrame(aplicar); };
    rolagem.addEventListener("scroll", aoRolar, { passive: true });
    aplicar();
    return () => { rolagem.removeEventListener("scroll", aoRolar); if (quadro) cancelAnimationFrame(quadro); el.style.transform = ""; el.style.opacity = ""; el.style.pointerEvents = ""; el.inert = false; el.removeAttribute("aria-hidden"); };
  }, [reduzir]);
  const ok = Math.max(0, total - vencidos - alerta);
  const valor = useContagem(simples ? vencidos + alerta : valorNum, 1100);
  const primeiroNome = String(nome || "").trim().split(/\s+/)[0];
  const hojeTxt = new Date().toLocaleDateString("pt-BR", { weekday: "long", day: "numeric", month: "long" });
  const hoje = hojeTxt.charAt(0).toUpperCase() + hojeTxt.slice(1);
  const atencao = vencidos + alerta;
  // o valor tem que caber dentro do anel (~170px): quanto mais dígitos, menor a letra
  const textoValor = formatarMoeda(valor);
  const tamanhoValor = Math.max(17, Math.min(32, Math.floor(168 / (formatarMoeda(valorNum).length * 0.58))));
  const recado = emergencia ? "Emergência: só o que vence em até 2 dias"
    : vencidos > 0 ? (vencidos > 1 ? `${vencidos} vencidos pedem ação agora` : "1 vencido pede ação agora")
    : alerta > 0 ? `${alerta} perto de vencer`
    : total > 0 ? "Tudo sob controle" : simples ? "Bipe o primeiro produto" : "Nenhum produto monitorado ainda";
  const BotaoVidro = ({ onClick, label, children, ativo }) => (
    <motion.button type="button" onClick={onClick} aria-label={label} aria-pressed={ativo} whileTap={{ scale: 0.88 }}
      style={ativo ? { background: "#fff", color: VERM, border: "1px solid #fff" } : VIDRO} className="h-10 w-10 rounded-full flex items-center justify-center text-white shrink-0">{children}</motion.button>
  );

  return (
    <section className={`${reduzir ? "relative" : "sticky top-0"} overflow-hidden text-white pb-12 transition-colors`} style={{ background: emergencia ? FUNDO_EMERGENCIA : FUNDO_MARCA, isolation: "isolate" }}>
      <div aria-hidden className="absolute inset-0 opacity-[.13]" style={{ backgroundImage: "radial-gradient(#fff 1px, transparent 1.4px)", backgroundSize: "22px 22px" }} />
      {!reduzir && [
        { c: "#2E86F0", s: 280, x: "-22%", y: "-10%", dx: 30, dy: 24, d: 12 },
        { c: emergencia ? "#FF6A3D" : "#34C77B", s: 190, x: "68%", y: "30%", dx: -24, dy: 30, d: 14 },
      ].map((b, k) => (
        <motion.div key={k} aria-hidden style={{ width: b.s, height: b.s, left: b.x, top: b.y, background: b.c, filter: "blur(70px)", opacity: 0.26 }} className="absolute rounded-full"
          animate={{ x: [0, b.dx, 0], y: [0, b.dy, 0] }} transition={{ duration: b.d, repeat: Infinity, ease: "easeInOut" }} />
      ))}

      <div ref={conteudoRef} style={{ transformOrigin: "50% 0", willChange: reduzir ? undefined : "transform, opacity" }} className="relative px-4 pt-[calc(env(safe-area-inset-top)+0.9rem)]">
        {/* topo: logo + ações */}
        <div className="flex items-center justify-between">
          <motion.div initial={{ scale: 0.7, opacity: 0 }} animate={{ scale: 1, opacity: 1 }} transition={{ type: "spring", stiffness: 300, damping: 18 }}
            className="bg-white rounded-2xl h-11 px-3.5 flex items-center shadow-lg shadow-black/20">
            <img src={logo} alt="Bipi Validade" className="h-[30px] w-auto" />
          </motion.div>
          <div className="flex items-center gap-2">
            {atualizacaoPendente && (
              <motion.button type="button" onClick={onAtualizacao} initial={{ scale: 0 }} animate={{ scale: 1 }} whileTap={{ scale: 0.88 }} aria-label="Há uma atualização do app. Toque para atualizar." className="relative h-10 w-10 rounded-full flex items-center justify-center bg-white shrink-0" style={{ color: "#0B4F9E" }}>
                <RefreshCw size={17} />
                <span className="absolute -top-0.5 -right-0.5 flex h-3 w-3"><span className="absolute inline-flex h-full w-full rounded-full animate-ping" style={{ background: VERM, opacity: 0.6 }} /><span className="relative inline-flex h-3 w-3 rounded-full border-2 border-white" style={{ background: VERM }} /></span>
              </motion.button>
            )}
            {!simples && <BotaoVidro onClick={onEmergencia} label={emergencia ? "Sair do modo emergência" : "Modo emergência"} ativo={emergencia}><AlertTriangle size={17} /></BotaoVidro>}
            <BotaoVidro onClick={onNotif} label="Notificações">{notifOk ? <Bell size={17} /> : <BellOff size={17} />}</BotaoVidro>
          </div>
        </div>

        {/* saudação */}
        <motion.div initial={{ opacity: 0, y: 12 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: 0.1 }} className="mt-5">
          <h1 className="text-[1.75rem] font-extrabold leading-tight tracking-tight">Olá{primeiroNome ? `, ${primeiroNome}` : ""}</h1>
          <p className="text-[0.7812rem] text-white/75 mt-0.5">{hoje}{loja ? ` · Loja ${loja}` : ""}</p>
        </motion.div>

        {/* anel de status com o valor em risco no centro */}
        <div className="mt-3">
          <Anel vencidos={vencidos} alerta={alerta} ok={ok} total={total}>
            <p className="text-[0.6562rem] font-bold uppercase tracking-[.14em] text-white/70">{simples ? "Pedem atenção" : emergencia ? "Risco imediato" : "Valor em risco"}</p>
            <p className="font-extrabold leading-tight tabular-nums mt-0.5 whitespace-nowrap" style={{ fontSize: simples ? 58 : tamanhoValor }}>{simples ? Math.round(valor) : textoValor}</p>
            <p className="text-[0.7188rem] font-semibold mt-1 text-white/85 flex items-center justify-center gap-1.5 leading-snug">
              {atencao === 0 && total > 0 && !emergencia && <CheckCircle2 size={13} color={VERDE} />}{recado}
            </p>
          </Anel>
        </div>

        {/* números */}
        <div className="grid grid-cols-3 gap-2.5 mt-1">
          <Pilula rotulo="Vencidos" valor={vencidos} cor={VERM} atraso={0.45} />
          <Pilula rotulo="Em alerta" valor={alerta} cor={AMBAR} atraso={0.55} />
          <Pilula rotulo="Monitorados" valor={total} cor={VERDE} atraso={0.65} />
        </div>
      </div>
    </section>
  );
}


// Cartão de abertura das páginas internas (celular): mesmo degradê, pontos e vidro da tela de carregamento.
export function PalcoPagina({ titulo, subtitulo, acao, children, className = "" }) {
  return (
    <motion.section initial={{ opacity: 0, y: 12 }} animate={{ opacity: 1, y: 0 }} transition={{ type: "spring", stiffness: 300, damping: 26 }}
      className={`relative overflow-hidden rounded-[28px] text-white p-4 shadow-lg shadow-black/10 ${className}`} style={{ background: FUNDO_MARCA }}>
      <div aria-hidden className="absolute inset-0 opacity-[.13]" style={{ backgroundImage: "radial-gradient(#fff 1px, transparent 1.4px)", backgroundSize: "20px 20px" }} />
      <div className="relative flex items-center justify-between gap-3">
        <div className="min-w-0">
          <h2 className="text-[1.375rem] font-extrabold leading-tight tracking-tight">{titulo}</h2>
          {subtitulo && <p className="text-[0.7812rem] text-white/75 mt-0.5">{subtitulo}</p>}
        </div>
        {acao}
      </div>
      {children && <div className="relative mt-3">{children}</div>}
    </motion.section>
  );
}
