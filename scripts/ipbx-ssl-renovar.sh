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
# Porta 80: o Let's Encrypt valida de fora do Brasil e o filtro de paises do firewall o barrava. So quando esta na hora de
# renovar (30 dias ou menos), a porta 80 e aberta por cerca de 1 minuto e fechada em seguida, mesmo se der erro. Nenhuma outra
# regra e tocada. Para desligar isso: SSL_ABRE_80=0 em /etc/ipbx/ssl.conf
# Nao cria nem troca dominio. Servidor sem Let's Encrypt: nao faz nada.
#
#   ipbx-ssl-renovar             renova/confere (usado pelo cron)
#   ipbx-ssl-renovar --status    mostra dominio, validade e se a renovacao automatica esta ligada (so leitura)
#   ipbx-ssl-renovar --testar    simula a renovacao de verdade com o Let's Encrypt, sem trocar o certificado
#   ipbx-ssl-renovar --remover DOMINIO   remove certificado antigo SEM uso (confere antes e guarda copia)
#   ipbx-ssl-renovar --install | --uninstall
# ==============================================================================
PATH="$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/sbin:/usr/bin:/bin:/snap/bin"; export PATH
LE="${SSL_LE_DIR:-/etc/letsencrypt}"; KEYS="${SSL_KEYS_DIR:-/etc/asterisk/keys}"; HTTPD="${SSL_HTTPD_DIR:-/etc/httpd}"
STATE="${SSL_STATE:-/var/lib/ipbx-ssl}"; LOG="${SSL_LOG:-/var/log/ipbx-ssl.log}"; CRON="${SSL_CRON:-/etc/cron.d/ipbx-ssl}"
BIN="${SSL_BIN:-/usr/local/bin/ipbx-ssl-renovar}"; ALERTA_DIAS="${SSL_ALERTA_DIAS:-20}"

SSL_ABRE_80="${SSL_ABRE_80:-1}"; RENOVA_DIAS=30; MARCA="ipbx-ssl-temporaria"
[ -r /etc/ipbx/ssl.conf ] && . /etc/ipbx/ssl.conf 2>/dev/null

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG" 2>/dev/null; [ -t 1 ] && echo "$*"; return 0; }
dominios() { local d; for d in "$LE"/live/*/; do [ -s "${d}fullchain.pem" ] && basename "$d"; done; }
dias() { local f; f="$(openssl x509 -enddate -noout -in "$1" 2>/dev/null | cut -d= -f2)"; [ -n "$f" ] || { echo -999; return; }; echo $(( ($(date -d "$f" +%s) - $(date +%s)) / 86400 )); }
vence() { date -d "$(openssl x509 -enddate -noout -in "$1" 2>/dev/null | cut -d= -f2)" '+%d/%m/%Y' 2>/dev/null; }
digital() { openssl x509 -noout -fingerprint -sha256 2>/dev/null | cut -d= -f2; }
nome_cert() { openssl x509 -noout -text -in "$1" 2>/dev/null | grep -o 'DNS:[^, ]*' | head -1 | cut -c5-; }
portas() { { echo 443; grep -rhoiE '^\s*Listen\s+\S+' "$HTTPD"/conf "$HTTPD"/conf.d 2>/dev/null | awk '{print $2}' | sed 's/.*://'; } | grep -E '^[0-9]+$' | grep -vx 80 | sort -un; }
no_ar() { timeout 8 openssl s_client -connect "127.0.0.1:$2" -servername "$1" </dev/null 2>/dev/null | digital; }

# O Apache usa este certificado? (ignora linhas comentadas e copias .bak)
no_apache() { grep -rhsE --include='*.conf' '^\s*[^#]' "$HTTPD"/conf "$HTTPD"/conf.d "$HTTPD"/conf.modules.d 2>/dev/null | grep -qF "live/$1/"; }
# Sobra: certificado de um dominio antigo que nada nesta central usa mais. Nao renova nem avisa.
sobra() { no_apache "$1" && return 1; [ -s "$KEYS/webrtc.crt" ] && [ "$(nome_cert "$KEYS/webrtc.crt")" = "$(nome_cert "$LE/live/$1/fullchain.pem")" ] && return 1; return 0; }
meu_ip() { [ -n "${MEU_IP:-}" ] || MEU_IP="$(timeout 8 curl -s4 "${SSL_IP_URL:-https://ifconfig.me}" 2>/dev/null | grep -Eo '^[0-9.]+$')"; echo "$MEU_IP"; }
ip_do() { getent ahostsv4 "$1" 2>/dev/null | awk 'NR==1{print $1}'; }

# O site entrega o certificado que esta no disco? (olha as portas HTTPS do Apache; porta sem resposta e ignorada)
desatualizado() {
  local d="$1" disco p ar; disco="$(digital < "$LE/live/$d/fullchain.pem")"
  for p in $(portas); do
    ar="$(no_ar "$d" "$p")"; [ -n "$ar" ] || continue
    [ "$ar" = "$disco" ] && continue
    # so conta se o Apache esta mesmo configurado para usar este certificado
    no_apache "$d" && { echo "$p"; return 0; }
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
# --- porta 80 aberta so durante a validacao (iptables e ip6tables), sempre com a nossa marca
fecha80() {   # remove todas as nossas regras, inclusive sobra de uma execucao interrompida
  local t i; for t in iptables ip6tables; do
    command -v "$t" >/dev/null 2>&1 || continue
    for i in 1 2 3 4 5; do "$t" -w 5 -D INPUT -p tcp --dport 80 -m comment --comment "$MARCA" -j ACCEPT 2>/dev/null || break; done
  done; return 0
}
abre80() {
  [ "$SSL_ABRE_80" = "1" ] || return 0
  trap fecha80 EXIT; trap 'fecha80; exit 130' INT TERM HUP
  local t; for t in iptables ip6tables; do command -v "$t" >/dev/null 2>&1 && "$t" -w 5 -I INPUT 1 -p tcp --dport 80 -m comment --comment "$MARCA" -j ACCEPT 2>/dev/null; done
  return 0
}
certbot_ja() {   # sem a espera aleatoria de ate 8 min do certbot (a porta ficaria aberta a toa) e com tempo maximo
  local x=""; certbot --help renew 2>/dev/null | grep -q -- '--no-random-sleep-on-renew' && x="--no-random-sleep-on-renew"
  timeout "${SSL_TEMPO_MAX:-300}" certbot renew --non-interactive $x "$@" 2>&1
}

detalhe() {   # a linha do certbot que explica o erro, sem enfeite
  echo "$1" | grep -iE 'error|fail|unable|could not|invalid|broken|expected|problem|refus|denied|not found|missing|Detail:' | grep -viE 'some challenges have failed|renew failure|could not be renewed|renewals failed|see the logfile|saving debug' | sed 's/^[[:space:]]*//' | head -2 | cut -c1-230 | tr '\n' ' ' | sed 's/ *$//'
}
motivo() {   # traduz o erro do certbot ($2 = dominio, $3 = codigo de saida)
  local ap meu; if [ -n "${2:-}" ]; then
    ap="$(ip_do "$2")"
    [ -z "$ap" ] && [ "$1" != sem-certbot ] && { echo "o dominio nao aponta para lugar nenhum (confira o DNS ou o DDNS)"; return; }
    case "$1" in *imeout*|*onnection*|*unauthorized*|*"Invalid response"*) meu="$(meu_ip)"; [ -n "$meu" ] && [ "$ap" != "$meu" ] && { echo "o dominio aponta para $ap, mas a internet desta central sai por $meu. Corrija o DNS, ou configure o dominio certo com: ipbx-ssl"; return; } ;; esac
  fi
  [ "${3:-0}" = 124 ] && { echo "o certbot demorou demais e foi interrompido; confira a internet da central"; return; }
  case "$1" in
    sem-config) echo "o certbot nao tem configuracao para renovar este dominio (rode: ipbx-ssl e informe o dominio de novo)" ;;
    sem-certbot) echo "o programa certbot nao esta instalado" ;;
    *"Another instance"*) echo "outra renovacao estava em andamento" ;;
    *"too many"*|*rateLimited*) echo "limite de tentativas do Let's Encrypt; ele libera sozinho em algumas horas" ;;
    *"parse failure"*[!0]*"broken"*|*"is broken"*|*"to be a symlink"*|*"No certificate found with name"*) echo "a configuracao deste certificado esta danificada (rode: ipbx-ssl e informe o dominio de novo)" ;;
    *"plugin does not appear to be installed"*|*"Could not choose appropriate plugin"*|*"requested apache plugin"*) echo "falta o modulo do Apache no certbot. Rode: yum install -y python3-certbot-apache" ;;
    *"bind to port 80"*|*"bind TCP port 80"*|*"binding to port 80"*) echo "este certificado foi criado no modo que exige a porta 80 livre, mas o Apache ja usa essa porta (rode: ipbx-ssl e informe o dominio de novo)" ;;
    *"nable to find a virtual host listening on port 80"*) echo "o Apache nao tem um site na porta 80 para a validacao (rode: ipbx-ssl e informe o dominio de novo)" ;;
    *"yntax error"*|*configtest*|*"Error while running apachectl"*) echo "o Apache esta com erro de configuracao; rode: apachectl configtest" ;;
    *ModuleNotFoundError*|*ImportError*|*DistributionNotFound*|*VersionConflict*) echo "a instalacao do certbot esta quebrada; reinstale: yum reinstall -y certbot python3-certbot-apache" ;;
    *NXDOMAIN*|*"no valid A"*|*"DNS problem"*) echo "o dominio nao aponta para lugar nenhum (confira o DNS ou o DDNS)" ;;
    *acme-v02*|*"Failed to establish a new connection"*|*"Network is unreachable"*|*"Name or service not known"*) echo "a central nao conseguiu falar com o Let's Encrypt (confira a internet e o DNS da central)" ;;
    *imeout*|*"onnection refused"*|*"onnection reset"*|*"Error getting validation data"*) echo "o Let's Encrypt nao conseguiu entrar pela porta 80. O firewall da central ja abre essa porta sozinho durante a renovacao; entao o bloqueio deve estar FORA dela: roteador do cliente (redirecionar a porta 80 para a central) ou firewall da hospedagem (liberar TCP 80 para qualquer origem)" ;;
    *unauthorized*|*"Invalid response"*) echo "o dominio respondeu, mas nao entregou o arquivo de validacao (redirecionamento ou bloqueio na porta 80, ou outro equipamento respondendo no lugar da central)" ;;
    *) local x; x="$(detalhe "$1")"; echo "${x:-erro sem mensagem; veja /var/log/letsencrypt/letsencrypt.log}" ;;
  esac
}
avisa() {   # no maximo 1x a cada $3 dias por dominio (padrao: 1)
  local f="$STATE/aviso-$1" ult; mkdir -p "$STATE"; ult="$(cat "$f" 2>/dev/null)"
  [ -n "$ult" ] && [ "$(( ($(date -d "$(date +%F)" +%s) - $(date -d "$ult" +%s 2>/dev/null || echo 0)) / 86400 ))" -lt "${3:-1}" ] && return 0
  date +%F > "$f"; log "AVISO: $2"
  command -v ipbx-sentinel >/dev/null 2>&1 && ipbx-sentinel --notify "$2" >/dev/null 2>&1; return 0
}

renovar() {
  local ds="" d n saida rc p; local -A S R
  mkdir -p "$STATE"; exec 9>"$STATE/lock"; flock -n 9 || return 0
  fecha80
  for d in $(dominios); do
    if sobra "$d"; then [ -f "$STATE/sobra-$d" ] || { log "$d: certificado antigo que nada usa nesta central; ignorado."; touch "$STATE/sobra-$d"; }; rm -f "$STATE/aviso-$d"; continue; fi
    rm -f "$STATE/sobra-$d"; ds="$ds $d"
    # um dominio por vez: o erro de um nao esconde nem se mistura com o do outro
    if ! command -v certbot >/dev/null 2>&1; then S[$d]=sem-certbot; R[$d]=127; continue; fi
    [ "$(dias "$LE/live/$d/fullchain.pem")" -le "$RENOVA_DIAS" ] && abre80
    S[$d]="$(certbot_ja --cert-name "$d")"; R[$d]=$?; fecha80
    [ "${R[$d]}" -eq 0 ] || log "$d: certbot terminou com erro (${R[$d]}): $(motivo "${S[$d]}" "$d" "${R[$d]}")"
  done
  [ -n "$ds" ] || return 0
  webphone
  for d in $ds; do
    if p="$(desatualizado "$d")"; then
      recarrega_apache; sleep "${SSL_ESPERA:-3}"
      if p="$(desatualizado "$d")"; then avisa "$d" "ALERTA: SSL RENOVADO, MAS NAO ENTROU NO AR"$'\n'"Dominio: $d (porta $p)"$'\n'"O certificado novo existe, mas o site ainda entrega o antigo. Rode: systemctl restart httpd"; continue; fi
      log "$d: certificado novo no ar."
    fi
    n="$(dias "$LE/live/$d/fullchain.pem")"
    if [ "$n" -le "$ALERTA_DIAS" ]; then   # o certbot tenta desde 30 dias antes: chegar aqui quer dizer que falhou varios dias seguidos
      saida="${S[$d]}"; rc="${R[$d]}"; [ "$rc" -eq 0 ] && saida=sem-config
      avisa "$d" "ALERTA: SSL $([ "$n" -lt 0 ] && echo VENCIDO || { [ "$n" -eq 0 ] && echo "VENCE HOJE" || echo "VENCE EM $n DIA(S)"; })"$'\n'"Dominio: $d (validade $(vence "$LE/live/$d/fullchain.pem"))"$'\n'"A renovacao automatica nao funcionou: $(motivo "$saida" "$d" "$rc")."$'\n'"Para conferir: ipbx-ssl-renovar --testar" "$([ "$n" -lt -30 ] && echo 7 || echo 1)"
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
  ip="$(meu_ip)"
  for d in $ds; do
    n="$(dias "$LE/live/$d/fullchain.pem")"
    echo; echo "Dominio:    $d"
    if sobra "$d"; then echo "Situacao:   SOBRA de um dominio antigo (validade $(vence "$LE/live/$d/fullchain.pem")). Nada nesta central usa. Para remover: ipbx-ssl-renovar --remover $d"; continue; fi
    if [ "$n" -lt 0 ]; then echo "Validade:   VENCIDO em $(vence "$LE/live/$d/fullchain.pem")"; else echo "Validade:   $(vence "$LE/live/$d/fullchain.pem") (faltam $n dias)"; fi
    if p="$(desatualizado "$d")"; then echo "No ar:      NAO - a porta $p ainda entrega outro certificado (rode: ipbx-ssl-renovar)"
    elif no_apache "$d"; then echo "No ar:      sim"; else echo "No ar:      NAO - o Apache nao esta configurado para usar este certificado (rode: ipbx-ssl $d)"; fi
    p="$(ip_do "$d")"
    [ -n "$p" ] || echo "DNS:        ATENCAO - o dominio nao aponta para lugar nenhum"
    [ -n "$p" ] && [ -n "$ip" ] && { [ "$p" = "$ip" ] && echo "DNS:        ok ($p)" || echo "DNS:        ATENCAO - aponta para $p, mas a internet desta central sai por $ip"; }
  done
  echo; echo "Renovacao automatica: $([ -f "$CRON" ] && echo "LIGADA (2x por dia)" || echo "DESLIGADA (rode: ipbx-ssl-renovar --install)")"
  [ -s "$STATE/ultima" ] && echo "Ultima verificacao:   $(cat "$STATE/ultima")"
  [ -n "$ds" ] && echo "Teste completo:       ipbx-ssl-renovar --testar"; return 0
}

testar() {
  local s d rc geral=0 algum=0; [ -n "$(dominios)" ] || { echo "Nao ha certificado Let's Encrypt neste servidor."; return 1; }
  command -v certbot >/dev/null 2>&1 || { echo "FALHOU: $(motivo sem-certbot)."; return 1; }
  echo "Simulando a renovacao com o Let's Encrypt (nao troca o certificado, leva ate 1 minuto)..."
  mkdir -p "$STATE"; exec 9>"$STATE/lock"; flock -w 60 9 || { echo "Outra renovacao esta em andamento; tente em 1 minuto."; return 1; }
  fecha80
  for d in $(dominios); do
    sobra "$d" && { echo "$d: sobra de um dominio antigo, ignorado."; continue; }
    algum=1; abre80; s="$(certbot_ja --dry-run --cert-name "$d")"; rc=$?; fecha80
    if [ "$rc" -eq 0 ]; then echo "$d: OK, a renovacao automatica vai funcionar."; continue; fi
    geral=1; echo "$d: FALHOU - $(motivo "$s" "$d" "$rc")."; echo "--- detalhe ---"; echo "$s" | grep -vE '^\s*$|^- -|^Saving debug' | tail -12
  done
  [ "$algum" = 1 ] || { echo "Nenhum certificado em uso nesta central. Para instalar: ipbx-ssl SEU.DOMINIO.COM"; return 1; }
  return $geral
}

remover() {   # so remove o que nada usa: apagar um certificado citado no Apache impede o Apache de subir
  local d="$1" bk; case "$d" in ''|*[!A-Za-z0-9.-]*|.*) echo "Uso: ipbx-ssl-renovar --remover DOMINIO"; return 1 ;; esac
  [ -d "$LE/live/$d" ] || { echo "Nao ha certificado de $d nesta central. Os que existem: $(dominios | tr '\n' ' ')"; return 1; }
  local uso; uso="$(grep -rnsF "live/$d/" --include='*.conf' "$HTTPD" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#')"   # linha comentada nao conta
  if [ -n "$uso" ]; then
    echo "NAO REMOVIDO: o Apache ainda usa este certificado em:"; echo "$uso" | sed 's/^/  /'
    echo "Configure primeiro o dominio certo (ipbx-ssl SEU.DOMINIO.COM) e tente de novo."; return 1
  fi
  sobra "$d" || { echo "NAO REMOVIDO: o Webphone ainda usa este certificado. Configure primeiro o dominio certo (ipbx-ssl SEU.DOMINIO.COM)."; return 1; }
  bk="${SSL_BACKUP:-/var/backup/ipbx}/ssl-$d-$(date +%Y%m%d%H%M%S).tar.gz"; mkdir -p "$(dirname "$bk")"
  ( umask 077; cd "$LE" && tar czf "$bk" $(for x in "live/$d" "archive/$d" "renewal/$d.conf"; do [ -e "$x" ] && echo "$x"; done) ) || { echo "NAO REMOVIDO: nao consegui guardar a copia de seguranca."; return 1; }
  rm -rf "${LE:?}/live/$d" "${LE:?}/archive/$d" "${LE:?}/renewal/$d.conf"; rm -f "$STATE/aviso-$d" "$STATE/sobra-$d"
  log "$d: certificado sem uso removido (copia em $bk)."; [ -t 1 ] || echo "$d: removido. Copia em $bk"
  echo "Para desfazer: tar xzf $bk -C $LE"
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
  --remover) remover "${2:-}" ;;
  "") renovar ;;
  *) echo "Uso: $0 [--status|--testar|--remover DOMINIO|--install|--uninstall]"; exit 1 ;;
esac
