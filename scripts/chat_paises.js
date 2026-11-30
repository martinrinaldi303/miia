/**
 * chat_paises.js — la economía del país de cada ETF y la probabilidad de caída,
 * para la pregunta de crisis del chat (29-nov-2026, pedido de Martín: «cuando
 * pregunte de crisis, que responda con información: posibilidad de caída, qué
 * régimen se aproxima, si el país del ETF está en default o crisis»).
 *
 * Puro, como chat_evidencia.js: sin red ni base. class25B le pasa:
 *   · el caché de indicadores del Banco Mundial (lo baja una vez por día y lo
 *     guarda en state/class25b_macro.json; el chat NUNCA espera a la red),
 *   · las filas de `regimen_diario` (historial_miia.py, cron horario),
 *   · los titulares de los últimos 7 días que hablan de default o crisis.
 *
 * QUÉ ES Y QUÉ NO
 *   · Los defaults son HISTORIA documentada (Reinhart y Rogoff, S&P), no un
 *     estado en vivo: no hay una fuente gratuita y confiable de «hoy está en
 *     default». Lo que sí es en vivo son los titulares.
 *   · Los indicadores del Banco Mundial llegan con 1 o 2 años de atraso: se
 *     dice SIEMPRE el año del dato.
 *   · La probabilidad de caída es la de una distribución normal con la
 *     volatilidad medida: «si el próximo mes se mueve como los últimos 60
 *     días». Las colas reales son más gordas, así que es un piso, no un techo.
 *   · No toca la medición: el chat no decide BUY/SELL.
 */

// ── Países de los ETF de un solo país ─────────────────────────────────────
// defaults: años de default o reestructuración de deuda soberana desde 1980.
// hitos: crisis que no fueron default. Revisado el 29-nov-2026.
export const PAISES = {
  ARGT: { iso3: "ARG", nombre: "Argentina", defaults: [1982, 1989, 2001, 2014, 2020],
          hitos: ["el corralito y el fin de la convertibilidad (2001-2002)"] },
  EWZ:  { iso3: "BRA", nombre: "Brasil", defaults: [1983, 1987],
          hitos: ["la devaluación del real (1999)", "la recesión de 2015-2016"] },
  EWW:  { iso3: "MEX", nombre: "México", defaults: [1982], hitos: ["la crisis del tequila (1994-1995)"] },
  ECH:  { iso3: "CHL", nombre: "Chile", defaults: [1983], hitos: ["la crisis bancaria de 1982-1983"] },
  EPOL: { iso3: "POL", nombre: "Polonia", defaults: [1981], hitos: [] },
  EIDO: { iso3: "IDN", nombre: "Indonesia", defaults: [1998, 2000, 2002],
          hitos: ["la crisis asiática (1997-1998)"] },
  EWY:  { iso3: "KOR", nombre: "Corea del Sur", defaults: [], hitos: ["la crisis asiática y el rescate del FMI (1997)"] },
  EWJ:  { iso3: "JPN", nombre: "Japón", defaults: [], hitos: ["el estallido de la burbuja de 1990"] },
  EWH:  { iso3: "HKG", nombre: "Hong Kong", defaults: [], hitos: ["la crisis asiática (1997-1998)"] },
  EWT:  { iso3: "TWN", nombre: "Taiwán", defaults: [], hitos: [] },
  FXI:  { iso3: "CHN", nombre: "China", defaults: [], hitos: ["el derrumbe bursátil de 2015"] },
  INDA: { iso3: "IND", nombre: "India", defaults: [], hitos: ["la crisis de balanza de pagos de 1991"] },
  EWA:  { iso3: "AUS", nombre: "Australia", defaults: [], hitos: [] },
  EWS:  { iso3: "SGP", nombre: "Singapur", defaults: [], hitos: [] },
  KSA:  { iso3: "SAU", nombre: "Arabia Saudita", defaults: [], hitos: ["la caída del petróleo de 2014-2016"] },
  EWG:  { iso3: "DEU", nombre: "Alemania", defaults: [], hitos: [] },
  EWU:  { iso3: "GBR", nombre: "Reino Unido", defaults: [], hitos: ["la crisis de los gilts (2022)"] },
  EWL:  { iso3: "CHE", nombre: "Suiza", defaults: [], hitos: [] },
};
// Los de EE.UU. (sectores, factores, índices) comparten país.
export const EEUU = { iso3: "USA", nombre: "Estados Unidos", defaults: [], hitos: ["la crisis financiera de 2008"] };
// Canastas de varios países: no se les atribuye una economía.
export const MULTIPAIS = new Set(["EEM", "EFA", "ILF"]);

export function paisDe(tk, region) {
  const T = String(tk || "").toUpperCase();
  if (PAISES[T]) return { tk: T, ...PAISES[T] };
  if (MULTIPAIS.has(T)) return null;
  if (region === "US") return { tk: T, ...EEUU };
  return null;
}
export function iso3Todos() {
  return [...new Set([...Object.values(PAISES).map(p => p.iso3), EEUU.iso3])];
}

// ── Indicadores del Banco Mundial (api.worldbank.org, sin clave) ──────────
// alerta(v): la convención que lo marca como señal de tensión. Son umbrales de
// manual (FMI: reservas < 3 meses de importaciones), no un modelo propio.
export const INDICADORES = [
  { id: "FP.CPI.TOTL.ZG",    clave: "inflacion",  txt: v => `inflación ${_n1(v)}% anual`,             alerta: v => v > 50 },
  { id: "NY.GDP.MKTP.KD.ZG", clave: "pib",        txt: v => `PBI ${_s1(v)}%`,                          alerta: v => v < 0 },
  { id: "BN.CAB.XOKA.GD.ZS", clave: "cuenta",     txt: v => `cuenta corriente ${_s1(v)}% del PBI`,     alerta: v => v < -4 },
  { id: "FI.RES.TOTL.MO",    clave: "reservas",   txt: v => `reservas para ${_n1(v)} meses de importaciones`, alerta: v => v < 3 },
  { id: "SL.UEM.TOTL.ZS",    clave: "desempleo",  txt: v => `desempleo ${_n1(v)}%`,                    alerta: v => v > 10 },
];
const ALERTA_TXT = {
  inflacion: "inflación arriba de 50%", pib: "economía en recesión",
  cuenta: "déficit de cuenta corriente mayor a 4% del PBI", reservas: "reservas por debajo de 3 meses",
  desempleo: "desempleo arriba de 10%",
};
function _n1(v) { return Number(v).toFixed(1).replace(".", ","); }
function _s1(v) { return (v > 0 ? "+" : "") + _n1(v); }

/** URL de un indicador para todos los países (una llamada por indicador). */
export function urlBancoMundial(ind, iso3s = iso3Todos()) {
  return `https://api.worldbank.org/v2/country/${iso3s.join(";")}/indicator/${ind}?format=json&mrnev=1&per_page=100`;
}

/**
 * Lee la respuesta del Banco Mundial → { ISO3: { valor, anio } }. Devuelve null
 * si no es la respuesta esperada (el desafío anti-bots devuelve HTML).
 */
export function parsearBancoMundial(json) {
  if (!Array.isArray(json) || !Array.isArray(json[1])) return null;
  const out = {};
  for (const f of json[1]) {
    const iso = f?.countryiso3code, v = Number(f?.value), a = Number(f?.date);
    if (iso && f.value != null && isFinite(v) && isFinite(a)) out[iso] = { valor: v, anio: a };
  }
  return out;
}

/** La economía de un país desde el caché: lista de datos y de alertas. */
export function economia(cache, iso3) {
  const datos = [], alertas = [];
  for (const ind of INDICADORES) {
    const d = cache?.[ind.id]?.datos?.[iso3];
    if (!d) continue;
    datos.push({ clave: ind.clave, valor: d.valor, anio: d.anio, texto: `${ind.txt(d.valor)} (${d.anio})` });
    if (ind.alerta(d.valor)) alertas.push(ALERTA_TXT[ind.clave]);
  }
  return { datos, alertas, evaluados: datos.length };
}

// ── Probabilidad de caída ─────────────────────────────────────────────────
// Φ(x) con la aproximación de Abramowitz y Stegun (error < 1e-7).
export function normalCdf(x) {
  const t = 1 / (1 + 0.2316419 * Math.abs(x));
  const d = 0.3989422804014327 * Math.exp(-x * x / 2);
  const p = d * t * (0.319381530 + t * (-0.356563782 + t * (1.781477937 + t * (-1.821255978 + t * 1.330274429))));
  return x > 0 ? 1 - p : p;
}
/**
 * P(terminar `ruedas` ruedas al menos `caidaPct` % abajo) con volatilidad
 * diaria `sigmaDiaPct`, sin deriva. En %, o null sin datos.
 */
export function probCaida(sigmaDiaPct, caidaPct, ruedas) {
  if (!(sigmaDiaPct > 0) || !(ruedas > 0)) return null;
  const s = sigmaDiaPct * Math.sqrt(ruedas);
  // retorno logarítmico: caer X% es ln(1 − X/100)
  const umbral = Math.log(1 - caidaPct / 100) * 100;
  return normalCdf(umbral / s) * 100;
}
export function sigmaDiariaDeAnual(volAnualPct) {
  return volAnualPct > 0 ? volAnualPct / Math.sqrt(252) : null;
}

// ── Régimen: dónde está y hacia dónde va ──────────────────────────────────
// Mismos umbrales que historial_miia.py / edge_por_regimen.py: tendencia de la
// canasta equiponderada en 20 ruedas; ±2 % lateral, −6 % crisis.
const UMBRALES = [
  { regimen: "crisis",  hasta: -6 },
  { regimen: "bajista", hasta: -2 },
  { regimen: "lateral", hasta: 2 },
  { regimen: "alcista", hasta: Infinity },
];
function _regimenDe(tr) { return UMBRALES.find(u => tr <= u.hasta)?.regimen || "alcista"; }

/**
 * @param filas regimen_diario ordenadas de la más VIEJA a la más nueva:
 *              { fecha, regimen, tendencia_pct, retorno_dia_pct, amplitud_pct }
 */
export function analizarRegimen(filas) {
  const f = (filas || []).filter(x => x && isFinite(Number(x.tendencia_pct)));
  if (f.length < 2) return null;
  const ult = f[f.length - 1];
  const tr = Number(ult.tendencia_pct);
  const regimen = ult.regimen || _regimenDe(tr);
  const atras = f[Math.max(0, f.length - 6)];
  const ruedasAtras = f.length - 1 - f.indexOf(atras);
  const pendiente = ruedasAtras > 0 ? (tr - Number(atras.tendencia_pct)) / ruedasAtras : 0;

  // Próximo umbral en la dirección en que va la tendencia.
  let hacia = null, ruedas = null, umbral = null;
  if (Math.abs(pendiente) >= 0.15) {
    const i = UMBRALES.findIndex(u => u.regimen === regimen);
    if (pendiente < 0 && i > 0) { hacia = UMBRALES[i - 1].regimen; umbral = UMBRALES[i - 1].hasta; }
    if (pendiente > 0 && i < UMBRALES.length - 1) { hacia = UMBRALES[i + 1].regimen; umbral = UMBRALES[i].hasta; }
    if (hacia) ruedas = Math.max(1, Math.ceil(Math.abs(tr - umbral) / Math.abs(pendiente)));
  }

  // Volatilidad diaria de la canasta (últimas 60 ruedas) y frecuencias.
  const rets = f.slice(-60).map(x => Number(x.retorno_dia_pct)).filter(isFinite);
  const media = rets.reduce((a, b) => a + b, 0) / Math.max(1, rets.length);
  const sigma = rets.length >= 10
    ? Math.sqrt(rets.reduce((a, b) => a + (b - media) ** 2, 0) / (rets.length - 1)) : null;
  const cuenta = {};
  for (const x of f) cuenta[x.regimen] = (cuenta[x.regimen] || 0) + 1;

  return {
    regimen, tendencia: tr, fecha: ult.fecha, pendiente, hacia, ruedas, umbral,
    amplitud: Number(ult.amplitud_pct), sigmaDia: sigma, nRet: rets.length,
    n: f.length, cuenta,
    caida5: probCaida(sigma, 5, 20), caida10: probCaida(sigma, 10, 20),
  };
}

// Titulares que hablan de default o crisis (el filtro también se usa en SQL).
export const REGEX_CRISIS_SQL = "default|impago|crisis|recession|recesi|devalu|bailout|rescate|imf|fmi|downgrade|rebaja de calificaci|sovereign debt|deuda soberana|hyperinflation|hiperinflaci|capital controls|cepo";

// ── Tensión del mercado (29-nov-2026) ─────────────────────────────────────
// Reemplaza en el chat al «riesgo global» de class25A, que es 1 − la confianza
// de las redes: medido el 29-nov sobre 10.000 señales, media 0,76-0,81 con
// desvío 0,02-0,07 (81 % de los valores en 0,8), pase lo que pase en el
// mercado. Esto sí es del mercado: la volatilidad de la canasta equiponderada
// en las últimas 20 ruedas, comparada con la de todas las sesiones guardadas.
// pct = fracción de sesiones con volatilidad menor o igual a la de hoy (0-1).
export const TENSION_VENTANA = 20;
export function tensionMercado(filas, ventana = TENSION_VENTANA) {
  const r = (filas || []).map(x => Number(x?.retorno_dia_pct)).filter(isFinite);
  if (r.length < ventana * 2) return null;
  const vols = [];
  for (let i = ventana; i <= r.length; i++) {
    const w = r.slice(i - ventana, i);
    const m = w.reduce((a, b) => a + b, 0) / w.length;
    vols.push(Math.sqrt(w.reduce((a, b) => a + (b - m) ** 2, 0) / (w.length - 1)) * Math.sqrt(252));
  }
  const hoy = vols[vols.length - 1];
  const pct = vols.filter(v => v <= hoy).length / vols.length;
  return { vol: hoy, pct, n: vols.length, sesiones: r.length,
           nivel: pct > 2 / 3 ? "alta" : pct > 1 / 3 ? "media" : "baja" };
}
