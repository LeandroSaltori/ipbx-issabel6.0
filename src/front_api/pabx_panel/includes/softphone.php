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

/** Arquivo .cmd do cliente: pergunta só o ramal e faz o resto. Não contém senha. $host = endereço da central. */
function softphoneInstallerCmd($host, $ext, $token) {
    $host = preg_replace('/[^a-z0-9.:\-]/', '', strtolower((string)$host));
    $ext = preg_replace('/[^0-9A-Za-z_\-]/', '', (string)$ext);
    $token = preg_replace('/[^0-9a-f]/', '', strtolower((string)$token));
    $ps = <<<'PS'
$ErrorActionPreference = 'Stop'
$Server = '__HOST__'
$Ext = '__EXT__'
$Token = '__TOKEN__'
Add-Type -AssemblyName Microsoft.VisualBasic
Add-Type -AssemblyName System.Windows.Forms
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
if ($Server -match '^\d+\.\d+\.\d+\.\d+') { [Net.ServicePointManager]::ServerCertificateValidationCallback = { $true } }
$Log = Join-Path $env:TEMP 'ipbx-microsip.log'
function Msg($t, $icon = 'Information') { [void][Windows.Forms.MessageBox]::Show($t, 'Instalador MicroSIP', 'OK', $icon) }
function Say($t) { Write-Host $t; Add-Content -Path $Log -Value ((Get-Date -Format 's') + ' ' + $t) }
try {
    Clear-Host
    Write-Host ''
    Write-Host '  INSTALADOR DO SOFTPHONE (MicroSIP)' -ForegroundColor Cyan
    Write-Host ''
    $ext = $Ext
    $wc = New-Object Net.WebClient
    $wc.Headers['User-Agent'] = 'IPbxPrismaInstaller'
    Say "Preparando o ramal $ext..."
    $ini = $wc.DownloadData("https://$Server/front_api/softphone.php?cfg=1&t=$Token")
    if ($ini.Length -lt 4 -or $ini[0] -ne 255 -or $ini[1] -ne 254) {
        $err = 'Não foi possível buscar a configuração do ramal.'
        try { $err = ([Text.Encoding]::UTF8.GetString($ini) | ConvertFrom-Json).error } catch {}
        Say $err; Msg $err 'Warning'; exit
    }
    $v = $wc.DownloadString("https://$Server/front_api/softphone.php?ver=1") | ConvertFrom-Json
    $dir = Join-Path $env:LOCALAPPDATA 'MicroSIP'
    $iniPath = Join-Path $dir 'microsip.ini'
    $writeIni = $true
    if (Test-Path $iniPath) {
        $r = [Windows.Forms.MessageBox]::Show("Este computador já tem o MicroSIP configurado.`n`nSIM = refazer a configuração com o ramal $ext`nNÃO = só atualizar o programa e manter como está", 'Instalador MicroSIP', 'YesNo', 'Question')
        if ($r -ne 'Yes') { $writeIni = $false }
    }
    Say "Baixando o MicroSIP $($v.version) do site oficial (aguarde)..."
    $zip = Join-Path $env:TEMP 'microsip-prisma.zip'
    $tmp = Join-Path $env:TEMP 'microsip-prisma'
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    $wc.DownloadFile($v.zip, $zip)
    Say 'Instalando...'
    Get-Process -Name microsip -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
    Expand-Archive -Path $zip -DestinationPath $tmp -Force
    $exe = Get-ChildItem -Path $tmp -Filter microsip.exe -Recurse | Select-Object -First 1
    if (-not $exe) { throw 'O arquivo baixado não contém o MicroSIP.' }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Copy-Item -Path (Join-Path $exe.DirectoryName '*') -Destination $dir -Recurse -Force
    if ($writeIni) {
        if (Test-Path $iniPath) { Copy-Item $iniPath ($iniPath + '.bak') -Force }
        [IO.File]::WriteAllBytes($iniPath, $ini)
    }
    $target = Join-Path $dir 'microsip.exe'
    $sh = New-Object -ComObject WScript.Shell
    foreach ($folder in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('Programs'))) {
        $lnk = $sh.CreateShortcut((Join-Path $folder 'MicroSIP.lnk'))
        $lnk.TargetPath = $target; $lnk.WorkingDirectory = $dir; $lnk.Save()
    }
    # Registra como programa instalado (Configurações > Aplicativos) e cria o desinstalador
    $unPath = Join-Path $dir 'desinstalar.ps1'
    $unLines = @(
        'Get-Process -Name microsip -ErrorAction SilentlyContinue | Stop-Process -Force',
        '$d = Split-Path -Parent $MyInvocation.MyCommand.Path',
        'foreach ($f in @([Environment]::GetFolderPath(''Desktop''), [Environment]::GetFolderPath(''Startup''), [Environment]::GetFolderPath(''Programs''))) { Remove-Item (Join-Path $f ''MicroSIP.lnk'') -Force -ErrorAction SilentlyContinue }',
        'Remove-Item ''HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\MicroSIP'' -Recurse -Force -ErrorAction SilentlyContinue',
        'Start-Process cmd -WindowStyle Hidden -ArgumentList (''/c ping -n 3 127.0.0.1 >nul & rmdir /s /q "'' + $d + ''"'')'
    )
    Set-Content -Path $unPath -Value $unLines -Encoding UTF8
    $rk = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\MicroSIP'
    New-Item -Path $rk -Force | Out-Null
    Set-ItemProperty -Path $rk -Name 'DisplayName' -Value 'MicroSIP'
    Set-ItemProperty -Path $rk -Name 'DisplayVersion' -Value ([string]$v.version)
    Set-ItemProperty -Path $rk -Name 'Publisher' -Value 'MicroSIP (instalado pela IPbx Prisma)'
    Set-ItemProperty -Path $rk -Name 'InstallLocation' -Value $dir
    Set-ItemProperty -Path $rk -Name 'DisplayIcon' -Value $target
    Set-ItemProperty -Path $rk -Name 'UninstallString' -Value ('powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $unPath + '"')
    Set-ItemProperty -Path $rk -Name 'NoModify' -Value 1 -Type DWord
    Set-ItemProperty -Path $rk -Name 'NoRepair' -Value 1 -Type DWord
    Remove-Item $zip -Force -ErrorAction SilentlyContinue
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Start-Process $target
    Say 'Concluído.'
    Msg "Pronto! O MicroSIP foi instalado e já está aberto com o ramal $ext.`n`nUm atalho foi criado na área de trabalho e ele abre sozinho com o Windows." 'Information'
} catch {
    Say ('ERRO: ' + $_.Exception.Message)
    Msg ("Não foi possível concluir a instalação.`n`n" + $_.Exception.Message + "`n`nTente de novo. Se continuar, avise o suporte e informe esta mensagem.") 'Error'
}
PS;
    $ps = str_replace(['__HOST__', '__EXT__', '__TOKEN__'], [$host, $ext, $token], $ps);
    $head = "@echo off\r\nchcp 65001 >nul\r\ntitle Instalador MicroSIP\r\necho Aguarde, abrindo o instalador...\r\n"
          . "powershell -NoProfile -ExecutionPolicy Bypass -Command \"\$f='%~f0'; \$s=[IO.File]::ReadAllText(\$f,[Text.Encoding]::UTF8); iex \$s.Substring(\$s.IndexOf('#'+'PS#')+4)\"\r\n"
          . "exit /b\r\n#PS#\r\n";
    return $head . str_replace("\r\n", "\n", $ps) . "\r\n";
}
