<?php
/**
 * IPbx Prisma - Instalador do softphone para o CLIENTE (sem login).
 *
 * Cada ramal tem um link próprio e permanente (?t=TOKEN), gerado no painel; "Gerar novo link" cancela o anterior.
 * ?t=TOKEN        -> página com o botão de baixar | ?t=TOKEN&dl=1 -> Instalar-MicroSIP.cmd (sem senha)
 * ?t=TOKEN&cfg=1  -> MicroSIP.ini do ramal (UTF-16) | ?ver=1 -> última versão do MicroSIP (público)
 */
require_once __DIR__ . '/config/database.php';
require_once __DIR__ . '/includes/functions.php';
require_once __DIR__ . '/includes/softphone.php';

header('X-Robots-Tag: noindex');
$host = preg_replace('/[^a-z0-9.:\-]/', '', strtolower((string)($_SERVER['HTTP_HOST'] ?? '')));
$hostOnly = explode(':', $host)[0];

/** Limite de tentativas por IP (10 minutos) para dificultar adivinhar ramais. */
function spRateOk($max) {
    $ip = preg_replace('/[^0-9a-f:.]/i', '', (string)($_SERVER['REMOTE_ADDR'] ?? 'x'));
    $f = rtrim(sys_get_temp_dir(), '/\\') . '/ipbx_sp_' . md5($ip) . '.json';
    $d = @json_decode((string)@file_get_contents($f), true);
    $now = time();
    $hits = array_values(array_filter(is_array($d) ? $d : [], function ($t) use ($now) { return $t > $now - 600; }));
    if (count($hits) >= $max) return false;
    $hits[] = $now; @file_put_contents($f, json_encode($hits));
    return true;
}
function spJson($arr) { header('Content-Type: application/json; charset=utf-8'); header('Cache-Control: no-store'); echo json_encode($arr, JSON_UNESCAPED_UNICODE); exit; }

if (isset($_GET['ver'])) {
    $v = softphoneLatestMicrosip();
    spJson(['version' => $v['version'], 'zip' => $v['zip']]);
}

$tok = (string)($_GET['t'] ?? '');
$linkExt = $tok !== '' ? softphoneExtByToken($tok) : '';
$srv = softphoneServer($host);
$srvHost = explode(':', $srv)[0];

if (isset($_GET['cfg'])) {
    if (!spRateOk(30)) spJson(['error' => 'Muitas tentativas. Aguarde alguns minutos e tente de novo.']);
    $cred = $linkExt !== '' ? softphoneExtRow($linkExt) : null;
    if (!$cred || $cred['secret'] === '') {
        if (function_exists('pabx_log')) pabx_log('security', 'WARNING', 'Instalador do softphone: link inválido ou ramal sem senha', ['ramal' => $linkExt, 'ip' => $_SERVER['REMOTE_ADDR'] ?? '']);
        spJson(['error' => 'Este link não é mais válido. Peça um link novo ao suporte.']);
    }
    if (function_exists('pabx_log')) pabx_log('security', 'INFO', "Instalador do softphone: configuração do ramal $linkExt entregue", ['ramal' => $linkExt, 'ip' => $_SERVER['REMOTE_ADDR'] ?? '']);
    header('Content-Type: application/octet-stream');
    header('Cache-Control: no-store');
    echo softphoneIniBytes(softphoneBuildIni($srvHost, $linkExt, $cred['name'], $cred['secret'], softphoneSipPort($linkExt)));
    exit;
}

if (isset($_GET['dl'])) {
    if ($linkExt === '') { http_response_code(404); echo 'Link inválido. Peça um link novo ao suporte.'; exit; }
    header('Content-Type: application/octet-stream');
    header('Content-Disposition: attachment; filename="Instalar-MicroSIP.cmd"');
    header('Cache-Control: no-store');
    echo softphoneInstallerCmd($srv, $linkExt, $tok);
    exit;
}

$open = $linkExt !== '';
header('Content-Type: text/html; charset=utf-8');
?><!DOCTYPE html>
<html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Instalar o telefone no computador</title>
<style>body{margin:0;font-family:Segoe UI,Arial,sans-serif;background:#0f172a;color:#e2e8f0;display:flex;justify-content:center;padding:24px}
.c{max-width:560px;width:100%;background:#111c33;border:1px solid #1e293b;border-radius:16px;padding:28px}
h1{font-size:22px;margin:0 0 6px}p{color:#94a3b8;line-height:1.5}ol{padding-left:20px;line-height:1.8}
a.b{display:block;text-align:center;background:#4f46e5;color:#fff;text-decoration:none;font-weight:700;font-size:18px;padding:16px;border-radius:12px;margin:18px 0}
.w{background:#3b2a0a;border:1px solid #92400e;color:#fcd34d;border-radius:12px;padding:14px;font-size:14px}.s{font-size:13px;color:#94a3b8}</style></head>
<body><div class="c">
<h1>Instalar o telefone no computador</h1>
<p>Em poucos cliques o softphone (MicroSIP) fica instalado e pronto para ligar.</p>
<?php if ($open): ?>
<a class="b" href="?t=<?php echo htmlspecialchars($tok); ?>&dl=1">Baixar o instalador do ramal <?php echo htmlspecialchars($linkExt); ?></a>
<ol><li>Abra o arquivo <b>Instalar-MicroSIP</b> que foi baixado (dois cliques).</li>
<li>Aguarde alguns segundos. Quando aparecer "Pronto!", é só usar o MicroSIP.</li></ol>
<p class="s">Se o Windows mostrar um aviso azul ("O Windows protegeu o computador"), clique em <b>Mais informações</b> e depois em <b>Executar assim mesmo</b>. O navegador também pode pedir para manter o arquivo: escolha <b>Manter</b>.</p>
<?php else: ?>
<div class="w"><b>Este link não é válido.</b><br>Peça um link novo ao suporte.</div>
<?php endif; ?>
</div></body></html>
