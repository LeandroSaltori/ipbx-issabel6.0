#!/bin/bash
# ==============================================================================
# Script de Instalação e Atualização Automatizada - front_api (Painel PABX Prisma)
# Repositório: https://github.com/LeandroSaltori/ipbx-issabel6.0
# ==============================================================================

if [ "$EUID" -ne 0 ]; then
  echo "[-] Erro: Por favor, execute este script como root (sudo su ou sudo -i)."
  exit 1
fi

# O cron roda com PATH curto (sem /sbin): comandos como apachectl, httpd e iptables nao eram achados e partes da atualizacao falhavam em silencio.
PATH="$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/sbin:/usr/bin:/bin"; export PATH
DEST_DIR="/var/www/html/front_api"
BACKUP_OLD="/var/www/html/front_api_OLD"

# Suporte a Rollback imediato
if [ "$1" == "--rollback" ] || [ "$1" == "-r" ] || [ "$1" == "rollback" ]; then
  echo "=========================================================="
  echo "  Rollback do front_api - Restaurando pasta original"
  echo "=========================================================="
  if [ -d "$BACKUP_OLD" ]; then
    echo "[+] Removendo pasta atual $DEST_DIR..."
    rm -rf "$DEST_DIR"
    echo "[+] Restaurando $BACKUP_OLD para $DEST_DIR..."
    /bin/cp -rf "$BACKUP_OLD" "$DEST_DIR"
    chown -R asterisk:asterisk "$DEST_DIR"
    chmod -R 755 "$DEST_DIR"
    [ -f "$DEST_DIR/.ht_whatsapp_config.sqlite" ] && chmod 666 "$DEST_DIR/.ht_whatsapp_config.sqlite" 2>/dev/null || true
    [ -f "$DEST_DIR/pabx_panel/.ht_whatsapp_config.sqlite" ] && chmod 666 "$DEST_DIR/pabx_panel/.ht_whatsapp_config.sqlite" 2>/dev/null || true
    echo "[✓] Rollback concluído com sucesso! Pasta original restaurada."
    exit 0
  else
    echo "[-] Erro: Backup original $BACKUP_OLD não foi encontrado para rollback."
    exit 1
  fi
fi

echo "=========================================================="
echo "  Instalador Automático - front_api (Painel PABX Asterisk)"
echo "=========================================================="

# O painel novo exige PHP >= 7.0 (usa "??"). Em PHP antigo (ex.: Issabel 4 = PHP 5.4) a pagina
# quebra com erro de sintaxe, entao NAO instala e nao mexe no que ja existe.
if command -v php &>/dev/null && ! php -r 'exit(PHP_VERSION_ID >= 70000 ? 0 : 1);' 2>/dev/null; then
  echo "[-] Este servidor usa PHP $(php -r 'echo PHP_VERSION;' 2>/dev/null), e o painel novo exige PHP 7.0 ou superior."
  echo "    Instalacao CANCELADA: nada foi alterado. (Issabel 4 usa PHP 5.4; o painel novo e para Issabel 5.)"
  echo "    Se um painel anterior ja foi sobrescrito por engano: bash $0 --rollback"
  exit 1
fi

# 1. Localização da fonte de arquivos
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP_REPO=""

if [ -f "$SCRIPT_DIR/index.php" ] && [ -d "$SCRIPT_DIR/pabx_panel" ]; then
  SOURCE_DIR="$SCRIPT_DIR"
elif [ -d "$SCRIPT_DIR/front_api" ] && [ -f "$SCRIPT_DIR/front_api/index.php" ]; then
  SOURCE_DIR="$SCRIPT_DIR/front_api"
elif [ -d "$SCRIPT_DIR/src/front_api" ] && [ -f "$SCRIPT_DIR/src/front_api/index.php" ]; then
  SOURCE_DIR="$SCRIPT_DIR/src/front_api"
else
  echo "[+] Baixando os arquivos mais recentes do repositório GitHub..."
  TMP_REPO="/tmp/ipbx-front-api-install"
  rm -rf "$TMP_REPO"
  if command -v git &>/dev/null; then
    git clone --depth 1 https://github.com/LeandroSaltori/ipbx-issabel6.0.git "$TMP_REPO"
  else
    mkdir -p "$TMP_REPO"
    curl -sSL https://github.com/LeandroSaltori/ipbx-issabel6.0/archive/refs/heads/main.tar.gz | tar -xz -C "$TMP_REPO" --strip-components=1
  fi
  SOURCE_DIR="$TMP_REPO/src/front_api"
fi

if [ ! -d "$SOURCE_DIR" ] || [ ! -f "$SOURCE_DIR/index.php" ]; then
  echo "[-] Erro: Não foi possível localizar os arquivos válidos do front_api."
  [ -n "$TMP_REPO" ] && rm -rf "$TMP_REPO"
  exit 1
fi

# 2. Backup da pasta original do sistema (Padrão front_api_OLD)
if [ -d "$DEST_DIR" ]; then
  if [ ! -d "$BACKUP_OLD" ]; then
    echo "[+] Criando backup seguro da pasta original: $DEST_DIR -> $BACKUP_OLD..."
    /bin/cp -rf "$DEST_DIR" "$BACKUP_OLD"
    echo "[✓] Pasta original preservada com sucesso em $BACKUP_OLD."
  else
    echo "[*] Backup original $BACKUP_OLD já preservado. Atualizando pasta de produção..."
  fi
fi

# 3. Cópia e implantação dos arquivos novos
# Preserva a base SQLite de produção (configurações, token da API, usuários, histórico):
# o repositório traz um .ht_whatsapp_config.sqlite de exemplo que NÃO pode sobrescrever a base viva.
KEEP_DIR="$(mktemp -d /tmp/front_api_keep.XXXXXX)"
for rel in ".ht_whatsapp_config.sqlite" "pabx_panel/.ht_whatsapp_config.sqlite"; do
  if [ -f "$DEST_DIR/$rel" ]; then
    mkdir -p "$KEEP_DIR/$(dirname "$rel")"
    /bin/cp -p "$DEST_DIR/$rel" "$KEEP_DIR/$rel"
  fi
done
if [ -d "$DEST_DIR/pabx_panel/logs" ]; then
  mkdir -p "$KEEP_DIR/pabx_panel"
  /bin/cp -rp "$DEST_DIR/pabx_panel/logs" "$KEEP_DIR/pabx_panel/logs"
fi

echo "[+] Copiando arquivos atualizados para $DEST_DIR..."
mkdir -p "$DEST_DIR"
/bin/cp -rf "$SOURCE_DIR/"* "$DEST_DIR/"

# Mapa do Sistema: gera a partir do código e do histórico do repositório (se possível) e instala no painel
REPO_ROOT="$(cd "$SOURCE_DIR/../.." 2>/dev/null && pwd)"
if [ -f "$REPO_ROOT/scripts/gerar-mapa.py" ]; then
  if command -v python3 &>/dev/null && command -v git &>/dev/null && [ -d "$REPO_ROOT/.git" ]; then
    (cd "$REPO_ROOT" && { git rev-parse --is-shallow-repository 2>/dev/null | grep -q true && git fetch --unshallow -q 2>/dev/null; python3 scripts/gerar-mapa.py >/dev/null 2>&1; }) || true
  fi
  if [ -f "$REPO_ROOT/docs/mapa-do-ipbx.html" ]; then
    mkdir -p "$DEST_DIR/pabx_panel/mapa"
    /bin/cp -f "$REPO_ROOT/docs/mapa-do-ipbx.html" "$DEST_DIR/pabx_panel/mapa/mapa-do-ipbx.html" && echo "[+] Mapa do Sistema atualizado."
  fi
fi

# Restaura a base e os logs de produção por cima dos arquivos de exemplo
for rel in ".ht_whatsapp_config.sqlite" "pabx_panel/.ht_whatsapp_config.sqlite"; do
  if [ -f "$KEEP_DIR/$rel" ]; then
    /bin/cp -pf "$KEEP_DIR/$rel" "$DEST_DIR/$rel"
    echo "[✓] Base preservada: $rel"
  fi
done
[ -d "$KEEP_DIR/pabx_panel/logs" ] && /bin/cp -rpf "$KEEP_DIR/pabx_panel/logs/." "$DEST_DIR/pabx_panel/logs/"
rm -rf "$KEEP_DIR"

# Entrada única (painel clássico -> painel novo): segredo compartilhado, criado uma vez e nunca sobrescrito
if [ ! -s /etc/ipbx/sso.key ]; then
  mkdir -p /etc/ipbx
  head -c 48 /dev/urandom | base64 | tr -d '\n' > /etc/ipbx/sso.key
  echo "[+] Chave de entrada única criada em /etc/ipbx/sso.key"
fi
chown root:asterisk /etc/ipbx/sso.key 2>/dev/null || true
chmod 640 /etc/ipbx/sso.key 2>/dev/null || true

# 4. Ajuste estrito de permissões e proprietário do PABX
echo "[+] Ajustando permissões de sistema..."
chown -R asterisk:asterisk "$DEST_DIR"
# Copias de seguranca dos Grupos de Chamada (o painel roda como asterisk e precisa escrever aqui; sem isto ele usa uma pasta oculta propria)
mkdir -p /var/backup/ipbx/grupos 2>/dev/null && chown asterisk:asterisk /var/backup/ipbx/grupos 2>/dev/null && chmod 750 /var/backup/ipbx/grupos 2>/dev/null || true
chmod -R 755 "$DEST_DIR"

# Permissão nos bancos SQLite se presentes
[ -f "$DEST_DIR/.ht_whatsapp_config.sqlite" ] && chmod 666 "$DEST_DIR/.ht_whatsapp_config.sqlite" 2>/dev/null || true
[ -f "$DEST_DIR/pabx_panel/.ht_whatsapp_config.sqlite" ] && chmod 666 "$DEST_DIR/pabx_panel/.ht_whatsapp_config.sqlite" 2>/dev/null || true

# Opcional: --sem-login (painel aberto, só para testes) ou --com-login (volta a exigir senha)
for arg in "$@"; do
  case "$arg" in
    --sem-login) php "$DEST_DIR/pabx_panel/set_auth.php" off || true ;;
    --com-login) php "$DEST_DIR/pabx_panel/set_auth.php" on || true ;;
  esac
done

# Senha inicial do painel: só gera se ninguém tiver senha definida ainda
if command -v php &>/dev/null && [ -f "$DEST_DIR/pabx_panel/set_password.php" ]; then
  echo "[+] Verificando senha de acesso do painel..."
  php "$DEST_DIR/pabx_panel/set_password.php" || true
  chown -R asterisk:asterisk "$DEST_DIR"
  [ -f "$DEST_DIR/pabx_panel/.ht_whatsapp_config.sqlite" ] && chmod 666 "$DEST_DIR/pabx_panel/.ht_whatsapp_config.sqlite" 2>/dev/null || true
# Banco em modo WAL: arquivos auxiliares (-wal/-shm) precisam ser gravaveis pelo Apache/cron (usuario asterisk)
for f in "$DEST_DIR"/pabx_panel/.ht_whatsapp_config.sqlite-wal "$DEST_DIR"/pabx_panel/.ht_whatsapp_config.sqlite-shm; do [ -f "$f" ] && chmod 666 "$f" 2>/dev/null; done; true
fi

# Cron de abandono de fila (WhatsApp para cliente/supervisor) - idempotente
if [ -d /etc/cron.d ]; then
  PHP_BIN="$(command -v php || echo /usr/bin/php)"
  cat > /etc/cron.d/ipbx-front-api <<CRON
# IPbx Prisma - notificacao WhatsApp de abandono de fila (gerado por instalar-front-api.sh)
* * * * * asterisk $PHP_BIN $DEST_DIR/pabx_panel/cron/send_queue_abandon.php >/dev/null 2>&1
# IPbx Prisma - resumo por IA e link da gravacao ao atendente (WhatsApp)
* * * * * asterisk $PHP_BIN $DEST_DIR/pabx_panel/cron/send_call_summaries.php >/dev/null 2>&1
# IPbx Prisma - aviso de chamada perdida ao atendente (WhatsApp), lido do CDR do Issabel
* * * * * asterisk $PHP_BIN $DEST_DIR/pabx_panel/cron/send_missed_calls.php >/dev/null 2>&1
# IPbx Prisma - alerta de tronco fora do ar (WhatsApp ao supervisor)
* * * * * asterisk $PHP_BIN $DEST_DIR/pabx_panel/cron/check_trunks.php >/dev/null 2>&1
# IPbx Prisma - WhatsApps agendados (painel e Chat IA) e relatórios agendados
* * * * * asterisk $PHP_BIN $DEST_DIR/pabx_panel/cron/send_wa_scheduled.php >/dev/null 2>&1
* * * * * asterisk $PHP_BIN $DEST_DIR/pabx_panel/cron/send_scheduled_reports.php >/dev/null 2>&1
# IPbx Prisma - Agenda do painel novo e do painel clássico sempre iguais
* * * * * asterisk $PHP_BIN $DEST_DIR/pabx_panel/cron/sync_address_book.php >/dev/null 2>&1
CRON
  chmod 644 /etc/cron.d/ipbx-front-api
  echo "[✓] Crons (abandono de fila, resumo de chamadas, chamadas perdidas, alerta de tronco, envios e relatórios agendados) instalados em /etc/cron.d/ipbx-front-api"
fi

# Fail2ban do Issabel: jail "ipbx-front-api" (bloqueio de IP por falhas de login do painel)
# Gerido nas telas nativas do Issabel: Security > Fail2ban (jails) e Security > Fail2ban Banned IPs.
if [ -d /etc/fail2ban ]; then
  F2B_LOG_DIR="/var/log/ipbx-front-api"
  mkdir -p "$F2B_LOG_DIR"
  touch "$F2B_LOG_DIR/auth.log"
  chown -R asterisk:asterisk "$F2B_LOG_DIR"
  chmod 755 "$F2B_LOG_DIR"; chmod 644 "$F2B_LOG_DIR/auth.log"

  F2B_SUM_ANTES="$(cat /etc/fail2ban/filter.d/ipbx-front-api.conf /etc/fail2ban/jail.d/issabel.conf /etc/fail2ban/jail.d/ipbx-front-api.conf 2>/dev/null | md5sum)"
  cat > /etc/fail2ban/filter.d/ipbx-front-api.conf <<'F2BFILTER'
# IPbx Prisma - falhas de login no painel front_api
[Definition]
failregex = ^.*ipbx-front-api LOGIN_FAIL ip=<HOST> user=\S*\s*$
ignoreregex =
F2BFILTER

  JAIL_BLOCK='[ipbx-front-api]
enabled = true
filter = ipbx-front-api
logpath = /var/log/ipbx-front-api/auth.log
port = http,https
maxretry = 5
findtime = 600
bantime = 3600'

  ISSABEL_JAILS="/etc/fail2ban/jail.d/issabel.conf"
  if [ -f "$ISSABEL_JAILS" ]; then
    # Dentro do arquivo do Issabel, para aparecer/ser editável em Security > Fail2ban
    if ! grep -q '^\[ipbx-front-api\]' "$ISSABEL_JAILS"; then
      [ -f "$ISSABEL_JAILS.bak-ipbx" ] || /bin/cp -p "$ISSABEL_JAILS" "$ISSABEL_JAILS.bak-ipbx"
      printf '\n%s\n' "$JAIL_BLOCK" >> "$ISSABEL_JAILS"
    fi
    rm -f /etc/fail2ban/jail.d/ipbx-front-api.conf
  else
    printf '%s\n' "$JAIL_BLOCK" > /etc/fail2ban/jail.d/ipbx-front-api.conf
  fi

  cat > /etc/logrotate.d/ipbx-front-api <<'LOGROT'
/var/log/ipbx-front-api/auth.log {
    weekly
    rotate 8
    compress
    missingok
    notifempty
    copytruncate
}
LOGROT

  # So recarrega o fail2ban se algo mudou (reload sem necessidade derruba o firewall por instantes e gera falso alarme no Sentinel)
  F2B_SUM_DEPOIS="$(cat /etc/fail2ban/filter.d/ipbx-front-api.conf /etc/fail2ban/jail.d/issabel.conf /etc/fail2ban/jail.d/ipbx-front-api.conf 2>/dev/null | md5sum)"
  if [ "$F2B_SUM_ANTES" = "$F2B_SUM_DEPOIS" ]; then
    :
  elif [ -x /usr/bin/issabel-helper ]; then
    /usr/bin/issabel-helper fb_client reload >/dev/null 2>&1 || fail2ban-client reload >/dev/null 2>&1 || true
  elif command -v fail2ban-client &>/dev/null; then
    fail2ban-client reload >/dev/null 2>&1 || true
  fi
  echo "[✓] Jail fail2ban 'ipbx-front-api' instalado (5 falhas/10 min = banimento de 1h)."
fi

# Telas nativas do Issabel (lista de IPs banidos e jails) com o jail do painel
if [ -d "$SOURCE_DIR/../modules/sec_fb_banned" ] && [ -d /var/www/html/modules/sec_fb_banned ]; then
  /bin/cp -f "$SOURCE_DIR/../modules/sec_fb_banned/index.php" /var/www/html/modules/sec_fb_banned/index.php
  /bin/cp -f "$SOURCE_DIR/../modules/sec_fb_admin/libs/IssabelF2Bservice.class.php" /var/www/html/modules/sec_fb_admin/libs/IssabelF2Bservice.class.php
  echo "[✓] Telas nativas do Fail2ban atualizadas para exibir o jail do painel."
fi

# Login novo da Prisma com a escolha "Painel Novo 6.0 / Painel Clássico" (padrão em todo cliente novo).
# Usa os patches do repositório (cada um cria o snapshot em /var/backup/ipbx e pode ser desfeito com --desfazer).
PATCH_DIR="$SOURCE_DIR/../../docs/patches/painel-antigo"
if [ -f "$PATCH_DIR/seletor-painel/aplicar.sh" ] && [ -f "$PATCH_DIR/login-novo/aplicar-login.sh" ]; then
  if [ -f /var/www/html/index.php ] && [ -f /var/www/html/themes/prisma_v5/_common/login.tpl ]; then
    if bash "$PATCH_DIR/seletor-painel/aplicar.sh" && bash "$PATCH_DIR/login-novo/aplicar-login.sh"; then
      echo "[✓] Tela de login com escolha Painel Novo 6.0 / Clássico aplicada."
    else
      echo "[!] Aviso: o login com escolha de painel não foi aplicado (o painel novo segue funcionando). Rode os patches em docs/patches/painel-antigo à mão."
    fi
  else
    echo "[!] Tema prisma_v5 do painel clássico não encontrado: login com escolha de painel não aplicado."
  fi
fi

# Limpeza de arquivos temporários se houve clone
if [ -n "$TMP_REPO" ] && [ -d "$TMP_REPO" ]; then
  rm -rf "$TMP_REPO"
fi

# 5. Identificação de IP para exibição
IP_LOCAL=$(hostname -I 2>/dev/null | awk '{print $1}')
if [ -z "$IP_LOCAL" ]; then
  IP_LOCAL="IP_DO_SEU_SERVIDOR"
fi

echo "=========================================================="
echo " [✓] front_api instalado com sucesso no PABX!"
# Permite abrir o painel dentro de outro site (app embutido): cookies do login (painel clássico e novo) com
# SameSite=None apenas em HTTPS e sem o bloqueio de moldura. Não restringe acesso por IP nem por domínio.
EMB=/etc/httpd/conf.d/ipbx-embed.conf
if [ -d /etc/httpd/conf.d ]; then
  cat > "$EMB" <<'EMBCONF'
# IPbx Prisma - permite embutir o painel em outro site (gerado pelo instalador do front_api)
<IfModule mod_headers.c>
    Header always unset X-Frame-Options
    <If "%{HTTPS} == 'on'">
        Header always edit Set-Cookie "^((?!.*SameSite).*)$" "$1; SameSite=None; Secure"
        Header always edit Set-Cookie "(?i);\s*SameSite=(Lax|Strict)" "; SameSite=None; Secure"
    </If>
</IfModule>
EMBCONF
  if ! (apachectl configtest >/dev/null 2>&1 || httpd -t >/dev/null 2>&1); then
    rm -f "$EMB"; echo "[!] Ajuste de moldura não aplicado (configuração do Apache não aceitou); o painel segue normal."
  else
    echo "[+] Painel liberado para abrir embutido em outros sites (HTTPS), sem restringir acesso por IP."
  fi
fi
# Proteção das pastas internas do painel: as telas (modules), bibliotecas (includes), configuração, tarefas (cron), logs e bancos
# nunca devem ser abertos pela URL. O painel e as APIs continuam pelo index.php (com login), get_audio.php, webphone.php etc.
# Não restringe acesso por IP nem por domínio. Desfaz: remova /etc/httpd/conf.d/ipbx-protect.conf e recarregue o Apache.
PROT=/etc/httpd/conf.d/ipbx-protect.conf
if [ -d /etc/httpd/conf.d ]; then
  cp -f "$PROT" "$PROT.bak" 2>/dev/null
  cat > "$PROT" <<PROTCONF
# IPbx Prisma - bloqueia acesso direto as pastas internas do painel (gerado pelo instalador do front_api)
<DirectoryMatch "^$DEST_DIR/pabx_panel/(modules|includes|config|cron|logs|parselog|docs)(/|\$)">
    Require all denied
</DirectoryMatch>
<FilesMatch "\.(sqlite|sqlite3|db|log|bak|sql|ini|env|sh|md)\$">
    <If "%{REQUEST_URI} =~ m#^/front_api/#">
        Require all denied
    </If>
</FilesMatch>
PROTCONF
  if ! (apachectl configtest >/dev/null 2>&1 || httpd -t >/dev/null 2>&1); then
    if [ -f "$PROT.bak" ]; then mv -f "$PROT.bak" "$PROT"; else rm -f "$PROT"; fi
    echo "[!] Bloqueio de pastas internas não aplicado (configuração do Apache não aceitou); o painel segue protegido pelo código."
  else
    rm -f "$PROT.bak"; echo "[+] Pastas internas do painel (telas, bibliotecas, config, logs, bancos) bloqueadas para acesso direto pela URL."
  fi
fi
# API REST do PBX (/pbxapi): foi o caminho da invasão de 26/11/2026 (login com a senha do admin, criação de regras no dialplan e
# execução de comandos). O painel IPbx fala com ela por dentro do servidor (127.0.0.1), então de fora ela fica fechada. Não restringe
# o acesso ao PABX nem ao painel por IP ou domínio: só esse caminho da API. Se algum cliente integra um sistema externo nela:
#   touch /etc/ipbx/pbxapi-externo.liberado   e rode o instalador de novo (o Sentinel segue avisando de abuso).
# Desfaz: rm /etc/httpd/conf.d/ipbx-pbxapi.conf && systemctl reload httpd
PBXAPI=/etc/httpd/conf.d/ipbx-pbxapi.conf
if [ -d /etc/httpd/conf.d ]; then
  PBXAPI_URL=$(php -r '$f=$argv[1]; if(!is_file($f)) exit; try{$d=new PDO("sqlite:".$f); $r=$d->query("SELECT * FROM settings WHERE key_name=\"pbxapi_url\""); $w=$r?$r->fetch(PDO::FETCH_NUM):null; if($w) echo implode(" ",$w);}catch(Throwable $e){}' "$DEST_DIR/pabx_panel/.ht_whatsapp_config.sqlite" 2>/dev/null)
  if [ -f /etc/ipbx/pbxapi-externo.liberado ]; then
    rm -f "$PBXAPI"; echo "[i] API do PBX mantida aberta para acesso externo (/etc/ipbx/pbxapi-externo.liberado); o Sentinel segue monitorando."
  elif [ -n "$PBXAPI_URL" ] && ! printf '%s' "$PBXAPI_URL" | grep -qiE '127\.0\.0\.1|localhost|\[::1\]'; then
    echo "[i] O painel usa a API do PBX por um endereço externo (${PBXAPI_URL}); bloqueio de /pbxapi NÃO aplicado para não quebrar. Troque para https://127.0.0.1/pbxapi em Configurações > API e rode o instalador de novo."
  else
    SELFIPS=$(hostname -I 2>/dev/null | tr ' ' '\n' | grep -E '^[0-9a-fA-F:.]+$' | tr '\n' ' ')
    # Se o painel NAO usa a API (nada configurado em Configuracoes > API), ela fica fechada para todos, ate para o proprio servidor.
    # Se o painel a usa, so o proprio servidor alcanca. Reversivel: apague este arquivo e recarregue o Apache.
    if [ -n "$PBXAPI_URL" ]; then PBXAPI_MODO="so responde ao proprio servidor (o painel a usa)"; PBXAPI_REGRA="Require ip 127.0.0.1 ::1 $SELFIPS"
    else PBXAPI_MODO="fechada para todos (o painel nao a usa)"; PBXAPI_REGRA="Require all denied"; fi
    cp -f "$PBXAPI" "$PBXAPI.bak" 2>/dev/null
    cat > "$PBXAPI" <<PBXAPICONF
# IPbx Prisma - API REST do PBX (/pbxapi) ${PBXAPI_MODO} (gerado pelo instalador do front_api)
<LocationMatch "^/pbxapi">
    ${PBXAPI_REGRA}
</LocationMatch>
PBXAPICONF
    if ! (apachectl configtest >/dev/null 2>&1 || httpd -t >/dev/null 2>&1); then
      if [ -f "$PBXAPI.bak" ]; then mv -f "$PBXAPI.bak" "$PBXAPI"; else rm -f "$PBXAPI"; fi
      echo "[!] Bloqueio da API do PBX (/pbxapi) não aplicado (configuração do Apache não aceitou); o Sentinel segue monitorando abuso."
    else
      rm -f "$PBXAPI.bak"; echo "[+] API do PBX (/pbxapi): ${PBXAPI_MODO}."
    fi
  fi
fi
# Portas internas (AMI 5038 e MySQL 3306) so para o proprio servidor: foi por elas (e pela /pbxapi) que as invasoes de nov/2026 chegaram a
# senhas e comandos. O painel e a central usam "localhost", entao nada muda no uso. Quem integra um sistema EXTERNO nessas portas:
#   touch /etc/ipbx/portas-externas.liberado   e rode o instalador de novo (nada e alterado enquanto o arquivo existir).
# Desfaz: restaurar a copia em /var/backup/ipbx/portas/ (ou apagar /etc/my.cnf.d/ipbx-bind-local.cnf) e reiniciar o servico.
PORTAS_BK=/var/backup/ipbx/portas
MGR_CONF="${IPBX_MANAGER_CONF:-/etc/asterisk/manager.conf}"
MY_LOCAL="${IPBX_MYCNF_LOCAL:-/etc/my.cnf.d/ipbx-bind-local.cnf}"
# Trava: se algo do PROPRIO painel (ou o FOP) estiver apontado para o IP/dominio do servidor e nao para localhost, fechar a porta quebraria
# o painel. Nesse caso a porta correspondente NAO e fechada e o aviso diz o que trocar.
cfg_setting() { php -r '$f=$argv[1]; if(!is_file($f)) exit; try{$d=new PDO("sqlite:".$f); $r=$d->prepare("SELECT value FROM settings WHERE key_name=?"); $r->execute([$argv[2]]); $w=$r->fetch(PDO::FETCH_NUM); if($w) echo trim((string)$w[0]);}catch(Throwable $e){}' "$DEST_DIR/pabx_panel/.ht_whatsapp_config.sqlite" "$1" 2>/dev/null; }
is_local_host() { case "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" in ""|localhost|127.0.0.1|::1|\[::1\]) return 0;; *) return 1;; esac; }
PORTA_AMI_OK=1; PORTA_DB_OK=1
AMI_H=$(cfg_setting ami_host); DB_H=$(cfg_setting asterisk_db_host)
is_local_host "$AMI_H" || { PORTA_AMI_OK=0; echo "[i] AMI (5038) NAO fechado: o painel esta configurado para usar o AMI em '${AMI_H}'. Troque para 127.0.0.1 em Configuracoes > AMI e rode o instalador de novo."; }
is_local_host "$DB_H" || { PORTA_DB_OK=0; echo "[i] MySQL (3306) NAO fechado: o painel esta configurado para usar o banco em '${DB_H}'. Troque para 127.0.0.1 e rode o instalador de novo."; }
for FOPC in /usr/local/fop2/fop2.cfg /etc/asterisk/fop2/fop2.cfg; do
  if [ -f "$FOPC" ]; then FOPH=$(grep -E '^[[:space:]]*manager_host[[:space:]]*=' "$FOPC" | head -1 | sed -E 's/.*=[[:space:]]*//; s/[[:space:]]+$//')
    is_local_host "$FOPH" || { PORTA_AMI_OK=0; echo "[i] AMI (5038) NAO fechado: o FOP usa manager_host=${FOPH} (${FOPC}). Troque para localhost e rode o instalador de novo."; }
  fi
done
if [ -f /etc/ipbx/portas-externas.liberado ]; then
  echo "[i] Portas AMI/MySQL mantidas como estao (/etc/ipbx/portas-externas.liberado)."
else
  # AMI (Asterisk Manager): bindaddr 0.0.0.0 -> 127.0.0.1
  if [ "$PORTA_AMI_OK" = "1" ] && [ -f "$MGR_CONF" ] && grep -qE '^[[:space:]]*bindaddr[[:space:]]*=[[:space:]]*0\.0\.0\.0' "$MGR_CONF"; then
    mkdir -p "$PORTAS_BK"; cp -p "$MGR_CONF" "$PORTAS_BK/manager.conf.$(date +%Y%m%d_%H%M%S)" 2>/dev/null
    sed -i -E 's/^([[:space:]]*bindaddr[[:space:]]*=[[:space:]]*)0\.0\.0\.0/\1127.0.0.1/' "$MGR_CONF"
    [ "${IPBX_NO_RELOAD:-0}" = "1" ] || asterisk -rx "manager reload" >/dev/null 2>&1
    echo "[+] AMI (5038) agora escuta so no proprio servidor."
  fi
  # MySQL/MariaDB: bind-address=127.0.0.1 (precisa reiniciar o banco; so reinicia se nao houver ligacao em andamento)
  if [ "$PORTA_DB_OK" = "1" ] && { [ -d "$(dirname "$MY_LOCAL")" ] || [ -n "${IPBX_MYCNF_LOCAL:-}" ]; }; then
    if [ ! -f "$MY_LOCAL" ] && ! grep -rqE '^[[:space:]]*bind-address[[:space:]]*=[[:space:]]*127\.0\.0\.1' /etc/my.cnf /etc/my.cnf.d 2>/dev/null; then
      printf '# IPbx Prisma - banco so para o proprio servidor (remova este arquivo e reinicie o banco para desfazer)\n[mysqld]\nbind-address=127.0.0.1\n' > "$MY_LOCAL"
      echo "[+] MySQL (3306) configurado para escutar so no proprio servidor."
    fi
    if [ -f "$MY_LOCAL" ] && [ "${IPBX_NO_RELOAD:-0}" != "1" ] && ss -ltn 2>/dev/null | grep -qE '(0\.0\.0\.0|\*|\[::\]):3306[[:space:]]'; then
      CH_ATIVAS=$(asterisk -rx "core show channels count" 2>/dev/null | grep -oE '^[0-9]+ active call' | grep -oE '^[0-9]+')
      if [ "${CH_ATIVAS:-1}" = "0" ]; then
        systemctl restart mariadb 2>/dev/null || systemctl restart mysqld 2>/dev/null || service mysqld restart >/dev/null 2>&1
        echo "[+] Banco reiniciado para aplicar: 3306 agora so no proprio servidor."
      else
        echo "[i] 3306 sera fechado ao reiniciar o banco: ha ligacoes em andamento, fica para a proxima atualizacao (madrugada)."
      fi
    fi
  fi
fi

# Gerenciador de arquivos do modulo de VPN (elFinder, /ovpn2): o conector de 2017 vem da imagem base SEM login e aponta para as
# chaves dos clientes de VPN (/etc/openvpn/clientkeys); robos da internet ja o testam (dez/2026). Passa a exigir o login do painel
# (a tela de VPN continua funcionando). Copia de seguranca em /var/backup/ipbx/ovpn2/. Para desfazer: restaure a copia, ou crie
# /etc/ipbx/ovpn-conector-aberto.liberado para o instalador nao aplicar de novo.
OVPN_CONN="${IPBX_OVPN_CONNECTOR:-/var/www/html/ovpn2/misc/elfinder-connector/connector2.php}"
if [ -f "$OVPN_CONN" ] && [ ! -e /etc/ipbx/ovpn-conector-aberto.liberado ] && ! grep -q 'IPBX-AUTH' "$OVPN_CONN" 2>/dev/null && head -n 1 "$OVPN_CONN" | grep -q '^<?php'; then
  OVPN_BK="/var/backup/ipbx/ovpn2"; mkdir -p "$OVPN_BK" 2>/dev/null
  cp -p "$OVPN_CONN" "$OVPN_BK/connector2.php.$(date +%Y%m%d%H%M%S)" 2>/dev/null
  OVPN_TMP="$(mktemp)"
  {
    echo '<?php'
    echo '/* IPBX-AUTH: exige login do painel (este conector nao tinha autenticacao). Restaurar: /var/backup/ipbx/ovpn2/ */'
    echo 'session_name("issabelSession"); @session_start();'
    echo 'if (empty($_SESSION["issabel_user"])) { http_response_code(403); header("Content-Type: application/json"); echo "{\"error\":[\"errAccess\"]}"; exit; }'
    tail -n +2 "$OVPN_CONN"
  } > "$OVPN_TMP"
  if php -l "$OVPN_TMP" >/dev/null 2>&1; then
    cat "$OVPN_TMP" > "$OVPN_CONN" && echo "[+] Gerenciador de arquivos da VPN (/ovpn2): agora exige login no painel."
  else
    echo "[!] Nao foi possivel proteger o conector da VPN (erro de sintaxe); mantido como estava."
  fi
  rm -f "$OVPN_TMP"
fi

# Sudo amplo do usuário asterisk: versões antigas deste instalador criavam /etc/sudoers.d/asterisk com "NOPASSWD: ALL", o que dá root a
# quem executa comando como asterisk (foi o que o invasor de 26/11/2026 teve). O painel chama retrieve_conf e asterisk como o próprio
# usuário asterisk, sem sudo. Só remove se o arquivo for EXATAMENTE essa linha do instalador (nunca mexe no sudoers padrão do Issabel,
# /etc/sudoers.d/issabel) e só depois de provar que o asterisk aplica a configuração sem sudo. Guarda cópia em /var/backup/ipbx.
# Desfaz: cp /var/backup/ipbx/sudoers-asterisk.AAAAMMDD-HHMMSS /etc/sudoers.d/asterisk && chmod 440 /etc/sudoers.d/asterisk
SUDF="${IPBX_SUDOERS_FILE:-/etc/sudoers.d/asterisk}"; SUDBAKDIR="${IPBX_SUDOERS_BACKUP_DIR:-/var/backup/ipbx}"
if [ -f "$SUDF" ] && [ "$(tr -d '[:space:]' < "$SUDF" 2>/dev/null)" = "asteriskALL=(ALL)NOPASSWD:ALL" ]; then
  if [ ! -x /var/lib/asterisk/bin/retrieve_conf ] || su -s /bin/bash asterisk -c '/var/lib/asterisk/bin/retrieve_conf' >/dev/null 2>&1; then
    mkdir -p "$SUDBAKDIR" 2>/dev/null; SUDBAK="$SUDBAKDIR/sudoers-asterisk.$(date +%Y%m%d-%H%M%S)"
    if cp -p "$SUDF" "$SUDBAK" 2>/dev/null; then
      rm -f "$SUDF"; echo "[+] Sudo amplo do usuário asterisk removido (o painel aplica as mudanças sem ele). Cópia: $SUDBAK"
    else
      echo "[!] Sudo amplo do usuário asterisk mantido (não consegui gravar a cópia de segurança em $SUDBAKDIR)."
    fi
  else
    echo "[!] Sudo amplo do usuário asterisk mantido: o asterisk não conseguiu aplicar a configuração sem ele neste servidor. O Sentinel segue avisando."
  fi
fi
# PHP-FPM: o padrão do sistema tem poucos processos (5). Com o painel aberto em várias abas/telas, todos ficam ocupados
# e as páginas ficam "só carregando" até dar 504. Aqui o limite acompanha a memória do servidor (nunca diminui o que já existe)
# e liga o log de requisições lentas (mostra em qual linha do PHP uma tela travou): /var/log/php-fpm/ipbx-slow.log
FPMW=/etc/php-fpm.d/www.conf; FPMZ=/etc/php-fpm.d/zz-ipbx-pool.conf
if [ -f "$FPMW" ] && command -v php-fpm >/dev/null 2>&1; then
  MEM_MB=$(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null); MEM_MB=${MEM_MB:-2048}
  NEWMAX=$(( MEM_MB / 150 )); [ "$NEWMAX" -lt 12 ] && NEWMAX=12; [ "$NEWMAX" -gt 40 ] && NEWMAX=40
  CURMAX=$(grep -E '^\s*pm\.max_children\s*=' "$FPMW" | tail -1 | sed 's/.*=\s*//' | tr -dc '0-9'); CURMAX=${CURMAX:-0}
  [ "$CURMAX" -gt "$NEWMAX" ] && NEWMAX=$CURMAX
  mkdir -p /var/log/php-fpm 2>/dev/null
  cp -f "$FPMZ" "$FPMZ.bak" 2>/dev/null
  cat > "$FPMZ" <<FPMCONF
; IPbx Prisma - ajuste de processos do PHP-FPM (gerado pelo instalador do front_api)
[www]
pm = dynamic
pm.max_children = $NEWMAX
pm.start_servers = 6
pm.min_spare_servers = 4
pm.max_spare_servers = 10
pm.max_requests = 500
request_slowlog_timeout = 8s
slowlog = /var/log/php-fpm/ipbx-slow.log
FPMCONF
  if php-fpm -t >/dev/null 2>&1; then
    (systemctl reload php-fpm 2>/dev/null || service php-fpm reload 2>/dev/null || true) >/dev/null 2>&1
    echo "[+] PHP-FPM ajustado: até $NEWMAX processos simultâneos (log de telas lentas em /var/log/php-fpm/ipbx-slow.log)."
  else
    if [ -f "$FPMZ.bak" ]; then mv -f "$FPMZ.bak" "$FPMZ"; else rm -f "$FPMZ"; fi
    echo "[!] Ajuste do PHP-FPM não aplicado (configuração não aceita); o painel segue normal."
  fi
fi
# Recarrega o PHP (cache de opcode) sem derrubar conexões: garante que a versão nova seja a servida
(systemctl reload httpd 2>/dev/null || apachectl graceful 2>/dev/null || service httpd graceful 2>/dev/null || true) >/dev/null 2>&1
echo "[+] Servidor web recarregado (graceful)."
echo ""
echo " Verificando o acesso ao MySQL (sem pedir senha: o painel lê do sistema)..."
su -s /bin/bash asterisk -c "php $DEST_DIR/pabx_panel/cron/db_check.php" 2>/dev/null || php "$DEST_DIR/pabx_panel/cron/db_check.php" 2>/dev/null || echo " [!] Não consegui rodar o teste do MySQL agora; abra Configurações > Status no painel."
# Índice de apoio da tabela de chamadas: os relatórios com "Ocultar chamadas repetidas" caem de ~20 s para menos de 1 s (só acrescenta o índice)
echo " Preparando o índice das chamadas (acelera os relatórios)..."
php "$DEST_DIR/pabx_panel/cron/cdr_index.php" 2>/dev/null || echo " [!] Não consegui preparar o índice das chamadas agora; os relatórios continuam funcionando, só mais lentos."
# Atualização automática contínua (o servidor passa a buscar sozinho as novidades; --rollback desfaz)
AU_SRC="$(cd "$SOURCE_DIR/../.." 2>/dev/null && pwd)/scripts/ipbx-autoupdate.sh"
if [ -f "$AU_SRC" ]; then
  bash "$AU_SRC" --install 2>/dev/null || echo " [!] Não consegui ativar a atualização automática agora; rode: bash $AU_SRC --install"
fi
# Renovação automática do SSL (Let's Encrypt), com aviso no Telegram se falhar; servidor sem SSL não é afetado
SSL_SRC="$(cd "$SOURCE_DIR/../.." 2>/dev/null && pwd)/scripts/ipbx-ssl-renovar.sh"
if [ -f "$SSL_SRC" ]; then
  bash "$SSL_SRC" --install 2>/dev/null || echo " [!] Não consegui ligar a renovação do SSL agora; rode: bash $SSL_SRC --install"
fi
# Comando para ver/trocar a senha da agenda LDAP (não muda a senha de quem já usa)
LDAP_SRC="$(cd "$SOURCE_DIR/../.." 2>/dev/null && pwd)/scripts/ipbx-ldap-senha.sh"
[ -f "$LDAP_SRC" ] && { bash "$LDAP_SRC" --install 2>/dev/null || echo " [!] Não consegui instalar o comando ipbx-ldap-senha; rode: bash $LDAP_SRC --install"; }
echo ""
echo " Pasta de produção: $DEST_DIR"
echo " Backup original mantido: $BACKUP_OLD"
echo ""
echo " Como acessar no navegador:"
echo "    http://$IP_LOCAL/front_api/"
echo "    ou https://$IP_LOCAL/front_api/"
echo ""
echo " Redefinir senha de um usuário:"
echo "    php $DEST_DIR/pabx_panel/set_password.php email@dominio.com"
echo ""
echo " Para reverter a qualquer momento, execute:"
echo "    bash $DEST_DIR/instalar-front-api.sh --rollback"
echo " Atualização automática: ipbx-autoupdate --status | --rollback | --off"
echo "=========================================================="
exit 0
