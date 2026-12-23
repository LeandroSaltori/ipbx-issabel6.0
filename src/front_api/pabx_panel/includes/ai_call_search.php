<?php
/**
 * Busca de ligações do Chat IA: entende o jeito que as pessoas pedem (nome, setor, fila, cliente, número com ou sem DDD/9,
 * "meu ramal", hora aproximada, dia da semana, períodos do dia, perdidas, mais longa...). O que dá para ler com segurança na
 * própria pergunta (datas e horas) não depende do modelo de IA.
 */

/** minúsculas, sem acento e sem pontuação */
function aiNorm($t) {
    $t = mb_strtolower((string)$t, 'UTF-8');
    $t = strtr($t, ['á'=>'a','à'=>'a','ã'=>'a','â'=>'a','ä'=>'a','é'=>'e','ê'=>'e','è'=>'e','í'=>'i','ó'=>'o','ô'=>'o','õ'=>'o','ö'=>'o','ú'=>'u','ü'=>'u','ç'=>'c','ñ'=>'n']);
    return trim(preg_replace('/[^a-z0-9]+/', ' ', $t));
}

/** Data, hora e outras pistas escritas na pergunta. Só devolve o que estiver claro. */
function aiChatWhenFromText($t, $hoje = null) {
    $hoje = $hoje ?: date('Y-m-d'); $n = strtotime($hoje); $d = function ($x) use ($n) { return date('Y-m-d', strtotime($x, $n)); };
    $raw = str_replace('24/7', '', (string)$t); $q = mb_strtolower(strtr($raw, ['Á'=>'á','À'=>'à','É'=>'é','Ê'=>'ê','Ú'=>'ú','Ç'=>'ç']), 'UTF-8');
    $o = [];
    // ---- dia
    $sem = ['domingo' => 0, 'segunda' => 1, 'ter[çc]a' => 2, 'quarta' => 3, 'quinta' => 4, 'sexta' => 5, 's[áa]bado' => 6];
    $mes = ['janeiro'=>1,'fevereiro'=>2,'mar[çc]o'=>3,'abril'=>4,'maio'=>5,'junho'=>6,'julho'=>7,'agosto'=>8,'setembro'=>9,'outubro'=>10,'novembro'=>11,'dezembro'=>12];
    if (preg_match_all('#(?<![\d/])(\d{1,2}/\d{1,2}(?:/\d{2,4})?)(?![\d/])#', $q, $m)) {
        $ds = array_values(array_unique(array_filter(array_map('aiChatDate', $m[1])))); sort($ds);
        if (count($ds) === 1) $o['data'] = $ds[0];
        elseif (count($ds) > 1) { $o['data'] = $ds[0]; $o['data_fim'] = end($ds); }
    }
    if (!$o) foreach ($mes as $re => $num) if (preg_match("/\b(\d{1,2})[ºo°]?\s+de\s+$re\b(?:\s+(?:de\s+)?(\d{4}))?/u", $q, $m)) { $x = aiChatDate($m[1] . '/' . $num . (!empty($m[2]) ? '/' . $m[2] : '')); if ($x !== '') $o['data'] = $x; break; }
    if (!$o && preg_match('/\b(?:anteontem|antes de ontem)\b/u', $q)) $o['data'] = $d('-2 days');
    if (!$o && preg_match('/\bontem\b/u', $q)) { $o['data'] = $d('-1 day'); if (preg_match('/\bhoje\b/u', $q)) $o['data_fim'] = $hoje; }
    if (!$o && preg_match('/\bhoje\b/u', $q)) $o['data'] = $hoje;
    if (!$o && preg_match('/\bh[áa]\s+(\d{1,2})\s+dias?\b|\b(\d{1,2})\s+dias?\s+atr[áa]s\b/u', $q, $m)) $o['data'] = $d('-' . (int)($m[1] !== '' ? $m[1] : $m[2]) . ' days');
    if (!$o && preg_match('/\bsemana passada\b/u', $q) && !preg_match('/(segunda|ter[çc]a|quarta|quinta|sexta|s[áa]bado|domingo)/u', $q)) { $w = (int)date('N', $n); $o['data'] = $d('-' . ($w + 6) . ' days'); $o['data_fim'] = $d('-' . $w . ' days'); }
    if (!$o && preg_match('/\b(?:esta|essa|nesta|nessa|dessa|desta) semana\b/u', $q)) { $o['data'] = $d('-' . ((int)date('N', $n) - 1) . ' days'); $o['data_fim'] = $hoje; }
    if (!$o && preg_match('/\bm[êe]s passado\b/u', $q)) { $o['data'] = date('Y-m-01', strtotime('first day of last month', $n)); $o['data_fim'] = date('Y-m-t', strtotime('first day of last month', $n)); }
    if (!$o && preg_match('/\b(?:este|esse|neste|nesse|desse|deste) m[êe]s\b/u', $q)) { $o['data'] = date('Y-m-01', $n); $o['data_fim'] = $hoje; }
    if (!$o) foreach ($sem as $re => $w) {
        // "segunda ligação"/"quarta fila" não é dia da semana: exige "-feira", "passada", ou "na/no/de/da" antes sem substantivo depois
        if (preg_match("/\b(?:na|no|da|de|do|nesta|última|ultima)?\s*$re(-feira| feira)?\b(\s+passad[ao])?(?!\s+(?:liga|chamad|vez|op|fila|parte|tentativa|via))/u", $q, $m) && (!empty($m[1]) || !empty($m[2]) || in_array($w, [0, 6], true) || preg_match("/$re\s+da\s+semana passada/u", $q) || preg_match("/\b(?:na|nesta|última|ultima)\s+$re\b/u", $q))) {
            $df = ((int)date('w', $n) - $w + 7) % 7;
            if ($df === 0 && !empty($m[2])) $df = 7;
            if (preg_match('/semana passada/u', $q)) { $seg = (int)date('N', $n) + 6; $df = $seg - (($w + 6) % 7); }
            $o['data'] = $d("-$df days"); break;
        }
    }
    if (!$o && preg_match('/\bdia\s+(\d{1,2})\b(?!\s*[:h\/])/u', $q, $m)) {
        $dd = (int)$m[1];
        for ($k = 0; $k < 3; $k++) { $base = strtotime("first day of -$k month", $n); if (checkdate((int)date('n', $base), $dd, (int)date('Y', $base))) { $x = date('Y-m-', $base) . sprintf('%02d', $dd); if ($x <= $hoje) { $o['data'] = $x; break; } } }
    }
    // ---- hora
    $tarde = function ($h, $suf) { list($a, $b) = explode(':', $h); $a = (int)$a; if (preg_match('/tarde|noite/u', (string)$suf) && $a >= 1 && $a < 12) $a += 12; return sprintf('%02d:%s', $a, $b); };
    $H = '(\d{1,2}(?::\d{2}|\s?h(?:oras?)?(?:\s?\d{2})?(?:min)?)?)'; $S = '(\s+da\s+(?:manh[ãa]|tarde|noite))?';
    $lim = function ($s) { return aiChatTime(preg_replace('/horas?|min/u', 'h', (string)$s) . (preg_match('/[:h]/', (string)$s) ? '' : 'h')); };
    $q2 = preg_replace('#\d{1,2}/\d{1,2}(?:/\d{2,4})?#', ' ', $q);
    $q2 = preg_replace('/\bmeio[- ]dia( e meia)?\b/u', '12h', $q2); $q2 = preg_replace('/\bmeia[- ]noite\b/u', '0h', $q2);
    $temH = function ($s) { return (bool)preg_match('/[:h]/', (string)$s); };
    if (preg_match("/\b(?:entre|das|de)\s+(?:as\s+)?$H$S\s*(?:e|at[ée]|[àa]s|a)\s+(?:as\s+|[àa]s\s+)?$H$S/u", $q2, $m) && ($temH($m[1]) || $temH($m[3]) || preg_match('/^das\s.*\s[àa]s\s/u', $m[0]))) {
        $s2 = $m[4] ?? ''; $a = $lim($m[1]); $b = $lim($m[3]);
        if ($a !== '' && $b !== '') { $b = $tarde($b, $s2); $a = $tarde($a, ($m[2] ?? '') !== '' ? $m[2] : ($s2 !== '' && $a < $lim($m[3]) ? $s2 : '')); if ($a < $b) { $o['hora'] = $a; $o['hora_fim'] = $b; } }
    } elseif (preg_match("/\b(?:depois|a partir|ap[óo]s)\s+(?:das?|as|[àa]s|de)?\s*$H$S/u", $q2, $m) && $lim($m[1]) !== '' && ($temH($m[1]) || preg_match('/(?:das|[àa]s)\s+\d/u', $m[0]))) { $o['hora'] = $tarde($lim($m[1]), $m[2] ?? ''); $o['hora_fim'] = '23:59'; }
    elseif (preg_match("/\b(?:antes|at[ée])\s+(?:das?|as|[àa]s|de)\s*$H$S/u", $q2, $m) && $lim($m[1]) !== '') { $o['hora'] = '00:00'; $o['hora_fim'] = $tarde($lim($m[1]), $m[2] ?? ''); }
    else {
        $hs = [];
        if (preg_match_all('/(?<![\d:.])(\d{1,2}(?::\d{2}|\s?h(?:oras?)?(?:\s?\d{2})?(?:min)?))(?![\d:a-z])(\s+da\s+(?:manh[ãa]|tarde|noite))?/u', $q2, $m, PREG_SET_ORDER)) foreach ($m as $x) $hs[] = $tarde($lim($x[1]), $x[2] ?? '');
        elseif (preg_match('/\b(?:[àa]s|as|umas|pelas|das|l[áa] pel[ao]s)\s+(\d{1,2})(\s+da\s+(?:manh[ãa]|tarde|noite))?\b(?!\s*(?:liga|chamad|min|seg|[úu]ltim|dias?|vezes|ramais))/u', $q2, $m) && $lim($m[1]) !== '') $hs[] = $tarde($lim($m[1]), $m[2] ?? '');
        elseif (preg_match('/\b(\d{1,2})\s+da\s+(manh[ãa]|tarde|noite)\b/u', $q2, $m) && $lim($m[1]) !== '') $hs[] = $tarde($lim($m[1]), $m[2]);
        $hs = array_values(array_unique(array_filter($hs, function ($h) { return preg_match('/^([01]\d|2[0-3]):[0-5]\d$/', $h); })));
        if (count($hs) === 1) {
            $o['hora'] = $hs[0];
            if (preg_match('/\b(por volta|aproximad\w*|mais ou menos|umas|uns|cerca|perto|quase|l[áa] pel[ao]s|pelas|entorno|em torno|acho|n[ãa]o lembro|por a[íi]|\+\/?-)\b/u', $q2)) $o['aprox'] = 1;
        } elseif (!$hs) {
            if (preg_match('/\b(?:de|pela|na|da|nesta|hoje|ontem)\s+manh[ãa]\b/u', $q2)) { $o['hora'] = '05:00'; $o['hora_fim'] = '11:59'; }
            elseif (preg_match('/\b(?:de|[àa]|pela|na|da|hoje|ontem)\s+tarde\b/u', $q2)) { $o['hora'] = '12:00'; $o['hora_fim'] = '17:59'; }
            elseif (preg_match('/\b(?:de|[àa]|pela|na|da|hoje|ontem)\s+noite\b/u', $q2)) { $o['hora'] = '18:00'; $o['hora_fim'] = '23:59'; }
        }
    }
    // ---- outras pistas
    if (preg_match('/\b(meu ramal|minhas? (?:[úu]ltim[ao]s? )?(?:liga|chamad)|eu liguei|que liguei|liguei|eu atendi|que atendi|me ligou|me ligaram|ligou (?:para|pra) mim|ligaram (?:para|pra) mim)/u', $q)) $o['meu'] = 1;
    if (preg_match('/\b[úu]ltima (?:liga|chamad)/u', $q)) $o['ultima'] = 1;
    if (preg_match('/\binterna|ramal a ramal|entre ramais/u', $q)) $o['tipo'] = 'internas';
    elseif (preg_match('/\bexterna/u', $q)) $o['tipo'] = 'externas';
    return $o;
}

/** Tudo que tem nome na central: ramais, filas, grupos e contatos. [tipo, numero, nome] */
function aiDirectory($cdr) {
    static $dir = null;
    if ($dir !== null) return $dir;
    global $db; $dir = [];
    foreach (getExtensionsMap() as $k => $v) $dir[] = ['ramal', (string)$k, trim(preg_replace('/^\s*' . preg_quote((string)$k, '/') . '\s*[-:]?\s*/', '', (string)$v))];
    foreach (getQueuesMap() as $k => $v) $dir[] = ['fila', (string)$k, (string)$v];
    try { $a = getAsteriskPdoConnection('asterisk'); if ($a) foreach ($a->query("SELECT grpnum, description FROM ringgroups") as $r) $dir[] = ['grupo', (string)$r['grpnum'], (string)$r['description']]; } catch (Throwable $e) {}
    try { foreach ($db->query("SELECT name, phone, company FROM crm_contacts") as $r) { $p = preg_replace('/\D/', '', (string)$r['phone']); if (strlen($p) >= 8) $dir[] = ['contato', $p, trim($r['name'] . ($r['company'] !== '' && $r['company'] !== null ? ' - ' . $r['company'] : ''))]; } } catch (Throwable $e) {}
    return $dir;
}

/** Palavra digitada errado? (troca de letras: "finaceiro" = "financeiro"; uma letra a mais/menos) */
function aiSimilar($a, $b) {
    if (strlen($a) < 4 || strlen($b) < 4 || $a[0] !== $b[0]) return false;
    if (levenshtein($a, $b) <= (strlen($a) >= 8 ? 2 : 1)) return true;
    $x = str_split($a); $y = str_split($b); sort($x); sort($y);
    return strlen($a) >= 5 && $x === $y;
}

/** Nome livre (pessoa, setor, fila, grupo, cliente, empresa) -> lista de [tipo, numero, nome]. */
function aiResolveName($txt, $cdr) {
    $stop = ['ramal','ramais','setor','fila','grupo','departamento','cliente','empresa','do','da','de','dos','das','o','a','os','as','no','na','com','numero','sr','sra','senhor','senhora','e'];
    $tk = array_values(array_diff(array_filter(explode(' ', aiNorm($txt))), $stop));
    if (!$tk) return [];
    $ex = []; $part = []; $fz = [];
    foreach (aiDirectory($cdr) as $r) {
        $n = aiNorm($r[2]); if ($n === '') continue; $w = explode(' ', $n);
        $e = $p = $f = true;
        foreach ($tk as $t) {
            if (!in_array($t, $w, true)) $e = false;
            $pp = false; $ff = false;
            foreach ($w as $x) { if (strlen($t) >= 3 && strpos($x, $t) === 0) $pp = true; if (aiSimilar($t, $x)) $ff = true; }
            if (!$pp && !in_array($t, $w, true)) $p = false;
            if (!$ff && !$pp && !in_array($t, $w, true)) $f = false;
        }
        if ($e) $ex[] = $r; elseif ($p) $part[] = $r; elseif ($f) $fz[] = $r;
    }
    return array_slice($ex ?: ($part ?: $fz), 0, 25);
}

/** Traduz o que veio no filtro (ramal, número ou nome) em alvos de busca. Retorna ['alvos'=>[[tipo,num]], 'texto'=>, 'aviso'=>] */
function aiResolveTarget($v, $cdr, $comoRamal = false) {
    $v = trim((string)$v); if ($v === '') return null;
    $dir = aiDirectory($cdr); $nome = [];
    foreach ($dir as $r) if ($r[0] !== 'contato') $nome[$r[1]] = [$r[0], $r[2]];
    if (preg_match('/^(?:ramal|fila|grupo|setor|n[úu]mero)?\s*(\d{2,6})(?:\s*[-(].*)?$/iu', $v, $m)) $dg = $m[1];
    else $dg = preg_match('/[a-zà-ú]/iu', $v) ? '' : preg_replace('/\D/', '', $v);
    if ($dg !== '') {
        if (isset($nome[$dg])) return ['alvos' => [[$nome[$dg][0], $dg]], 'texto' => $nome[$dg][0] . ' ' . $dg . ($nome[$dg][1] !== '' ? ' (' . $nome[$dg][1] . ')' : ''), 'aviso' => ''];
        if (strlen($dg) >= 7 || !$comoRamal) return ['alvos' => [['numero', $dg]], 'texto' => 'número ' . $dg, 'aviso' => ''];
        $par = [];
        foreach ($nome as $k => $x) if (levenshtein((string)$k, $dg) === 1) $par[] = $k . ($x[1] !== '' ? ' (' . $x[1] . ')' : '');
        $semDir = !array_filter($nome, function ($x) { return $x[0] === 'ramal'; });
        return ['alvos' => [['ramal', $dg]], 'texto' => 'ramal ' . $dg, 'aviso' => $semDir ? '' : "Não há ramal $dg cadastrado no painel." . ($par ? ' Parecidos: ' . implode(', ', array_slice($par, 0, 4)) . '. Diga isso ao usuário e pergunte se era um deles.' : '')];
    }
    $r = aiResolveName($v, $cdr);
    if (!$r) return ['alvos' => [], 'texto' => '"' . $v . '"', 'aviso' => "Não encontrei \"$v\" entre os ramais, setores, filas e contatos. Diga isso e peça o número do ramal ou do telefone."];
    $al = []; $tx = [];
    foreach ($r as $x) { $al[] = [$x[0], $x[1]]; $tx[] = $x[0] . ' ' . $x[1] . ' (' . $x[2] . ')'; }
    return ['alvos' => $al, 'texto' => '"' . $v . '" = ' . implode(', ', array_slice($tx, 0, 6)) . (count($tx) > 6 ? ' e mais ' . (count($tx) - 6) : ''), 'aviso' => count($r) > 1 ? 'O nome combina com ' . count($r) . ' cadastros; a busca incluiu todos. Diga quais foram.' : ''];
}

/** "216 (Triagem)" -> "ramal 216 (Triagem)" / "fila 5001 (...)"; telefone fica como está. */
function aiQuem($t, $cdr) {
    foreach (aiDirectory($cdr) as $r) if ($r[0] !== 'contato' && preg_match('/^' . preg_quote($r[1], '/') . '\b/', $t)) return $r[0] . ' ' . $t;
    return $t;
}
function aiDur($s) { $s = (int)$s; return $s < 60 ? $s . 's' : floor($s / 60) . 'min' . ($s % 60 ? ' ' . ($s % 60) . 's' : ''); }

/** Final do telefone para comparar: ignora 55, DDD, zero e o 9 a mais (compara os 8 últimos). */
function aiPhoneLike($n) { $n = preg_replace('/\D/', '', (string)$n); return '%' . (strlen($n) > 8 ? substr($n, -8) : $n); }

/** Condição SQL de um conjunto de alvos. $dir: '' qualquer lado, 'rec' recebidas pelo alvo, 'fei' feitas pelo alvo. */
function aiTargetCond(array $alvos, $k, $dir, &$p) {
    if (!$alvos) return '1=0';
    $c = [];
    foreach (array_values($alvos) as $i => $a) {
        $x = ":t{$k}_{$i}";
        if ($a[0] === 'numero' || $a[0] === 'contato') {
            // telefone do cliente: "recebidas" do cliente = quem ligou foi ele
            $l = aiPhoneLike($a[1]);
            if ($dir !== 'fei') { $c[] = "src LIKE {$x}a"; $p["{$x}a"] = $l; }
            if ($dir !== 'rec') { $c[] = "dst LIKE {$x}b"; $p["{$x}b"] = $l; }
        } else {
            if ($dir !== 'fei') { $c[] = "dst = {$x}a OR dstchannel LIKE {$x}b OR dstchannel LIKE {$x}c"; $p["{$x}a"] = $a[1]; $p["{$x}b"] = '%/' . $a[1] . '-%'; $p["{$x}c"] = '%/' . $a[1] . '@%'; }
            if ($dir !== 'rec') { $c[] = "src = {$x}d OR channel LIKE {$x}e"; $p["{$x}d"] = $a[1]; $p["{$x}e"] = '%/' . $a[1] . '-%'; }
        }
    }
    return '(' . implode(' OR ', $c) . ')';
}

function aiCallRows(array $lst, $cdr) {
    $nm = [];
    foreach (aiDirectory($cdr) as $r) { if ($r[0] === 'contato') $nm['c' . substr($r[1], -8)] = $r[2]; elseif (!isset($nm['r' . $r[1]])) $nm['r' . $r[1]] = $r[2]; }
    $lab = function ($n) use ($nm) { $n = (string)$n; $x = $nm['r' . $n] ?? (strlen($n) >= 8 ? ($nm['c' . substr($n, -8)] ?? '') : ''); return $n . ($x !== '' ? " ($x)" : ''); };
    $en = []; foreach (getExtensionsMap() as $k => $v) $en[(string)$k] = true;
    $stPt = ['ANSWERED' => 'Atendida', 'NO ANSWER' => 'Não atendida', 'BUSY' => 'Ocupado', 'FAILED' => 'Falhou'];
    $rows = [];
    foreach ($lst as $r) {
        $tem = recordingHasAudio($r['recordingfile'], $r['calldate'], $r['uniqueid']);
        $x = ['data' => date('d/m/Y H:i:s', strtotime($r['calldate'])), 'origem' => $lab($r['src']), 'destino' => $lab($r['dst']), 'status' => $stPt[$r['disposition']] ?? $r['disposition'], 'duracao_seg' => (int)$r['billsec'], 'duracao' => aiDur($r['billsec'])];
        // Ligação que entrou pela fila/grupo: mostra qual ramal atendeu
        if ($r['disposition'] === 'ANSWERED' && preg_match('#/(\d{2,6})[-@]#', (string)$r['dstchannel'], $m) && $m[1] !== (string)$r['dst'] && isset($en[$m[1]])) $x['atendida_por'] = $lab($m[1]);
        $x += ['uniqueid' => $r['uniqueid'], 'tem_gravacao' => $tem];
        if (!$tem) $x['motivo_sem_gravacao'] = $r['disposition'] !== 'ANSWERED' ? 'A chamada não foi atendida, então não há conversa gravada.' : explainNoRecording((string)$r['src'], (string)$r['dst'], $en);
        // Já entrega o link REAL da gravação (válido por 7 dias): o assistente só copia, nunca precisa inventar nem escrever "(url)"
        elseif (!hasUserPermission('listen_recordings')) $x['gravacao'] = 'este usuário não tem permissão para ouvir gravações';
        elseif (!empty($GLOBALS['__wa_assistant_user'])) { $GLOBALS['__ai_recordings'][] = ['uniqueid' => $r['uniqueid'], 'file' => '', 'calldate' => $r['calldate']]; $x['gravacao'] = 'será enviada como áudio direto nesta conversa'; }
        else { $lk = audioSignedUrl($r['uniqueid']); if ($lk !== '') $x['link_gravacao'] = $lk; else $x['gravacao'] = 'existe, mas é grande demais para anexar ao WhatsApp'; }
        $rows[] = $x;
    }
    return $rows;
}

/** Ramais, filas e grupos escritos na pergunta (até 2), sem confundir com datas, horas e telefones. */
function aiExtsFromText($t, $cdr) {
    $q = mb_strtolower((string)$t, 'UTF-8');
    $q = preg_replace('#\d{1,2}/\d{1,2}(?:/\d{2,4})?|\d{1,2}\s?h(?:oras?)?(?:\s?\d{2})?(?:min)?\b|\d{1,2}:\d{2}|\bfinal\s+\d+|\bde\s+\d{4}\b|\b\d+\s*(?:dias|min(?:utos?)?|seg(?:undos?)?|vezes)\b|\b\d{1,2}\s*(?:liga\w*|chamad\w*|[úu]ltim\w*)|\b(?:dia|top|[úu]ltim[ao]s)\s+\d{1,3}\b#u', ' ; ', $q);
    $q = preg_replace('/\+?\(?\d{2,}\)?[\s.-]*\d{4,5}[\s.-]\d{4}\b|\d{7,}/', ' ; ', $q);           // telefones
    $num = []; foreach (aiDirectory($cdr) as $r) if ($r[0] !== 'contato') $num[$r[1]] = true;
    $o = [];
    if (preg_match_all('/(?<![\d.-])\d{2,6}(?!\d|-\d|[.,]\d)/', $q, $m, PREG_OFFSET_CAPTURE)) foreach ($m[0] as $x) {
        $antes = substr($q, max(0, $x[1] - 45), min(45, $x[1]));
        $dito = (bool)preg_match('/\b(?:ramal|ramais|fila|grupo)(?:\s+[^\s;]+){0,3}\s+$/u', $antes);
        // número curto (ramal 20, 21) só vale quando chamado de ramal ou ligado a outro ramal já dito ("entre o 20 e o 21")
        if (strlen($x[0]) === 2 && !$dito) $dito = isset($num[$x[0]]) && (bool)preg_match('/(?:\b(?:entre|do|com)(?:\s+o)?\s+|\d\s*(?:e|com|para|pra|,)\s*(?:o\s+)?)$/u', $antes);
        if ($dito || (strlen($x[0]) > 2 && isset($num[$x[0]]))) $o[$x[0]] = (string)$x[0];
    }
    return array_slice(array_values($o), 0, 2);
}
/** O modelo às vezes "esquece" os ramais ou refaz a busca sem eles: os que estão na pergunta sempre valem. */
function aiFixArgs($a, $when, $q, $cdr) {
    $x = aiExtsFromText($q, $cdr);
    $meu = !empty($when['meu']) && !preg_match('/meu ramal\W*(?:[ée]\W+(?:o\W+)?)?\d/iu', $q);
    if (!$meu && $x) unset($a['meu_ramal']);
    if ($x) {
        $tem = []; foreach (['extension', 'extension2', 'pessoa', 'pessoa2', 'number'] as $k) $tem[] = preg_replace('/\D/', '', (string)($a[$k] ?? ''));
        if (array_diff($x, $tem) || count($x) === 2) {
            unset($a['extension'], $a['extension2']);
            foreach (['number', 'pessoa', 'pessoa2'] as $k) if (count($x) === 2 || in_array(preg_replace('/\D/', '', (string)($a[$k] ?? '')), $x, true)) unset($a[$k]);
            if ($meu && count($x) === 1) { $a['meu_ramal'] = true; $a['extension2'] = $x[0]; }
            else { $a['extension'] = $x[0]; if (isset($x[1])) $a['extension2'] = $x[1]; }
        }
    } elseif ($meu && empty($a['extension']) && empty($a['pessoa'])) $a['meu_ramal'] = true;
    // hora exata na pergunta continua exata; quem devolve as aproximadas (identificadas) é a própria busca
    if (!empty($when['hora']) && empty($when['aprox'])) unset($a['aproximado']);
    return $a;
}

function aiSearchCalls($cdr, $a) {
    $sim = function ($v) { return $v === true || $v === 1 || $v === '1' || $v === 'true'; };
    $lim = max(1, min(30, (int)(($a['limit'] ?? 0) ?: 15)));
    // ---- quem
    $T = []; $avisos = []; $ent = [];
    if ($sim($a['meu_ramal'] ?? false) && trim((string)($a['extension'] ?? '')) === '') {
        $u = getLoggedUser(); $me = preg_replace('/\D/', '', (string)($u['extension'] ?? ''));
        if ($me === '') return ['precisa_perguntar' => 'O ramal deste usuário não está no cadastro dele. Pergunte apenas: "Qual é o número do seu ramal?" e, quando ele responder, refaça a mesma busca com extension.'];
        $a['extension'] = $me; $ent[] = 'seu ramal: ' . $me;
    }
    foreach ([['extension', true], ['extension2', true], ['pessoa', false], ['pessoa2', false], ['number', false]] as $f) {
        $r = aiResolveTarget($a[$f[0]] ?? '', $cdr, $f[1]); if (!$r) continue;
        foreach ($T as $o) if ($o['alvos'] == $r['alvos']) continue 2;      // o modelo repetiu o mesmo alvo em dois campos
        $T[] = $r; $ent[] = $r['texto']; if ($r['aviso'] !== '') $avisos[] = $r['aviso'];
    }
    foreach ($T as $r) if (!$r['alvos']) return ['resultado' => 'nada', 'entendido' => $ent, 'avisos' => $avisos, 'ligacoes' => []];
    // ---- quando
    $semData = aiChatDate($a['data'] ?? '') === '' && empty($a['days']);
    $h1 = aiChatTime($a['hora'] ?? ''); $h2 = aiChatTime($a['hora_fim'] ?? '');
    if ($h1 !== '' && $h2 !== '' && $h2 < $h1) { $z = $h1; $h1 = $h2; $h2 = $z; }
    $ultima = $sim($a['ultima'] ?? false);
    if ($ultima) $lim = 1;
    if ($semData && $ultima) $a['days'] = 90;
    list($d1, $d2, $perTxt) = aiChatRange($a, 1);
    $umDia = substr($d1, 0, 10) === substr($d2, 0, 10);
    $ponto = $h1 !== '' && $h2 === '';                                      // hora única: procura em torno dela
    $tol = $sim($a['aproximado'] ?? false) ? (substr($h1, -2) === '00' ? 60 : 30) : 2;   // "por volta das 14h" costuma incluir 14h45
    // ---- demais filtros
    $dirTxt = ['recebidas' => 'rec', 'feitas' => 'fei'][$a['direcao'] ?? ''] ?? '';
    $st = strtoupper((string)($a['disposition'] ?? '')); $dmin = max(0, (int)($a['duracao_min_seg'] ?? 0)); $dmax = max(0, (int)($a['duracao_max_seg'] ?? 0)); $soRec = $sim($a['com_gravacao'] ?? false);
    $temFiltro = $T || $h1 !== '';
    $tp = ['internas' => 'internal', 'externas' => 'external', 'todas' => 'all'][$a['tipo'] ?? ''] ?? (($T || $ponto) ? 'all' : 'external');
    if (count($T) > 1) $tp = 'all';
    $dd = !(isset($a['ocultar_repetidas']) && !$sim($a['ocultar_repetidas'])); if ($ponto) $dd = false;
    $ordem = ['maior_duracao' => 'billsec DESC, calldate DESC', 'menor_duracao' => 'billsec ASC, calldate DESC', 'antigas' => 'calldate ASC'][$a['ordem'] ?? ''] ?? 'calldate DESC';

    // Cada informação é um filtro. 'sem' = filtros deixados de fora (para descobrir QUAL não bateu): t0, t1..., dir, st, dur, rec, tipo
    $busca = function ($o) use ($cdr, $T, $dirTxt, $st, $dmin, $dmax, $soRec, $tp, $dd, $ordem) {
        $o += ['ini' => '', 'fim' => '', 'h1' => '', 'h2' => '', 'sem' => [], 'perto' => '', 'lim' => 15];
        $tem = function ($k) use ($o) { return !in_array($k, $o['sem'], true); };
        $p = [':i' => $o['ini'], ':f' => $o['fim']]; $w = ['calldate BETWEEN :i AND :f', cdrDedupCond(60, $dd && !$o['sem']), cdrTypeCond($tem('tipo') ? $tp : 'all')];
        if ($o['h1'] !== '') { $w[] = 'TIME(calldate) BETWEEN :h1 AND :h2'; $p[':h1'] = $o['h1'] . ':00'; $p[':h2'] = $o['h2'] . ':59'; }
        foreach ($T as $k => $t) if ($tem("t$k")) $w[] = aiTargetCond($t['alvos'], $k, ($k === 0 && $tem('dir')) ? $dirTxt : '', $p);
        if (!$T && $tem('dir') && $dirTxt !== '') $w[] = $dirTxt === 'rec' ? 'LENGTH(src) > 4' : 'LENGTH(dst) > 4';
        if ($tem('st')) { if ($st === 'PERDIDAS' || $st === 'NO ANSWER') $w[] = "disposition <> 'ANSWERED'"; elseif (in_array($st, ['ANSWERED', 'BUSY', 'FAILED'], true)) $w[] = "disposition = '$st'"; }
        if ($tem('dur')) { if ($dmin) $w[] = "billsec >= $dmin"; if ($dmax) $w[] = "billsec <= $dmax AND disposition = 'ANSWERED'"; }
        if ($soRec && $tem('rec')) $w[] = "recordingfile <> '' AND billsec > 0";
        $wh = implode(' AND ', $w);
        $s = $cdr->prepare("SELECT COUNT(*) t, SUM(disposition='ANSWERED') a FROM cdr WHERE $wh"); $s->execute($p); $tot = $s->fetch(PDO::FETCH_ASSOC);
        $or = $ordem; if ($o['perto'] !== '') { $or = 'ABS(TIMESTAMPDIFF(SECOND, calldate, :pt)) ASC, billsec DESC'; $p[':pt'] = $o['perto']; }
        $s = $cdr->prepare("SELECT calldate, src, dst, dstchannel, disposition, billsec, uniqueid, recordingfile FROM cdr WHERE $wh ORDER BY $or LIMIT " . (int)$o['lim']); $s->execute($p);
        return ['tot' => (int)$tot['t'], 'at' => (int)$tot['a'], 'l' => $s->fetchAll(PDO::FETCH_ASSOC)];
    };
    $ex = [];
    if ($dirTxt) $ex[] = $dirTxt === 'rec' ? 'recebidas' : 'feitas';
    if ($st !== '') $ex[] = ['ANSWERED' => 'atendidas', 'PERDIDAS' => 'não atendidas', 'NO ANSWER' => 'não atendidas', 'BUSY' => 'ocupado', 'FAILED' => 'falhou'][$st] ?? $st;
    if ($dmin) $ex[] = "com pelo menos {$dmin}s"; if ($dmax) $ex[] = "com até {$dmax}s"; if ($soRec) $ex[] = 'com gravação';
    $quando = function ($txt) use ($h1, $h2, $ponto, $tol) { return $txt . ($ponto ? ($tol > 2 ? ' por volta das ' : ' às ') . $h1 : ($h1 !== '' ? ", das $h1 às $h2" : '')); };
    $base = ['entendido' => array_merge($ent, $ex), 'periodo' => $quando($perTxt), 'filtro_aplicado' => aiDedupNote($dd) . ' Tipo: ' . cdrTypeLabel($tp) . '.']; if ($avisos) $base['avisos'] = $avisos;
    $ok = function ($r, $extra = []) use ($base, $cdr) { $rows = aiCallRows($r['l'], $cdr); return $extra + $base + ['resultado' => 'exato', 'total_encontrado' => $r['tot'], 'atendidas' => $r['at'], 'mostrando' => count($rows), 'ligacoes' => $rows]; };
    $hm = function ($m) use ($h1) { $t = strtotime('2000-01-02 ' . $h1); $x = $t + $m * 60; return date('Y-m-d', $x) < '2000-01-02' ? '00:00' : (date('Y-m-d', $x) > '2000-01-02' ? '23:59' : date('H:i', $x)); };
    $j1 = $ponto ? $hm(-$tol) : $h1; $j2 = $ponto ? $hm($tol) : $h2;
    $perto = ($ponto && $umDia) ? substr($d1, 0, 10) . " $h1:30" : '';

    // 1) exatamente o que foi pedido
    $r = $busca(['ini' => $d1, 'fim' => $d2, 'h1' => $j1, 'h2' => $j2, 'perto' => $perto, 'lim' => $lim]);
    if ($r['l']) return $ok($r);
    // 2) não disse o dia: amplia o período sozinho em vez de responder "não achei"
    if ($semData && $temFiltro) foreach ([7, 30, 90] as $n) {
        list($e1, $e2) = aiChatRange(['days' => $n], 1);
        $r = $busca(['ini' => $e1, 'fim' => $e2, 'h1' => $j1, 'h2' => $j2, 'lim' => min($lim, 10)]);
        if ($r['l']) return $ok($r, ['periodo' => $quando("últimos $n dias"), 'instrucao' => "Hoje não há nenhuma; a busca foi ampliada para os últimos $n dias. Diga isso ao usuário."]);
    }
    // 3) alguma informação não bateu: tira UM filtro por vez, descobre qual foi e já monta a frase ("achei isto, mas não aquilo")
    $txH = $h1 === '' ? '' : ($ponto ? ($tol > 2 ? 'por volta das ' : 'às ') . $h1 : "entre $h1 e $h2");
    $curto = function ($t) { return preg_match('/^".*?" = (?:contato \d+ \((.*)\)|((?:ramal|fila|grupo) \d+ \(.*?\)))$/u', $t, $m) ? ($m[1] !== '' ? $m[1] : $m[2]) : preg_replace('/^(".*?") = .*$/u', '$1', $t); };
    $nmT = array_map(function ($t) use ($curto) { return $curto($t['texto']); }, $T);
    // artigo certo: "do ramal 204", "com a fila 5001", "de Marcos"
    $art = function ($n, $prep) { $g = preg_match('/^(ramal|grupo|número)/u', $n) ? 'o' : (preg_match('/^fila/u', $n) ? 'a' : ''); if ($g === '') return ($prep === 'entre' ? '' : $prep . ' ') . $n; return ($prep === 'de' ? 'd' . $g : ($prep === 'entre' ? $g : $prep . ' ' . $g)) . ' ' . $n; };
    $exTx = ['dir' => $dirTxt === 'rec' ? 'recebida' : ($dirTxt ? 'feita' : ''), 'st' => ['ANSWERED' => 'atendida', 'PERDIDAS' => 'não atendida', 'NO ANSWER' => 'não atendida', 'BUSY' => 'com ocupado', 'FAILED' => 'com falha'][$st] ?? '',
             'dur' => trim(($dmin ? "de pelo menos {$dmin}s" : '') . ($dmax ? " de até {$dmax}s" : '')), 'rec' => $soRec ? 'com gravação' : '', 'tipo' => (!empty($a['tipo']) && $a['tipo'] !== 'todas' && $tp !== 'all') ? substr($a['tipo'], 0, -1) : ''];
    // descreve o pedido sem as partes indicadas
    $desc = function ($sem) use ($nmT, $exTx, $txH, $perTxt, $art) {
        $q = 'ligação'; foreach ($exTx as $k => $v) if ($v !== '' && !in_array($k, $sem, true)) $q .= ' ' . $v;
        $n = []; foreach ($nmT as $k => $v) if (!in_array("t$k", $sem, true)) $n[] = $v;
        if (count($n) > 1) $q .= ' entre ' . implode(' e ', array_map(function ($v) use ($art) { return $art($v, 'entre'); }, $n)); elseif ($n) $q .= ' ' . $art($n[0], 'de');
        if (!in_array('dia', $sem, true)) $q .= ' ' . (strpos($perTxt, 'dia ') === 0 ? 'no ' : (strpos($perTxt, 'últimos') === 0 ? 'nos ' : '')) . $perTxt;
        if ($txH !== '' && !in_array('hora', $sem, true)) $q .= ', ' . $txH;
        return $q;
    };
    $tent = [];                                                             // [filtro que sai, texto do que não bateu]
    foreach ($exTx as $k => $v) if ($v !== '') $tent[] = [$k, $v];
    if (count($T) > 1) foreach ($nmT as $k => $v) $tent[] = ["t$k", $art($v, 'com')];
    if ($h1 !== '') $tent[] = ['hora', $txH];
    if (count($T) === 1 && $h1 !== '') $tent[] = ['t0', $art($nmT[0], 'de')];
    $grupos = []; $vistos = []; $ref = $perto !== '' ? $perto : ($umDia && $h1 !== '' ? substr($d1, 0, 10) . " $h1:00" : '');
    $prov = [];
    foreach ($tent as $q) {
        if ($prov && $q[0] === 'hora') break;
        $semH = $q[0] === 'hora'; $f = $ponto && $q[0][0] === 't' && $q[0] !== 'tipo' ? max(5, $tol) : $tol;
        if ($q[0] === 't0' && count($T) === 1 && $grupos) continue;         // já achou algo da pessoa pedida: não mistura com ligações de outros
        $r = $busca(['ini' => $d1, 'fim' => $d2, 'h1' => $semH ? '' : ($ponto ? $hm(-$f) : $h1), 'h2' => $semH ? '' : ($ponto ? $hm($f) : $h2), 'sem' => $semH ? [] : [$q[0]], 'perto' => $ref, 'lim' => 3]);
        $nv = []; foreach ($r['l'] as $x) if (!isset($vistos[$x['uniqueid']])) { $vistos[$x['uniqueid']] = true; $nv[] = $x; }
        if (!$nv) continue;
        $rows = aiCallRows($nv, $cdr); $um = count($rows) === 1; $qt = max(count($rows), $r['tot']);
        // Começa sempre pelo que ACHOU; a diferença vem depois, em uma frase só ("não achei... mas achei..." confunde)
        $x = $rows[0]; $quem = $art(aiQuem($x['origem'], $cdr), 'de') . ' para ' . $art(aiQuem($x['destino'], $cdr), 'entre') . (isset($x['atendida_por']) ? ' (atendida por ' . $x['atendida_por'] . ')' : '');
        $dd1 = substr($x['data'], 0, 10); $hh1 = substr($x['data'], 11); $alvo = $q[0][0] === 't' && $q[0] !== 'tipo';
        if ($alvo && count($T) > 1) $fr = $um ? "Achei esta ligação, no dia $dd1 às $hh1. Só um detalhe: ela foi $quem, e não " . $q[1] . '.' : 'Achei ' . $qt . ' ligações ' . preg_replace('/^ligação /u', '', $desc([$q[0]])) . '. Só um detalhe: nenhuma foi ' . $q[1] . '.';
        elseif ($alvo) $fr = "Nesse horário a ligação que existe é outra: às $hh1, $quem. " . ucfirst($q[1]) . ' não há nenhuma ' . ($umDia ? 'nesse dia.' : 'nesse período.');
        elseif ($semH) $fr = $um ? 'Achei a ' . $desc(['hora']) . ", só que foi às $hh1, e não $txH." : 'Achei ' . $qt . ' ligações ' . trim(preg_replace('/^ligação/u', '', $desc(['hora']))) . ", só que em outro horário, e não $txH." . ($ponto ? " A mais próxima foi às $hh1." : '');
        else {
            $dif = $q[0] !== 'st' ? ($um ? 'ela não é ' : 'nenhuma é ') . $q[1] : ($st === 'ANSWERED' ? ($um ? 'ela não foi atendida' : 'nenhuma foi atendida') : (in_array($st, ['PERDIDAS', 'NO ANSWER'], true) ? ($um ? 'ela foi atendida' : 'todas foram atendidas') : ($um ? 'ela não ficou ' : 'nenhuma ficou ') . $q[1]));
            $fr = ($um ? 'Achei a ' . $desc([$q[0]]) : 'Achei ' . $qt . ' ligações ' . trim(preg_replace('/^ligação/u', '', $desc([$q[0]])))) . ', só que ' . $dif . '.';
        }
        $grupos[] = ['frase' => $fr, 'nao_bateu' => $q[1], 'ligacoes' => $rows];
        // mesmo dia e hora, com um dos dois ramais: quase sempre é ELA. Não polui com mais nada
        if ($ponto && $umDia && count($T) > 1 && $q[0][0] === 't' && $q[0] !== 'tipo') { $prov[] = array_pop($grupos); continue; }
        if (count($grupos) >= 2) break;
    }
    if ($prov) {   // se os dois ramais tinham ligação naquele momento, mostra as duas, a mais próxima do horário primeiro
        $dist = function ($g) use ($ref) { return abs(DateTime::createFromFormat('d/m/Y H:i:s', $g['ligacoes'][0]['data'])->getTimestamp() - strtotime($ref)); };
        usort($prov, function ($x, $y) use ($dist) { return $dist($x) - $dist($y); }); $grupos = array_slice($prov, 0, 2);
    }
    // nenhuma combinação "todas menos uma": cada pessoa/ramal sozinho no período
    if (!$grupos && count($T) > 1) foreach ($T as $k => $t) {
        $sem = array_keys(array_filter($exTx)); foreach ($T as $z => $_) if ($z !== $k) $sem[] = "t$z";
        $r = $busca(['ini' => $d1, 'fim' => $d2, 'sem' => $sem, 'perto' => $ref, 'lim' => 2]);
        if ($r['l']) $grupos[] = ['frase' => ucfirst($art($nmT[$k], 'de')) . ' achei estas ligações no período, só que diferentes do que você pediu.', 'nao_bateu' => 'os demais filtros', 'ligacoes' => aiCallRows($r['l'], $cdr)];
    }
    if ($grupos) return $base + ['resultado' => 'parcial', 'total_encontrado' => 0, 'achados' => $grupos,
        'instrucao' => 'Achou, mas uma informação do pedido é diferente. Para cada item de achados escreva a "frase" exatamente como está, seguida da tabela só com as ligacoes daquele item. NÃO comece com "não achei" nem repita o pedido. Não junte os itens, não mostre outras ligações e não faça outra busca.'];
    // 4) nada no dia: conta em que outros dias houve, sem misturar as listas
    $o = $base + ['resultado' => 'nada', 'total_encontrado' => 0, 'ligacoes' => []]; $dias = [];
    if ($T) {
        $r = $busca(['ini' => date('Y-m-d 00:00:00', strtotime($d1) - 15 * 86400), 'fim' => date('Y-m-d 23:59:59', strtotime($d2) + 15 * 86400), 'sem' => ['dir', 'st', 'dur', 'rec', 'tipo'], 'perto' => substr($d1, 0, 10) . ' 12:00:00', 'lim' => 30]);
        foreach ($r['l'] as $x) { $k = date('d/m/Y', strtotime($x['calldate'])); $dias[$k] = ($dias[$k] ?? 0) + 1; }
    }
    if ($dias) $o['outros_dias_com_ligacoes'] = array_slice($dias, 0, 4, true);
    $o['nao_existe'] = 'Não achei ' . $desc([]) . '.';
    if ($dias) $o['frase'] = 'Achei ligação ' . (count($nmT) > 1 ? 'entre ' . implode(' e ', array_map(function ($v) use ($art) { return $art($v, 'entre'); }, $nmT)) : $art($nmT[0], 'de')) . ', mas em outro dia: ' . implode(', ', array_map(function ($k, $v) { return $k . ' (' . $v . ')'; }, array_keys($o['outros_dias_com_ligacoes']), $o['outros_dias_com_ligacoes'])) . '. Quer ver?';
    $o['instrucao'] = 'Diga nao_existe' . ($dias ? ' e depois a frase' : '') . ($dias ? '; não liste ligações de outro dia sem o usuário aceitar.' : ' e sugira conferir o número, o ramal ou a data.');
    return $o;
}

/** Quem mais ligou, qual ramal mais atendeu, horários e dias de pico. */
function aiCallsRanking($cdr, $a) {
    list($d1, $d2, $per) = aiChatRange($a, 7);
    $por = $a['por'] ?? 'numero'; $p = [':i' => $d1, ':f' => $d2]; $w = "calldate BETWEEN :i AND :f AND " . cdrDedupCond(60, true) . ' AND ' . cdrTypeCond(['internas' => 'internal', 'todas' => 'all'][$a['tipo'] ?? ''] ?? 'external');
    if (($a['disposition'] ?? '') === 'ANSWERED') $w .= " AND disposition = 'ANSWERED'"; elseif (in_array($a['disposition'] ?? '', ['PERDIDAS', 'NO ANSWER'], true)) $w .= " AND disposition <> 'ANSWERED'";
    $dir = []; foreach (aiDirectory($cdr) as $r) $dir[$r[0] === 'contato' ? 'c' . substr($r[1], -8) : 'r' . $r[1]] = $r[2];
    $s = $cdr->prepare("SELECT calldate, src, dst, channel, dstchannel, disposition, billsec FROM cdr WHERE $w ORDER BY calldate DESC LIMIT 50000"); $s->execute($p);
    $feitas = ($a['direcao'] ?? '') === 'feitas'; $rep = []; $g = []; $em = getExtensionsMap(); $ds = ['dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb'];
    while ($r = $s->fetch(PDO::FETCH_ASSOC)) {
        if ($por === 'hora') $k = date('H', strtotime($r['calldate'])) . 'h';
        elseif ($por === 'dia') $k = date('d/m/Y', strtotime($r['calldate'])) . ' (' . $ds[(int)date('w', strtotime($r['calldate']))] . ')';
        elseif ($por === 'ramal') {
            $k = isset($em[$r['src']]) ? $r['src'] : (preg_match('#/(\d{2,6})[-@]#', (string)$r['dstchannel'], $m) && isset($em[$m[1]]) ? $m[1] : (isset($em[$r['dst']]) ? $r['dst'] : ''));
            if ($k === '') continue; $k .= ' (' . ($dir['r' . $k] ?? '') . ')';
        } else {
            $k = $feitas ? $r['dst'] : $r['src']; if (strlen($k) < 5) continue;      // "quem mais ligou" = só quem ligou para a empresa
            $f8 = substr(preg_replace('/\D/', '', $k), -8); $k = $rep[$f8] ?? ($rep[$f8] = $k);   // mesmo cliente com/sem zero, DDD ou 9
            $c = $dir['c' . substr(preg_replace('/\D/', '', $k), -8)] ?? ''; if ($c !== '') $k .= " ($c)";
        }
        if (!isset($g[$k])) $g[$k] = ['quem' => (string)$k, 'chamadas' => 0, 'atendidas' => 0, 'conversa_seg' => 0, 'mais_recente' => date('d/m/Y H:i', strtotime($r['calldate']))];
        $g[$k]['chamadas']++; if ($r['disposition'] === 'ANSWERED') $g[$k]['atendidas']++; $g[$k]['conversa_seg'] += (int)$r['billsec'];
    }
    usort($g, function ($x, $y) { return $y['chamadas'] - $x['chamadas']; });
    return ['periodo' => $per, 'por' => $por, 'total_diferentes' => count($g), 'ranking' => array_slice($g, 0, max(1, min(20, (int)(($a['limit'] ?? 0) ?: 10))))];
}

/** Clientes que ligaram, não foram atendidos e até agora ninguém falou com eles. */
function aiMissedWithoutReturn($cdr, $a) {
    list($d1, $d2, $per) = aiChatRange($a, 1);
    $s = $cdr->prepare("SELECT calldate, src, dst, disposition FROM cdr WHERE calldate BETWEEN :i AND :f AND LENGTH(src) > 4 ORDER BY calldate"); $s->execute([':i' => $d1, ':f' => $d2]);
    $m = [];
    while ($r = $s->fetch(PDO::FETCH_ASSOC)) {
        $k = substr(preg_replace('/\D/', '', $r['src']), -8); if ($k === '') continue;
        if ($r['disposition'] === 'ANSWERED') continue;
        if (!isset($m[$k])) $m[$k] = ['numero' => $r['src'], 'tentativas' => 0, 't' => []];
        $m[$k]['ult'] = $r['calldate']; $m[$k]['destino'] = $r['dst'];
        if (!$m[$k]['t'] || strtotime($r['calldate']) - end($m[$k]['t']) > 60) { $m[$k]['tentativas']++; $m[$k]['t'][] = strtotime($r['calldate']); }   // tocou em vários ramais = uma tentativa
    }
    if ($m) {   // conversa atendida (em qualquer sentido) no mesmo momento ou depois da última tentativa
        $s = $cdr->prepare("SELECT calldate, src, dst FROM cdr WHERE calldate >= :i AND disposition = 'ANSWERED' AND billsec > 0 AND (LENGTH(src) > 4 OR LENGTH(dst) > 4)"); $s->execute([':i' => $d1]);
        while ($r = $s->fetch(PDO::FETCH_ASSOC)) foreach (['src', 'dst'] as $c) { $k = substr(preg_replace('/\D/', '', $r[$c]), -8); if (isset($m[$k]) && strtotime($r['calldate']) >= strtotime($m[$k]['ult']) - 60) unset($m[$k]); }
    }
    $nm = []; foreach (aiDirectory($cdr) as $r) $nm[$r[0] === 'contato' ? 'c' . substr($r[1], -8) : 'r' . $r[1]] = $r[2];
    $out = []; foreach (array_reverse($m, true) as $k => $x) $out[] = ['numero' => $x['numero'], 'nome' => $nm['c' . $k] ?? '', 'tentativas' => $x['tentativas'], 'ultima_tentativa' => date('d/m/Y H:i:s', strtotime($x['ult'])), 'ligou_para' => $x['destino'] . (isset($nm['r' . $x['destino']]) ? ' (' . $nm['r' . $x['destino']] . ')' : '')];
    usort($out, function ($p, $q) { return strcmp(date('YmdHis', DateTime::createFromFormat('d/m/Y H:i:s', $q['ultima_tentativa'])->getTimestamp()), date('YmdHis', DateTime::createFromFormat('d/m/Y H:i:s', $p['ultima_tentativa'])->getTimestamp())); });
    return ['periodo' => $per, 'criterio' => 'Clientes que ligaram e não foram atendidos, e depois disso não houve conversa com eles (nem ligando de novo, nem retorno nosso).', 'total' => count($out), 'clientes' => array_slice($out, 0, 25)];
}
