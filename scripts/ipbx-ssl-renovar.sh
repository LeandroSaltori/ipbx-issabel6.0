#!/bin/bash
# ==============================================================================
# IPbx Prisma - RENOVACAO AUTOMATICA DO SSL (Let's Encrypt)
# ==============================================================================
# O certificado gratuito vale poucos meses e o Let's Encrypt nao avisa mais por e-mail quando vai vencer.
# Esta rotina roda 2x por dia (cron) e:
#   1. pede a renovacao (o certbot so renova quando esta perto de vencer);
#   2. confere se o site JA esta usando o certificado novo; se nao, recarrega o Apache;
#   3. copia o certificado novo para o Webphone (WebRTC), quando o servidor usa;
#   4. se faltar pouco para vencer e a renovacao nao funcionar, avisa no Telegram com o motivo (no maximo 1x por dia).
# Nao cria nem troca dominio, nao mexe em firewall. Servidor sem Let's Encrypt: nao faz nada.
#
#   ipbx-ssl-renovar             renova/confere (usado pelo cron)
#   ipbx-ssl-renovar --status    mostra dominio, validade e se a renovacao automatica esta ligada (so leitura)
#   ipbx-ssl-renovar --testar    simula a renovacao de verdade com o Let's Encrypt, sem trocar o certificado
#   ipbx-ssl-renovar --install | --uninstall
# ==============================================================================
PATH="$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/sbin:/usr/bin:/bin:/snap/bin"; export PATH
LE="${SSL_LE_DIR:-/etc/letsencrypt}"; KEYS="${SSL_KEYS_DIR:-/etc/asterisk/keys}"; HTTPD="${SSL_HTTPD_DIR:-/etc/httpd}"
STATE="${SSL_STATE:-/var/lib/ipbx-ssl}"; LOG="${SSL_LOG:-/var/log/ipbx-ssl.log}"; CRON="${SSL_CRON:-/etc/cron.d/ipbx-ssl}"
BIN="${SSL_BIN:-/usr/local/bin/ipbx-ssl-renovar}"; ALERTA_DIAS="${SSL_ALERTA_DIAS:-20}"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG" 2>/dev/null; [ -t 1 ] && echo "$*"; return 0; }
dominios() { local d; for d in "$LE"/live/*/; do [ -s "${d}fullchain.pem" ] && basename "$d"; done; }
dias() { local f; f="$(openssl x509 -enddate -noout -in "$1" 2>/dev/null | cut -d= -f2)"; [ -n "$f" ] || { echo -999; return; }; echo $(( ($(date -d "$f" +%s) - $(date +%s)) / 86400 )); }
vence() { date -d "$(openssl x509 -enddate -noout -in "$1" 2>/dev/null | cut -d= -f2)" '+%d/%m/%Y' 2>/dev/null; }
digital() { openssl x509 -noout -fingerprint -sha256 2>/dev/null | cut -d= -f2; }
nome_cert() { openssl x509 -noout -text -in "$1" 2>/dev/null | grep -o 'DNS:[^, ]*' | head -1 | cut -c5-; }
portas() { { echo 443; grep -rhoiE '^\s*Listen\s+\S+' "$HTTPD"/conf "$HTTPD"/conf.d 2>/dev/null | awk '{print $2}' | sed 's/.*://'; } | grep -E '^[0-9]+$' | grep -vx 80 | sort -un; }
no_ar() { timeout 8 openssl s_client -connect "127.0.0.1:$2" -servername "$1" </dev/null 2>/dev/null | digital; }

# O site entrega o certificado que esta no disco? (olha as portas HTTPS do Apache; porta sem resposta e ignorada)
desatualizado() {
  local d="$1" disco p ar; disco="$(digital < "$LE/live/$d/fullchain.pem")"
  for p in $(portas); do
    ar="$(no_ar "$d" "$p")"; [ -n "$ar" ] || continue
    [ "$ar" = "$disco" ] && continue
    # so conta se o Apache esta mesmo configurado para usar este certificado
    grep -rqsF "live/$d/" "$HTTPD"/conf "$HTTPD"/conf.d && { echo "$p"; return 0; }
  done
  return 1
}
recarrega_apache() {
  if command -v apachectl >/dev/null 2>&1 && ! apachectl configtest >/dev/null 2>&1; then log "Apache com erro de configuracao: nao recarregado."; return 1; fi
  systemctl reload httpd >/dev/null 2>&1 || apachectl graceful >/dev/null 2>&1
}
webphone() {   # mantem o certificado do Webphone igual ao do dominio que ele ja usa
  local d alvo=""; [ -s "$KEYS/webrtc.crt" ] || return 0
  local cn; cn="$(nome_cert "$KEYS/webrtc.crt")"
  for d in $(dominios); do [ "$(nome_cert "$LE/live/$d/fullchain.pem")" = "$cn" ] && alvo="$d"; done
  [ -n "$alvo" ] || return 0
  cmp -s "$LE/live/$alvo/fullchain.pem" "$KEYS/webrtc.crt" && return 0
  cp -f "$LE/live/$alvo/fullchain.pem" "$KEYS/webrtc.crt" && cp -f "$LE/live/$alvo/privkey.pem" "$KEYS/webrtc.key" || return 1
  cat "$LE/live/$alvo/privkey.pem" "$LE/live/$alvo/fullchain.pem" > "$KEYS/webrtc.pem"
  chown asterisk:asterisk "$KEYS"/webrtc.* 2>/dev/null; chmod 600 "$KEYS"/webrtc.* 2>/dev/null
  asterisk -rx "module reload http" >/dev/null 2>&1; log "Webphone: certificado novo de $alvo aplicado."
}
motivo() {   # traduz o erro do certbot
  case "$1" in
    *"Another instance"*) echo "outra renovacao estava em andamento" ;;
    *NXDOMAIN*|*"no valid A"*|*"DNS problem"*) echo "o dominio nao aponta para lugar nenhum (confira o DNS)" ;;
    *imeout*|*"onnection refused"*|*"Error getting validation data"*) echo "o Let's Encrypt nao conseguiu entrar pela porta 80. Confira se a porta 80 esta liberada e redirecionada para a central, e se o firewall nao bloqueia outros paises (a validacao vem de fora do Brasil)" ;;
    *unauthorized*|*"Invalid response"*) echo "o dominio respondeu, mas nao foi esta central (confira se o DNS e a porta 80 apontam para ela)" ;;
    *"too many"*|*rateLimited*) echo "limite de tentativas do Let's Encrypt; ele libera sozinho em algumas horas" ;;
    sem-config) echo "o certbot nao tem configuracao para renovar este dominio (rode: ipbx-ssl e informe o dominio de novo)" ;;
    *"command not found"*|sem-certbot) echo "o programa certbot nao esta instalado" ;;
    *) echo "erro nao identificado; veja /var/log/letsencrypt/letsencrypt.log" ;;
  esac
}
avisa() {   # 1x por dia por dominio
  local f="$STATE/aviso-$1"; mkdir -p "$STATE"
  [ "$(cat "$f" 2>/dev/null)" = "$(date +%F)" ] && return 0
  date +%F > "$f"; log "AVISO: $2"
  command -v ipbx-sentinel >/dev/null 2>&1 && ipbx-sentinel --notify "$2" >/dev/null 2>&1; return 0
}

renovar() {
  local ds d n saida rc=0 p; ds="$(dominios)"; [ -n "$ds" ] || return 0
  mkdir -p "$STATE"; exec 9>"$STATE/lock"; flock -n 9 || return 0
  if command -v certbot >/dev/null 2>&1; then saida="$(certbot renew --non-interactive 2>&1)"; rc=$?; else saida="sem-certbot"; rc=127; fi
  [ "$rc" -eq 0 ] || log "certbot terminou com erro ($rc): $(motivo "$saida")"
  webphone
  for d in $ds; do
    if p="$(desatualizado "$d")"; then
      recarrega_apache; sleep "${SSL_ESPERA:-3}"
      if p="$(desatualizado "$d")"; then avisa "$d" "ALERTA: SSL RENOVADO, MAS NAO ENTROU NO AR"$'\n'"Dominio: $d (porta $p)"$'\n'"O certificado novo existe, mas o site ainda entrega o antigo. Rode: systemctl restart httpd"; continue; fi
      log "$d: certificado novo no ar."
    fi
    n="$(dias "$LE/live/$d/fullchain.pem")"
    if [ "$n" -le "$ALERTA_DIAS" ]; then   # o certbot tenta desde 30 dias antes: chegar aqui quer dizer que falhou varios dias seguidos
      [ "$rc" -eq 0 ] && saida=sem-config
      avisa "$d" "ALERTA: SSL $([ "$n" -lt 0 ] && echo VENCIDO || { [ "$n" -eq 0 ] && echo "VENCE HOJE" || echo "VENCE EM $n DIA(S)"; })"$'\n'"Dominio: $d (validade $(vence "$LE/live/$d/fullchain.pem"))"$'\n'"A renovacao automatica nao funcionou: $(motivo "$saida")."$'\n'"Para conferir: ipbx-ssl-renovar --testar"
    elif [ "$n" -gt "$ALERTA_DIAS" ]; then rm -f "$STATE/aviso-$d"; fi
  done
  date '+%d/%m/%Y %H:%M' > "$STATE/ultima"; return 0
}

status() {
  local ds d n p ip; ds="$(dominios)"
  echo "== SSL desta central =="
  if [ -z "$ds" ]; then
    echo "Nao ha certificado Let's Encrypt neste servidor (o navegador mostra \"Inseguro\")."
    echo "Para instalar: ipbx-ssl SEU.DOMINIO.COM"
  fi
  ip="$(timeout 8 curl -s4 https://ifconfig.me 2>/dev/null)"
  for d in $ds; do
    n="$(dias "$LE/live/$d/fullchain.pem")"
    echo; echo "Dominio:    $d"
    if [ "$n" -lt 0 ]; then echo "Validade:   VENCIDO em $(vence "$LE/live/$d/fullchain.pem")"; else echo "Validade:   $(vence "$LE/live/$d/fullchain.pem") (faltam $n dias)"; fi
    if p="$(desatualizado "$d")"; then echo "No ar:      NAO - a porta $p ainda entrega outro certificado (rode: ipbx-ssl-renovar)"
    elif grep -rqsF "live/$d/" "$HTTPD"/conf "$HTTPD"/conf.d; then echo "No ar:      sim"; else echo "No ar:      NAO - o Apache nao esta configurado para usar este certificado (rode: ipbx-ssl $d)"; fi
    p="$(getent ahostsv4 "$d" 2>/dev/null | awk 'NR==1{print $1}')"
    [ -n "$p" ] && [ -n "$ip" ] && { [ "$p" = "$ip" ] && echo "DNS:        ok ($p)" || echo "DNS:        ATENCAO - aponta para $p, mas a internet desta central sai por $ip"; }
  done
  echo; echo "Renovacao automatica: $([ -f "$CRON" ] && echo "LIGADA (2x por dia)" || echo "DESLIGADA (rode: ipbx-ssl-renovar --install)")"
  [ -s "$STATE/ultima" ] && echo "Ultima verificacao:   $(cat "$STATE/ultima")"
  [ -n "$ds" ] && echo "Teste completo:       ipbx-ssl-renovar --testar"; return 0
}

testar() {
  local s; [ -n "$(dominios)" ] || { echo "Nao ha certificado Let's Encrypt neste servidor."; return 1; }
  command -v certbot >/dev/null 2>&1 || { echo "FALHOU: $(motivo sem-certbot)."; return 1; }
  echo "Simulando a renovacao com o Let's Encrypt (nao troca o certificado, leva ate 1 minuto)..."
  if s="$(certbot renew --dry-run --non-interactive 2>&1)"; then echo "OK: a renovacao automatica vai funcionar."; return 0; fi
  echo "FALHOU: $(motivo "$s")."; echo "--- detalhe ---"; echo "$s" | grep -vE '^\s*$|^- -|^Saving debug' | tail -12; return 1
}

instalar() {
  if [ "$(readlink -f "$0")" != "$(readlink -f "$BIN")" ]; then cp -f "$0" "$BIN" || return 1; fi
  chmod 755 "$BIN"; mkdir -p "$STATE"
  local m=$(( ( $(cksum < /etc/machine-id 2>/dev/null | cut -d' ' -f1 || echo 17) ) % 50 + 5 ))   # minuto diferente em cada central
  printf '# IPbx Prisma: renova o SSL e avisa se falhar (ipbx-ssl-renovar --status)\nPATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/sbin:/usr/bin:/bin:/snap/bin\n%s 5,17 * * * root %s >/dev/null 2>&1\n' "$m" "$BIN" > "$CRON"
  chmod 644 "$CRON"; echo "[✓] Renovacao automatica do SSL ligada (2x por dia). Ver: ipbx-ssl-renovar --status"
}

case "${1:-}" in
  --install) instalar ;;
  --uninstall) rm -f "$CRON"; echo "Renovacao automatica do SSL desligada." ;;
  --status) status ;;
  --testar) testar ;;
  "") renovar ;;
  *) echo "Uso: $0 [--status|--testar|--install|--uninstall]"; exit 1 ;;
esac
