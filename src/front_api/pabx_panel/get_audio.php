<?php
/**
 * IPbx Prisma - Servidor de Áudio para o Fluxograma, Anúncios e Gravações CDR v7.4
 * Localiza, converte (SoX/FFmpeg) e transmite arquivos de áudio do Asterisk (/var/lib/asterisk/sounds/, /var/spool/asterisk/monitor/)
 * Suporta fallback transparente em PCM WAV 16-bit de alta compatibilidade com HTML5 (Chrome/Edge/Firefox/Safari)
 */

// Limpar QUALQUER output buffer que possa ter sido aberto (crítico para audio streaming)
while (ob_get_level()) {
    @ob_end_clean();
}

require_once __DIR__ . '/config/database.php';
require_once __DIR__ . '/includes/functions.php';
require_once __DIR__ . '/includes/audio_serve.php';
// Link assinado temporário (enviado por WhatsApp): vale só para a gravação (uid) e dispensa a sessão
$__signed = false;
if (!empty($_GET['uid']) && !empty($_GET['exp']) && !empty($_GET['sig'])) {
    $__signed = audioSigValid((string)$_GET['uid'], $_GET['exp'], (string)$_GET['sig']);
    if (!$__signed) { http_response_code(403); header('Content-Type: text/plain; charset=utf-8'); echo 'Link inválido ou expirado'; exit; }
}
if (!$__signed) authGate('plain');
if (function_exists('session_status') && session_status() === PHP_SESSION_ACTIVE) @session_write_close(); // não trava as demais requisições do painel enquanto converte o áudio

$file = (!$__signed && isset($_GET['file'])) ? trim($_GET['file']) : '';
$uid  = isset($_GET['uid']) ? trim($_GET['uid']) : '';

$foundPath = null;
$dlName = null;

// 1. Se for por uniqueid (gravação CDR)
if (!empty($uid)) {
    // A tabela cdr fica no banco asteriskcdrdb (o getAsteriskDBConnection aponta para o banco "asterisk")
    $ast_db = function_exists('getAsteriskPdoConnection') ? getAsteriskPdoConnection('asteriskcdrdb') : null;
    if (!$ast_db) $ast_db = getAsteriskDBConnection();
    if ($ast_db) {
        try {
            $stmt = $ast_db->prepare("SELECT recordingfile, calldate FROM cdr WHERE uniqueid = :uid LIMIT 1");
            $stmt->execute([':uid' => $uid]);
            $row = $stmt->fetch(PDO::FETCH_ASSOC);
            if (!empty($row['recordingfile']) && function_exists('findRecordingPath')) {
                $fp = findRecordingPath($row['recordingfile'], $row['calldate'] ?? '');
                if ($fp !== '') $foundPath = $fp;
            }
            if (!$foundPath && !empty($row['recordingfile'])) {
                $rec = $row['recordingfile'];
                $cdate = $row['calldate'] ?? '';
                $year = date('Y', strtotime($cdate));
                $month = date('m', strtotime($cdate));
                $day = date('d', strtotime($cdate));

                $possible_rec_paths = [
                    "/var/spool/asterisk/monitor/$rec",
                    "/var/spool/asterisk/monitor/$year/$month/$day/$rec",
                    "/var/spool/asterisk/monitor/$year/$month/$rec",
                    "/var/spool/asterisk/monitor/*/$rec",
                ];
                foreach ($possible_rec_paths as $rp) {
                    $matches = glob($rp);
                    if ($matches) {
                        foreach ($matches as $m) {
                            if (recordingFileOk($m)) {
                                $foundPath = $m;
                                break 2;
                            }
                        }
                    }
                }
            }
        } catch (Exception $e) {}

        // 1b. Sem gravação na linha encontrada (chamadas de fila têm várias "pernas"): procura nas
        //     demais pernas da mesma chamada (linkedid) e, por último, pelo uniqueid no nome do arquivo.
        if (!$foundPath) {
            try {
                $legs = [];
                $q = $ast_db->prepare("SELECT calldate, recordingfile FROM cdr WHERE recordingfile <> '' AND (uniqueid = :u OR (linkedid <> '' AND (linkedid = :u OR linkedid = (SELECT linkedid FROM (SELECT linkedid FROM cdr WHERE uniqueid = :u LIMIT 1) t)))) ORDER BY billsec DESC LIMIT 10");
                $q->execute([':u' => $uid]);
                $legs = $q->fetchAll(PDO::FETCH_ASSOC);
                foreach ($legs as $lg) {
                    $fp = findRecordingPath($lg['recordingfile'], $lg['calldate'] ?? '');
                    if ($fp !== '') { $foundPath = $fp; break; }
                }
            } catch (Exception $e) {}
        }
        if (!$foundPath && preg_match('/^[0-9]+\.[0-9]+$/', $uid)) {
            $root = '/var/spool/asterisk/monitor';
            $g = glob("$root/*{$uid}*") ?: glob("$root/*/*/*/*{$uid}*") ?: [];
            foreach ($g as $m) {
                $rp = realpath($m);
                if ($rp && recordingFileOk($rp) && strpos($rp, $root . '/') === 0) { $foundPath = $rp; break; }
            }
        }
    }
}

// 1c. Igual ao relatório clássico: último recurso é procurar em qualquer subpasta do monitor
if (!$foundPath && !empty($uid)) {
    $__names = [];
    if (!empty($row['recordingfile'])) $__names[] = basename($row['recordingfile']);
    foreach ($__names as $__n) {
        $fp = trim((string)@shell_exec('find /var/spool/asterisk/monitor/ -name ' . escapeshellarg($__n) . ' -size +799c 2>/dev/null | head -n 1'));
        if ($fp !== '' && is_file($fp)) { $foundPath = $fp; break; }
    }
    if (!$foundPath && preg_match('/^[0-9]+\.[0-9]+$/', $uid)) {
        $fp = trim((string)@shell_exec('find /var/spool/asterisk/monitor/ -name ' . escapeshellarg("*{$uid}*") . ' -size +799c 2>/dev/null | head -n 1'));
        if ($fp !== '' && is_file($fp)) $foundPath = $fp;
    }
}

// 2. Se for por nome de arquivo (anúncios, URAs, sons do sistema): resolve só dentro de /var/lib/asterisk/sounds
$soundParts = [];
if (!$foundPath && !empty($file)) {
    $soundParts = asteriskSoundResolve($file);
    if (count($soundParts) === 1) {
        $foundPath = $soundParts[0];
    }
}

// Formatos "crus" do Asterisk (sem cabeçalho) e gravações compostas ("a&b") exigem FFmpeg
$rawFmt = ['sln' => ['s16le', 8000], 'sln16' => ['s16le', 16000], 'g722' => ['g722', 16000], 'ulaw' => ['mulaw', 8000], 'alaw' => ['alaw', 8000]];
$ffm = trim((string)@shell_exec('which ffmpeg 2>/dev/null'));
if ($ffm === '' && file_exists('/usr/bin/ffmpeg')) $ffm = '/usr/bin/ffmpeg';
$ffInput = function ($path) use ($rawFmt) {
    $e = strtolower(pathinfo($path, PATHINFO_EXTENSION));
    if (isset($rawFmt[$e])) return '-f ' . $rawFmt[$e][0] . ' -ar ' . $rawFmt[$e][1] . ' -ac 1 -i ' . escapeshellarg($path);
    return '-i ' . escapeshellarg($path);
};
if (count($soundParts) > 1 || ($foundPath && isset($rawFmt[strtolower(pathinfo($foundPath, PATHINFO_EXTENSION))]) && empty($uid))) {
    $list = count($soundParts) > 1 ? $soundParts : array($foundPath);
    ipbxAudioServe($list, '', isset($_GET['download']));
}

if ($foundPath) {
    // Mesmo fluxo do relatório clássico: SoX -> FFmpeg -> LAME -> envio direto com Range
    $realPath = realpath($foundPath) ?: $foundPath;
    $ext = strtolower(pathinfo($realPath, PATHINFO_EXTENSION));

    // Converte uma vez (cache) e entrega como arquivo completo, com tamanho e Range (player com duração, download inteiro).
    $dlName = pathinfo((string)(isset($row['recordingfile']) ? basename($row['recordingfile']) : basename($foundPath)), PATHINFO_FILENAME) . '.wav';
    ipbxAudioServe(array($realPath), $dlName, isset($_GET['download']));
}

// Arquivo não encontrado: nunca gerar áudio sintético
http_response_code(404);
header('Content-Type: text/plain; charset=utf-8');
echo $uid !== '' ? 'Esta chamada não tem gravação: não foi atendida ou o arquivo de áudio não existe mais na central.' : 'Áudio não encontrado';
exit;
