$ErrorActionPreference = 'Stop'
$Server = '__HOST__'
$Ext = '__EXT__'
$Token = '__TOKEN__'
$Base = "https://$Server/front_api"
$DirApps = $env:LOCALAPPDATA
$DirRoam = $env:APPDATA
$Reg = 'HKCU:\Software'
function Pasta($n) { [Environment]::GetFolderPath($n) }
function FecharMicrosip { Get-Process -Name microsip -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Seconds 1 }
function AbrirMicrosip($exe) { Start-Process $exe }
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Log = Join-Path $env:TEMP 'ipbx-microsip.log'
if ($Server -match '^\d+\.\d+\.\d+\.\d+$') {
    # central acessada pelo IP: aceita o certificado dela (e so dela)
    Add-Type -TypeDefinition @"
using System.Net; using System.Net.Security; using System.Security.Cryptography.X509Certificates;
public static class SpTls { static string h;
 static bool Ok(object s, X509Certificate c, X509Chain k, SslPolicyErrors e) { if (e == SslPolicyErrors.None) return true; HttpWebRequest r = s as HttpWebRequest; return r != null && r.RequestUri.Host == h; }
 public static void On(string host) { h = host; ServicePointManager.ServerCertificateValidationCallback = Ok; } }
"@
    [SpTls]::On($Server)
}
$script:Pronto = $false
$form = New-Object Windows.Forms.Form
$form.Text = 'Prisma Softphone'; $form.ClientSize = New-Object Drawing.Size(560, 480)
$form.StartPosition = 'CenterScreen'; $form.FormBorderStyle = 'FixedSingle'; $form.MaximizeBox = $false
$form.BackColor = [Drawing.Color]::FromArgb(15, 23, 42); $form.ForeColor = [Drawing.Color]::White; $form.Font = New-Object Drawing.Font('Segoe UI', 10)
$foto = New-Object Windows.Forms.PictureBox; $foto.SetBounds(0, 0, 560, 313); $foto.SizeMode = 'Zoom'; $form.Controls.Add($foto)
$tit = New-Object Windows.Forms.Label; $tit.SetBounds(24, 325, 512, 28); $tit.Font = New-Object Drawing.Font('Segoe UI', 13, [Drawing.FontStyle]::Bold); $tit.Text = "Instalando o telefone do ramal $Ext"; $form.Controls.Add($tit)
$lbl = New-Object Windows.Forms.Label; $lbl.SetBounds(24, 355, 512, 62); $lbl.ForeColor = [Drawing.Color]::FromArgb(203, 213, 225); $form.Controls.Add($lbl)
$bar = New-Object Windows.Forms.ProgressBar; $bar.SetBounds(24, 436, 380, 14); $form.Controls.Add($bar)
$btn = New-Object Windows.Forms.Button; $btn.SetBounds(420, 424, 116, 36); $btn.Text = 'Aguarde...'; $btn.Enabled = $false; $btn.FlatStyle = 'Flat'; $btn.BackColor = [Drawing.Color]::FromArgb(14, 116, 144); $form.Controls.Add($btn)
$btn.Add_Click({ $form.Close() })
$form.Add_FormClosing({ if (-not $script:Pronto) { $_.Cancel = $true } })
function Tela { [Windows.Forms.Application]::DoEvents() }
function Say($t, $pct = -1) { Add-Content -Path $Log -Value ((Get-Date -Format 's') + ' ' + $t); $lbl.Text = $t; if ($pct -ge 0) { $bar.Value = $pct }; Tela }
function Fim($titulo, $texto, $cor) { $script:Pronto = $true; $tit.Text = $titulo; $tit.ForeColor = $cor; $bar.Value = 100; $btn.Text = 'Concluir'; $btn.Enabled = $true; Say $texto; while ($form.Visible) { Tela; Start-Sleep -Milliseconds 40 } }
function Espera($tarefa, $seg) {
    $limite = (Get-Date).AddSeconds($seg)
    while (-not $tarefa.IsCompleted) { if ((Get-Date) -gt $limite) { throw 'A internet não respondeu a tempo.' }; Tela; Start-Sleep -Milliseconds 40 }
    if ($tarefa.IsFaulted) { throw $tarefa.Exception.GetBaseException() }
}
function Web { $w = New-Object Net.WebClient; $w.Headers['User-Agent'] = 'IPbxPrismaInstaller'; $w }
function Pega($u) { $t = (Web).DownloadDataTaskAsync($u); Espera $t 45; , $t.Result }
function PegaJson($u) { [Text.Encoding]::UTF8.GetString((Pega $u)) | ConvertFrom-Json }
function Baixa($u, $destino) { $t = (Web).DownloadFileTaskAsync($u, $destino); Espera $t 600 }
function Chave($caminho, $valores) { New-Item -Path $caminho -Force | Out-Null; foreach ($k in $valores.Keys) { Set-ItemProperty -LiteralPath $caminho -Name $k -Value $valores[$k] } }
$verde = [Drawing.Color]::FromArgb(74, 222, 128); $amarelo = [Drawing.Color]::FromArgb(251, 191, 36); $vermelho = [Drawing.Color]::FromArgb(248, 113, 113)
try {
    $form.Show(); $form.Activate(); Say 'Conectando com a central...' 5
    $tmp = Join-Path $env:TEMP 'microsip-prisma'
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    # aparencia: se nao baixar, a instalacao segue sem imagem
    $ico = Join-Path $tmp 'prisma.ico'
    try { $foto.Image = [Drawing.Image]::FromStream((New-Object IO.MemoryStream(, (Pega "$Base/img/softphone/hero.jpg")))) } catch { Add-Content $Log 'sem imagem' }
    try { Baixa "$Base/img/softphone/prisma.ico" $ico; $form.Icon = New-Object Drawing.Icon($ico) } catch { Add-Content $Log 'sem icone' }
    $ini = Pega "$Base/softphone.php?cfg=1&t=$Token"
    if ($ini.Length -lt 4 -or $ini[0] -ne 255 -or $ini[1] -ne 254) {
        $err = 'Não foi possível buscar a configuração do ramal.'
        try { $err = ([Text.Encoding]::UTF8.GetString($ini) | ConvertFrom-Json).error } catch {}
        Fim 'Não foi possível instalar' $err $amarelo; return
    }
    $v = PegaJson "$Base/softphone.php?ver=1"
    $dir = Join-Path $DirApps 'MicroSIP'
    # a configuracao pode estar junto do programa ou na pasta do usuario (instalador oficial): cuida das duas
    $iniLocal = Join-Path $dir 'microsip.ini'
    $iniRoam = Join-Path (Join-Path $DirRoam 'MicroSIP') 'microsip.ini'
    $existentes = @(@($iniLocal, $iniRoam) | Where-Object { Test-Path $_ })
    $writeIni = $true
    if ($existentes.Count) {
        $r = [Windows.Forms.MessageBox]::Show($form, "Este computador já tem o MicroSIP configurado.`n`nSIM = configurar com o ramal $Ext (a configuração atual, com as contas, é guardada em uma cópia)`nNÃO = só atualizar o programa e manter como está", 'Prisma Softphone', 'YesNo', 'Question')
        if ($r -ne 'Yes') { $writeIni = $false }
    }
    Say "Baixando o MicroSIP $($v.version) do site oficial..." 25
    $zip = Join-Path $tmp 'microsip.zip'; $pac = Join-Path $tmp 'pacote'
    Baixa $v.zip $zip
    Say 'Instalando...' 55
    Expand-Archive -Path $zip -DestinationPath $pac -Force
    $exe = Get-ChildItem -Path $pac -Filter microsip.exe -Recurse | Select-Object -First 1
    if (-not $exe) { throw 'O arquivo baixado não contém o MicroSIP.' }
    FecharMicrosip
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Get-ChildItem -LiteralPath $exe.DirectoryName -Force | Where-Object { $_.Name -ne 'microsip.ini' } | Copy-Item -Destination $dir -Recurse -Force
    if ($writeIni) {
        $selo = Get-Date -Format 'yyyyMMdd-HHmmss'
        foreach ($f in $existentes) { Copy-Item -LiteralPath $f -Destination "$f.copia-$selo" -Force }
        [IO.File]::WriteAllBytes($iniLocal, $ini)
        if ($existentes -contains $iniRoam) { [IO.File]::WriteAllBytes($iniRoam, $ini) }
    }
    $target = Join-Path $dir 'microsip.exe'
    # portugues e marca
    $lang = Join-Path $dir 'langpack_portuguesebr.txt'
    try {
        if (-not (Test-Path $lang)) { Baixa "$Base/img/softphone/langpack_portuguesebr.txt" $lang }
        $tx = [IO.File]::ReadAllText($lang)
        [IO.File]::WriteAllText($lang, ($tx -replace '(\[Visit Website\]\r?\n)[^\r\n]*', '${1}Prisma Telecom - Suporte'), (New-Object Text.UTF8Encoding($true)))
        Set-Content -LiteralPath (Join-Path $dir 'MicroSIP.url') -Value "[InternetShortcut]`r`nURL=https://www.prismatelecom.com/" -Encoding ASCII
    } catch { Add-Content $Log ('idioma: ' + $_.Exception.Message) }
    $icoFim = $target
    if (Test-Path $ico) { $icoFim = Join-Path $dir 'prisma-softphone.ico'; Copy-Item $ico $icoFim -Force }
    Say 'Criando os atalhos...' 65
    $sh = New-Object -ComObject WScript.Shell
    foreach ($n in 'Desktop', 'Startup', 'Programs') {
        $p = Pasta $n; $velho = Join-Path $p 'MicroSIP.lnk'
        if ((Test-Path $velho) -and ($sh.CreateShortcut($velho).TargetPath -eq $target)) { Remove-Item $velho -Force }
        $lnk = $sh.CreateShortcut((Join-Path $p 'Prisma Softphone.lnk'))
        $lnk.TargetPath = $target; $lnk.WorkingDirectory = $dir; $lnk.IconLocation = "$icoFim,0"; $lnk.Description = 'Prisma Softphone'
        if ($n -eq 'Startup') { $lnk.Arguments = '/minimized' }
        $lnk.Save()
    }
    # clicar em um telefone no navegador (tel:, sip:, callto:) abre o softphone; nao toma o lugar de outro programa ja escolhido
    try {
        $cmdUrl = "`"$target`" `"%1`""
        Chave "$Reg\Classes\MicroSIP.dial" @{ '(default)' = 'Prisma Softphone'; 'URL Protocol' = '' }
        Chave "$Reg\Classes\MicroSIP.dial\DefaultIcon" @{ '(default)' = "$icoFim,0" }
        Chave "$Reg\Classes\MicroSIP.dial\shell\open\command" @{ '(default)' = $cmdUrl }
        if (-not (Test-Path "$Reg\MicroSIP")) { New-Item -Path "$Reg\MicroSIP" -Force | Out-Null }
        Chave "$Reg\MicroSIP\Capabilities" @{ 'ApplicationName' = 'Prisma Softphone'; 'ApplicationDescription' = 'Softphone' }
        Chave "$Reg\MicroSIP\Capabilities\UrlAssociations" @{ 'tel' = 'MicroSIP.dial'; 'sip' = 'MicroSIP.dial'; 'callto' = 'MicroSIP.dial' }
        if (-not (Test-Path "$Reg\RegisteredApplications")) { New-Item -Path "$Reg\RegisteredApplications" -Force | Out-Null }
        Set-ItemProperty -Path "$Reg\RegisteredApplications" -Name 'MicroSIP' -Value 'Software\MicroSIP\Capabilities'
        foreach ($p in 'tel', 'sip', 'callto') {
            $k = "$Reg\Classes\$p\shell\open\command"; $de = ''
            if (Test-Path $k) { $de = [string](Get-Item $k).GetValue('') }
            if ($de -ne '' -and $de -notmatch 'microsip') { continue }
            Chave "$Reg\Classes\$p" @{ '(default)' = "URL:$p"; 'URL Protocol' = '' }
            Chave $k @{ '(default)' = $cmdUrl }
        }
    } catch { Add-Content $Log ('clique para ligar: ' + $_.Exception.Message) }
    # Registra como programa instalado (Configuracoes > Aplicativos) e cria o desinstalador
    $unPath = Join-Path $dir 'desinstalar.ps1'
    Set-Content -Path $unPath -Encoding UTF8 -Value @'
Get-Process -Name microsip -ErrorAction SilentlyContinue | Stop-Process -Force
$d = Split-Path -Parent $MyInvocation.MyCommand.Path
$s = 'HKCU:\Software'
foreach ($n in 'Desktop', 'Startup', 'Programs') { Remove-Item (Join-Path ([Environment]::GetFolderPath($n)) 'Prisma Softphone.lnk') -Force -ErrorAction SilentlyContinue }
foreach ($p in 'tel', 'sip', 'callto') {
    $k = "$s\Classes\$p\shell\open\command"
    if ((Test-Path $k) -and ([string](Get-Item $k).GetValue('')).Contains($d)) { Remove-Item "$s\Classes\$p" -Recurse -Force -ErrorAction SilentlyContinue }
}
Remove-Item "$s\Classes\MicroSIP.dial", "$s\MicroSIP\Capabilities", "$s\Microsoft\Windows\CurrentVersion\Uninstall\MicroSIP" -Recurse -Force -ErrorAction SilentlyContinue
Remove-ItemProperty "$s\RegisteredApplications" -Name 'MicroSIP' -ErrorAction SilentlyContinue
Start-Process cmd -WindowStyle Hidden -ArgumentList ('/c ping -n 3 127.0.0.1 >nul & rmdir /s /q "' + $d + '"')
'@
    $rk = "$Reg\Microsoft\Windows\CurrentVersion\Uninstall\MicroSIP"
    Chave $rk @{
        'DisplayName' = 'Prisma Softphone (MicroSIP)'; 'DisplayVersion' = [string]$v.version; 'Publisher' = 'MicroSIP (instalado pela IPbx Prisma)'
        'InstallLocation' = $dir; 'DisplayIcon' = $icoFim
        'UninstallString' = ('powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $unPath + '"')
    }
    Set-ItemProperty -Path $rk -Name 'NoModify' -Value 1 -Type DWord
    Set-ItemProperty -Path $rk -Name 'NoRepair' -Value 1 -Type DWord
    $marca = 0
    try { $marca = [long](PegaJson "$Base/softphone.php?st=1&t=$Token").mark } catch {}
    AbrirMicrosip $target
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    $dicas = 'O atalho Prisma Softphone está na área de trabalho e o programa abre sozinho com o Windows.'
    if (-not $writeIni) { Fim 'Programa atualizado' "Suas contas foram mantidas como estavam. $dicas" $verde; return }
    Say "Conferindo se o ramal $Ext conectou na central..." 80
    $ok = $false; $motivo = ''
    for ($i = 0; $i -lt 15 -and -not $ok; $i++) {
        $ate = (Get-Date).AddSeconds(2); while ((Get-Date) -lt $ate) { Tela; Start-Sleep -Milliseconds 40 }
        $bar.Value = 80 + $i
        try { $s = PegaJson "$Base/softphone.php?st=1&t=$Token&a=$marca$(if ($i -eq 14) { '&fim=1' })"; $ok = [bool]$s.ok; $motivo = [string]$s.motivo } catch { Add-Content $Log ('conferencia: ' + $_.Exception.Message) }
    }
    if ($ok) { Fim "Ramal $Ext conectado!" "Já pode ligar e receber chamadas. $dicas" $verde }
    else {
        if (-not $motivo) { $motivo = 'O programa foi instalado, mas não consegui confirmar a conexão com a central. Confira a internet e veja se o MicroSIP mostra "Online".' }
        Fim "Instalado, mas o ramal $Ext ainda não conectou" $motivo $amarelo
    }
} catch {
    Add-Content -Path $Log -Value ('ERRO: ' + $_.Exception.ToString())
    Fim 'Não foi possível concluir' ($_.Exception.Message + "`nTente de novo. Se continuar, avise o suporte e informe esta mensagem.") $vermelho
}
