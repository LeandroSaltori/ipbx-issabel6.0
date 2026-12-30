#!/bin/bash
# Ambiente de DEMONSTRACAO das imagens do manual: painel + banco + central simulada, so com dados de exemplo.
#   ambiente.sh iniciar | parar      (roda no computador de desenvolvimento ou no GitHub; NUNCA em servidor de cliente)
set -u
{ [ -e /etc/asterisk ] || [ -x /usr/sbin/asterisk ] ; } && { echo "Este computador e uma central de verdade. A demonstracao nao roda aqui."; exit 1; }
AQUI="$(cd "$(dirname "$0")" && pwd)"; REPO="$(cd "$AQUI/../../.." && pwd)"
D="${DEMO_DIR:-/tmp/ipbx-demo}"; export TZ=America/Sao_Paulo; DATA='2026-12-15 10:30:00'; PORTA=18802
parar() { [ -f "$D/php.pid" ] && kill "$(cat "$D/php.pid")" 2>/dev/null; [ -f "$D/db/p.pid" ] && kill "$(cat "$D/db/p.pid")" 2>/dev/null; pkill -f "[-]-datadir=$D/db" 2>/dev/null; pkill -f "[1]27.0.0.1:$PORTA" 2>/dev/null; pkill -f "demo/[a]mi.py" 2>/dev/null; sleep 3; return 0; }
case "${1:-iniciar}" in parar) parar; exit 0 ;; esac
parar; rm -rf "$D"; mkdir -p "$D/www" "$D/bin" "$D/log"
cp "$AQUI/asterisk" "$D/bin/"; cp -r "$REPO/src/front_api/pabx_panel/." "$D/www/"; cp -r "$REPO/src/front_api/img" "$D/www/"; rm -f "$D/www"/.ht_*; rm -rf "$D/www/logs"; mkdir -p "$D/www/logs"
# ajustes so da copia: menu "Painel classico" visivel
sed -i "s/!empty(\$_SESSION\['via_sso'\])/true/" "$D/www/includes/sidebar.php"; sed -i "s/if (\$secret === '') {/if (false) {/" "$D/www/webphone.php"
L="$REPO/docs/patches/painel-antigo/login-novo"; [ -f "$L/login.tpl" ] && { mkdir -p "$D/www/login"; cp "$L"/img/* "$D/www/login/"; sed -E "s#\{\\\$WEBPATH\}/?themes/\{\\\$THEMENAME\}/images/login/#login/#g; s/\{\\\$currentyear\}/2026/g; s/\{\\\$PAGE_NAME\}/IPbx Prisma/g; s/\{\/?literal\}//g; /REQUEST_METHOD/,/\{\/if\}/d; s/\{\/?if[^}]*\}//g; s/\{\\\$[A-Za-z_]+\}//g" "$L/login.tpl" > "$D/www/__login.html"; }
( cd "$REPO" && [ -f docs/mapa-do-ipbx.html ] || python3 scripts/gerar-mapa.py >/dev/null 2>&1 )
# registros de exemplo (tentativas de invasao e oscilacao); enderecos reservados para documentacao (RFC 5737)
python3 - "$REPO" "$D/www/mapa" <<'P'
import sys, os, shutil; os.makedirs(sys.argv[2], exist_ok=True); f=sys.argv[1]+'/docs/mapa-do-ipbx.html'
if os.path.isfile(f): shutil.copy(f, sys.argv[2])
P
mkdir -p /var/log/asterisk && python3 - <<'P'
import random; R=random.Random(3); a=[]
for i in range(46):
    ip=R.choice(['203.0.113.10','203.0.113.10','198.51.100.7','198.51.100.7','192.0.2.44']); c=R.choice(['100','1000','admin','201']); h='%02d:%02d:%02d'%(R.randint(0,9),R.randint(0,59),R.randint(0,59))
    a.append((h,f'[2026-12-15 {h}] SECURITY[1201] res_security_log.c: SecurityEvent="{R.choice(["InvalidAccountID","InvalidPassword"])}",EventTV="2026-12-15T{h}.123-0300",Severity="Error",Service="PJSIP",EventVersion="1",AccountID="{c}",SessionID="x",LocalAddress="IPV4/UDP/192.168.10.5/5060",RemoteAddress="IPV4/UDP/{ip}/5071"\n'))
open('/var/log/asterisk/security_log','w').write(''.join(x for _,x in sorted(a)))
f=['[Dec 14 18:02:11] VERBOSE[900] res_pjsip/pjsip_options.c: Contact 208/sip:208@192.168.10.28:5060 is now Reachable.  RTT: 31.000 msec\n']
for i in range(5):
    f.append(f'[Dec 15 0{4+i}:12:0{i}] VERBOSE[900] res_pjsip/pjsip_options.c: Contact 208/sip:208@192.168.10.28:5060 is now Unreachable.  RTT: 0.000 msec\n'); f.append(f'[Dec 15 0{4+i}:14:0{i}] VERBOSE[900] res_pjsip/pjsip_options.c: Contact 208/sip:208@192.168.10.28:5060 is now Reachable.  RTT: 28.000 msec\n')
open('/var/log/asterisk/full','w').write(''.join(f))
open('/var/log/fail2ban.log','w').write('2026-12-15 03:12:44,101 fail2ban.actions [811]: NOTICE  [asterisk] Ban 203.0.113.10\n2026-12-15 06:40:02,377 fail2ban.actions [811]: NOTICE  [asterisk] Ban 198.51.100.7\n2026-12-14 22:10:09,020 fail2ban.actions [811]: NOTICE  [sshd] Ban 192.0.2.44\n2026-12-15 08:10:09,020 fail2ban.actions [811]: NOTICE  [sshd] Unban 192.0.2.44\n')
P
chmod 644 /var/log/asterisk/* /var/log/fail2ban.log
mkdir -p /var/www/db && rm -f /var/www/db/iptables.db && sqlite3 /var/www/db/iptables.db "CREATE TABLE jails(id INTEGER PRIMARY KEY, name TEXT, maxretry INT, bantime INT, ignoreip TEXT, enabled INT); INSERT INTO jails VALUES(1,'asterisk',5,86400,'127.0.0.1 198.51.100.200 192.168.10.0/24',1),(2,'sshd',5,86400,'127.0.0.1 198.51.100.200 192.168.10.0/24',1);"; chmod 644 /var/www/db/iptables.db
# gravacoes de exemplo (tom baixo), para o player aparecer
mkdir -p /var/spool/asterisk/monitor && python3 - "$AQUI" <<'P'
import sys, os, re, wave, math, struct
sys.path.insert(0, sys.argv[1]); import dados
M='/var/spool/asterisk/monitor/'; b=M+'exemplo.wav'
w=wave.open(b,'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(8000)
w.writeframes(b''.join(struct.pack('<h', int(900*math.sin(i/9)*abs(math.sin(i/2600)))) for i in range(8000*95))); w.close()
for f in set(re.findall(r"'((?:q|out)-[^']+\.wav)'", dados.central())):
    if not os.path.exists(M+f): os.link(b, M+f)
P
# banco proprio, em pasta temporaria
B="$(command -v mariadbd || command -v mysqld)"; mkdir -p /run/mysqld "$D/db"; id mysql >/dev/null 2>&1 && chown -R mysql "$D/db" /run/mysqld; chmod 755 "$D"
command -v mariadb-install-db >/dev/null && mariadb-install-db --no-defaults --user=mysql --datadir="$D/db" --auth-root-authentication-method=normal >"$D/log/dbi.log" 2>&1
faketime -f "@$DATA" "$B" --no-defaults --user=mysql --datadir="$D/db" --socket=/run/mysqld/mysqld.sock --pid-file="$D/db/p.pid" --port=3306 --bind-address=127.0.0.1 --character-set-server=utf8mb4 >"$D/log/db.log" 2>&1 &
for i in $(seq 40); do mysql -uroot -h127.0.0.1 -e 'select 1' >/dev/null 2>&1 && break; sleep 1; done
python3 "$AQUI/dados.py" central | mysql -uroot -h127.0.0.1 --default-character-set=utf8 || { echo "FALHA ao carregar o banco"; tail -5 "$D/log/db.log"; exit 1; }
export PATH="$D/bin:$PATH"
cd "$D/www" || exit 1
PHP="php -d pdo_mysql.default_socket=/run/mysqld/mysqld.sock -d mysqli.default_socket=/run/mysqld/mysqld.sock -d date.timezone=America/Sao_Paulo -d display_errors=0 -d log_errors=1 -d error_log=$D/log/php-erros.log"
PHP_CLI_SERVER_WORKERS=6 faketime -f "@$DATA" $PHP -S 127.0.0.1:$PORTA -t "$D/www" >"$D/log/php.log" 2>&1 & echo $! > "$D/php.pid"
python3 "$AQUI/ami.py" "$D/bin/asterisk" >/dev/null 2>&1 &
sleep 2
faketime -f "@$DATA" $PHP -r 'require "config/database.php"; require "includes/functions.php"; foreach (["ensureAddressBook","aiHistoryEnsure","waSchedEnsure"] as $f) if (function_exists($f)) { try { $f(); } catch (Throwable $e) {} }' >/dev/null 2>&1
sqlite3 .ht_whatsapp_config.sqlite "INSERT OR REPLACE INTO settings(key_name,value_val) VALUES('auth_disabled','1');"
for u in 'module=whatsapp&action=contatos' 'module=whatsapp&action=disparos' 'module=configuracoes&action=chat_ia' 'module=configuracoes&action=assistente_whatsapp' 'module=dashboard'; do curl -s -o /dev/null "http://127.0.0.1:$PORTA/index.php?$u"; done
sqlite3 .ht_whatsapp_config.sqlite "CREATE TABLE IF NOT EXISTS wp_dss (uid TEXT, slot INTEGER, label TEXT, number TEXT, PRIMARY KEY(uid,slot));"
python3 "$AQUI/dados.py" painel | sqlite3 .ht_whatsapp_config.sqlite
curl -s "http://127.0.0.1:$PORTA/index.php?module=dashboard" | grep -q 'sidebar-panel' && echo "Demonstracao no ar: http://127.0.0.1:$PORTA/" || { echo "FALHA: o painel nao abriu"; tail -5 "$D/log/php-erros.log"; exit 1; }
