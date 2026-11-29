
# ════════════════════════════════════════════════════════════
sec "10 · RANK IC — el número, y si se sostiene"
# ════════════════════════════════════════════════════════════
# Agregado el 29-nov-2026 a pedido de Martín. Sólo LEE: dos SELECT agrupados (los
# mismos del endpoint, miia_chatbot._rank_ic) y la aritmética de MIIA/rank_ic.py,
# así que da el mismo número que /backtesting/professional cuando el endpoint
# pase a por hora (ORDEN 7). Sobre el volcado del 24-nov: +0,0415, idéntico.
#
# Ventana = una hora de Nueva York (10 a 14): score medio de cada instrumento en
# [H, H+1) contra su retorno relativo en [H+1, H+2). El margen se calcula
# AGRUPANDO POR DÍA (las 5 horas de un día comparten el clima del mercado).
#
# Además del número, cinco preguntas: ¿se sostiene en el TIEMPO, en todo
# RÉGIMEN, en todos los INSTRUMENTOS, en todas las HORAS y después de los CORTES?
# Criterio y umbrales en CLAUDE.md, parte 3. Se lee en la fecha fijada, una vez.
#
# RANK_IC_DESDE: desde cuándo (el día del corte de ORDEN 7, cuando se haga).
# RIC_CORTES: fechas de la hoja Corte, separadas por coma.
RIC_DESDE="${RANK_IC_DESDE:-2026-10-12}"
RIC_CORTES="${RIC_CORTES:-2026-11-06,2026-11-16}"
RIC_UNI="$ROOT/operador/aprendizaje/config/universo.json"
RIC_TK=$(python3 -c "import json,sys; print(','.join(\"'%s'\" % i['ticker'] for i in json.load(open(sys.argv[1]))['instrumentos']))" "$RIC_UNI" 2>/dev/null)
if [ -z "$RIC_TK" ]; then
  roto "rank IC — no pude leer el universo ($RIC_UNI)"
elif [ ! -f "$ROOT/MIIA/rank_ic.py" ]; then
  roto "rank IC — falta $ROOT/MIIA/rank_ic.py"
else
  mysql -D "$DB" -N -B -e "
    SELECT DATE(ts_decision), HOUR(ts_decision), ticker,
           AVG(CASE WHEN score IS NOT NULL THEN score
                    ELSE CAST(SUBSTRING_INDEX(SUBSTRING_INDEX(razon,'ensemble=',-1),' ',1) AS DECIMAL(10,6)) END)
    FROM cognitive_decisions
    WHERE ts_decision >= '$RIC_DESDE'
      AND (temperatura IS NULL OR temperatura <> 'shadow')
      AND ticker IN ($RIC_TK)
      AND decision_modo = 'ranking'
      AND (score IS NOT NULL OR LOCATE('ensemble=', razon) > 0)
    GROUP BY DATE(ts_decision), HOUR(ts_decision), ticker;" > /tmp/miia_ric_scores.tsv 2>/tmp/miia_ric_e1
  mysql -D "$DB" -N -B -e "
    SELECT t.ticker, t.mx, p.precio
    FROM (SELECT ticker, MAX(ts) AS mx FROM precios
          WHERE precio IS NOT NULL AND precio > 0 AND ts >= '$RIC_DESDE' AND ticker IN ($RIC_TK)
          GROUP BY ticker, DATE(ts), HOUR(ts)) t
    JOIN precios p ON p.ticker = t.ticker AND p.ts = t.mx;" > /tmp/miia_ric_precios.tsv 2>/tmp/miia_ric_e2
  mysql -D "$DB" -N -B -e "SELECT fecha, regimen FROM regimen_diario WHERE fecha >= '$RIC_DESDE';" \
    > /tmp/miia_ric_regimen.tsv 2>/dev/null || : > /tmp/miia_ric_regimen.tsv
  if [ -s /tmp/miia_ric_e1 ] || [ -s /tmp/miia_ric_e2 ]; then
    roto "rank IC — MySQL: $(cat /tmp/miia_ric_e1 /tmp/miia_ric_e2 | head -1)"
  elif [ ! -s /tmp/miia_ric_scores.tsv ]; then
    sd "rank IC — sin decisiones de ranking desde $RIC_DESDE"
  else
    python3 - "$ROOT/MIIA" "$RIC_UNI" "$RIC_DESDE" "$RIC_CORTES" \
              /tmp/miia_ric_scores.tsv /tmp/miia_ric_precios.tsv /tmp/miia_ric_regimen.tsv <<'PY' \
      || roto "rank IC — el cálculo falló"
import sys, json, math
from datetime import datetime, date
from zoneinfo import ZoneInfo
sys.path.insert(0, sys.argv[1])
import rank_ic                                   # la aritmética de producción
uni_f, DESDE, CORTES = sys.argv[2], sys.argv[3], [c for c in sys.argv[4].split(",") if c]
f_sc, f_pr, f_rg = sys.argv[5], sys.argv[6], sys.argv[7]
TZB, TZNY = ZoneInfo("Europe/Berlin"), ZoneInfo("America/New_York")
HORAS = (10, 11, 12, 13, 14)
OK    = lambda s: print(f"  \033[32m[OK]\033[0m     {s}")
SD    = lambda s: print(f"  \033[33m[S/D]\033[0m    {s}")
ALERT = lambda s: print(f"  \033[31m[ALERTA]\033[0m {s}")
INFO  = lambda s: print(f"           {s}")

def t975(gl):
    z = 1.959964
    return z + (z**3 + z) / (4 * gl) + (5 * z**5 + 16 * z**3 + 3 * z) / (96 * gl**2) if gl > 0 else float("nan")

def resumen(x):
    x = [v for v in x if v is not None]; n = len(x)
    if n < 3: return {"n": n, "ic": (sum(x) / n) if n else None}
    m = sum(x) / n; sd = math.sqrt(sum((v - m) ** 2 for v in x) / (n - 1)); err = sd / math.sqrt(n)
    mde = t975(n - 1) * err
    return {"n": n, "ic": m, "mde": mde, "t": m / err if err else None, "sig": (m - mde) > 0 if err else None}

def linea(nombre, r):
    if r.get("n", 0) < 3:
        return f"{nombre:36s} " + ("sin datos" if not r.get("n") else f"{r['ic']:+.4f}  (n {r['n']}: muy pocas)")
    est = ("fuera del ruido" if r["sig"] else
           "dentro del ruido" if r["ic"] + r["mde"] > 0 else "NEGATIVO fuera del ruido")
    return f"{nombre:36s} {r['ic']:+.4f} ±{r['mde']:.4f}  t {r['t']:+5.2f}  n {r['n']:3d}  {est}"

def por_dia(pares):
    a = {}
    for f, ic in pares:
        if ic is not None: a.setdefault(f, []).append(ic)
    return {f: sum(v) / len(v) for f, v in sorted(a.items())}

a_ny = lambda dt: dt.replace(tzinfo=TZB).astimezone(TZNY)
# ── las ventanas, como el endpoint ──
scores = {}
for ln in open(f_sc, encoding="utf-8"):
    p = ln.rstrip("\n").split("\t")
    if len(p) < 4 or p[3] in ("", "NULL"): continue
    t = a_ny(datetime.fromisoformat(p[0]).replace(hour=int(p[1]), minute=30))
    scores.setdefault((t.date().isoformat(), t.hour), {})[p[2]] = float(p[3])
ult = {}
for ln in open(f_pr, encoding="utf-8"):
    p = ln.rstrip("\n").split("\t")
    if len(p) < 3: continue
    t = a_ny(datetime.fromisoformat(p[1][:19]))
    k = (p[0], t.date().isoformat(), t.hour)
    if k not in ult or t > ult[k][0]: ult[k] = (t, float(p[2]))
reg = {}
for ln in open(f_rg, encoding="utf-8"):
    p = ln.rstrip("\n").split("\t")
    if len(p) >= 2: reg[p[0]] = p[1]

def precio_en(tk, f, H):
    v = ult.get((tk, f, H))
    return v[1] if v and v[0].minute >= 30 else None

ahora = datetime.now(TZNY)
V = []
for (f, H) in sorted(scores):
    if H not in HORAS or date.fromisoformat(f).weekday() > 4: continue
    if datetime.fromisoformat(f).replace(hour=H + 2, tzinfo=TZNY) > ahora: continue
    br = {}
    for tk in scores[(f, H)]:
        p1, p2 = precio_en(tk, f, H), precio_en(tk, f, H + 1)
        if p1 and p2: br[tk] = p2 / p1 - 1.0
    if len(br) < rank_ic.MIN_INSTRUMENTOS: continue
    rel = rank_ic.retornos_relativos(br)
    V.append({"f": f, "H": H, "s": {k: scores[(f, H)][k] for k in rel}, "r": rel,
              "mkt": sum(br.values()) / len(br)})
if not V:
    SD(f"rank IC — sin ventanas con precios desde {DESDE}")
    print("--- sostenibilidad (json)"); print(json.dumps({"error": "sin ventanas"})); sys.exit(0)

def ic_v(v, sacar=None):
    ks = [k for k in v["r"] if k != sacar]
    if len(ks) < rank_ic.MIN_INSTRUMENTOS: return None
    return rank_ic.spearman([v["s"][k] for k in ks], [v["r"][k] for k in ks])

pares = [(v["f"], ic_v(v)) for v in V]
dia = por_dia(pares); dias = sorted(dia)
tot = resumen(list(dia.values()))
(OK if tot.get("sig") else INFO)(f"desde {DESDE}: {len(V)} ventanas de 1 h en {len(dias)} ruedas")
print("           " + linea("rank IC por hora (el número)", tot))
if not tot.get("sig"):
    INFO("↳ dentro del ruido: lo de abajo describe RUIDO, leerlo con esa vara")

# ── 1 · TIEMPO ──
print("\n  10.1 · TIEMPO — bloques de 20 ruedas sin solapar")
bl = []
for i in range(0, len(dias), 20):
    ds = dias[i:i + 20]; r = resumen([dia[d] for d in ds]); bl.append(r)
    INFO(linea(f"{ds[0]} → {ds[-1]}", r))
xs = list(range(len(dias))); ys = [dia[d] for d in dias]
pend = tp = None
if len(xs) > 2:
    mx, my = sum(xs) / len(xs), sum(ys) / len(ys); sxx = sum((x - mx) ** 2 for x in xs)
    pend = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / sxx
    res = [y - (my + pend * (x - mx)) for x, y in zip(xs, ys)]
    se = math.sqrt(sum(e * e for e in res) / (len(xs) - 2) / sxx)
    tp = pend / se if se else None
pos = sum(1 for b in bl if b.get("ic") is not None and b["ic"] > 0)
INFO(f"bloques positivos {pos} de {len(bl)}" +
     (f" · pendiente {20 * pend:+.4f} cada 20 ruedas (t {tp:+.2f})" if tp is not None else ""))
if tp is not None and tp < -2: ALERT("el IC BAJA con el tiempo fuera del ruido: la ventaja se está gastando")

# ── 2 · RÉGIMEN ──
print("\n  10.2 · RÉGIMEN — ¿gana en cualquier mercado o sólo en uno?")
cier = {}
for (tk, f, H), (t, p) in ult.items():
    if H > 16: continue
    if (tk, f) not in cier or t > cier[(tk, f)][0]: cier[(tk, f)] = (t, p)
fech = sorted({f for (_, f) in cier})
ret_dia = {}
for i in range(1, len(fech)):
    r = [cier[(tk, fech[i])][1] / cier[(tk, fech[i - 1])][1] - 1
         for (tk, f) in cier if f == fech[i] and (tk, fech[i - 1]) in cier]
    if r: ret_dia[fech[i]] = sum(r) / len(r)
def regimen(f):
    if f in reg: return reg[f]
    prev = [d for d in fech if d < f][-20:]
    if len(prev) < 5: return None
    tr = 1.0
    for d in prev: tr *= 1 + ret_dia.get(d, 0.0)
    tr = (tr - 1) * 100
    return "alcista" if tr > 2 else "bajista" if tr < -2 else "lateral"
INFO("régimen previo según " + ("regimen_diario" if reg else "la tendencia de 20 ruedas (±2 %)") + ":")
R = {}
for nm in ("alcista", "lateral", "bajista", "crisis"):
    R[nm] = resumen([dia[d] for d in dias if regimen(d) == nm])
    if R[nm]["n"]: INFO("  " + linea(nm, R[nm]))
sube = resumen([dia[d] for d in dias if ret_dia.get(d, 0) > 0])
baja = resumen([dia[d] for d in dias if ret_dia.get(d, 0) < 0])
INFO("  " + linea("días que subió la canasta", sube))
INFO("  " + linea("días que bajó", baja))
ok_p = [(ic, v["mkt"]) for (_, ic), v in zip(pares, V) if ic is not None]
rho = rank_ic.correlacion([a for a, _ in ok_p], [b for _, b in ok_p])
if rho is not None:
    (ALERT if abs(rho) > 0.3 else INFO)(f"correlación del IC con el mercado de esa hora: {rho:+.3f}" +
        (" — el orden se parece a la BETA, no a una selección" if abs(rho) > 0.3 else " (< 0,3: no es beta)"))

# ── 3 · AMPLITUD ──
print("\n  10.3 · AMPLITUD — ¿la ponen todos o dos o tres?")
tks = sorted({k for v in V for k in v["r"]})
loo = {tk: resumen(list(por_dia([(v["f"], ic_v(v, tk)) for v in V]).values()))["ic"] for tk in tks}
loo = {k: v for k, v in loo.items() if v is not None}
peor = sorted(loo.items(), key=lambda kv: kv[1])[:5]
INFO(f"sacando uno por vez, el IC va de {min(loo.values()):+.4f} a {max(loo.values()):+.4f} (con todos {tot['ic']:+.4f})")
INFO("los que más lo sostienen: " + ", ".join(f"{t} {x:+.4f}" for t, x in peor))
ap = {}
for v in V:
    ks = list(v["r"]); n = len(ks)
    rs, rr = rank_ic.rangos([v["s"][k] for k in ks]), rank_ic.rangos([v["r"][k] for k in ks])
    def zz(x):
        m = sum(x) / len(x); s = math.sqrt(sum((a - m) ** 2 for a in x) / len(x))
        return [(a - m) / s if s else 0.0 for a in x]
    zs, zr = zz(rs), zz(rr)
    for i, k in enumerate(ks): ap[k] = ap.get(k, 0.0) + zs[i] * zr[i] / n / len(V)
try:
    region = {i["ticker"]: i.get("region", "?") for i in json.load(open(uni_f))["instrumentos"]}
except Exception:
    region = {}
porreg = {}
for k, a in ap.items(): porreg.setdefault(region.get(k, "ya no en universo"), []).append(a)
INFO("de dónde sale (aporte por región; suma ≈ el IC medio por ventana):")
for rg, x in sorted(porreg.items(), key=lambda kv: -sum(kv[1])):
    INFO(f"  {rg:18s} {sum(x):+.4f}   ({len(x)} instrumentos, {sum(1 for a in x if a > 0)} a favor)")
tot_ap = sum(ap.values()); top3 = sum(sorted(ap.values(), reverse=True)[:3]) / tot_ap if tot_ap > 0 else None
favor = sum(1 for a in ap.values() if a > 0)
INFO(f"a favor {favor} de {len(ap)}" + (f" · los 3 mejores explican {100 * top3:.0f} %" if top3 is not None else ""))
if top3 is not None and top3 > 0.6: ALERT("la ventaja está concentrada en muy pocos instrumentos")

# ── 4 · HORA ──
print("\n  10.4 · HORA — ¿de todas las horas o sólo de la apertura?")
HR = {}
for H in HORAS:
    HR[H] = resumen([ic for (_, ic), v in zip(pares, V) if v["H"] == H])
    INFO(linea(f"entra {H}:00, mide {H + 1}-{H + 2} h", HR[H]))

# ── 5 · CORTES ──
print("\n  10.5 · CORTES Y REINICIOS — ¿depende del estado de los procesos?")
for c in CORTES:
    a, d = resumen([dia[x] for x in dias if x < c][-5:]), resumen([dia[x] for x in dias if x >= c][:5])
    fa = f"{a['ic']:+.4f}" if a.get("ic") is not None else "—"
    fd = f"{d['ic']:+.4f}" if d.get("ic") is not None else "—"
    INFO(f"corte {c}: 5 ruedas antes {fa} · 5 después {fd}")
lun = resumen([dia[d] for d in dias if date.fromisoformat(d).weekday() == 0])
resto = resumen([dia[d] for d in dias if date.fromisoformat(d).weekday() != 0])
INFO(linea("lunes (después del reinicio de class44)", lun))
INFO(linea("martes a viernes", resto))
falt = {d: sorted(set(HORAS) - {v["H"] for v in V if v["f"] == d}) for d in dias}
falt = {d: h for d, h in falt.items() if h}
INFO(f"ruedas con horas sin ventana (caída, reinicio o rueda en curso): {len(falt)}" +
     (" · " + ", ".join(f"{d} {h}" for d, h in list(falt.items())[-4:]) if falt else ""))

# ── la línea que lee leer_chequeo.py (hoja Sostenibilidad) ──
r4 = lambda x: None if x is None else round(float(x), 4)
g = lambda r: r4(r.get("ic"))
blp = [b for b in bl if b.get("ic") is not None]
out = {"desde": DESDE, "ruedas": len(dias), "ventanas": len(V), "ic": g(tot), "mde": r4(tot.get("mde")),
       "t": r4(tot.get("t")), "bloques": len(blp), "bloques_pos": sum(1 for b in blp if b["ic"] > 0),
       "ultimo_bloque": g(blp[-1]) if blp else None, "pendiente_20": r4(20 * pend) if pend is not None else None,
       "pendiente_t": r4(tp), "alcista": g(R["alcista"]), "lateral": g(R["lateral"]), "bajista": g(R["bajista"]),
       "sube": g(sube), "baja": g(baja), "corr_mercado": r4(rho), "loo_min": r4(min(loo.values())),
       "top3": r4(top3), "a_favor": favor, "instrumentos": len(ap),
       **{f"h{H}": g(HR[H]) for H in HORAS}, "lunes": g(lun), "resto": g(resto), "ruedas_incompletas": len(falt)}
print()
print("--- sostenibilidad (json)")
print(json.dumps(out, ensure_ascii=False))
PY
  fi
fi
