#!/bin/bash
# ==============================================================================
# MENU INTERATIVO DE ATUALIZAÇÃO MODULAR - IPBX ISSABEL (PRISMA TELECOM)
# ==============================================================================
# Este script permite atualizar módulos INDIVIDUAIS do IPBX, um a um,
# sem precisar executar o install.sh completo.
#
# Uso:
#   ipbx-update                → Menu interativo
#   bash ipbx-menu.sh          → Menu interativo
#   curl -sSL <url> | bash     → Menu interativo via curl
#
# IMPORTANTE: Execute como root.
# ==============================================================================

# Desativa aliases do root (como cp -i, mv -i, rm -i) para rodar sem perguntas
unalias cp 2>/dev/null || true
unalias mv 2>/dev/null || true
unalias rm 2>/dev/null || true
shopt -s expand_aliases 2>/dev/null || true

# --- CORES PARA LOGS ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
WHITE='\033[1;37m'
NC='\033[0m' # No Color

log_info()    { echo -e "${CYAN}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCESSO]${NC} $1"; }
log_warn()    { echo -e "${YELLOW}[AVISO]${NC} $1"; }
log_error()   { echo -e "${RED}[ERRO]${NC} $1"; }

# Guarda a ORIGINAL de cada modulo nativo como <modulo>_old (uma vez so) e depois traz a versao nova por cima.
# Nunca apaga modulo: se precisar consultar ou voltar, a original esta em <modulo>_old.
deploy_modules_from_repo() {
    local d name dest
    for d in "$REPO_DIR/src/modules/"*/; do
        name="$(basename "$d")"
        dest="/var/www/html/modules/$name"
        case "$name" in *_OLD|*_old|*_ORIGINAL) /bin/cp -rn "$d" /var/www/html/modules/ 2>/dev/null || true; continue ;; esac
        if [ -d "$dest" ] && [ ! -e "${dest}_old" ]; then
            /bin/cp -rpf "$dest" "${dest}_old" 2>/dev/null || true
        fi
        /bin/cp -rf "$d" /var/www/html/modules/
    done
}

# --- VERIFICAÇÃO DE PERMISSÃO ROOT ---
if [ "$EUID" -ne 0 ]; then
    log_error "Este script precisa ser executado como root!"
    exit 1
fi

# --- DETECÇÃO DE INPUT (curl | bash vs terminal) ---
if [ -t 0 ]; then
    INPUT_FD=0
elif [ -e /dev/tty ]; then
    INPUT_FD="/dev/tty"
else
    log_error "Nenhum terminal interativo disponível para o menu."
    exit 1
fi

menu_read() {
    if [ "$INPUT_FD" = "0" ]; then
        read "$@"
    else
        read "$@" < /dev/tty
    fi
    local var_name="${!#}"
    if [ -n "$var_name" ] && [[ "$var_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
        local val="${!var_name}"
        val="${val//$'\r'/}"
        val="${val//$'\n'/}"
        val="${val// /}"
        val="${val//$'\t'/}"
        printf -v "$var_name" '%s' "$val"
    fi
}

# --- DIRETÓRIO DO REPOSITÓRIO ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || echo "")"
REPO_DIR="$SCRIPT_DIR"
TMP_REPO="/tmp/ipbx-issabel-repo"

# Se o repositório local for um clone git, força a atualização
if [ -d "$REPO_DIR/.git" ]; then
    log_info "Sincronizando repositório local com o GitHub..."
    (cd "$REPO_DIR" && git fetch origin 2>/dev/null && (git pull origin main 2>/dev/null || git pull origin master 2>/dev/null)) || true
fi

# Se o script estiver fora do repositório, baixa o código mais recente
if [ ! -f "$REPO_DIR/install.sh" ] || [ ! -d "$REPO_DIR/src" ]; then
    log_info "Baixando última versão do repositório em $TMP_REPO..."
    rm -rf "$TMP_REPO"
    mkdir -p "$TMP_REPO"

    if ! command -v git &>/dev/null; then
        yum install -y git 2>/dev/null || dnf install -y git 2>/dev/null || true
    fi

    if command -v git &>/dev/null; then
        git clone --depth 1 https://github.com/LeandroSaltori/ipbx-issabel6.0.git "$TMP_REPO" 2>/dev/null || true
    fi

    if [ ! -d "$TMP_REPO/src" ]; then
        curl -sSL "https://github.com/LeandroSaltori/ipbx-issabel6.0/archive/refs/heads/main.tar.gz" | tar -xz -C "$TMP_REPO" --strip-components=1 2>/dev/null || true
    fi

    REPO_DIR="$TMP_REPO"
fi

# --- SISTEMA DE SNAPSHOT VERSIONADO POR DATA/HORA ---
CURRENT_BACKUP_DIR=""

create_snapshot() {
    local module_name="$1"
    local timestamp=$(date '+%Y-%m-%d_%H%M%S')
    CURRENT_BACKUP_DIR="/var/backup/ipbx/backup_${timestamp}"

    mkdir -p "$CURRENT_BACKUP_DIR/html" "$CURRENT_BACKUP_DIR/db" "$CURRENT_BACKUP_DIR/asterisk" 2>/dev/null || true

    echo "$module_name - $(date '+%d/%m/%Y às %H:%M:%S')" > "$CURRENT_BACKUP_DIR/manifesto.txt"

    # Snapshot dos bancos SQLite de menu e permissões
    [ -f /var/www/db/menu.db ] && cp -pf /var/www/db/menu.db "$CURRENT_BACKUP_DIR/db/" 2>/dev/null || true
    [ -f /var/www/db/acl.db ] && cp -pf /var/www/db/acl.db "$CURRENT_BACKUP_DIR/db/" 2>/dev/null || true

    # Snapshot das configurações do Asterisk
    for f in extensions_custom.conf extensions_override_issabelpbx.conf features_general_custom.conf pjsip.conf pjsip_custom.conf; do
        [ -f "/etc/asterisk/$f" ] && cp -pf "/etc/asterisk/$f" "$CURRENT_BACKUP_DIR/asterisk/" 2>/dev/null || true
    done

    # Snapshot do Crontab
    crontab -l > "$CURRENT_BACKUP_DIR/crontab.txt" 2>/dev/null || true

    # Link simbólico para o snapshot mais recente
    ln -sfn "$CURRENT_BACKUP_DIR" /var/backup/ipbx/latest 2>/dev/null || true

    log_info "Ponto de restauração gravado em: $CURRENT_BACKUP_DIR"
}

# --- FUNÇÃO DE BACKUP COM PRESERVAÇÃO DE DADOS ---
backup_and_deploy() {
    local src="$1"
    local dest="$2"

    # Salva cópia exata no snapshot versionado com data
    if [ -e "$dest" ] && [ -n "$CURRENT_BACKUP_DIR" ]; then
        local rel_path="${dest#/var/www/html/}"
        if [ "$rel_path" != "$dest" ]; then
            mkdir -p "$CURRENT_BACKUP_DIR/html/$(dirname "$rel_path")" 2>/dev/null || true
            cp -rpf "$dest" "$CURRENT_BACKUP_DIR/html/$rel_path" 2>/dev/null || true
        fi
    fi

    # Mantém também backup _old legado
    local backup="${dest}_old"
    if [ -e "$dest" ]; then
        if [ ! -e "$backup" ]; then
            cp -rpf "$dest" "$backup" 2>/dev/null || true
        fi
    fi

    log_info "Implantando: $src -> $dest"
    /bin/cp -rf "$src" "$dest"
}

# --- RECARGA DE SERVIÇOS APÓS ATUALIZAÇÃO ---
reload_services() {
    log_info "Recarregando serviços..."
    mkdir -p /var/log/asterisk/cdr-csv /var/log/asterisk/cdr-custom 2>/dev/null || true
    touch /var/log/asterisk/cdr-csv/Master.csv 2>/dev/null || true
    chown -R asterisk:asterisk /var/log/asterisk/cdr-csv /var/log/asterisk/cdr-custom 2>/dev/null || true
    chmod 755 /var/log/asterisk/cdr-csv /var/log/asterisk/cdr-custom 2>/dev/null || true
    chmod 664 /var/log/asterisk/cdr-csv/Master.csv 2>/dev/null || true

    # Padroniza idioma global do Asterisk para pt_BR e links simbólicos
    if [ -f /etc/asterisk/asterisk.conf ]; then
        if grep -qE "defaultlanguage[[:space:]]*=[[:space:]]*en" /etc/asterisk/asterisk.conf 2>/dev/null; then
            sed -i 's/defaultlanguage[[:space:]]*=[[:space:]]*en/defaultlanguage=pt_BR/g' /etc/asterisk/asterisk.conf 2>/dev/null || true
        elif ! grep -q "defaultlanguage" /etc/asterisk/asterisk.conf 2>/dev/null; then
            sed -i '/\[options\]/a defaultlanguage = pt_BR' /etc/asterisk/asterisk.conf 2>/dev/null || true
        fi
    fi
    if [ -d /var/lib/asterisk/sounds/pt_BR ]; then
        [ ! -e /var/lib/asterisk/sounds/br ] && ln -sfn /var/lib/asterisk/sounds/pt_BR /var/lib/asterisk/sounds/br 2>/dev/null || true
        [ ! -e /var/lib/asterisk/sounds/pt ] && ln -sfn /var/lib/asterisk/sounds/pt_BR /var/lib/asterisk/sounds/pt 2>/dev/null || true
    fi

    rm -rf /var/www/html/var/templates_c/* 2>/dev/null || true
    rm -rf /tmp/smarty* 2>/dev/null || true
    asterisk -rx "module reload" 2>/dev/null || asterisk -rx "core reload" 2>/dev/null || true
    if systemctl is-active httpd &>/dev/null; then
        systemctl restart httpd 2>/dev/null || true
    elif systemctl is-active apache2 &>/dev/null; then
        systemctl restart apache2 2>/dev/null || true
    fi
    log_success "Serviços recarregados e idioma pt_BR garantido."
}

# --- DETECÇÃO DE SENHA MYSQL ---
get_mysql_pwd() {
    local pwd=""
    if [ -f /etc/issabel.conf ]; then
        pwd=$(grep -i mysqlrootpwd /etc/issabel.conf 2>/dev/null | cut -d'=' -f2 | tr -d ' ')
    fi
    echo "$pwd"
}

# ==============================================================================
# FUNÇÕES DE ATUALIZAÇÃO INDIVIDUAL (1 por módulo)
# ==============================================================================

# --- 1. TERMINAL (MOTD) ---
update_motd() {
    log_info "Atualizando tela personalizada do terminal (MOTD)..."
    if [ -f "$REPO_DIR/scripts/motd.sh" ]; then
        MOTD_DEST="/usr/local/sbin/motd.sh"
        backup_and_deploy "$REPO_DIR/scripts/motd.sh" "$MOTD_DEST"
        chmod +x "$MOTD_DEST"
        log_success "Tela do terminal (MOTD) configurada."
    else
        log_error "Arquivo scripts/motd.sh não encontrado no repositório."
    fi
}

# --- 2. TEMA E FAVICON ---
update_tema() {
    log_info "Instalando Favicon e Tema Prisma v5..."
    if [ -f "$REPO_DIR/src/favicon.ico" ]; then
        [ -f /var/www/html/favicon.ico ] && [ ! -e /var/www/html/favicon_old.ico ] && cp -p /var/www/html/favicon.ico /var/www/html/favicon_old.ico
    cp -f "$REPO_DIR/src/favicon.ico" /var/www/html/favicon.ico
        mkdir -p /var/www/html/themes/prisma_v5/images 2>/dev/null || true
        cp -f "$REPO_DIR/src/favicon.ico" /var/www/html/themes/prisma_v5/images/favicon.ico 2>/dev/null || true
    fi

    if [ -d "$REPO_DIR/src/themes/prisma_v5" ]; then
        /bin/cp -rf "$REPO_DIR/src/themes/prisma_v5" /var/www/html/themes/
        chown -R asterisk:asterisk /var/www/html/themes
        log_success "Tema Prisma v5 e Favicon aplicados."
    # Ativa o tema no Issabel (settings.db). Sem isso a central nova segue com o tema original e o login fica o padrão do Issabel.
    # Só troca quando o tema atual NÃO é um tema Prisma (quem já usa prisma_v5/prisma_v6 mantém a escolha).
    THEME_DB=/var/www/db/settings.db
    if [ -f "$THEME_DB" ] && [ -d /var/www/html/themes/prisma_v5 ]; then
        TEMA_ATUAL=$(php -r '$d=new PDO("sqlite:'"$THEME_DB"'");echo (string)$d->query("select value from settings where key=\"theme\"")->fetchColumn();' 2>/dev/null)
        case "$TEMA_ATUAL" in
            prisma_*) log_info "Tema ativo já é $TEMA_ATUAL (mantido)." ;;
            *)
                cp -p "$THEME_DB" "$THEME_DB.bak-ipbx" 2>/dev/null || true
                if php -r '$d=new PDO("sqlite:'"$THEME_DB"'");$s=$d->prepare("update settings set value=? where key=\"theme\"");$s->execute(["prisma_v5"]);if(!$s->rowCount()){$d->prepare("insert into settings(key,value) values(\"theme\",?)")->execute(["prisma_v5"]);}' 2>/dev/null; then
                    rm -rf /var/www/html/templates_c/* 2>/dev/null || true
                    log_success "Tema Prisma v5 ativado (antes: ${TEMA_ATUAL:-padrão})."
                else
                    log_warn "Não foi possível ativar o tema Prisma v5 em $THEME_DB."
                fi ;;
        esac
    else
        log_warn "settings.db ou tema prisma_v5 não encontrado: tema não ativado."
    fi
    else
        log_error "Pasta src/themes/prisma_v5 não encontrada no repositório."
    fi

    # Publica o mapa de arquitetura e documentações
    if [ -f "$REPO_DIR/docs/architecture/ipbx_architecture.html" ]; then
        mkdir -p /var/www/html/docs
        /bin/cp -f "$REPO_DIR/docs/architecture/ipbx_architecture.html" /var/www/html/docs/index.html
        /bin/cp -f "$REPO_DIR/docs/architecture/ipbx_architecture.html" /var/www/html/docs/ipbx_architecture.html
        chown -R asterisk:asterisk /var/www/html/docs
        chmod -R 755 /var/www/html/docs
        log_success "Mapa interativo de arquitetura publicado em /var/www/html/docs/."
    fi
}

# --- 3. PAINEL ADMIN ---
update_admin() {
    log_info "Atualizando pasta /var/www/html/admin..."
    if [ -d "$REPO_DIR/src/admin" ]; then
        backup_and_deploy "$REPO_DIR/src/admin" "/var/www/html/admin"
        chown -R asterisk:asterisk /var/www/html/admin

        # Sincroniza logos transparentes do Asternic CDR e Admin
        if [ -f "$REPO_DIR/src/admin/modules/asternic_cdr/images/asternic_cdr_logo.jpg" ]; then
            mkdir -p /var/www/html/admin/modules/asternic_cdr/images /var/www/html/modules/asternic_cdr/images /var/www/html/admin/images 2>/dev/null || true
            cp -f "$REPO_DIR/src/admin/modules/asternic_cdr/images/asternic_cdr_logo.jpg" /var/www/html/admin/modules/asternic_cdr/images/asternic_cdr_logo.jpg 2>/dev/null || true
            cp -f "$REPO_DIR/src/admin/modules/asternic_cdr/images/asternic_cdr_logo.jpg" /var/www/html/modules/asternic_cdr/images/asternic_cdr_logo.jpg 2>/dev/null || true
            cp -f "$REPO_DIR/src/admin/images/issabel_logo.png" /var/www/html/admin/images/issabel_logo.png 2>/dev/null || true
            cp -f "$REPO_DIR/src/admin/images/issabelpbx_small.png" /var/www/html/admin/images/issabelpbx_small.png 2>/dev/null || true
        fi
        log_success "Pasta admin e logos atualizadas."
    else
        log_error "Pasta src/admin não encontrada no repositório."
    fi
}

# --- 4. TRADUÇÕES (LANG) ---
update_lang() {
    log_info "Atualizando pastas de tradução (lang)..."
    if [ -d "$REPO_DIR/src/lang" ]; then
        backup_and_deploy "$REPO_DIR/src/lang" "/var/www/html/lang"
        chown -R asterisk:asterisk /var/www/html/lang
        log_success "Traduções atualizadas."
    else
        log_error "Pasta src/lang não encontrada no repositório."
    fi
}

# --- 5. MÓDULOS WEB ---
update_modules() {
    log_info "Atualizando módulos web em /var/www/html/modules..."
    if [ -d "$REPO_DIR/src/modules" ]; then
        if [ -d "/var/www/html/modules" ] && [ ! -d "/var/www/html/modules_old" ]; then
            log_info "Backup criado: /var/www/html/modules -> /var/www/html/modules_old"
            /bin/cp -rf /var/www/html/modules /var/www/html/modules_old
        fi
        deploy_modules_from_repo
        if [ -d "$REPO_DIR/src/modules/asternic_cdr" ]; then
            mkdir -p /var/www/html/admin/modules/asternic_cdr
            /bin/cp -rf "$REPO_DIR/src/modules/asternic_cdr/"* /var/www/html/admin/modules/asternic_cdr/ 2>/dev/null || true
            chown -R asterisk:asterisk /var/www/html/admin/modules/asternic_cdr
        fi
        chown -R asterisk:asterisk /var/www/html/modules
        log_success "Módulos sincronizados."
    else
        log_error "Pasta src/modules não encontrada no repositório."
    fi
}

# --- 6. AGENDA TELEFÔNICA ---
update_agenda() {
    log_info "Instalando agenda.php em /var/www/html/agenda.php..."
    local agenda_src=""
    if [ -f "$REPO_DIR/src/agenda.php" ]; then
        agenda_src="$REPO_DIR/src/agenda.php"
    elif [ -f "$REPO_DIR/src/Agenda.php" ]; then
        agenda_src="$REPO_DIR/src/Agenda.php"
    fi

    if [ -n "$agenda_src" ]; then
        cp -f "$agenda_src" /var/www/html/agenda.php
        cp -f "$agenda_src" /var/www/html/Agenda.php 2>/dev/null || true
        chown asterisk:asterisk /var/www/html/agenda.php /var/www/html/Agenda.php 2>/dev/null || true
        chmod 644 /var/www/html/agenda.php /var/www/html/Agenda.php 2>/dev/null || true
        log_success "agenda.php instalada com sucesso em /var/www/html/agenda.php."
    else
        log_error "Arquivo agenda.php não encontrado no repositório."
    fi
}

# --- 7. WEBPHONE WEBRTC ---
update_webphone() {
    log_info "Instalando Webphone WebRTC..."
    if [ -d "$REPO_DIR/src/webphone" ]; then
        mkdir -p /var/www/html/webphone
        /bin/cp -rf "$REPO_DIR/src/webphone/"* /var/www/html/webphone/
        chown -R asterisk:asterisk /var/www/html/webphone
        chmod -R 755 /var/www/html/webphone
        log_success "Webphone instalado em /var/www/html/webphone."
    else
        log_error "Pasta src/webphone não encontrada no repositório."
    fi
}

# --- 8. CLICK-TO-DIAL ---
update_clicktodial() {
    log_info "Instalando Click-to-Dial (call.php)..."
    if [ -f "$REPO_DIR/src/extensions/chrome-click-to-dial/call.php" ]; then
        cp -f "$REPO_DIR/src/extensions/chrome-click-to-dial/call.php" /var/www/html/call.php
        chown asterisk:asterisk /var/www/html/call.php
        chmod 644 /var/www/html/call.php
        log_success "call.php instalado em /var/www/html/call.php."
    else
        log_error "Arquivo call.php não encontrado no repositório."
    fi
}

# --- 9. PAINEL IPBX (control_panel) ---
update_painel() {
    log_info "Instalando Painel IPbx (control_panel)..."
    PANEL_SRC="$REPO_DIR/src/modules/control_panel"
    if [ -d "$PANEL_SRC" ]; then
        /bin/cp -rf "$PANEL_SRC" /var/www/html/modules/control_panel
        chown -R asterisk:asterisk /var/www/html/modules/control_panel

        if command -v sqlite3 &>/dev/null; then
            sqlite3 /var/www/db/acl.db "INSERT OR IGNORE INTO acl_resource (name, description) VALUES ('control_panel', 'Painel IPbx');" 2>/dev/null || true
            sqlite3 /var/www/db/menu.db "INSERT OR IGNORE INTO menu (id, IdParent, Link, Name, Type, order_no) VALUES ('control_panel', 'pbxconfig', '', 'Painel IPbx', 'module', 8);" 2>/dev/null || true
            sqlite3 /var/www/db/acl.db "INSERT OR IGNORE INTO acl_group_permission (id_action, id_group, id_resource) SELECT 1, 1, id FROM acl_resource WHERE name = 'control_panel';" 2>/dev/null || true
        fi
        log_success "Painel IPbx instalado e registrado."
    else
        log_error "Pasta src/modules/control_panel não encontrada no repositório."
    fi
}

# --- 10. NOME DOS RAMAIS ---
update_nome_ramais() {
    log_info "Instalando Gerenciador de Nome dos Ramais..."
    mkdir -p /var/www/html/nome_ramais /var/www/html/ramais /var/www/html/modules/nome_ramais /var/www/html/modules/ramais

    if [ -d "$REPO_DIR/src/nome_ramais" ]; then
        /bin/cp -rf "$REPO_DIR/src/nome_ramais/"* /var/www/html/nome_ramais/
        /bin/cp -rf "$REPO_DIR/src/nome_ramais/"* /var/www/html/modules/nome_ramais/ 2>/dev/null || true
    elif [ -d "$REPO_DIR/src/modules/nome_ramais" ]; then
        /bin/cp -rf "$REPO_DIR/src/modules/nome_ramais/"* /var/www/html/nome_ramais/
        /bin/cp -rf "$REPO_DIR/src/modules/nome_ramais/"* /var/www/html/modules/nome_ramais/ 2>/dev/null || true
    fi

    if [ -d "$REPO_DIR/src/ramais" ]; then
        /bin/cp -rf "$REPO_DIR/src/ramais/"* /var/www/html/ramais/
        /bin/cp -rf "$REPO_DIR/src/ramais/"* /var/www/html/modules/ramais/ 2>/dev/null || true
    fi

    # Se por qualquer motivo o index.php não estiver criado em /var/www/html/nome_ramais, cria o arquivo autônomo diretamente
    if [ ! -f /var/www/html/nome_ramais/index.php ] || [ $(wc -l < /var/www/html/nome_ramais/index.php 2>/dev/null || echo 0) -lt 50 ]; then
        log_info "Gerando arquivo index.php autônomo do Gerenciador de Ramais em /var/www/html/nome_ramais..."
        cat << 'EOF_NOME_RAMAIS' > /var/www/html/nome_ramais/index.php
<?php
// IPBX Prisma Telecom - Módulo de Gerenciamento e Alteração de Nome de Ramais
$db_host = 'localhost';
$db_user = 'root';
$db_pass = '';
$db_name = 'asterisk';

if (file_exists('/etc/issabel.conf')) {
    $issabel_conf = parse_ini_file('/etc/issabel.conf');
    if (isset($issabel_conf['mysqlrootpwd'])) {
        $db_pass = trim($issabel_conf['mysqlrootpwd']);
    }
}

try {
    $pdo = new PDO("mysql:host={$db_host};dbname={$db_name};charset=utf8mb4", $db_user, $db_pass);
    $pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
} catch (PDOException $e) { 
    try {
        $pdo = new PDO("mysql:host={$db_host};dbname={$db_name};charset=utf8mb4", 'root', 'ls251289');
        $pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
    } catch (PDOException $e2) {
        die('Erro de Conexão com o Banco de Dados Asterisk: ' . $e2->getMessage()); 
    }
}

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    header('Content-Type: application/json');
    $exten = filter_input(INPUT_POST, 'exten', FILTER_SANITIZE_FULL_SPECIAL_CHARS);
    $newName = filter_input(INPUT_POST, 'new_name', FILTER_SANITIZE_FULL_SPECIAL_CHARS);

    if ($exten && $newName) {
        try {
            $stmt1 = $pdo->prepare("UPDATE users SET name = :name WHERE extension = :exten");
            $stmt1->execute([':name' => $newName, ':exten' => $exten]);

            $stmt2 = $pdo->prepare("UPDATE devices SET description = :name WHERE id = :exten");
            $stmt2->execute([':name' => $newName, ':exten' => $exten]);

            @shell_exec('/var/lib/asterisk/bin/retrieve_conf 2>&1 || sudo -n /var/lib/asterisk/bin/retrieve_conf 2>&1');
            @shell_exec('/usr/sbin/fwconsole reload 2>&1 || asterisk -rx "core reload" 2>&1 || asterisk -rx "module reload" 2>&1');

            echo json_encode(['status' => 'success', 'message' => 'Ramal ' . $exten . ' atualizado para "' . $newName . '" com sucesso!']);
        } catch (Exception $e) {
            echo json_encode(['status' => 'error', 'message' => 'Erro ao salvar no banco: ' . $e->getMessage()]);
        }
        exit;
    }
    echo json_encode(['status' => 'error', 'message' => 'Dados inválidos inseridos.']);
    exit;
}

$stmt = $pdo->query("SELECT extension, name FROM users ORDER BY CAST(extension AS UNSIGNED) ASC");
$ramais = $stmt->fetchAll(PDO::FETCH_ASSOC);
$totalRamais = count($ramais);
?>
<!DOCTYPE html>
<html lang="pt-BR">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Prisma Telecom - Gerenciador de Ramais</title>
    <link rel="preconnect" href="https://fonts.googleapis.com">
    <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
    <link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&display=swap" rel="stylesheet">
    <style>
        :root {
            --primary: #6d1a7c;
            --primary-hover: #561363;
            --bg-color: #f8fafc;
            --card-bg: #ffffff;
            --text-main: #1e293b;
            --text-muted: #64748b;
            --border-color: #e2e8f0;
            --success: #10b981;
            --success-hover: #059669;
        }

        * { box-sizing: border-box; margin: 0; padding: 0; font-family: 'Inter', sans-serif; }
        body { background-color: var(--bg-color); color: var(--text-main); padding: 30px 15px; }

        .container { max-width: 950px; margin: 0 auto; }
        
        .header {
            display: flex;
            justify-content: space-between;
            align-items: center;
            margin-bottom: 25px;
            flex-wrap: wrap;
            gap: 15px;
        }

        .header h1 { font-size: 1.5rem; color: var(--primary); font-weight: 700; display: flex; align-items: center; gap: 10px; }
        .badge-count { background: #f1f5f9; border: 1px solid var(--border-color); color: var(--primary); font-size: 0.85rem; padding: 4px 14px; border-radius: 20px; font-weight: 600; }

        .search-box {
            position: relative;
            margin-bottom: 20px;
        }

        .search-box input {
            width: 100%;
            padding: 12px 16px 12px 42px;
            border-radius: 8px;
            border: 1px solid var(--border-color);
            background: var(--card-bg);
            font-size: 0.95rem;
            outline: none;
            transition: all 0.2s;
        }

        .search-box input:focus {
            border-color: var(--primary);
            box-shadow: 0 0 0 3px rgba(109, 26, 124, 0.15);
        }

        .search-icon {
            position: absolute;
            left: 14px;
            top: 50%;
            transform: translateY(-50%);
            color: var(--text-muted);
        }

        .card {
            background: var(--card-bg);
            border-radius: 12px;
            border: 1px solid var(--border-color);
            box-shadow: 0 4px 6px -1px rgba(0,0,0,0.05);
            overflow: hidden;
        }

        table { width: 100%; border-collapse: collapse; text-align: left; }
        th { background: #f8fafc; color: var(--text-muted); font-size: 0.8rem; text-transform: uppercase; letter-spacing: 0.05em; padding: 14px 20px; border-bottom: 1px solid var(--border-color); }
        td { padding: 14px 20px; border-bottom: 1px solid var(--border-color); font-size: 0.95rem; vertical-align: middle; }
        tr:last-child td { border-bottom: none; }
        tr:hover { background-color: #faf5ff; }

        .ramal-number { font-weight: 700; color: var(--primary); font-size: 1rem; }
        
        .input-name {
            width: 100%;
            padding: 8px 12px;
            border: 1px solid var(--border-color);
            border-radius: 6px;
            font-size: 0.9rem;
            outline: none;
            transition: border 0.2s;
        }

        .input-name:focus { border-color: var(--primary); }

        .btn-save {
            background-color: var(--primary);
            color: white;
            border: none;
            padding: 8px 18px;
            border-radius: 6px;
            font-weight: 600;
            font-size: 0.85rem;
            cursor: pointer;
            transition: all 0.2s;
            display: inline-flex;
            align-items: center;
            justify-content: center;
            gap: 6px;
            min-width: 80px;
        }

        .btn-save:hover { background-color: var(--primary-hover); }
        .btn-save:disabled { opacity: 0.6; cursor: not-allowed; }

        #toast {
            position: fixed;
            bottom: 20px;
            right: 20px;
            padding: 12px 20px;
            border-radius: 8px;
            color: white;
            font-weight: 500;
            font-size: 0.9rem;
            display: none;
            box-shadow: 0 10px 15px -3px rgba(0,0,0,0.1);
            z-index: 9999;
            transition: all 0.3s ease;
        }
        .toast-success { background-color: var(--success); }
        .toast-error { background-color: #ef4444; }

        @media (max-width: 640px) {
            body { padding: 15px 10px; }
            td, th { padding: 10px 12px; }
            .header h1 { font-size: 1.25rem; }
        }
    </style>
</head>
<body>

<div class="container">
    <div class="header">
        <h1>
            <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72 12.84 12.84 0 0 0 .7 2.81 2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45 12.84 12.84 0 0 0 2.81.7A2 2 0 0 1 22 16.92z"></path></svg>
            Gerenciador de Ramais
        </h1>
        <span class="badge-count"><?= $totalRamais ?> Ramais Cadastrados</span>
    </div>

    <div class="search-box">
        <svg class="search-icon" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="11" cy="11" r="8"></circle><line x1="21" y1="21" x2="16.65" y2="16.65"></line></svg>
        <input type="text" id="searchInput" placeholder="Buscar por número ou nome do ramal..." onkeyup="filterTable()">
    </div>

    <div class="card">
        <table id="ramaisTable">
            <thead>
                <tr>
                    <th style="width: 15%;">Ramal</th>
                    <th style="width: 65%;">Nome de Exibição (CallerID)</th>
                    <th style="width: 20%; text-align: right;">Ação</th>
                </tr>
            </thead>
            <tbody>
                <?php if (empty($ramais)): ?>
                    <tr>
                        <td colspan="3" style="text-align: center; color: var(--text-muted); padding: 30px;">Nenhum ramal encontrado no sistema.</td>
                    </tr>
                <?php else: ?>
                    <?php foreach ($ramais as $r): ?>
                        <tr id="row-<?= htmlspecialchars($r['extension']) ?>">
                            <td><span class="ramal-number"><?= htmlspecialchars($r['extension']) ?></span></td>
                            <td>
                                <input type="text" class="input-name" id="name-<?= htmlspecialchars($r['extension']) ?>" value="<?= htmlspecialchars($r['name']) ?>" data-original="<?= htmlspecialchars($r['name']) ?>">
                            </td>
                            <td style="text-align: right;">
                                <button class="btn-save" onclick="saveRamal('<?= htmlspecialchars($r['extension']) ?>')">Salvar</button>
                            </td>
                        </tr>
                    <?php endforeach; ?>
                <?php endif; ?>
            </tbody>
        </table>
    </div>
</div>

<div id="toast"></div>

<script>
function filterTable() {
    const input = document.getElementById('searchInput').value.toLowerCase();
    const rows = document.querySelectorAll('#ramaisTable tbody tr');

    rows.forEach(row => {
        const text = row.innerText.toLowerCase();
        row.style.display = text.includes(input) ? '' : 'none';
    });
}

function showToast(message, isError = false) {
    const toast = document.getElementById('toast');
    toast.innerText = message;
    toast.className = isError ? 'toast-error' : 'toast-success';
    toast.style.display = 'block';
    setTimeout(() => { toast.style.display = 'none'; }, 3500);
}

function saveRamal(exten) {
    const input = document.getElementById('name-' + exten);
    const newName = input.value.trim();
    const btn = document.querySelector('#row-' + exten + ' .btn-save');

    if (!newName) {
        showToast('O nome do ramal não pode ficar vazio.', true);
        return;
    }

    btn.disabled = true;
    btn.innerText = 'Salvando...';

    const formData = new FormData();
    formData.append('exten', exten);
    formData.append('new_name', newName);

    fetch(window.location.href, {
        method: 'POST',
        body: formData
    })
    .then(res => res.json())
    .then(data => {
        btn.disabled = false;
        btn.innerText = 'Salvar';
        if (data.status === 'success') {
            showToast(data.message);
            input.setAttribute('data-original', newName);
        } else {
            showToast(data.message || 'Erro ao atualizar ramal.', true);
        }
    })
    .catch(err => {
        btn.disabled = false;
        btn.innerText = 'Salvar';
        showToast('Falha na comunicação com o servidor.', true);
    });
}
</script>

</body>
</html>
EOF_NOME_RAMAIS
    fi

    # Sudoers para o asterisk executar comandos de reload
    # Sem sudo amplo para o usuario asterisk: o painel chama retrieve_conf e asterisk como o proprio asterisk (a linha NOPASSWD: ALL
    # antiga dava root a quem executa comando como asterisk). A migracao com backup esta em instalar-front-api.sh.

    chown -R asterisk:asterisk /var/www/html/ramais /var/www/html/nome_ramais /var/www/html/modules/nome_ramais /var/www/html/modules/ramais 2>/dev/null || true
    chmod -R 755 /var/www/html/ramais /var/www/html/nome_ramais /var/www/html/modules/nome_ramais /var/www/html/modules/ramais 2>/dev/null || true

    if command -v sqlite3 &>/dev/null; then
        sqlite3 /var/www/db/menu.db "DELETE FROM menu WHERE id = 'nome_ramais';" 2>/dev/null || true
        sqlite3 /var/www/db/menu.db "INSERT INTO menu (id, IdParent, Link, Name, Type, order_no) VALUES ('nome_ramais', 'pbxconfig', 'nome_ramais/', 'Nome Ramais', 'framed', 15);" 2>/dev/null || true
        sqlite3 /var/www/db/acl.db "DELETE FROM acl_resource WHERE name = 'nome_ramais';" 2>/dev/null || true
        sqlite3 /var/www/db/acl.db "INSERT INTO acl_resource (name, description) VALUES ('nome_ramais', 'Nome Ramais');" 2>/dev/null || true
        sqlite3 /var/www/db/acl.db "DELETE FROM acl_group_permission WHERE id_resource IN (SELECT id FROM acl_resource WHERE name = 'nome_ramais');" 2>/dev/null || true
        sqlite3 /var/www/db/acl.db "INSERT INTO acl_group_permission (id_action, id_group, id_resource) SELECT 1, g.id, r.id FROM acl_group g CROSS JOIN acl_resource r WHERE r.name = 'nome_ramais';" 2>/dev/null || true
    fi
    log_success "Gerenciador de Nome dos Ramais instalado."
}

# --- 11. RELATÓRIO GERAL (ASTERNIC CDR) ---
update_asternic_cdr() {
    log_info "Instalando/Atualizando Asternic CDR..."
    ASTERNIC_DEST="/var/www/html/admin/modules/asternic_cdr"
    if [ -d "$REPO_DIR/src/modules/asternic_cdr" ]; then
        if [ -d "$ASTERNIC_DEST" ]; then
            if [ ! -d "/var/www/html/admin/modules/asternic_cdr_OLD" ]; then
                mv "$ASTERNIC_DEST" "/var/www/html/admin/modules/asternic_cdr_OLD"
            else
                : # nunca remove modulo existente; os arquivos novos sao copiados por cima
            fi
        fi
        mkdir -p "$ASTERNIC_DEST"
        /bin/cp -rf "$REPO_DIR/src/modules/asternic_cdr/"* "$ASTERNIC_DEST/"
        chown -R asterisk:asterisk "$ASTERNIC_DEST"
        chmod -R 755 "$ASTERNIC_DEST"

        MYSQL_PWD=$(get_mysql_pwd)
        mysql -u root ${MYSQL_PWD:+-p"$MYSQL_PWD"} asterisk -e "INSERT INTO modules (modulename, version, enabled, signature) VALUES ('asternic_cdr', '1.6.6', 1, '') ON DUPLICATE KEY UPDATE enabled=1, version='1.6.6';" 2>/dev/null || true
        mysql -u root ${MYSQL_PWD:+-p"$MYSQL_PWD"} asterisk -e "UPDATE ampusers SET sections='*' WHERE username='admin';" 2>/dev/null || true

        if command -v fwconsole &>/dev/null; then
            fwconsole ma install asternic_cdr 2>/dev/null || true
            fwconsole ma enable asternic_cdr 2>/dev/null || true
            fwconsole reload 2>/dev/null || true
        elif command -v amportal &>/dev/null; then
            amportal a ma install asternic_cdr 2>/dev/null || true
            amportal a ma enable asternic_cdr 2>/dev/null || true
            amportal a r 2>/dev/null || true
        fi

        if command -v sqlite3 &>/dev/null; then
            sqlite3 /var/www/db/acl.db "INSERT OR IGNORE INTO acl_resource (name, description) VALUES ('relatorio_geral', 'Relatorio Geral');" 2>/dev/null || true
            sqlite3 /var/www/db/acl.db "INSERT OR IGNORE INTO acl_resource (name, description) VALUES ('relatorio_cdr', 'Relatorio Geral');" 2>/dev/null || true
            sqlite3 /var/www/db/menu.db "DELETE FROM menu WHERE id = 'relatorio_geral' OR id = 'relatorio_cdr' OR id = 'asternic_cdr';" 2>/dev/null || true
            sqlite3 /var/www/db/menu.db "INSERT INTO menu (id, IdParent, Link, Name, Type, order_no) VALUES ('relatorio_geral', 'reports', 'admin/config.php?display=asternic_cdr', 'Relatorio Geral', 'framed', 10);" 2>/dev/null || true
            sqlite3 /var/www/db/acl.db "INSERT OR IGNORE INTO acl_group_permission (id_action, id_group, id_resource) SELECT 1, 1, id FROM acl_resource WHERE name = 'relatorio_geral';" 2>/dev/null || true
            sqlite3 /var/www/db/acl.db "INSERT OR IGNORE INTO acl_group_permission (id_action, id_group, id_resource) SELECT 1, 1, id FROM acl_resource WHERE name = 'relatorio_cdr';" 2>/dev/null || true
        fi
        log_success "Asternic CDR instalado e adicionado ao menu Relatórios."
    else
        log_error "Pasta src/modules/asternic_cdr não encontrada no repositório."
    fi
}

# --- 12. RELATÓRIO DE FILAS ---
update_relatorio_filas() {
    log_info "Instalando Relatório de Filas IPbx Prisma e Parser de Logs..."
    QUEUE_SRC="$REPO_DIR/src/modules/relatorio_de_filas"
    MYSQL_PWD=$(get_mysql_pwd)

    # 1. Garantir que o Asterisk registre logs de fila (queue_log = yes)
    if [ -d /etc/asterisk ]; then
        LOGGER_CUSTOM="/etc/asterisk/logger_general_custom.conf"
        if [ -f "$LOGGER_CUSTOM" ]; then
            if ! grep -qi "queue_log" "$LOGGER_CUSTOM"; then
                echo "queue_log = yes" >> "$LOGGER_CUSTOM"
                asterisk -rx "logger reload" 2>/dev/null || true
            fi
        elif [ -f /etc/asterisk/logger.conf ]; then
            if ! grep -qi "queue_log\s*=\s*yes" /etc/asterisk/logger.conf; then
                echo "queue_log = yes" >> /etc/asterisk/logger_general_custom.conf 2>/dev/null || true
                asterisk -rx "logger reload" 2>/dev/null || true
            fi
        fi
    fi

    # 2. Criação e Saneamento do banco qstatslite
    mysql -u root ${MYSQL_PWD:+-p"$MYSQL_PWD"} -e "CREATE DATABASE IF NOT EXISTS qstatslite DEFAULT CHARACTER SET utf8 COLLATE utf8_general_ci;" 2>/dev/null || \
    mysql -u root -e "CREATE DATABASE IF NOT EXISTS qstatslite DEFAULT CHARACTER SET utf8 COLLATE utf8_general_ci;" 2>/dev/null || true

    if [ -n "$MYSQL_PWD" ]; then
        MYSQL_CMD="mysql -u root -p$MYSQL_PWD qstatslite"
    else
        MYSQL_CMD="mysql -u root qstatslite"
    fi

    $MYSQL_CMD 2>/dev/null <<'EOF' || true
CREATE TABLE IF NOT EXISTS `qname` (
  `qname_id` int(11) NOT NULL AUTO_INCREMENT,
  `queue` varchar(50) NOT NULL DEFAULT '',
  PRIMARY KEY (`qname_id`),
  UNIQUE KEY `idx_queue` (`queue`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8;

CREATE TABLE IF NOT EXISTS `qagent` (
  `agent_id` int(11) NOT NULL AUTO_INCREMENT,
  `agent` varchar(50) NOT NULL DEFAULT '',
  PRIMARY KEY (`agent_id`),
  UNIQUE KEY `idx_agent` (`agent`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8;

CREATE TABLE IF NOT EXISTS `qevent` (
  `event_id` int(11) NOT NULL,
  `event` varchar(50) NOT NULL DEFAULT '',
  PRIMARY KEY (`event_id`),
  UNIQUE KEY `idx_event` (`event`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8;

CREATE TABLE IF NOT EXISTS `queue_stats` (
  `queue_stats_id` int(12) NOT NULL AUTO_INCREMENT,
  `uniqueid` varchar(40) NOT NULL DEFAULT '',
  `datetime` datetime NOT NULL DEFAULT '0000-00-00 00:00:00',
  `qname` int(11) NOT NULL DEFAULT '0',
  `qagent` int(11) NOT NULL DEFAULT '0',
  `qevent` int(11) NOT NULL DEFAULT '0',
  `info1` varchar(100) NOT NULL DEFAULT '',
  `info2` varchar(100) NOT NULL DEFAULT '',
  `info3` varchar(100) NOT NULL DEFAULT '',
  `info4` varchar(100) NOT NULL DEFAULT '',
  `info5` varchar(100) NOT NULL DEFAULT '',
  PRIMARY KEY (`queue_stats_id`),
  KEY `idx_dt` (`datetime`),
  KEY `idx_uid` (`uniqueid`),
  KEY `idx_qn` (`qname`),
  KEY `idx_qa` (`qagent`),
  KEY `idx_qe` (`qevent`),
  UNIQUE KEY `unico` (`uniqueid`, `datetime`, `qname`, `qagent`, `qevent`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8;

INSERT IGNORE INTO `qevent` (`event_id`, `event`) VALUES
(1,'ABANDON'),(2,'AGENTDUMP'),(3,'AGENTLOGIN'),(4,'AGENTCALLBACKLOGIN'),
(5,'AGENTLOGOFF'),(6,'AGENTCALLBACKLOGOFF'),(7,'COMPLETEAGENT'),(8,'COMPLETECALLER'),
(9,'CONFIGRELOAD'),(10,'CONNECT'),(11,'ENTERQUEUE'),(12,'EXITWITHKEY'),
(13,'EXITWITHTIMEOUT'),(14,'QUEUESTART'),(15,'SYSCOMPAT'),(16,'TRANSFER'),
(17,'PAUSE'),(18,'UNPAUSE'),(19,'RINGNOANSWER'),(20,'EXITEMPTY'),
(21,'PAUSEALL'),(22,'UNPAUSEALL');

INSERT IGNORE INTO `qname` (`queue`) VALUES ('NONE');
INSERT IGNORE INTO `qagent` (`agent`) VALUES ('NONE');
EOF

    # Autocura de colunas caso a tabela já existisse no schema antigo sem primary key
    $MYSQL_CMD -e "
SET @col_exists = (SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA='qstatslite' AND TABLE_NAME='queue_stats' AND COLUMN_NAME='queue_stats_id');
SET @alter_sql = IF(@col_exists=0, 'ALTER TABLE queue_stats ADD COLUMN queue_stats_id INT(12) NOT NULL AUTO_INCREMENT PRIMARY KEY FIRST', 'SELECT 1');
PREPARE stmt FROM @alter_sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;
" 2>/dev/null || true

    # 3. Implantação do Parser de Log Moderno e Autônomo
    mkdir -p /usr/local/parselog
    if [ -f "$QUEUE_SRC/parselog/parselog.php" ]; then
        /bin/cp -f "$QUEUE_SRC/parselog/parselog.php" /usr/local/parselog/parselog.php
    elif [ -f "$QUEUE_SRC/parselog.php" ]; then
        /bin/cp -f "$QUEUE_SRC/parselog.php" /usr/local/parselog/parselog.php
    fi
    chmod +x /usr/local/parselog/parselog.php 2>/dev/null || true

    # Agendamento no Crontab para atualizar estatísticas a cada minuto
    if ! crontab -l 2>/dev/null | grep -q "parselog.php"; then
        (crontab -l 2>/dev/null; echo "* * * * * /usr/bin/php /usr/local/parselog/parselog.php > /dev/null 2>&1") | crontab -
    fi

    # Executa a primeira rodada do parser imediatamente
    /usr/bin/php /usr/local/parselog/parselog.php all 2>/dev/null || true

    # 4. Relatório de Filas Customizado
    if [ -d "$QUEUE_SRC" ]; then
        mkdir -p /var/www/html/modules/relatorio_de_filas /var/www/html/Relatorio_de_filas /var/www/html/relatorio_de_filas
        /bin/cp -rf "$QUEUE_SRC/"* /var/www/html/modules/relatorio_de_filas/ 2>/dev/null || true
        /bin/cp -rf "$QUEUE_SRC/"* /var/www/html/Relatorio_de_filas/ 2>/dev/null || true
        /bin/cp -rf "$QUEUE_SRC/"* /var/www/html/relatorio_de_filas/ 2>/dev/null || true
        chown -R asterisk:asterisk /var/www/html/modules/relatorio_de_filas /var/www/html/Relatorio_de_filas /var/www/html/relatorio_de_filas /usr/local/parselog
        chmod -R 755 /var/www/html/modules/relatorio_de_filas /var/www/html/Relatorio_de_filas /var/www/html/relatorio_de_filas /usr/local/parselog

        if command -v sqlite3 &>/dev/null; then
            for MENU_ID in "relatorio_de_filas" "relatorio_filas"; do
                sqlite3 /var/www/db/acl.db "INSERT OR IGNORE INTO acl_resource (name, description) VALUES ('$MENU_ID', 'Relatório de Filas');" 2>/dev/null || true
                sqlite3 /var/www/db/menu.db "DELETE FROM menu WHERE id = '$MENU_ID';" 2>/dev/null || true
                sqlite3 /var/www/db/menu.db "INSERT INTO menu (id, IdParent, Link, Name, Type, order_no) VALUES ('$MENU_ID', 'reports', 'Relatorio_de_filas/', 'Relatório de Filas', 'framed', 9);" 2>/dev/null || true
                sqlite3 /var/www/db/acl.db "INSERT OR IGNORE INTO acl_group_permission (id_action, id_group, id_resource) SELECT 1, 1, id FROM acl_resource WHERE name = '$MENU_ID';" 2>/dev/null || true
            done
        fi
        log_success "Relatório de Filas instalado e sincronizado com sucesso."
    fi


    if [ -d "$REPO_DIR/src/ramais" ]; then
        mkdir -p /var/www/html/ramais
        /bin/cp -rf "$REPO_DIR/src/ramais/"* /var/www/html/ramais/
        chown -R asterisk:asterisk /var/www/html/ramais
    fi
    log_success "Relatório de Filas e Stats Lite configurados."
}

# --- 13. RELATÓRIOS EXTRAS ---
update_relatorios_extras() {
    log_info "Instalando Relatórios Extras (CDR, Gráfico, Resumo, Perdidas, Canais)..."
    local mods=("cdrreport" "graphic_report" "summary_by_extension" "missed_calls" "channelusage")
    local names=("CDR Report" "Relatório Gráfico" "Resumo por Ramal" "Chamadas Perdidas" "Uso de Canais")
    local i=0

    for mod in "${mods[@]}"; do
        if [ -d "$REPO_DIR/src/modules/$mod" ]; then
            mkdir -p "/var/www/html/modules/$mod"
            /bin/cp -rf "$REPO_DIR/src/modules/$mod/"* "/var/www/html/modules/$mod/"
            chown -R asterisk:asterisk "/var/www/html/modules/$mod"
            chmod -R 755 "/var/www/html/modules/$mod"
            log_success "${names[$i]} instalado."
        else
            log_warn "${names[$i]} não encontrado no repositório."
        fi
        ((i++))
    done
    systemctl reload httpd 2>/dev/null || systemctl restart httpd 2>/dev/null || true
}

# --- 14. PESQUISA DE SATISFAÇÃO ---
update_pesquisa() {
    log_info "Instalando Pesquisa de Satisfação (URA + Módulo Web)..."
    SOUNDS_CUSTOM="/var/lib/asterisk/sounds/custom"
    PESQUISA_SOUNDS="$REPO_DIR/src/sounds/custom"
    CUSTOM_EXT="/etc/asterisk/extensions_custom.conf"
    MYSQL_PWD=$(get_mysql_pwd)

    # Áudios
    if [ -d "$PESQUISA_SOUNDS" ]; then
        mkdir -p "$SOUNDS_CUSTOM"
        cp -f "$PESQUISA_SOUNDS"/*.wav "$SOUNDS_CUSTOM/" 2>/dev/null || true
        chown -R asterisk:asterisk "$SOUNDS_CUSTOM"
    fi

    # Dialplan
    if ! grep -q "\[pesquisa-satisfação\]" "$CUSTOM_EXT" 2>/dev/null; then
        if [ -f "$REPO_DIR/src/dialplan/pesquisa_satisfacao.conf" ]; then
            cat "$REPO_DIR/src/dialplan/pesquisa_satisfacao.conf" >> "$CUSTOM_EXT"
        else
            cat <<'EOF' >> "$CUSTOM_EXT"

; --- PESQUISA DE SATISFAÇÃO (PRISMA TELECOM) ---
[pesquisa-satisfação]
exten => 8996,1,Goto(pesquisa,s,1)

[pesquisa]
exten => s,1,NooP(-----INICIO DA PESQUISA---)
same => n,Answer
same => n,Playback(custom/audio1,nm)
same => n,Goto(menu,s,1)

[menu]
include => menu1a5
exten => s,1,NooP(-----inicio da pesquisa menu 1---)
same => n,Answer
same => n,Playback(custom/audio2,nm)
same => n,WaitExten(5,1)

[menu1a5]
exten => 1,1,Set(avaliacao=RUIM)
exten => 1,n,Goto(menu2,s,1)
exten => 2,1,Set(avaliacao=BOM)
exten => 2,n,Goto(menu2,s,1)
exten => 3,1,Set(avaliacao=MEDIO)
exten => 3,n,Goto(menu2,s,1)
exten => 4,1,Set(avaliacao=MUITO BOM)
exten => 4,n,Goto(menu2,s,1)
exten => 5,1,Set(avaliacao=OTIMO)
exten => 5,n,Goto(menu2,s,1)
exten => i,1,Playback(custom/invalido,nm)
exten => i,n,Goto(menu,s,1)

[menu2]
include => menu1a2
exten => s,1,Noop(-----inicio da pesquisa menu 2---)
exten => s,n,Answer
exten => s,n,Playback(custom/audio3,nm)
exten => s,n,WaitExten(5,1)

[menu1a2]
exten => 1,1,Set(solucao=SIM)
exten => 1,n,Goto(fim,s,1)
exten => 2,1,Set(solucao=NAO)
exten => 2,n,Goto(fim,s,1)
exten => i,1,Playback(custom/invalido,nm)
exten => i,n,Goto(menu2,s,1)

[fim]
exten => s,1,NooP(Finalizando Pesquisa)
exten => s,n,Playback(custom/agradecimento,nm)
exten => s,n,Hangup
EOF
        fi
    fi

    # Custom Destination no PBX
    mysql -u root ${MYSQL_PWD:+-p"$MYSQL_PWD"} asterisk -e "INSERT INTO custom_destinations (custom_dest, description, notes) VALUES ('pesquisa-satisfação,8996,1', 'Pesquisa de Satisfação', 'URA de pesquisa de satisfação') ON DUPLICATE KEY UPDATE description='Pesquisa de Satisfação';" 2>/dev/null || \
    mysql -u root asterisk -e "INSERT INTO custom_destinations (custom_dest, description, notes) VALUES ('pesquisa-satisfação,8996,1', 'Pesquisa de Satisfação', 'URA de pesquisa de satisfação') ON DUPLICATE KEY UPDATE description='Pesquisa de Satisfação';" 2>/dev/null || true

    # Módulo Web
    if [ -d "$REPO_DIR/src/modules/pesquisa" ]; then
        mkdir -p /var/www/html/modules/pesquisa
        /bin/cp -rf "$REPO_DIR/src/modules/pesquisa/"* /var/www/html/modules/pesquisa/
        chown -R asterisk:asterisk /var/www/html/modules/pesquisa
        chmod -R 755 /var/www/html/modules/pesquisa
    fi

    # Banco de dados
    if command -v sqlite3 &>/dev/null; then
        sqlite3 /var/www/db/pesquisa.db "CREATE TABLE IF NOT EXISTS pesquisa (id INTEGER PRIMARY KEY AUTOINCREMENT, operador VARCHAR(50), fila VARCHAR(50), data DATE, hora TIME, telefone VARCHAR(50), avaliacao VARCHAR(50), solucao VARCHAR(50));" 2>/dev/null || true
        chown asterisk:asterisk /var/www/db/pesquisa.db 2>/dev/null || true
        chmod 666 /var/www/db/pesquisa.db 2>/dev/null || true

        mysql -u root ${MYSQL_PWD:+-p"$MYSQL_PWD"} -e "CREATE DATABASE IF NOT EXISTS asteriskcdrdb; USE asteriskcdrdb; CREATE TABLE IF NOT EXISTS pesquisa (id INT AUTO_INCREMENT PRIMARY KEY, operador VARCHAR(50), fila VARCHAR(50), data DATE, hora TIME, telefone VARCHAR(50), avaliacao VARCHAR(50), solucao VARCHAR(50));" 2>/dev/null || true

        sqlite3 /var/www/db/menu.db "DELETE FROM menu WHERE id = 'pesquisa';" 2>/dev/null || true
        sqlite3 /var/www/db/menu.db "INSERT INTO menu (id, IdParent, Link, Name, Type, order_no) VALUES ('pesquisa', 'reports', '', 'Pesquisa de Satisfação', 'module', 11);" 2>/dev/null || true
        sqlite3 /var/www/db/acl.db "INSERT OR IGNORE INTO acl_resource (name, description) VALUES ('pesquisa', 'Pesquisa de Satisfação');" 2>/dev/null || true
        sqlite3 /var/www/db/acl.db "INSERT OR IGNORE INTO acl_group_permission (id_action, id_group, id_resource) SELECT 1, 1, id FROM acl_resource WHERE name = 'pesquisa';" 2>/dev/null || true
    fi

    # Atalho 8996
    if [ -f /etc/asterisk/extensions_custom.conf ]; then
        if ! grep -q "CHAMADA DIRETA PARA PESQUISA DE SATISFACAO 8996" /etc/asterisk/extensions_custom.conf; then
            cat <<'EOF' >> /etc/asterisk/extensions_custom.conf

;==========================================================
; ATALHO DIRETO DE TESTE E TRANSFERENCIA DE PESQUISA (8996)
;==========================================================
[from-internal-custom]
exten => 8996,1,NoOp(---- CHAMADA DIRETA PARA PESQUISA DE SATISFACAO 8996 ----)
same => n,Goto(pesquisa,s,1)
EOF
        fi
        asterisk -rx "dialplan reload" 2>/dev/null || true
    fi

    if command -v fwconsole &>/dev/null; then
        fwconsole reload 2>/dev/null || true
    elif command -v amportal &>/dev/null; then
        amportal a r 2>/dev/null || true
    fi
    log_success "Pesquisa de Satisfação instalada."
}

# --- 15. CALL CENTER ---
update_callcenter() {
    log_info "Instalando/Atualizando Módulo Call Center..."

    if command -v yum &>/dev/null; then
        yum reinstall -y issabel-callcenter 2>/dev/null || yum install -y issabel-callcenter 2>/dev/null || true
    elif command -v dnf &>/dev/null; then
        dnf reinstall -y issabel-callcenter 2>/dev/null || dnf install -y issabel-callcenter 2>/dev/null || true
    fi

    for CC_MOD in agent_console agents callcenter_config campaign_in campaign_monitoring campaign_out dont_call_list eccp_users form_designer form_list hold_time ingoings_calls_success login_logout rep_agent_information rep_agents_monitoring rep_incoming_calls_monitoring rep_trunks_used_per_hour reports_break; do
        if [ -d "$REPO_DIR/src/modules/$CC_MOD" ]; then
            /bin/cp -rf "$REPO_DIR/src/modules/$CC_MOD" /var/www/html/modules/
            chown -R asterisk:asterisk "/var/www/html/modules/$CC_MOD"
            chmod -R 755 "/var/www/html/modules/$CC_MOD"
        fi
    done

    systemctl enable issabelcallcenter 2>/dev/null || true
    systemctl restart issabelcallcenter 2>/dev/null || true
    log_success "Módulo Call Center instalado e ativado."
}

# --- 16. CHANSPY (ESCUTA) ---
update_chanspy() {
    log_info "Configurando ChanSpy (Escuta de Ligações)..."
    CHANSPY_FILE="/etc/asterisk/extensions_override_issabelpbx.conf"
    if ! grep -q "\[app-chanspy\]" "$CHANSPY_FILE" 2>/dev/null; then
        if [ -f "$REPO_DIR/src/dialplan/chanspy.conf" ]; then
            cat "$REPO_DIR/src/dialplan/chanspy.conf" >> "$CHANSPY_FILE"
        else
            cat <<'EOF' >> "$CHANSPY_FILE"

; --- CONFIGURAÇÃO CHANSPY (PRISMA TELECOM) ---
[app-chanspy]
exten => 555,1,Macro(user-callerid,)
exten => 555,n,Answer
exten => 555,n,Wait(1)
exten => 555,n,Authenticate(1234)
exten => 555,n,Wait(1)
exten => 555,n,ChanSpy()
exten => 555,n,Hangup
exten => _555X.,1,Macro(user-callerid,)
exten => _555X.,n,Answer
exten => _555X.,n,Wait(1)
exten => _555X.,n,Authenticate(1234)
exten => _555X.,n,Wait(1)
exten => _555X.,n,ChanSpy(SIP/${EXTEN:3})
exten => _555X.,n,Hangup
EOF
        fi
        log_success "ChanSpy adicionado ao dialplan."
    else
        log_info "ChanSpy já está configurado."
    fi
}

# --- 17. MENSAGENS TEXTO (PJSIP) ---
update_textmessages() {
    log_info "Configurando Envio de Mensagens de Texto (PJSIP)..."
    CUSTOM_EXT="/etc/asterisk/extensions_custom.conf"
    if ! grep -q "\[textmessages\]" "$CUSTOM_EXT" 2>/dev/null; then
        if [ -f "$REPO_DIR/src/dialplan/textmessages.conf" ]; then
            cat "$REPO_DIR/src/dialplan/textmessages.conf" >> "$CUSTOM_EXT"
        else
            cat <<'EOF' >> "$CUSTOM_EXT"

; --- CONFIGURAÇÃO ENVIO MENSAGEM TEXTO PJSIP ---
[textmessages]
exten => _.,1,Gosub(send-text,s,1,(${EXTEN}))
exten => e,1,Hangup()

[send-text]
exten => s,1,NoOp(Sending Text To: ${ARG1})
exten => s,n,Set(PEER=${CUT(CUT(CUT(MESSAGE(from),@,1),<,2),:,2)})
exten => s,n,Set(FROM=${DB(AMPUSER/${PEER}/cidname)})
exten => s,n,Set(CALLERID_NUM=${DB(AMPUSER/${PEER}/cidnum)})
exten => s,n,Set(FROM_SIP=${STRREPLACE(MESSAGE(from),<sip:${PEER}@,<sip:${CALLERID_NUM}@)})
exten => s,n,MessageSend(pjsip:${ARG1},${FROM_SIP})
exten => s,n,Hangup()
EOF
        fi
        log_success "Contextos de mensagem de texto adicionados."
    else
        log_info "TextMessages já configurado."
    fi
}

# --- 18. SERVIDOR LDAP ---
update_ldap() {
    log_info "Instalando Servidor LDAP de Ramais..."
    LDAP_BIN_SRC="$REPO_DIR/src/ldap/issabel-ldap"
    LDAP_SVC_SRC="$REPO_DIR/src/ldap/systemd/issabel-ldap.service"
    LDAP_SYS_SRC="$REPO_DIR/src/ldap/systemd/issabel-ldap.sysconfig"

    # Instala ferramentas do cliente LDAP (ldapsearch) se não estiverem presentes
    if ! command -v ldapsearch &>/dev/null; then
        log_info "Instalando openldap-clients (ldapsearch)..."
        yum install -y openldap-clients 2>/dev/null || dnf install -y openldap-clients 2>/dev/null || true
    fi

    if [ -f "$LDAP_BIN_SRC" ]; then
        cp -f "$LDAP_BIN_SRC" /usr/local/bin/issabel-ldap
        chmod 755 /usr/local/bin/issabel-ldap

        if [ -f "$LDAP_SVC_SRC" ]; then
            cp -f "$LDAP_SVC_SRC" /etc/systemd/system/issabel-ldap.service
            chmod 644 /etc/systemd/system/issabel-ldap.service
        fi

        # Senha: central nova ganha uma senha so dela; a que ja existe NUNCA e trocada aqui (trocar: ipbx-ldap-senha --nova)
        if [ -f "$REPO_DIR/scripts/ipbx-ldap-senha.sh" ]; then
            bash "$REPO_DIR/scripts/ipbx-ldap-senha.sh" --init
            bash "$REPO_DIR/scripts/ipbx-ldap-senha.sh" --install
        fi

        # Libera porta 10389 no firewalld caso esteja ativo
        if command -v firewall-cmd &>/dev/null && systemctl is-active firewalld &>/dev/null; then
            firewall-cmd --permanent --add-port=10389/tcp 2>/dev/null || true
            firewall-cmd --reload 2>/dev/null || true
        fi

        # Libera porta 10389 no iptables caso ativo
        if command -v iptables &>/dev/null; then
            iptables -C INPUT -p tcp --dport 10389 -j ACCEPT 2>/dev/null || iptables -I INPUT -p tcp --dport 10389 -j ACCEPT 2>/dev/null || true
            service iptables save 2>/dev/null || iptables-save > /etc/sysconfig/iptables 2>/dev/null || true
        fi

        # Garante permissões para o usuário asterisk ler configs e agenda
        chown root:asterisk /etc/issabel.conf 2>/dev/null || true
        chmod 644 /etc/issabel.conf 2>/dev/null || chmod 660 /etc/issabel.conf 2>/dev/null || true
        chown -R asterisk:asterisk /var/www/db 2>/dev/null || true

        systemctl daemon-reload
        systemctl enable issabel-ldap.service 2>/dev/null || true
        systemctl restart issabel-ldap.service 2>/dev/null || true
        log_success "Servidor LDAP instalado e ativo na porta 10389 (issabel-ldap)."
    else
        log_error "Binário LDAP não encontrado no repositório."
    fi
}

menu_ldap_senha() {
    command -v ipbx-ldap-senha >/dev/null 2>&1 || return 0
    echo; ipbx-ldap-senha
    local r; read -r -p "Trocar a senha da agenda LDAP agora? Os telefones que usam a agenda precisarão da senha nova. (s/N) " r < /dev/tty
    case "$r" in s|S|sim|SIM) ipbx-ldap-senha --nova ;; esac
}

# --- 19. MÚSICA DE ESPERA (MOH) ---
update_moh() {
    log_info "Atualizando Músicas de Espera (MOH)..."
    MOH_DEST="/var/lib/asterisk/moh"
    if [ -d "$REPO_DIR/src/sounds/moh" ]; then
        mkdir -p "$MOH_DEST"
        cp -rn "$REPO_DIR/src/sounds/moh/"*.wav "$MOH_DEST/" 2>/dev/null || /bin/cp -rf "$REPO_DIR/src/sounds/moh/"*.wav "$MOH_DEST/" 2>/dev/null || true
        chown -R asterisk:asterisk "$MOH_DEST"
        chmod 644 "$MOH_DEST"/*.wav 2>/dev/null || true
        log_success "Músicas de espera atualizadas."
    else
        log_error "Pasta src/sounds/moh não encontrada no repositório."
    fi
}

# --- 20. TELEGRAM (NOTIFICAÇÕES) ---
update_telegram() {
    log_info "Configurando Notificações via Telegram..."
    if [ -f "$REPO_DIR/scripts/ipbx-sentinel.sh" ]; then
        bash "$REPO_DIR/scripts/ipbx-sentinel.sh" --install
        log_success "Monitor de segurança unificado (IPbx Sentinel) ativo. Teste: ipbx-sentinel --test-alert"
    else
        log_error "Script scripts/ipbx-sentinel.sh não encontrado no repositório."
    fi
}

# --- 21. FERRAMENTAS DE DIAGNÓSTICO ---
update_diagnostico() {
    log_info "Instalando ferramentas de diagnóstico (net-tools, tcpdump, sngrep, nmtui)..."
    if command -v yum &>/dev/null; then
        yum install -y net-tools tcpdump 2>/dev/null || true
        if ! command -v sngrep &>/dev/null; then
            yum install -y epel-release 2>/dev/null || true
            if ! yum install -y sngrep 2>/dev/null; then
                printf "[irontec]\nname=Irontec RPMs repository\nbaseurl=http://packages.irontec.com/centos/\$releasever/\$basearch/\ngpgcheck=0\nenabled=1\n" > /etc/yum.repos.d/irontec.repo
                yum install -y sngrep 2>/dev/null || true
            fi
        fi
        yum install -y net-tools tcpdump sngrep NetworkManager-tui openldap-clients 2>/dev/null || true
    elif command -v dnf &>/dev/null; then
        dnf install -y net-tools tcpdump sngrep NetworkManager-tui openldap-clients 2>/dev/null || true
    fi
    systemctl enable NetworkManager 2>/dev/null || true
    systemctl start NetworkManager 2>/dev/null || true
    log_success "Ferramentas de diagnóstico instaladas."
}

# --- 22. FEATURES ASTERISK (TRANSFERÊNCIA + BIP) ---
update_features() {
    log_info "Aplicando ajustes de tempo de transferência e BIP..."
    FEATURES_CUSTOM="/etc/asterisk/features_general_custom.conf"
    if ! grep -q "transferdigittimeout" "$FEATURES_CUSTOM" 2>/dev/null; then
        if [ -f "$REPO_DIR/src/dialplan/features_general_custom.conf" ]; then
            cat "$REPO_DIR/src/dialplan/features_general_custom.conf" >> "$FEATURES_CUSTOM"
        else
            cat <<'EOF' >> "$FEATURES_CUSTOM"

; --- CONFIGURAÇÕES DE TRANSFERÊNCIA DE CHAMADAS (PRISMA TELECOM) ---
transferdigittimeout = 7
atxfernoanswertimeout = 30
atxferdropcall = no
atxferloopdelay = 10
atxfercallbackretries = 2
courtesytone = beep
xfersound = beep
EOF
        fi
        log_success "Ajustes de transferência e BIP aplicados."
    else
        log_info "Features já configurados."
    fi
}

# --- 23. PJSIP USER-AGENT ---
update_pjsip() {
    log_info "Configurando User-Agent PJSIP para IPbx-Prisma..."
    PJSIP_CONF="/etc/asterisk/pjsip.conf"
    PJSIP_CUSTOM="/etc/asterisk/pjsip_custom.conf"

    if [ -f "$PJSIP_CONF" ]; then
        if grep -q "^user_agent=" "$PJSIP_CONF" 2>/dev/null; then
            sed -i 's/^user_agent=.*/user_agent=IPbx-Prisma/' "$PJSIP_CONF"
        elif grep -q "\[global\]" "$PJSIP_CONF" 2>/dev/null; then
            sed -i '/\[global\]/a user_agent=IPbx-Prisma' "$PJSIP_CONF"
        else
            cat <<'EOF' >> "$PJSIP_CONF"

[global]
type=global
user_agent=IPbx-Prisma
EOF
        fi
    fi

    if [ -f "$PJSIP_CUSTOM" ]; then
        if ! grep -q "user_agent=IPbx-Prisma" "$PJSIP_CUSTOM" 2>/dev/null; then
            cat <<'EOF' >> "$PJSIP_CUSTOM"

[global]
type=global
user_agent=IPbx-Prisma
EOF
        fi
    fi
    log_success "User-Agent PJSIP configurado."
}

# --- 24. AUTO-UPDATE SEMANAL ---
update_autoupdate() {
    log_info "Configurando rotina de atualização semanal automática..."
    if [ -f "$REPO_DIR/scripts/ipbx-autoupdate.sh" ]; then
        bash "$REPO_DIR/scripts/ipbx-autoupdate.sh" --install
        log_success "Atualização automática contínua configurada (rollback: ipbx-autoupdate --rollback)."
    else
        log_error "Script ipbx-autoupdate.sh não encontrado no repositório."
    fi
}

# --- 25. WEB DEVELOPER ---
update_developer() {
    log_info "Instalando Módulos Web Developer..."
    if command -v sqlite3 &>/dev/null; then
        # nunca apaga menus/permissoes nativos; o pacote oficial e os arquivos sao apenas atualizados por cima
        :
    fi

    if command -v yum &>/dev/null; then
        yum reinstall -y issabel-developer 2>/dev/null || yum install -y issabel-developer 2>/dev/null || true
    elif command -v dnf &>/dev/null; then
        dnf reinstall -y issabel-developer 2>/dev/null || dnf install -y issabel-developer 2>/dev/null || true
    fi

    for MOD in build_module delete_module language_admin; do
        if [ -d "$REPO_DIR/src/modules/$MOD" ]; then
            [ -d "/var/www/html/modules/$MOD" ] && [ ! -e "/var/www/html/modules/${MOD}_old" ] && /bin/cp -rpf "/var/www/html/modules/$MOD" "/var/www/html/modules/${MOD}_old" 2>/dev/null
            /bin/cp -rf "$REPO_DIR/src/modules/$MOD" /var/www/html/modules/
            chown -R asterisk:asterisk "/var/www/html/modules/$MOD"
            chmod -R 755 "/var/www/html/modules/$MOD"
        fi
    done
    log_success "Ferramentas Web Developer instaladas."
}

# --- 26. CONFIGURAR DOMÍNIO & SSL (LET'S ENCRYPT) ---
update_ssl() {
    log_info "Iniciando assistente de configuração de Domínio e Certificado SSL..."
    if [ -f "$REPO_DIR/scripts/auto_dominio.sh" ]; then
        /bin/cp -f "$REPO_DIR/scripts/auto_dominio.sh" /usr/local/bin/ipbx-ssl
        chmod +x /usr/local/bin/ipbx-ssl
        if [ -f "$REPO_DIR/scripts/ipbx-ssl-renovar.sh" ]; then   # renovacao automatica + situacao atual antes de perguntar o dominio
            bash "$REPO_DIR/scripts/ipbx-ssl-renovar.sh" --install
            bash "$REPO_DIR/scripts/ipbx-ssl-renovar.sh" --status
            local R=""; read -rp "Configurar/trocar o domínio agora? (s/N): " R < /dev/tty
            case "$R" in s|S|sim|SIM) ;; *) return 0 ;; esac
        fi
        bash "$REPO_DIR/scripts/auto_dominio.sh"
    else
        log_error "Script scripts/auto_dominio.sh não encontrado no repositório."
    fi
}

# --- 27. LIMPEZA DE LOGS & OTIMIZAÇÃO DE DISCO (LOGROTATE) ---
update_limpalogs() {
    log_info "Configurando Logrotate e executando limpeza de logs..."
    if [ -f "$REPO_DIR/scripts/ipbx-logrotate.sh" ]; then
        bash "$REPO_DIR/scripts/ipbx-logrotate.sh" --now
    elif [ -f "$REPO_DIR/scripts/limpa_logs.sh" ]; then
        /bin/cp -f "$REPO_DIR/scripts/limpa_logs.sh" /usr/local/bin/ipbx-limpalogs
        chmod +x /usr/local/bin/ipbx-limpalogs
        bash "$REPO_DIR/scripts/limpa_logs.sh"
    fi

    # Configura agendamento no crontab semanal
    if ! crontab -l 2>/dev/null | grep -q "ipbx-limpalogs"; then
        (crontab -l 2>/dev/null; echo "0 4 * * 0 /usr/local/bin/ipbx-limpalogs > /dev/null 2>&1") | crontab -
        log_success "Agendamento de limpeza semanal configurado no crontab (Domingos às 04h)."
    fi
}

# --- 28. MONITOR DE SEGURANÇA & HARDENING ANTI-INVASÃO (TELEGRAM) ---
update_monitor_prisma() {
    log_info "Aplicando Hardening de Segurança & Monitor Telegram..."
    if [ -f "$REPO_DIR/scripts/ipbx-security-hardening.sh" ]; then
        bash "$REPO_DIR/scripts/ipbx-security-hardening.sh"
    fi

    # O hardening já instala o Sentinel (monitor unico); garante também fora dele (idempotente)
    if [ -f "$REPO_DIR/scripts/ipbx-sentinel.sh" ]; then
        bash "$REPO_DIR/scripts/ipbx-sentinel.sh" --install
        log_success "Monitor de segurança unificado (IPbx Sentinel) ativo."
    fi
}

# --- 28. SERVIDOR OPENVPN (EASYVPN) ---
update_openvpn() {
    log_info "Instalando e configurando Servidor OpenVPN (EasyVPN)..."
    if [ -f "$REPO_DIR/scripts/ipbx-openvpn.sh" ]; then
        bash "$REPO_DIR/scripts/ipbx-openvpn.sh"
        log_success "Servidor OpenVPN configurado e pronto para uso."
    else
        log_error "Script scripts/ipbx-openvpn.sh não encontrado no repositório."
    fi
}

# --- 29. ROLLBACK (RESTAURAÇÃO / INSTALAÇÃO) ---
update_rollback() {
    echo ""
    echo -e "${BLUE}╔══════════════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║${WHITE}                 ASSISTENTE DE ROLLBACK & SNAPSHOTS                   ${BLUE}║${NC}"
    echo -e "${BLUE}╠══════════════════════════════════════════════════════════════════════╣${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[1]${NC} Restaurar um Ponto de Backup (Executar Rollback Interativo)     ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[2]${NC} Apenas Instalar / Atualizar o comando 'ipbx-rollback' no Linux  ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${RED}[0]${NC} Voltar ao Menu Principal                                        ${BLUE}║${NC}"
    echo -e "${BLUE}╚══════════════════════════════════════════════════════════════════════╝${NC}"
    echo ""
    echo -ne "${CYAN}Escolha o que deseja fazer [1/2/0]: ${NC}"
    menu_read -r OPCAO_ROLLBACK
    OPCAO_ROLLBACK="${OPCAO_ROLLBACK//$'\r'/}"
    OPCAO_ROLLBACK="${OPCAO_ROLLBACK//$'\n'/}"
    OPCAO_ROLLBACK="${OPCAO_ROLLBACK// /}"
    OPCAO_ROLLBACK="${OPCAO_ROLLBACK//$'\t'/}"

    case "$OPCAO_ROLLBACK" in
        1)
            log_info "Iniciando Assistente de Restauração..."
            if [ -f "$REPO_DIR/rollback.sh" ]; then
                /bin/cp -f "$REPO_DIR/rollback.sh" /usr/local/bin/ipbx-rollback
                chmod +x /usr/local/bin/ipbx-rollback
                bash "$REPO_DIR/rollback.sh"
            elif [ -f /usr/local/bin/ipbx-rollback ]; then
                /usr/local/bin/ipbx-rollback
            else
                log_error "Script rollback.sh não encontrado no repositório."
            fi
            ;;
        2)
            log_info "Instalando utilitário de Rollback no sistema..."
            if [ -f "$REPO_DIR/rollback.sh" ]; then
                /bin/cp -f "$REPO_DIR/rollback.sh" /usr/local/bin/ipbx-rollback
                chmod +x /usr/local/bin/ipbx-rollback
                log_success "Comando 'ipbx-rollback' instalado com sucesso em /usr/local/bin/ipbx-rollback."
            elif [ -f /usr/local/bin/ipbx-rollback ]; then
                log_success "Comando 'ipbx-rollback' já está presente em /usr/local/bin/ipbx-rollback."
            else
                curl -sSL "https://raw.githubusercontent.com/LeandroSaltori/ipbx-issabel6.0/main/rollback.sh" -o /usr/local/bin/ipbx-rollback 2>/dev/null && chmod +x /usr/local/bin/ipbx-rollback || true
                log_success "Comando 'ipbx-rollback' instalado com sucesso."
            fi
            ;;
        0|*)
            log_info "Retornando ao menu principal..."
            ;;
    esac
}

# --- 30. DATA/HORA, TIMEZONE & NTP BRASIL (SÃO PAULO) ---
update_timezone() {
    log_info "Configurando Data, Hora, Timezone (America/Sao_Paulo) e NTP.br..."
    if [ -f "$REPO_DIR/scripts/ipbx-timezone.sh" ]; then
        bash "$REPO_DIR/scripts/ipbx-timezone.sh"
        log_success "Data, hora e fuso horário configurados com sucesso."
    else
        log_error "Script scripts/ipbx-timezone.sh não encontrado no repositório."
    fi
}

# --- 31. ÁUDIOS E SONS PT-BR (ASTERISK) ---
update_sounds_ptbr() {
    log_info "Abrindo Gerenciador de Áudios e Sons PT-BR..."
    if [ -f "$REPO_DIR/scripts/ipbx-sounds-ptbr.sh" ]; then
        if [ -e /dev/tty ]; then
            bash "$REPO_DIR/scripts/ipbx-sounds-ptbr.sh" < /dev/tty
        else
            bash "$REPO_DIR/scripts/ipbx-sounds-ptbr.sh"
        fi
    else
        log_error "Script scripts/ipbx-sounds-ptbr.sh não encontrado no repositório."
    fi
}

# --- INSTALAR TUDO ---
update_front_api() {
    log_info "Instalando/Atualizando front_api (Painel Integrado PABX)..."
    FRONT_DEST="/var/www/html/front_api"
    BACKUP_OLD="/var/www/html/front_api_OLD"
    if [ -f "$REPO_DIR/src/front_api/instalar-front-api.sh" ]; then
        # Instalador oficial: preserva a base SQLite/logs de produção, cria crons, fail2ban, chave SSO, etc.
        bash "$REPO_DIR/src/front_api/instalar-front-api.sh" && log_success "front_api instalado." || log_warn "front_api: instalador terminou com aviso/erro (veja acima)."
    elif [ -d "$REPO_DIR/src/front_api" ]; then
        if [ -d "$FRONT_DEST" ]; then
            if [ ! -d "$BACKUP_OLD" ]; then
                log_info "Criando backup seguro da pasta original: $FRONT_DEST -> $BACKUP_OLD..."
                /bin/cp -rf "$FRONT_DEST" "$BACKUP_OLD"
                log_success "Pasta original preservada com sucesso em $BACKUP_OLD."
            else
                log_info "Backup original $BACKUP_OLD ja preservado. Atualizando pasta ativa..."
            fi
        fi
        mkdir -p "$FRONT_DEST"
        /bin/cp -rf "$REPO_DIR/src/front_api/"* "$FRONT_DEST/"
        chown -R asterisk:asterisk "$FRONT_DEST"
        chmod -R 755 "$FRONT_DEST"
        [ -f "$FRONT_DEST/.ht_whatsapp_config.sqlite" ] && chmod 666 "$FRONT_DEST/.ht_whatsapp_config.sqlite" 2>/dev/null || true
        [ -f "$FRONT_DEST/pabx_panel/.ht_whatsapp_config.sqlite" ] && chmod 666 "$FRONT_DEST/pabx_panel/.ht_whatsapp_config.sqlite" 2>/dev/null || true
        log_success "front_api instalado com sucesso em $FRONT_DEST."
    else
        log_error "Pasta src/front_api não encontrada no repositório."
    fi
}

install_all() {
    echo ""
    log_info "Executando instalação COMPLETA de todos os módulos..."
    echo ""
    update_timezone
    update_motd
    update_admin
    update_agenda
    update_webphone
    update_clicktodial
    update_asternic_cdr
    update_chanspy
    update_textmessages
    update_ldap
    update_lang
    update_modules
    update_moh
    update_monitor_prisma
    update_painel
    update_nome_ramais
    update_pesquisa
    update_callcenter
    update_relatorio_filas
    update_relatorios_extras
    update_developer
    update_tema
    update_diagnostico
    update_features
    update_pjsip
    update_autoupdate
    update_limpalogs
    update_openvpn
    update_front_api
    if [ -f "$REPO_DIR/scripts/ipbx-sounds-ptbr.sh" ]; then
        bash "$REPO_DIR/scripts/ipbx-sounds-ptbr.sh" --cirurgico || true
    fi
    # Garante que o comando ipbx-rollback esteja disponível
    if [ -f "$REPO_DIR/rollback.sh" ]; then
        /bin/cp -f "$REPO_DIR/rollback.sh" /usr/local/bin/ipbx-rollback
        chmod +x /usr/local/bin/ipbx-rollback
    fi
    reload_services
    echo ""
    log_success "INSTALAÇÃO COMPLETA FINALIZADA!"
}

# ==============================================================================
# MENU INTERATIVO
# ==============================================================================

show_menu() {
    clear
    echo -e "${BLUE}╔══════════════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║${WHITE}       IPBX PRISMA TELECOM - MENU DE ATUALIZAÇÃO MODULAR          ${BLUE}║${NC}"
    echo -e "${BLUE}╠══════════════════════════════════════════════════════════════════════╣${NC}"
    echo -e "${BLUE}║${NC}                                                                    ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}  ${GREEN}APARÊNCIA E INTERFACE${NC}                                            ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[1]${NC}  Terminal (MOTD)              ${WHITE}[2]${NC}  Tema e Favicon            ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[3]${NC}  Painel Admin                ${WHITE}[4]${NC}  Traduções (lang)          ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}                                                                    ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}  ${GREEN}MÓDULOS E FUNCIONALIDADES${NC}                                        ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[5]${NC}  Módulos Web (todos)         ${WHITE}[6]${NC}  Agenda Telefônica         ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[7]${NC}  Webphone WebRTC             ${WHITE}[8]${NC}  Click-to-Dial             ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[9]${NC}  Painel IPbx                 ${WHITE}[10]${NC} Nome dos Ramais           ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}                                                                    ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}  ${GREEN}RELATÓRIOS${NC}                                                       ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[11]${NC} Relatório Geral (CDR)       ${WHITE}[12]${NC} Relatório de Filas        ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[13]${NC} Relatórios Extras           ${WHITE}[14]${NC} Pesquisa de Satisfação    ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}                                                                    ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}  ${GREEN}CALL CENTER E COMUNICAÇÃO${NC}                                        ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[15]${NC} Call Center                 ${WHITE}[16]${NC} ChanSpy (Escuta)          ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[17]${NC} Mensagens Texto (PJSIP)     ${WHITE}[18]${NC} Servidor LDAP             ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}                                                                    ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}  ${GREEN}SISTEMA, SEGURANÇA E REDE${NC}                                        ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[19]${NC} Música de Espera (MOH)      ${WHITE}[20]${NC} Monitor Segurança Telegram ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[21]${NC} Ferramentas Diagnóstico     ${WHITE}[22]${NC} Features Asterisk         ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[23]${NC} PJSIP User-Agent            ${WHITE}[24]${NC} Auto-Update Semanal       ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[25]${NC} Web Developer               ${WHITE}[26]${NC} Configurar Domínio e SSL  ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[27]${NC} Limpeza de Logs e Disco     ${WHITE}[28]${NC} Servidor OpenVPN (EasyVPN)${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[29]${NC} Rollback (Restauro/Instalar)${WHITE}[30]${NC} Data/Hora e NTP (São Paulo)${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${WHITE}[31]${NC} Áudios e Sons PT-BR (Asterisk)${WHITE}[32]${NC} front_api (Painel PABX)      ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}                                                                    ${BLUE}║${NC}"
    echo -e "${BLUE}╠══════════════════════════════════════════════════════════════════════╣${NC}"
    echo -e "${BLUE}║${NC}   ${YELLOW}[A]${NC}  ${YELLOW}INSTALAR TUDO${NC} (igual ao install.sh completo)                ${BLUE}║${NC}"
    echo -e "${BLUE}║${NC}   ${RED}[0]${NC}  ${RED}Sair${NC}                                                       ${BLUE}║${NC}"
    echo -e "${BLUE}╚══════════════════════════════════════════════════════════════════════╝${NC}"
    echo ""
}

# --- LOOP PRINCIPAL ---
while true; do
    show_menu
    echo -ne "${CYAN}  Escolha uma opção: ${NC}"
    menu_read -r OPCAO
    OPCAO="${OPCAO//$'\r'/}"
    OPCAO="${OPCAO//$'\n'/}"
    OPCAO="${OPCAO// /}"
    OPCAO="${OPCAO//$'\t'/}"
    OPCAO="${OPCAO//[^a-zA-Z0-9]/}"

    case "$OPCAO" in
        1)  create_snapshot "Terminal (MOTD)"; update_motd; reload_services ;;
        2)  create_snapshot "Tema e Favicon"; update_tema; reload_services ;;
        3)  create_snapshot "Painel Admin"; update_admin; reload_services ;;
        4)  create_snapshot "Traduções (lang)"; update_lang; reload_services ;;
        5)  create_snapshot "Módulos Web"; update_modules; reload_services ;;
        6)  create_snapshot "Agenda Telefônica"; update_agenda; reload_services ;;
        7)  create_snapshot "Webphone WebRTC"; update_webphone; reload_services ;;
        8)  create_snapshot "Click-to-Dial"; update_clicktodial; reload_services ;;
        9)  create_snapshot "Painel IPbx"; update_painel; reload_services ;;
        10) create_snapshot "Nome dos Ramais"; update_nome_ramais; reload_services ;;
        11) create_snapshot "Relatório Geral (CDR)"; update_asternic_cdr; reload_services ;;
        12) create_snapshot "Relatório de Filas"; update_relatorio_filas; reload_services ;;
        13) create_snapshot "Relatórios Extras"; update_relatorios_extras; reload_services ;;
        14) create_snapshot "Pesquisa de Satisfação"; update_pesquisa; reload_services ;;
        15) create_snapshot "Call Center"; update_callcenter; reload_services ;;
        16) create_snapshot "ChanSpy (Escuta)"; update_chanspy; reload_services ;;
        17) create_snapshot "Mensagens Texto"; update_textmessages; reload_services ;;
        18) create_snapshot "Servidor LDAP"; update_ldap; reload_services; menu_ldap_senha ;;
        19) create_snapshot "Música de Espera"; update_moh; reload_services ;;
        20) create_snapshot "Monitor Segurança Telegram"; update_monitor_prisma ;;
        21) create_snapshot "Ferramentas Diagnóstico"; update_diagnostico; reload_services ;;
        22) create_snapshot "Features Asterisk"; update_features; reload_services ;;
        23) create_snapshot "PJSIP User-Agent"; update_pjsip; reload_services ;;
        24) create_snapshot "Auto-Update Semanal"; update_autoupdate; reload_services ;;
        25) create_snapshot "Web Developer"; update_developer; reload_services ;;
        26) create_snapshot "Configuração Domínio SSL"; update_ssl; reload_services ;;
        27) update_limpalogs ;;
        28) create_snapshot "Servidor OpenVPN"; update_openvpn; reload_services ;;
        29) update_rollback ;;
        30) create_snapshot "Data/Hora e NTP Brasil"; update_timezone; reload_services ;;
        31) create_snapshot "Áudios e Sons PT-BR"; update_sounds_ptbr; reload_services ;;
        32) create_snapshot "Painel front_api"; update_front_api; reload_services ;;
        [aA]) create_snapshot "Instalação Completa"; install_all ;;
        0)
            echo ""
            echo -e "${GREEN}Saindo do menu de atualização. Até logo!${NC}"
            echo ""
            exit 0
            ;;
        *)
            echo -e "${RED}Opção inválida! Tente novamente.${NC}"
            ;;
    esac

    echo ""
    echo -ne "${YELLOW}Pressione ENTER para voltar ao menu...${NC}"
    menu_read -r
done
