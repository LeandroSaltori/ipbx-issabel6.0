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

/** Nome e senha do ramal (para o ini). null se não achar. */
function softphoneExtRow($ext) {
    global $db;
    $c = softphoneExtSecret($ext);
    $nm = '';
    try { $q = $db->prepare("SELECT agent_name FROM extensions_config WHERE extension = :e"); $q->execute([':e' => $ext]); $nm = (string)$q->fetchColumn(); } catch (Exception $e) {}
    return ['secret' => $c['secret'], 'name' => $nm];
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
function softphoneBuildIni($host, $ext, $name, $secret, $port = '') {
    $cl = function ($s) { return trim(str_replace(["\r", "\n"], ' ', (string)$s)); };
    $host = $cl($host); $ext = $cl($ext); $secret = $cl($secret);
    $label = $cl($name) !== '' ? $cl($name) : $ext;
    $L = [];
    $L[] = '[Account1]';
    foreach ([
        'label' => $label, 'server' => $host . (preg_replace('/\D/', '', (string)$port) !== '' ? ':' . preg_replace('/\D/', '', (string)$port) : ''), 'proxy' => '', 'domain' => $host, 'username' => $ext, 'password' => $secret,
        'authID' => $ext, 'displayName' => $label, 'dialingPrefix' => '', 'dialPlan' => '', 'hideCID' => '', 'voicemailNumber' => '',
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

/** Endereço da central que o softphone usa (configurável na tela; padrão: o endereço pelo qual o painel foi aberto). */
function softphoneServer($fallback = '') {
    $clean = function ($x) { return explode(':', preg_replace('/[^a-z0-9.:\-]/', '', strtolower(trim((string)$x))))[0]; };
    $v = $clean(getSetting('softphone_server'));
    return $v !== '' ? $v : $clean($fallback);
}

/**
 * Porta SIP (UDP) que o ramal usa para registrar, lida da própria central: transporte do ramal (pjsip show endpoint) casado
 * com pjsip show transports; sem isso, o primeiro transporte UDP; depois chan_sip, arquivos de configuração e banco.
 * '' = não achou (o softphone usa o padrão 5060). Valor salvo em softphone_port (uso avançado) tem prioridade.
 */
function softphoneSipPort($ext = '') {
    $sv = preg_replace('/\D/', '', (string)getSetting('softphone_port'));
    if ($sv !== '') return $sv;
    $ext = preg_replace('/[^0-9A-Za-z_\-]/', '', (string)$ext);
    try {
        $tr = (string)asteriskCliOutput('pjsip show transports');
        $map = []; $first = '';
        foreach (preg_split('/\r\n|\n/', $tr) as $ln) {
            if (preg_match('/^\s*Transport:\s+(\S+)\s+udp\s+\d+\s+\d+\s+\S*:(\d{2,5})\s*$/i', $ln, $m)) { $map[$m[1]] = $m[2]; if ($first === '') $first = $m[2]; }
        }
        if ($ext !== '' && $map) {
            $ep = (string)asteriskCliOutput('pjsip show endpoint ' . $ext);
            if (preg_match('/^\s*transport\s*:\s*(\S+)/mi', $ep, $m) && isset($map[$m[1]])) return $map[$m[1]];
        }
        if ($first !== '') return $first;
        $ss = (string)asteriskCliOutput('sip show settings');
        if (preg_match('/UDP Bindaddress:\s*\S*:(\d{2,5})/i', $ss, $m)) return $m[1];
    } catch (Throwable $e) {}
    foreach (['pjsip.transports_additional.conf', 'pjsip.transports.conf', 'pjsip.transports_custom.conf'] as $f) {
        $txt = @file_get_contents('/etc/asterisk/' . $f);
        if (!$txt) continue;
        foreach (preg_split('/^\s*\[/m', $txt) as $blk) {
            if (preg_match('/^\s*protocol\s*=\s*udp/mi', $blk) && preg_match('/^\s*bind\s*=\s*[^\s:]*:(\d{2,5})/mi', $blk, $m)) return $m[1];
        }
    }
    try {
        $ast = getAsteriskDBConnection();
        if ($ast) { $st = $ast->query("SELECT data FROM sip_general WHERE keyword='bindport' LIMIT 1"); $v = $st ? preg_replace('/\D/', '', (string)$st->fetchColumn()) : ''; if ($v !== '') return $v; }
    } catch (Throwable $e) {}
    return '';
}

/** Link individual do ramal (sem prazo; "gerar novo" cancela o anterior). Retorna o token. */
function softphoneToken($ext, $regen = false) {
    global $db;
    $ext = preg_replace('/[^0-9A-Za-z_\-]/', '', (string)$ext);
    if ($ext === '') return '';
    $db->exec("CREATE TABLE IF NOT EXISTS softphone_links (ext TEXT PRIMARY KEY, token TEXT NOT NULL, created_at TEXT)");
    $st = $db->prepare("SELECT token FROM softphone_links WHERE ext = :e"); $st->execute([':e' => $ext]);
    $t = (string)$st->fetchColumn();
    if ($t === '' || $regen) {
        $t = bin2hex(random_bytes(16));
        $db->prepare("INSERT OR REPLACE INTO softphone_links (ext, token, created_at) VALUES (:e, :t, datetime('now','localtime'))")->execute([':e' => $ext, ':t' => $t]);
    }
    return $t;
}

/** Ramal dono do token ('' se o link não existe ou foi trocado). */
function softphoneExtByToken($token) {
    global $db;
    $token = preg_replace('/[^0-9a-f]/', '', strtolower((string)$token));
    if (strlen($token) !== 32) return '';
    try {
        $st = $db->prepare("SELECT ext FROM softphone_links WHERE token = :t"); $st->execute([':t' => $token]);
        return (string)$st->fetchColumn();
    } catch (Exception $e) { return ''; }
}

/**
 * Registro do MicroSIP deste ramal na central.
 * 'mark' = validade (relógio da central) do registro mais novo feito por um MicroSIP: o instalador guarda o valor antes de abrir o
 * programa e só aceita um maior, para não confundir com um registro antigo nem com o telefone de mesa. 'outros' = outros aparelhos.
 */
function softphoneRegState($ext) {
    $r = ['mark' => 0, 'outros' => 0, 'total' => 0];
    $ext = preg_replace('/[^0-9A-Za-z_\-]/', '', (string)$ext);
    if ($ext === '') return $r;
    foreach (preg_split('/\r?\n/', (string)asteriskCliOutput('database show registrar/contact')) as $ln) {
        if (!preg_match('~^/registrar/contact/([^;\s]+);\S*\s*:\s*(\{.*\})\s*$~', $ln, $m)) continue;
        $j = json_decode($m[2], true);
        if (!is_array($j) || (string)($j['endpoint'] ?? $m[1]) !== $ext) continue;
        $exp = (int)($j['expiration_time'] ?? 0);
        if ($exp > 0 && $exp < time()) continue; // vencido
        $r['total']++;
        if (stripos((string)($j['user_agent'] ?? ''), 'MicroSIP') !== false) $r['mark'] = max($r['mark'], $exp); else $r['outros']++;
    }
    if ($r['total'] === 0) { // ramal no canal SIP antigo
        $p = (string)asteriskCliOutput('sip show peer ' . $ext);
        if (preg_match('/^\s*Expire\s*:\s*(\d+)/mi', $p, $e) && (int)$e[1] > 0 && preg_match('/^\s*Useragent\s*:\s*(\S.*)$/mi', $p, $u)) {
            $r['total'] = 1;
            if (stripos($u[1], 'MicroSIP') !== false) $r['mark'] = time() + (int)$e[1]; else $r['outros'] = 1;
        }
    }
    return $r;
}

/** Por que o softphone recém-instalado não conectou, em linguagem de cliente (só afirma o que a central mostrou). */
function softphoneRegMotivo($ext, $ip, array $st) {
    $ext = preg_replace('/[^0-9A-Za-z_\-]/', '', (string)$ext);
    if ($st['outros'] > 0) {
        $aor = (string)asteriskCliOutput('pjsip show aor ' . $ext);
        $max = preg_match('/^\s*max_contacts\s*:\s*(\d+)/mi', $aor, $m) ? (int)$m[1] : 0;
        $troca = (bool)preg_match('/^\s*remove_existing\s*:\s*(true|yes)/mi', $aor);
        if ($max > 0 && $st['total'] >= $max && !$troca) return "O ramal $ext já está em uso em outro aparelho e a central só aceita $max por vez. Desligue o outro aparelho ou peça ao suporte para liberar mais um.";
    }
    try {
        $sec = securityOverview();
        foreach ($sec['banidos_ativos'] as $b) if ($b['ip'] === $ip) return 'O endereço de internet deste local está bloqueado na segurança da central por tentativas erradas. Peça ao suporte para desbloquear.';
        foreach ($sec['tentativas'] as $t) {
            $q = strtotime((string)$t['quando']);
            if ($t['conta'] === $ext && $t['ip'] === $ip && $q && abs(time() - $q) <= 180 && in_array($t['evento'], ['InvalidPassword', 'ChallengeResponseFailed'], true)) return "A central recusou a senha do ramal $ext. Abra o link de instalação e instale de novo; se repetir, avise o suporte.";
        }
    } catch (Throwable $e) {}
    return "O programa foi instalado, mas a central ainda não recebeu a conexão do ramal $ext. Confira a internet e, se o Windows perguntar sobre o firewall, clique em Permitir. Se continuar, avise o suporte.";
}

/** Arquivo .cmd do cliente: instala, configura e confere o ramal. Não contém senha. O texto do instalador fica em softphone_instalador.ps1. */
function softphoneInstallerCmd($host, $ext, $token) {
    $host = preg_replace('/[^a-z0-9.:\-]/', '', strtolower((string)$host));
    $ext = preg_replace('/[^0-9A-Za-z_\-]/', '', (string)$ext);
    $token = preg_replace('/[^0-9a-f]/', '', strtolower((string)$token));
    $ps = str_replace(['__HOST__', '__EXT__', '__TOKEN__'], [$host, $ext, $token], (string)file_get_contents(__DIR__ . '/softphone_instalador.ps1'));
    // O caminho do arquivo vai por variável de ambiente (pasta com apóstrofo no nome não quebra); a janela preta fica escondida.
    $head = "@echo off\r\nchcp 65001 >nul\r\ntitle Prisma Softphone\r\necho Aguarde, abrindo o instalador...\r\nset \"IPBX_F=%~f0\"\r\n"
          . "powershell -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -Command \"\$s=[IO.File]::ReadAllText(\$env:IPBX_F,[Text.Encoding]::UTF8); iex \$s.Substring(\$s.IndexOf('#'+'PS#')+4)\"\r\n"
          . "exit /b\r\n#PS#\r\n";
    return $head . str_replace("\r\n", "\n", $ps) . "\r\n";
}
