#!/bin/bash
# IPbx - senha da agenda LDAP dos telefones (servico issabel-ldap, porta 10389)
#   ipbx-ldap-senha             mostra a senha atual e avisa se for a padrao antiga (publica)
#   ipbx-ldap-senha --nova      gera uma senha nova so desta central, testa e mostra o que por nos telefones
#   ipbx-ldap-senha --nova X    usa a senha X (8 a 40 letras, numeros e . _ @ -)
#   ipbx-ldap-senha --desfazer  volta para a senha anterior
#   ipbx-ldap-senha --init      (instaladores) cria senha SO em central nova; nunca troca a que ja existe
#   ipbx-ldap-senha --install   instala o comando
CONF="${LDAP_CONF:-/etc/sysconfig/issabel-ldap}"
BK="${LDAP_BACKUP:-/var/backup/ipbx/ldap}"
BIN="${LDAP_BIN:-/usr/local/bin/ipbx-ldap-senha}"
URL="${LDAP_URL:-ldap://127.0.0.1:10389}"
DN="cn=admin,dc=pbx,dc=com"
export PATH="$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/sbin"

atual()   { sed -nE 's/^[[:space:]]*OPTIONS=.*-ldappass[= ]+([^" '"'"']+).*/\1/p' "$CONF" 2>/dev/null | tail -1; }
usuario() { local u; u="$(sed -nE 's/^[[:space:]]*OPTIONS=.*-ldapuser[= ]+([^" '"'"']+).*/\1/p' "$CONF" 2>/dev/null | tail -1)"; echo "${u:-$DN}"; }
publica() { case "$1" in Prisma@500|issabelPBX|TROCAR_SENHA) return 0 ;; esac; return 1; }
gera()    { LC_ALL=C tr -dc 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789' < /dev/urandom | head -c 14; }   # sem 0/O, 1/l/I: facil de digitar no telefone
grava()   {   # $1 = usuario, $2 = senha; mantem as outras linhas do arquivo
  local t; mkdir -p "$(dirname "$CONF")"; t="$(mktemp "$CONF.XXXXXX")" || return 1
  { grep -vE '^[[:space:]]*OPTIONS=' "$CONF" 2>/dev/null; echo "OPTIONS=\"-ldapuser $1 -ldappass $2\""; } > "$t"
  chmod 640 "$t" && mv -f "$t" "$CONF"
}
reinicia() { systemctl restart issabel-ldap.service >/dev/null 2>&1; }
funciona() {   # o servico aceita esta senha?
  local i; for i in 1 2 3 4 5 6; do
    if command -v ldapsearch >/dev/null 2>&1; then ldapsearch -x -H "$URL" -o nettimeout=3 -D "$(usuario)" -w "$1" -b "dc=pbx,dc=com" "(homePhone=0)" >/dev/null 2>&1 && return 0
    else systemctl is-active issabel-ldap.service >/dev/null 2>&1 && [ "$i" -ge 3 ] && return 0; fi
    sleep 1
  done; return 1
}
guarda() { mkdir -p "$BK" && chmod 700 "$BK" && cp -p "$CONF" "$BK/issabel-ldap.$(date +%Y%m%d%H%M%S)"; }
raiz()   { [ "$(id -u)" = 0 ] || { echo "Rode como root."; exit 1; }; }

mostra() {
  [ -f "$CONF" ] || { echo "A agenda LDAP nao esta instalada nesta central (ipbx-update, opcao 18)."; return 1; }
  local s; s="$(atual)"
  echo "== Agenda LDAP dos telefones =="; echo "Porta:    10389"; echo "Usuario:  $(usuario)"; echo "Senha:    ${s:-sem senha (qualquer um consulta)}"
  if [ -z "$s" ]; then echo "ATENCAO:  sem senha. Para criar uma: ipbx-ldap-senha --nova"
  elif publica "$s"; then echo "ATENCAO:  esta e a senha padrao antiga, que e publica. Para trocar: ipbx-ldap-senha --nova"
  else echo "Situacao: ok, senha propria desta central"; fi
}
nova() {
  raiz; [ -f "$CONF" ] || { mostra; return 1; }
  local s="$1" u; u="$(usuario)"
  if [ -n "$s" ]; then case "$s" in *[!A-Za-z0-9._@-]*|-*) echo "Senha nao aceita: use so letras, numeros e . _ @ - (sem comecar com -)."; return 1 ;; esac
    if [ "${#s}" -lt 8 ] || [ "${#s}" -gt 40 ]; then echo "A senha precisa ter de 8 a 40 caracteres."; return 1; fi
    publica "$s" && { echo "Essa e a senha padrao antiga. Escolha outra."; return 1; }
  else s="$(gera)"; fi
  local ant="$CONF.anterior.$$"; cp -p "$CONF" "$ant" && guarda || { rm -f "$ant"; echo "Nao consegui guardar a copia da senha atual. Nada foi alterado."; return 1; }
  if grava "$u" "$s" && reinicia && funciona "$s"; then
    rm -f "$ant"; echo "Senha trocada e testada nesta central."; echo; echo "Coloque nos telefones que usam a agenda LDAP:"; echo "  Usuario: $u"; echo "  Senha:   $s"
    echo; echo "Ate trocar, o telefone faz e recebe ligacao normalmente; so a busca na agenda LDAP para."; echo "Para voltar a senha anterior: ipbx-ldap-senha --desfazer"
  else mv -f "$ant" "$CONF"; reinicia; echo "A agenda nao respondeu com a senha nova. Voltei para a anterior; nada mudou."; return 1; fi
}
desfazer() {
  raiz; local b; b="$(ls -1 "$BK"/issabel-ldap.* 2>/dev/null | tail -1)"
  [ -n "$b" ] || { echo "Nao ha senha anterior guardada."; return 1; }
  cp -p "$b" "$CONF" && rm -f "$b" && reinicia && echo "Voltou para a senha anterior." && mostra
}
init() {   # nunca muda a senha de uma central que ja usa a agenda
  raiz; local s; s="$(atual)"
  if [ ! -f "$CONF" ] || [ "$s" = TROCAR_SENHA ]; then grava "$DN" "$(gera)" && echo "Agenda LDAP: senha propria criada. Para ver: ipbx-ldap-senha"; fi; return 0
}
instala() {
  raiz; local eu; eu="$(readlink -f "$0")"; [ "$eu" = "$BIN" ] || { cp -f "$eu" "$BIN.new" && chmod 755 "$BIN.new" && mv -f "$BIN.new" "$BIN"; }
  if [ -f "$CONF" ] && [ "$(atual)" = TROCAR_SENHA ]; then init; reinicia; fi; return 0
}
case "${1:-}" in
  ''|--status) mostra ;; --nova) nova "${2:-}" ;; --desfazer) desfazer ;; --init) init ;; --install) instala ;;
  *) echo "Uso: ipbx-ldap-senha [--nova [SENHA] | --desfazer | --install]"; exit 1 ;;
esac
