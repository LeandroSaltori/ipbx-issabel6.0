<?php
/**
 * IPbx Prisma - Entrega de áudio (gravações e sons) como ARQUIVO de verdade.
 * Converte para WAV uma única vez (cache em disco) e envia com Content-Length e suporte a Range (avançar/voltar, duração no player,
 * download completo). Antes a conversão ia em fluxo contínuo, sem tamanho: o player mostrava 00:00 e o download falhava no meio.
 * Compatível com PHP 5.6+ (usado também pelo relatório de filas).
 */

function ipbxAudioCacheDir() {
    $d = rtrim(sys_get_temp_dir(), '/\\') . '/ipbx_audio_cache';
    if (!is_dir($d)) @mkdir($d, 0700, true);
    return $d;
}

/** Localiza um executável (which ou caminho padrão). */
function ipbxAudioBin($name) {
    $p = trim((string)@shell_exec('which ' . escapeshellarg($name) . ' 2>/dev/null'));
    if ($p === '' && file_exists('/usr/bin/' . $name)) $p = '/usr/bin/' . $name;
    if ($p === '' && file_exists('/usr/local/bin/' . $name)) $p = '/usr/local/bin/' . $name;
    return ($p !== '' && is_executable($p)) ? $p : '';
}

/**
 * Converte $paths (um arquivo, ou vários para juntar em sequência) para WAV 8 kHz mono em cache. Retorna o caminho do WAV ou ''.
 * $rawFmt: formatos crus do Asterisk (ext => [formato ffmpeg, taxa]) que precisam ser declarados ao ffmpeg.
 */
function ipbxAudioToWavCache(array $paths, $rate = 8000) {
    $key = '';
    foreach ($paths as $p) $key .= $p . '|' . @filesize($p) . '|' . @filemtime($p) . ';';
    $cache = ipbxAudioCacheDir() . '/' . md5($key . $rate) . '.wav';
    if (is_file($cache) && filesize($cache) > 44) return $cache;
    $tmp = $cache . '.' . getmypid() . '.part';
    $raw = array('sln' => array('s16le', 8000), 'sln16' => array('s16le', 16000), 'g722' => array('g722', 16000), 'ulaw' => array('mulaw', 8000), 'alaw' => array('alaw', 8000));
    $sox = ipbxAudioBin('sox');
    $ffm = ipbxAudioBin('ffmpeg');
    $needFf = count($paths) > 1;
    foreach ($paths as $p) { if (isset($raw[strtolower(pathinfo($p, PATHINFO_EXTENSION))])) $needFf = true; }
    if ($sox !== '' && !$needFf) {
        @shell_exec(escapeshellcmd($sox) . ' ' . escapeshellarg($paths[0]) . ' -t wav -e signed-integer -b 16 -r ' . (int)$rate . ' -c 1 ' . escapeshellarg($tmp) . ' 2>/dev/null');
    }
    if (!(is_file($tmp) && filesize($tmp) > 44) && $ffm !== '') {
        $in = ''; $lab = '';
        foreach ($paths as $i => $p) {
            $e = strtolower(pathinfo($p, PATHINFO_EXTENSION));
            $in .= ' ' . (isset($raw[$e]) ? '-f ' . $raw[$e][0] . ' -ar ' . $raw[$e][1] . ' -ac 1 ' : '') . '-i ' . escapeshellarg($p);
            $lab .= '[' . $i . ':a]';
        }
        $filter = count($paths) > 1 ? ' -filter_complex ' . escapeshellarg($lab . 'concat=n=' . count($paths) . ':v=0:a=1') : '';
        @shell_exec(escapeshellcmd($ffm) . ' -y' . $in . $filter . ' -f wav -acodec pcm_s16le -ar ' . (int)$rate . ' -ac 1 ' . escapeshellarg($tmp) . ' 2>/dev/null');
    }
    if (is_file($tmp) && filesize($tmp) > 44) { @rename($tmp, $cache); } else { @unlink($tmp); return ''; }
    if (mt_rand(1, 20) === 1) { foreach ((array)glob(ipbxAudioCacheDir() . '/*') as $old) { if (@filemtime($old) < time() - 172800) @unlink($old); } }
    return $cache;
}

/** Envia um arquivo com Content-Length e Range. Encerra a requisição. */
function ipbxAudioSend($path, $mime, $name, $download = false) {
    while (ob_get_level()) { @ob_end_clean(); }
    if (function_exists('session_status') && session_status() === PHP_SESSION_ACTIVE) @session_write_close();
    $size = filesize($path);
    $offset = 0; $end = $size - 1;
    if (isset($_SERVER['HTTP_RANGE']) && preg_match('/bytes=(\d*)-(\d*)/', $_SERVER['HTTP_RANGE'], $m) && ($m[1] !== '' || $m[2] !== '')) {
        if ($m[1] === '') { $offset = max(0, $size - (int)$m[2]); }
        else { $offset = (int)$m[1]; if ($m[2] !== '') $end = min($size - 1, (int)$m[2]); }
        if ($offset > $end || $offset >= $size) { http_response_code(416); header("Content-Range: bytes */$size"); exit; }
        http_response_code(206);
        header("Content-Range: bytes $offset-$end/$size");
    }
    $len = $end - $offset + 1;
    $name = preg_replace('/[^A-Za-z0-9._\-]/', '_', $name !== '' ? $name : basename($path));
    header('Content-Type: ' . $mime);
    header('Content-Length: ' . $len);
    header('Accept-Ranges: bytes');
    header('Cache-Control: private, max-age=300');
    header('Content-Disposition: ' . ($download ? 'attachment' : 'inline') . '; filename="' . $name . '"');
    if ((isset($_SERVER['REQUEST_METHOD']) ? $_SERVER['REQUEST_METHOD'] : 'GET') === 'HEAD') exit;
    if (function_exists('set_time_limit')) @set_time_limit(0);
    $fh = fopen($path, 'rb'); fseek($fh, $offset);
    $left = $len;
    while ($left > 0 && !feof($fh)) {
        $buf = fread($fh, min(65536, $left));
        if ($buf === false) break;
        echo $buf; $left -= strlen($buf); flush();
        if (connection_aborted()) break;
    }
    fclose($fh);
    exit;
}

/** O navegador toca esse arquivo como está? (mp3, ogg e WAV PCM comum; WAV GSM/ADPCM e formatos crus do Asterisk não) */
function ipbxAudioBrowserPlayable($path) {
    $ext = strtolower(pathinfo($path, PATHINFO_EXTENSION));
    if ($ext === 'mp3' || $ext === 'ogg') return true;
    if ($ext !== 'wav') return false;
    $fh = @fopen($path, 'rb'); if (!$fh) return false;
    $h = fread($fh, 64); fclose($fh);
    if (strlen($h) < 36 || substr($h, 0, 4) !== 'RIFF' || substr($h, 8, 4) !== 'WAVE' || substr($h, 12, 4) !== 'fmt ') return false;
    $u = unpack('vfmt/vch/Vrate/Vbyterate/valign/vbits', substr($h, 20, 16));
    return ($u['fmt'] == 1 && ($u['bits'] == 16 || $u['bits'] == 8) && $u['ch'] <= 2);
}

function ipbxAudioMime($p) {
    $ext = strtolower(pathinfo($p, PATHINFO_EXTENSION));
    return ($ext === 'mp3') ? 'audio/mpeg' : (($ext === 'ogg') ? 'audio/ogg' : (($ext === 'gsm') ? 'audio/x-gsm' : 'audio/wav'));
}

/**
 * Entrega um ou mais arquivos de áudio, no mesmo espírito do painel clássico:
 *  - download: o arquivo ORIGINAL, com o próprio nome, tamanho e Range;
 *  - player: o original quando o navegador já toca (WAV PCM, mp3, ogg); senão converte uma vez (cache) para WAV e entrega o arquivo;
 *  - se a conversão falhar ou não houver conversor, entrega o original (nunca uma resposta vazia).
 */
function ipbxAudioServe(array $paths, $niceName = '', $download = false) {
    $p = $paths[0];
    if (count($paths) === 1) {
        if ($download) ipbxAudioSend($p, ipbxAudioMime($p), basename($p), true);
        if (ipbxAudioBrowserPlayable($p)) ipbxAudioSend($p, ipbxAudioMime($p), basename($p), false);
    }
    $wav = ipbxAudioToWavCache($paths);
    if ($wav !== '') {
        $n = $niceName !== '' ? pathinfo($niceName, PATHINFO_FILENAME) : pathinfo($p, PATHINFO_FILENAME);
        ipbxAudioSend($wav, 'audio/wav', $n . '.wav', $download);
    }
    ipbxAudioSend($p, ipbxAudioMime($p), $niceName !== '' ? $niceName : basename($p), $download);
}
