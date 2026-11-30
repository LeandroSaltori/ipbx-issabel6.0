<?php
// IPbx Prisma - teste SOMENTE LEITURA: mostra se o painel/modulos acessam o banco e o AMI pelas senhas do PROPRIO sistema
// (sem depender de nenhuma senha escrita no codigo). Nunca imprime senhas. Uso: php ipbx-testa-credenciais.php
function rd($f) { return is_readable($f) ? (string)file_get_contents($f) : ''; }
function kv($txt, $k) { return preg_match('/^\s*' . $k . '\s*=\s*[\'"]?([^\'"\r\n]*)/mi', $txt, $m) ? trim($m[1]) : ''; }
function mysqlOk($u, $p) { mysqli_report(MYSQLI_REPORT_OFF); $c = @new mysqli('127.0.0.1', $u, $p, 'asterisk'); $ok = !$c->connect_errno; if ($ok) $c->close(); return $ok; }
function amiOk($u, $p) {
    $s = @fsockopen('127.0.0.1', 5038, $en, $es, 3); if (!$s) return null; stream_set_timeout($s, 3); fgets($s);
    fwrite($s, "Action: Login\r\nUsername: $u\r\nSecret: $p\r\nEvents: off\r\n\r\n"); $r = ''; for ($i = 0; $i < 4; $i++) $r .= (string)fgets($s);
    fwrite($s, "Action: Logoff\r\n\r\n"); fclose($s); return stripos($r, 'Success') !== false;
}
$amp = rd('/etc/amportal.conf'); $iss = rd('/etc/issabel.conf') . rd('/etc/elastix.conf');
$legado = 'ls251289';   // senha antiga que estava escrita no codigo (so para saber se ainda vale; nao e impressa em lugar nenhum)
$res = function ($t, $v) { printf("  %-62s %s\n", $t, $v === null ? 'sem resposta' : ($v ? 'OK' : 'FALHOU')); };
echo "== Acesso pelas senhas do proprio sistema ==\n";
$au = kv($amp, 'AMPDBUSER'); $ap = kv($amp, 'AMPDBPASS'); $res('Banco: usuario da central (amportal.conf)', $au !== '' ? mysqlOk($au, $ap) : false);
$rp = kv($iss, 'mysqlrootpwd'); $res('Banco: root pela senha do sistema (issabel.conf)', $rp !== '' ? mysqlOk('root', $rp) : false);
$mu = kv($amp, 'AMPMGRUSER'); $mp = kv($amp, 'AMPMGRPASS'); $res('AMI: usuario da central (amportal.conf)', $mu !== '' ? amiOk($mu, $mp) : false);
echo "== A senha antiga do codigo ainda vale neste servidor? (se SIM, troque-a) ==\n";
$res('Banco: root com a senha antiga', mysqlOk('root', $legado)); $res('AMI: admin com a senha antiga', amiOk('admin', $legado));
