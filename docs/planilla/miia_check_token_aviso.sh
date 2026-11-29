# 29-nov-2026: sin token de servicio, las APIs con sesión dan 401 y parecen caídas.
# Esto lo dice antes de probarlas, para no confundir una cosa con la otra.
if [ -z "${MIIA_TOKEN:-}" ]; then
  roto "sin token de servicio (/root/miia_token.sh no lo generó): las APIs con sesión van a dar 401 POR ESO, no porque estén caídas"
else
  ok "token de servicio generado (vence en 20 min) — el chequeo entra como 'servicio:chequeo'"
fi
