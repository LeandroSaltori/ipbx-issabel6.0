<?php
/**
 * Manual PUBLICO do IPbx Prisma: transforma a Central de Ajuda do painel em paginas estaticas (HTML/CSS/JS + imagens).
 * Fonte unica: src/front_api/pabx_panel/includes/manual.php e manual_figuras.php. Nao precisa de painel, login nem PHP no site.
 *
 * Uso:  php gerar.php <pasta de saida> [--url=https://www.prismatelecom.com/ajuda/] [--data=AAAA-MM-DD]
 * A pasta de saida e recriada por inteiro (artigo ou imagem que saiu do manual sai do site tambem).
 * Se achar marca concorrente, dado que parece real, imagem faltando ou manual pequeno demais, sai com erro e NAO mexe na saida.
 */
if (PHP_SAPI !== 'cli') exit;
$saida = ''; $url = 'https://www.prismatelecom.com/ajuda/'; $data = '';
foreach (array_slice($argv, 1) as $a) {
    if (strpos($a, '--url=') === 0) $url = rtrim(substr($a, 6), '/') . '/';
    elseif (strpos($a, '--data=') === 0) $data = substr($a, 7);
    else $saida = rtrim($a, '/');
}
if ($saida === '' || basename($saida) !== 'ajuda') { fwrite(STDERR, "Informe a pasta de saida; ela precisa se chamar 'ajuda'.\n"); exit(2); }
$P = dirname(__DIR__, 2) . '/src/front_api/';
$man = require $P . 'pabx_panel/includes/manual.php'; $figs = require $P . 'pabx_panel/includes/manual_figuras.php';
$erros = []; $h = function ($s) { return htmlspecialchars((string)$s, ENT_QUOTES, 'UTF-8'); };
$slug = function ($s) {
    $s = strtr(mb_strtolower($s, 'UTF-8'), ['á'=>'a','à'=>'a','â'=>'a','ã'=>'a','é'=>'e','ê'=>'e','í'=>'i','ó'=>'o','ô'=>'o','õ'=>'o','ú'=>'u','ü'=>'u','ç'=>'c']);
    return trim(preg_replace('/[^a-z0-9]+/', '-', preg_replace('/\s*\([^)]*\)/', '', $s)), '-');
};
// a tela de login nao aparece no site (docs/04-regras-de-conteudo.md do repositorio do site)
$semLogin = ['i4-login', 'i7-login', 'i8-login', 'i9-tema', 'c9-login', 'c14-sessao'];
// ---- junta tudo ----
$arts = []; $usados = []; $imgs = [];
foreach ($man as $s) foreach ($s['itens'] as $it) {
    $g = $it['slug'] ?? $slug($it['t']); if (isset($usados[$g])) $g = $slug($s['id']) . '-' . $g; if (isset($usados[$g])) $erros[] = "endereco repetido: $g"; $usados[$g] = 1;
    $im = []; $k = $s['id'] . '|' . $it['t'];
    if (!empty($figs[$k])) $im = $figs[$k]; elseif (!empty($it['img'])) $im[] = ['f' => $it['img'], 'c' => ''];
    foreach (($it['imgs'] ?? []) as $x) if (is_array($x)) $im[] = $x;
    $im = array_values(array_filter($im, function ($x) use ($semLogin) { return !in_array(basename($x['f'], '.png'), $semLogin, true); }));
    foreach ($im as $x) { if (!is_file($P . 'img/' . $x['f'])) $erros[] = "imagem faltando em \"{$it['t']}\": {$x['f']}"; $imgs[$x['f']] = 1; }
    $arts[] = ['s' => $s, 'it' => $it, 'g' => $g, 'im' => $im];
}
if (count($arts) < 60) $erros[] = 'manual com so ' . count($arts) . ' artigos (esperado 60 ou mais)';
$nimg = function ($f) { return str_replace('/', '-', preg_replace('#^manual/(fig/)?#', '', $f)); };
$tam = function ($f) use ($P) { $t = @getimagesize($P . 'img/' . $f); return $t ? $t : [0, 0]; };
$campos = function ($it) { $o = []; foreach (($it['campos'] ?? []) as $c => $x) { if (is_array($x)) { $c = (string)($x[0] ?? ''); $x = (string)($x[1] ?? ''); } $o[] = [$c, $x]; } return $o; };
$WA = 'https://wa.me/551637027844';
// ---- moldura das paginas ----
$menu = function ($atual, $r) use ($man, $arts, $h) {
    $o = '';
    foreach ($man as $s) {
        $aberto = false; $l = '';
        foreach ($arts as $a) if ($a['s']['id'] === $s['id']) { $on = $a['g'] === $atual; $aberto = $aberto || $on; $l .= '<a href="' . $r . $a['g'] . '/"' . ($on ? ' aria-current="page"' : '') . '>' . $h($a['it']['t']) . '</a>'; }
        $o .= '<details' . ($aberto ? ' open' : '') . '><summary>' . $h($s['titulo']) . '</summary>' . $l . '</details>';
    }
    return $o;
};
$pag = function ($r, $titulo, $desc, $canon, $atual, $miolo, $toc) use ($h, $menu, $url, $data, $WA) {
    $dt = $data ? 'Manual atualizado em ' . date('d/m/Y', strtotime($data)) . '.' : '';
    return '<!DOCTYPE html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
    . '<title>' . $h($titulo) . '</title><meta name="description" content="' . $h($desc) . '"><link rel="canonical" href="' . $h($url . $canon) . '">'
    . '<meta property="og:title" content="' . $h($titulo) . '"><meta property="og:description" content="' . $h($desc) . '"><meta property="og:type" content="article"><meta property="og:locale" content="pt_BR"><meta property="og:url" content="' . $h($url . $canon) . '"><meta name="theme-color" content="#0a0e1a">'
    . '<link rel="icon" type="image/png" href="' . $r . 'img/icone.png"><link rel="preconnect" href="https://fonts.googleapis.com"><link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Albert+Sans:wght@400;500;600;700&amp;family=Exo+2:wght@600;700;800&amp;display=swap"><link rel="stylesheet" href="' . $r . 'estilo.css"></head>'
    . '<body data-raiz="' . $r . '"><a class="pular" href="#conteudo">Ir para o conteúdo</a>'
    . '<header class="topo"><button type="button" class="abre" aria-label="Abrir o menu do manual" aria-expanded="false" aria-controls="menu"><span></span></button><a class="marca" href="' . $r . '"><img src="' . $r . 'img/logo.png" alt="Prisma Telecom" height="30"><b>Central de Ajuda</b></a>'
    . '<div class="busca"><input id="q" type="search" placeholder="Buscar no manual" aria-label="Buscar no manual" autocomplete="off"><kbd>Ctrl K</kbd><div id="res" role="listbox" hidden></div></div><a class="site" href="' . $r . '../">Ir para o site</a></header>'
    . '<div class="grade"><nav id="menu" aria-label="Assuntos do manual"><div class="todos"><button type="button" data-tudo="1">Expandir tudo</button><button type="button" data-tudo="0">Recolher tudo</button></div>' . $menu($atual, $r) . '</nav><main id="conteudo">' . $miolo . '</main><aside>' . $toc . '</aside></div>'
    . '<footer><div><p><b>Não achou o que procurava?</b> Fale com a equipe da Prisma.</p><p><a class="bt" href="' . $WA . '" target="_blank" rel="noopener">WhatsApp (16) 3702-7844</a> <a href="mailto:prisma@prismatelecom.com">prisma@prismatelecom.com</a></p><p class="nota">IPbx Prisma. ' . $dt . ' As imagens usam dados de exemplo.</p></div></footer>'
    . '<script src="' . $r . 'busca.js" defer></script><script src="' . $r . 'manual.js" defer></script></body></html>';
};
$paginas = [];
// ---- inicio ----
$m = '<h1>Central de Ajuda IPbx Prisma</h1><p class="lead">Tudo o que você pode fazer no painel da sua central, explicado passo a passo e com imagens. Escolha um assunto ou use a busca.</p>';
foreach ($man as $s) {
    $m .= '<h2 id="' . $h($s['id']) . '">' . $h($s['titulo']) . '</h2><ul class="cartoes">';
    foreach ($arts as $a) if ($a['s']['id'] === $s['id']) { $d = trim((string)($a['it']['d'] ?? '')); if ($d === '') $d = (string)($a['it']['passos'][0] ?? ''); if (mb_strlen($d) > 92) $d = preg_replace('/\s+\S*$/u', '', mb_substr($d, 0, 90)) . '…'; $m .= '<li><a href="' . $a['g'] . '/"><b>' . $h($a['it']['t']) . '</b><span>' . $h($d) . '</span></a></li>'; }
    $m .= '</ul>';
}
$toc = '<b>Assuntos</b>'; foreach ($man as $s) $toc .= '<a href="#' . $h($s['id']) . '">' . $h($s['titulo']) . '</a>';
$paginas['index.html'] = $pag('./', 'Central de Ajuda IPbx Prisma | Prisma Telecom', 'Manual do IPbx Prisma: ramais, filas, relatórios, gravações, WhatsApp e assistente, passo a passo e com imagens.', '', '', $m, $toc);
// ---- artigos ----
$idx = [];
foreach ($arts as $n => $a) {
    $it = $a['it']; $t = []; $d = trim((string)($it['d'] ?? ''));
    $m = '<p class="trilha"><a href="../">Central de Ajuda</a> › <a href="../#' . $h($a['s']['id']) . '">' . $h($a['s']['titulo']) . '</a></p><h1>' . $h($it['t']) . '</h1>' . ($d !== '' ? '<p class="lead">' . $h($d) . '</p>' : '');
    if (!empty($it['aviso'])) { $t[] = ['Aviso', 'aviso']; $m .= '<div class="caixa aviso" id="aviso"><b>Aviso</b>' . $h($it['aviso']) . '</div>'; }
    if ($a['im']) {
        $t[] = ['Veja na tela', 'tela']; $m .= '<h2 id="tela">Veja na tela</h2>';
        foreach ($a['im'] as $ix => $im) {
            $z = $tam($im['f']); $src = '../img/' . $nimg($im['f']);
            $m .= '<figure><a class="zoom" href="' . $src . '"><img src="' . $src . '" width="' . $z[0] . '" height="' . $z[1] . '" alt="' . $h($im['c'] ?: $it['t']) . '" loading="' . ($ix ? 'lazy' : 'eager') . '"></a><figcaption><b>Figura ' . ($ix + 1) . '.</b> ' . $h($im['c'] ?: $it['t']) . '</figcaption>';
            if (!empty($im['n'])) { $m .= '<ol class="legenda">'; foreach ($im['n'] as $ni => $nt) $m .= '<li><b>' . ($ni + 1) . '</b><span>' . $h($nt) . '</span></li>'; $m .= '</ol>'; }
            $m .= '</figure>';
        }
    }
    if (!empty($it['passos'])) { $t[] = ['Passo a passo', 'passos']; $m .= '<h2 id="passos">Passo a passo</h2><ol class="passos">'; foreach ($it['passos'] as $p) $m .= '<li>' . $h($p) . '</li>'; $m .= '</ol>'; }
    if ($c = $campos($it)) { $t[] = ['Campos', 'campos']; $m .= '<h2 id="campos">Campos</h2><table><thead><tr><th>Campo</th><th>Para que serve</th></tr></thead><tbody>'; foreach ($c as $x) $m .= '<tr><td>' . $h($x[0]) . '</td><td>' . $h($x[1]) . '</td></tr>'; $m .= '</tbody></table>'; }
    if (!empty($it['dica'])) { $t[] = ['Dica', 'dica']; $m .= '<div class="caixa dica" id="dica"><b>Dica</b>' . $h($it['dica']) . '</div>'; }
    $ant = $arts[$n - 1] ?? null; $prox = $arts[$n + 1] ?? null;
    $m .= '<nav class="seq" aria-label="Outros artigos">' . ($ant ? '<a href="../' . $ant['g'] . '/"><small>← Anterior</small>' . $h($ant['it']['t']) . '</a>' : '<span></span>') . ($prox ? '<a class="dir" href="../' . $prox['g'] . '/"><small>Próximo →</small>' . $h($prox['it']['t']) . '</a>' : '<span></span>') . '</nav>';
    $toc = count($t) > 1 ? '<b>Nesta página</b>' : ''; if ($toc) foreach ($t as $x) $toc .= '<a href="#' . $x[1] . '">' . $x[0] . '</a>';
    $desc = $d !== '' ? $d : implode(' ', array_slice($it['passos'] ?? [$it['t']], 0, 2)); if (mb_strlen($desc) > 155) $desc = preg_replace('/\s+\S*$/u', '', mb_substr($desc, 0, 153)) . '…';
    $paginas[$a['g'] . '/index.html'] = $pag('../', $it['t'] . ' | Ajuda IPbx Prisma', $desc, $a['g'] . '/', $a['g'], $m, $toc);
    $tx = [$d, $it['aviso'] ?? '', $it['dica'] ?? '', implode(' ', $it['passos'] ?? [])]; foreach ($c as $x) $tx[] = $x[0] . ' ' . $x[1]; foreach ($a['im'] as $im) $tx[] = ($im['c'] ?? '') . ' ' . implode(' ', $im['n'] ?? []);
    $kw = trim(preg_replace('/\S*(issabel|zpro|uazapi)\S*/i', '', (string)($it['kw'] ?? '')));
    $idx[] = ['g' => $a['g'], 't' => $it['t'], 's' => $a['s']['titulo'], 'x' => trim(preg_replace('/\s+/', ' ', implode(' ', $tx) . ' ' . $kw))];
}
$paginas['busca.js'] = 'window.MANUAL=' . json_encode($idx, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . ';';
$sm = '<?xml version="1.0" encoding="UTF-8"?>' . "\n" . '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'; foreach (array_merge([''], array_map(function ($a) { return $a['g'] . '/'; }, $arts)) as $u) $sm .= '<url><loc>' . $h($url . $u) . '</loc></url>';
$paginas['sitemap.xml'] = $sm . '</urlset>';
$paginas['estilo.css'] = file_get_contents(__DIR__ . '/estilo.css'); $paginas['manual.js'] = file_get_contents(__DIR__ . '/manual.js');
// ---- conferencias: nada disso pode ir para o publico ----
$proib = '/issabel|uazapi|zpro|z-pro|elastix|freepbx|free\s?pbx|3cx|vitalpbx|fusionpbx|sangoma|digium|vicidial|asternic|goto\s?connect|ringcentral|aircall/i';
foreach ($paginas as $f => $c) {
    $puro = html_entity_decode(strip_tags(str_replace('<', ' <', $c)), ENT_QUOTES, 'UTF-8') . ' ' . $f;
    if (preg_match($proib, $c . ' ' . $f, $x)) $erros[] = "marca proibida em $f: {$x[0]}";
    if (preg_match('/\b\d{3}\.\d{3}\.\d{3}-\d{2}\b/', $puro, $x)) $erros[] = "parece CPF em $f: {$x[0]}";
    if (preg_match_all('/[\w.+-]+@[\w-]+(\.[\w-]+)+/', $puro, $x)) foreach ($x[0] as $e) if (!preg_match('/@(prismatelecom\.com|(sua)?empresa\.com(\.br)?|exemplo\.com(\.br)?|dominio\.com(\.br)?)$/i', $e) || (stripos($e, '@prismatelecom.com') && $e !== 'prisma@prismatelecom.com')) $erros[] = "e-mail real em $f: $e";
    if (preg_match_all('/\b(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\b/', $puro, $x, PREG_SET_ORDER)) foreach ($x as $e) if (!preg_match('/^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|0\.0\.0\.0|192\.0\.2\.|198\.51\.100\.|203\.0\.113\.|200\.10\.20\.)/', $e[0])) $erros[] = "IP publico em $f: {$e[0]}";
    if (preg_match('/\b(gsk_|sk-|AIza|ghp_|github_pat_)[\w-]{12,}/', $c, $x)) $erros[] = "parece chave de API em $f";
    if (preg_match('/[\w-]+\.(ipbxprisma\.cloud|ddns\.net|ddns\.com\.br)/i', $puro, $x) && !preg_match('/^(cliente|suaempresa|pbx)\./i', $x[0])) $erros[] = "endereco de central em $f: {$x[0]}";
}
foreach ($figs as $k => $v) { $tt = explode('|', $k, 2)[1]; $ok = false; foreach ($arts as $a) if ($a['s']['id'] . '|' . $a['it']['t'] === $k) $ok = true; if (!$ok) $erros[] = "figura de artigo que nao existe mais: $k"; }
if ($erros) { fwrite(STDERR, "NAO PUBLICADO:\n - " . implode("\n - ", array_unique($erros)) . "\n"); exit(1); }
$semimg = array_filter($arts, function ($a) { return !$a['im']; }); foreach ($semimg as $a) echo "aviso: artigo sem imagem: {$a['it']['t']}\n";
// ---- grava: monta ao lado e troca de uma vez ----
$tmp = $saida . '.novo'; exec('rm -rf ' . escapeshellarg($tmp)); mkdir($tmp . '/img', 0755, true);
foreach ($paginas as $f => $c) { if (!is_dir(dirname("$tmp/$f"))) mkdir(dirname("$tmp/$f"), 0755, true); if (file_put_contents("$tmp/$f", $c) === false) { fwrite(STDERR, "falha ao gravar $f\n"); exit(1); } }
foreach (array_keys($imgs) as $f) if (!copy($P . 'img/' . $f, "$tmp/img/" . $nimg($f))) { fwrite(STDERR, "falha ao copiar $f\n"); exit(1); }
copy($P . 'img/logo-prisma.png', "$tmp/img/logo.png"); copy($P . 'img/triangulo-prisma.png', "$tmp/img/icone.png");
exec('rm -rf ' . escapeshellarg($saida)); rename($tmp, $saida);
echo 'Manual gerado: ' . count($arts) . ' artigos, ' . count($imgs) . " imagens, em $saida\n";
