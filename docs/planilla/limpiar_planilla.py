# Copia limpia de una planilla de MIIA para subir a los repos (30-nov-2026).
# Borra la hoja «Como cargar» (comandos de conexión con la IP del server)
# editando el .xlsx por dentro (zip + XML): así los gráficos quedan intactos
# (openpyxl los perdería al guardar). El original NO se toca.
# Después revisa que no quede NINGUNA dirección IP ni comandos ssh/scp adentro.
#
# Uso (Git Bash, desde la raíz del repo):
#   python -X utf8 docs/planilla/limpiar_planilla.py "C:/Users/martin/Desktop/<planilla>.xlsx" "docs/planilla/mediciones/<planilla>.xlsx"
import re, sys, zipfile

ORIG, DEST = sys.argv[1], sys.argv[2]
HOJA = "Como cargar"
# Cualquier IPv4 menos la de documentación (203.0.113.x) que usa el repo saneado.
IP_RE = re.compile(rb"\b(?!203\.0\.113\.)\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b")
CMD_RE = re.compile(rb"\b(ssh|scp)\s+\S+@|root@")

zin = zipfile.ZipFile(ORIG)
f = {n: zin.read(n) for n in zin.namelist()}
infos = {i.filename: i for i in zin.infolist()}
t = lambda n: f[n].decode("utf-8")

wb = t("xl/workbook.xml")
m = re.search(r'<sheet [^>]*name="%s"[^>]*/>' % re.escape(HOJA), wb)
if not m:
    sys.exit(f"no encontré la hoja «{HOJA}»")
rid = re.search(r'r:id="([^"]+)"', m.group(0)).group(1)
orden = [re.search(r'name="([^"]+)"', s).group(1) for s in re.findall(r'<sheet [^>]*/>', wb)]
idx_hoja = orden.index(HOJA)
wb = wb.replace(m.group(0), "")
# Nombres definidos que apunten a la hoja (no debería haber): se sacan.
wb = re.sub(r"<definedName[^>]*>[^<]*'?%s'?![^<]*</definedName>" % re.escape(HOJA), "", wb)
# La pestaña activa no puede quedar apuntando a una hoja que ya no existe.
wb = re.sub(r'activeTab="(\d+)"', lambda a: 'activeTab="0"' if int(a.group(1)) >= idx_hoja else a.group(0), wb)
f["xl/workbook.xml"] = wb.encode("utf-8")

rels = t("xl/_rels/workbook.xml.rels")
r = re.search(r'<Relationship [^>]*Id="%s"[^>]*/>' % re.escape(rid), rels)
target = re.search(r'Target="([^"]+)"', r.group(0)).group(1).lstrip("/")
parte = target if target.startswith("xl/") else "xl/" + target
f["xl/_rels/workbook.xml.rels"] = rels.replace(r.group(0), "").encode("utf-8")

# Textos compartidos que usaba SÓLO esa hoja: se vacían (si no, los comandos
# seguirían adentro del archivo aunque la hoja no se vea).
hoja_xml = t(parte)
if "xl/sharedStrings.xml" in f:
    usados = lambda x: set(int(v) for v in re.findall(r'<c [^>]*t="s"[^>]*>\s*<v>(\d+)</v>', x))
    propios = usados(hoja_xml)
    otros = set()
    for n in f:
        if n.startswith("xl/worksheets/sheet") and n.endswith(".xml") and n != parte:
            otros |= usados(t(n))
    vaciar = propios - otros
    ss = t("xl/sharedStrings.xml")
    items = re.findall(r"<si>.*?</si>", ss, flags=re.S)
    for i in sorted(vaciar):
        ss = ss.replace(items[i], "<si><t></t></si>", 1) if items[i] in ss else ss
    f["xl/sharedStrings.xml"] = ss.encode("utf-8")
    print(f"  textos compartidos vaciados: {len(vaciar)}")

# Fuera la hoja, sus relaciones y su entrada en [Content_Types].
del f[parte]
rel_hoja = parte.replace("worksheets/", "worksheets/_rels/") + ".rels"
f.pop(rel_hoja, None)
ct = t("[Content_Types].xml")
ct = re.sub(r'<Override [^>]*PartName="/%s"[^>]*/>' % re.escape(parte), "", ct)
f["[Content_Types].xml"] = ct.encode("utf-8")

# docProps/app.xml: la lista de nombres de hojas.
if "docProps/app.xml" in f:
    app = t("docProps/app.xml")
    if f"<vt:lpstr>{HOJA}</vt:lpstr>" in app:
        app = app.replace(f"<vt:lpstr>{HOJA}</vt:lpstr>", "", 1)
        app = re.sub(r'(<TitlesOfParts>\s*<vt:vector size=")(\d+)', lambda a: a.group(1) + str(int(a.group(2)) - 1), app)
        app = re.sub(r'(<vt:lpstr>(?:Hojas de cálculo|Worksheets)</vt:lpstr>\s*</vt:variant>\s*<vt:variant>\s*<vt:i4>)(\d+)',
                     lambda a: a.group(1) + str(int(a.group(2)) - 1), app)
        f["docProps/app.xml"] = app.encode("utf-8")

resto = [n for n, b in f.items() if IP_RE.search(b) or CMD_RE.search(b)]
if resto:
    sys.exit(f"[FRENO] quedó una IP o un comando de conexión en: {resto} — no se escribió nada")

with zipfile.ZipFile(DEST, "w", zipfile.ZIP_DEFLATED) as zout:
    for n in zin.namelist():
        if n in f:
            zout.writestr(infos[n], f[n])
print(f"  ok: sin «{HOJA}» ({parte}), sin IPs ni comandos ssh → {DEST}")
