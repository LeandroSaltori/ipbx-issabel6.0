<?php
/**
 * Instalar softphone (MicroSIP): dados do ramal, última versão e modelo do MicroSIP.ini.
 * A senha do ramal é lida direto da central (mesmas tabelas sip/pjsip do webphone) e só sai para quem tem manage_settings.
 */

/** Dados do ramal na central: ['secret' => ..., 'diag' => [...]] */
function softphoneExtSecret($ext) {
    $ext = preg_replace('/[^0-9A-Za-z_\-]/', '', (string)$ext);
    $out = ['secret' => '', 'diag' => []];
    if ($ext === '') { $out['diag'][] = 'ramal vazio'; return $out; }
    try {
        $ast = getAsteriskDBConnection();
        if (!$ast) { $out['diag'][] = 'sem conexão com o banco da central'; return $out; }
        foreach (['sip', 'pjsip'] as $tbl) {
            $col = astOptionsValueCol($ast, $tbl);
            if ($col === '') { $out['diag'][] = "tabela $tbl ausente"; continue; }
            try {
                $st = $ast->prepare("SELECT `$col` AS v FROM `$tbl` WHERE id = :id AND keyword = 'secret' LIMIT 1");
                $st->execute([':id' => $ext]);
                $v = $st->fetchColumn();
                if ($v !== false && (string)$v !== '') { $out['secret'] = (string)$v; return $out; }
                $out['diag'][] = "$tbl: sem senha para o ramal";
            } catch (Exception $e) { $out['diag'][] = "$tbl: erro de consulta"; }
        }
    } catch (Exception $e) { $out['diag'][] = 'erro ao consultar a central'; }
    return $out;
}

/** Última versão do MicroSIP (consulta microsip.org no máximo 1x por dia; se falhar, usa a última conhecida). */
function softphoneLatestMicrosip() {
    $fallback = '3.23.11';
    $cache = rtrim(sys_get_temp_dir(), '/\\') . '/ipbx_microsip_ver.json';
    $c = @json_decode((string)@file_get_contents($cache), true);
    if (is_array($c) && !empty($c['v']) && (time() - (int)($c['t'] ?? 0)) < 86400) return softphoneVerInfo($c['v'], true);
    $ver = '';
    $html = '';
    $ctx = stream_context_create(['http' => ['timeout' => 6, 'header' => "User-Agent: IPbxPrisma\r\n"], 'ssl' => ['verify_peer' => true]]);
    $html = (string)@file_get_contents('https://www.microsip.org/downloads', false, $ctx);
    if ($html !== '' && preg_match_all('#/download/MicroSIP-(\d+\.\d+(?:\.\d+)?)\.(?:exe|zip)#i', $html, $m)) {
        usort($m[1], 'version_compare');
        $ver = end($m[1]);
    }
    if ($ver !== '') {
        @file_put_contents($cache, json_encode(['v' => $ver, 't' => time()]));
        return softphoneVerInfo($ver, true);
    }
    if (is_array($c) && !empty($c['v'])) return softphoneVerInfo($c['v'], false);
    return softphoneVerInfo($fallback, false);
}

function softphoneVerInfo($v, $live) {
    return [
        'version' => $v, 'live' => $live,
        'exe' => "https://www.microsip.org/download/MicroSIP-$v.exe",
        'zip' => "https://www.microsip.org/download/MicroSIP-$v.zip",
        'page' => 'https://www.microsip.org/downloads',
    ];
}

/** Texto do MicroSIP.ini (modelo padrão Prisma) para um ramal. Valores sem quebra de linha. */
function softphoneBuildIni($host, $ext, $name, $secret) {
    $cl = function ($s) { return trim(str_replace(["\r", "\n"], ' ', (string)$s)); };
    $host = $cl($host); $ext = $cl($ext); $secret = $cl($secret);
    $label = $cl($name) !== '' ? $cl($name) : $ext;
    $L = [];
    $L[] = '[Account1]';
    foreach ([
        'label' => $label, 'server' => $host, 'proxy' => '', 'domain' => $host, 'username' => $ext, 'password' => $secret,
        'authID' => '', 'displayName' => $label, 'dialingPrefix' => '', 'dialPlan' => '', 'hideCID' => '', 'voicemailNumber' => '',
        'transport' => 'udp', 'publicAddr' => '', 'SRTP' => '', 'registerRefresh' => '300', 'keepAlive' => '15',
        'publish' => '0', 'ICE' => '0', 'allowRewrite' => '0', 'disableSessionTimer' => '0',
    ] as $k => $v) $L[] = "$k=$v";
    $L[] = '[Settings]';
    foreach ([
        'accountId' => '1', 'singleMode' => '1', 'audioRingDevice' => '""', 'audioOutputDevice' => '""', 'audioInputDevice' => '""',
        'audioCodecs' => 'PCMA/8000/1 PCMU/8000/1 G729/8000/1', 'EC' => '1', 'rport' => '1',
        'featureCodeCP' => '*8', 'featureCodeBT' => '##', 'featureCodeAT' => '*2',
        'enableFeatureCodeCP' => '1', 'enableFeatureCodeBT' => '1', 'enableFeatureCodeAT' => '1',
        'denyIncoming' => '', 'usersDirectory' => "https://$host/agenda.php", 'updatesInterval' => 'never',
        'DND' => '0', 'headsetSupport' => '1', 'enableShortcuts' => '1', 'shortcutsBottom' => '1', 'crashReport' => '1',
    ] as $k => $v) $L[] = "$k=$v";
    $L[] = '[Shortcuts]';
    $sc = [
        ['*2 - Transfer Ligação', '*2', 'dtmf', 0], ['*1 - Retorna Chamada', '*1', 'dtmf', 0], ['*8 - Captura Chamada', '*8', 'call', 0],
        ['Estaciona Chamada', '##700#', 'dtmf', 0],
        ['Espera - 701', '701', 'call', 1], ['Espera - 702', '702', 'call', 1], ['Espera - 703', '703', 'call', 1], ['Espera - 704', '704', 'call', 1],
    ];
    foreach ($sc as $i => $s) $L[] = "$i={$s[0]};{$s[1]};{$s[2]};;{$s[3]};{$s[0]}";
    return implode("\r\n", $L) . "\r\n";
}

/** MicroSIP.ini é UTF-16 LE com BOM. */
function softphoneIniBytes($text) { return "\xFF\xFE" . mb_convert_encoding($text, 'UTF-16LE', 'UTF-8'); }
