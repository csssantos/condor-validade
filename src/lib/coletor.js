// Junta os dígitos que o coletor (leitor que "digita" o código) manda, sem depender de velocidade nem de qual campo está com o foco.
// Regra: só encerra a leitura quando há um EAN-13 completo; código menor espera uma pausa maior, porque o resto pode estar chegando.
// Sem tela e sem relógio próprio (testado em testes/teste-lib.jsx).
const ESPERA = { completo: 80, talvez: 500, incompleto: 900, enter: 250 }; // ms sem chegar nada

function criarColetor({ aoLer, valido, aoLimpar = () => {}, depois = (f, ms) => setTimeout(f, ms), cancelar = (t) => clearTimeout(t) }) {
  let buf = "", visto = "", timer = null, comEnter = false;
  const limpar = () => { cancelar(timer); timer = null; buf = ""; visto = ""; comEnter = false; aoLimpar(); }; // o campo e o que já foi visto dele zeram juntos
  function encerrar() {
    let codigo = buf; const minimo = comEnter ? 4 : 6;
    limpar();
    if (codigo.length > 13 && !valido(codigo) && valido(codigo.slice(-13))) codigo = codigo.slice(-13); // sobrou dígito de antes: vale o EAN-13 do fim
    if (codigo.length >= minimo) aoLer(codigo.slice(0, 14));
  }
  function agendar() {
    cancelar(timer);
    const ms = buf.length >= 13 && valido(buf.slice(-13)) ? ESPERA.completo : comEnter ? ESPERA.enter : valido(buf) ? ESPERA.talvez : ESPERA.incompleto;
    timer = depois(encerrar, ms);
  }
  const juntar = (d) => { if (!d) return; buf = (buf + d).slice(-28); agendar(); };
  return {
    limpar,
    tecla: juntar, // um dígito vindo do teclado
    // texto do campo-armadilha (aparelho que escreve direto no campo, sem tecla): entra só o que é novo
    texto(valor) {
      const v = String(valor || "").replace(/\D/g, ""), novo = v.startsWith(visto) ? v.slice(visto.length) : visto.startsWith(v) ? "" : v;
      visto = v; juntar(novo);
    },
    // Enter/Tab no fim da leitura. true = era do coletor
    enter() { if (buf.length < 4) return false; comEnter = true; agendar(); return true; },
  };
}

export { ESPERA, criarColetor };
