<?php
if (!defined('IPBX_PANEL')) { http_response_code(404); exit; } // acesso direto pela URL e proibido: so o index.php (com login) carrega esta tela
/**
 * IPbx Prisma - Instalar softphone (MicroSIP): dados prontos do ramal para copiar, link da última versão e MicroSIP.ini pronto.
 */
$ext_rows = [];
try { $ext_rows = $db->query("SELECT extension, agent_name FROM extensions_config ORDER BY CAST(extension AS INTEGER)")->fetchAll(PDO::FETCH_ASSOC); } catch (Exception $e) {}
?>
<div class="space-y-5">
    <div class="bg-slate-900/90 border border-slate-800 rounded-2xl p-5">
        <h2 class="text-lg font-extrabold text-white flex items-center gap-2"><i class="fa-solid fa-headset text-brand-400"></i> Instalar softphone (MicroSIP)</h2>
        <p class="text-xs text-slate-400 mt-1">Escolha o ramal e o painel mostra tudo pronto para configurar o MicroSIP no computador do cliente: servidor, usuário, senha (lida direto da central), diretório de usuários e o link da versão mais nova.</p>
    </div>
    <div class="bg-slate-900/90 border border-slate-800 rounded-2xl p-5 space-y-3">
        <h3 class="text-sm font-extrabold text-white flex items-center gap-2"><i class="fa-solid fa-link text-brand-400"></i> Instalador para o cliente (ele digita só o ramal)</h3>
        <p class="text-xs text-slate-400">Mande o link abaixo ao cliente. Ele baixa um arquivo, abre, digita o número do ramal e o MicroSIP se instala e se configura sozinho. Para ninguém conseguir a senha de um ramal só adivinhando o número, a instalação só funciona enquanto estiver <b>liberada</b>.</p>
        <div class="flex items-center gap-2"><input id="sp-link" readonly class="flex-1 px-2.5 py-1.5 bg-slate-950 border border-slate-800 rounded-lg text-white font-mono text-xs" value="">
            <button type="button" id="sp-link-copy" class="px-2.5 py-1.5 bg-brand-600 hover:bg-brand-500 text-white rounded-lg text-xs font-bold">Copiar link</button></div>
        <div class="flex flex-wrap items-center gap-2">
            <span id="sp-open-state" class="text-xs font-bold text-slate-300">Carregando...</span>
            <button type="button" class="sp-open px-3 py-1.5 bg-emerald-600 hover:bg-emerald-500 text-white rounded-lg text-xs font-bold" data-min="60">Liberar por 1 hora</button>
            <button type="button" class="sp-open px-3 py-1.5 bg-slate-700 hover:bg-slate-600 text-white rounded-lg text-xs font-bold" data-min="480">Liberar por 8 horas</button>
            <button type="button" class="sp-open px-3 py-1.5 bg-rose-700 hover:bg-rose-600 text-white rounded-lg text-xs font-bold" data-min="0">Fechar agora</button>
            <label class="text-xs text-slate-300 flex items-center gap-1.5 ml-2"><input type="checkbox" id="sp-always"> Deixar sempre liberado (menos seguro)</label>
        </div>
    </div>
    <div class="bg-slate-900/90 border border-slate-800 rounded-2xl p-5 space-y-4">
        <div class="flex flex-wrap items-end gap-3">
            <div>
                <label class="block text-[10px] uppercase tracking-wider text-slate-400 mb-1">Ramal</label>
                <select id="sp-ext" class="px-3 py-2 bg-slate-950 border border-slate-800 rounded-lg text-white text-sm">
                    <option value="">Selecione...</option>
                    <?php foreach ($ext_rows as $r): ?>
                    <option value="<?php echo htmlspecialchars($r['extension']); ?>"><?php echo htmlspecialchars($r['extension'] . (trim((string)$r['agent_name']) !== '' ? ' - ' . $r['agent_name'] : '')); ?></option>
                    <?php endforeach; ?>
                </select>
            </div>
            <button type="button" id="sp-go" class="px-4 py-2 bg-brand-600 hover:bg-brand-500 text-white rounded-lg text-sm font-bold">Mostrar dados do ramal</button>
        </div>
        <div id="sp-msg" class="hidden p-3 rounded-xl text-xs font-bold"></div>
        <div id="sp-out" class="hidden space-y-4">
            <div class="grid gap-3 md:grid-cols-2" id="sp-fields"></div>
            <div class="flex flex-wrap gap-2">
                <a id="sp-dl-ini" href="#" class="px-3 py-2 bg-emerald-600 hover:bg-emerald-500 text-white rounded-lg text-xs font-bold"><i class="fa-solid fa-file-arrow-down"></i> Baixar MicroSIP.ini pronto</a>
                <a id="sp-dl-exe" href="#" target="_blank" rel="noopener" class="px-3 py-2 bg-slate-700 hover:bg-slate-600 text-white rounded-lg text-xs font-bold"><i class="fa-brands fa-windows"></i> Baixar MicroSIP (instalador)</a>
                <a id="sp-dl-zip" href="#" target="_blank" rel="noopener" class="px-3 py-2 bg-slate-700 hover:bg-slate-600 text-white rounded-lg text-xs font-bold"><i class="fa-solid fa-file-zipper"></i> Versão portátil (.zip)</a>
            </div>
            <p id="sp-ver" class="text-[11px] text-slate-400"></p>
            <div class="bg-slate-950 border border-slate-800 rounded-xl p-4 text-xs text-slate-300 space-y-1.5">
                <div class="font-bold text-white mb-1">Alternativa manual (só se o instalador não puder ser usado)</div>
                <div>1. Baixe e instale o MicroSIP pelo botão acima (instalador).</div>
                <div>2. Feche o MicroSIP se ele abrir sozinho. Pressione <b>Windows + R</b>, digite <span class="font-mono text-brand-300">%AppData%\MicroSIP</span> e dê Enter.</div>
                <div>3. Copie o <b>MicroSIP.ini</b> baixado aqui para essa pasta (substitua o existente) e abra o MicroSIP. Ele já abre registrado e com os atalhos.</div>
                <div>4. Se preferir digitar na mão: Menu &gt; Adicionar conta e preencha com os campos acima (a presença publicada fica desmarcada).</div>
            </div>
        </div>
    </div>
</div>
<script>
(function () {
    const $ = (id) => document.getElementById(id);
    function msg(t, ok) { const b = $('sp-msg'); b.className = 'p-3 rounded-xl text-xs font-bold ' + (ok ? 'bg-emerald-500/10 text-emerald-300 border border-emerald-500/30' : 'bg-rose-500/10 text-rose-300 border border-rose-500/30'); b.textContent = t; b.classList.remove('hidden'); }
    function field(label, value, secret) {
        const d = document.createElement('div'); d.className = 'bg-slate-950 border border-slate-800 rounded-xl p-3';
        const l = document.createElement('div'); l.className = 'text-[10px] uppercase tracking-wider text-slate-400 mb-1'; l.textContent = label;
        const row = document.createElement('div'); row.className = 'flex items-center gap-2';
        const i = document.createElement('input'); i.readOnly = true; i.value = value; i.type = secret ? 'password' : 'text';
        i.className = 'flex-1 px-2.5 py-1.5 bg-slate-900 border border-slate-800 rounded-lg text-white font-mono text-xs';
        row.appendChild(i);
        if (secret) { const e = document.createElement('button'); e.type = 'button'; e.className = 'px-2.5 py-1.5 bg-slate-700 hover:bg-slate-600 text-white rounded-lg text-xs font-bold'; e.textContent = 'Ver'; e.onclick = () => { i.type = i.type === 'password' ? 'text' : 'password'; e.textContent = i.type === 'password' ? 'Ver' : 'Ocultar'; }; row.appendChild(e); }
        const c = document.createElement('button'); c.type = 'button'; c.className = 'px-2.5 py-1.5 bg-brand-600 hover:bg-brand-500 text-white rounded-lg text-xs font-bold'; c.textContent = 'Copiar';
        c.onclick = async () => { try { await navigator.clipboard.writeText(value); } catch (e) { const t = document.createElement('textarea'); t.value = value; document.body.appendChild(t); t.select(); document.execCommand('copy'); t.remove(); } c.textContent = 'Copiado'; setTimeout(() => c.textContent = 'Copiar', 1500); };
        row.appendChild(c); d.appendChild(l); d.appendChild(row); return d;
    }
    async function spOpen(body) {
        try {
            const d = await (await fetch('index.php?api_action=softphone_open', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body || {}) })).json();
            if (!d.success) { $('sp-open-state').textContent = 'Erro: ' + (d.error || 'falha'); return; }
            $('sp-always').checked = !!d.always;
            const el = $('sp-open-state');
            el.textContent = d.always ? 'Instalação: SEMPRE LIBERADA' : (d.open ? 'Instalação: LIBERADA até ' + d.until : 'Instalação: FECHADA');
            el.className = 'text-xs font-bold ' + (d.open ? 'text-emerald-300' : 'text-slate-300');
        } catch (e) { $('sp-open-state').textContent = 'Erro: ' + e.message; }
    }
    $('sp-link').value = location.origin + location.pathname.replace(/\/[^\/]*$/, '/') + 'softphone.php';
    $('sp-link-copy').onclick = async function () { try { await navigator.clipboard.writeText($('sp-link').value); } catch (e) { $('sp-link').select(); document.execCommand('copy'); } this.textContent = 'Copiado'; setTimeout(() => this.textContent = 'Copiar link', 1500); };
    document.querySelectorAll('.sp-open').forEach(b => b.onclick = () => spOpen({ minutes: parseInt(b.dataset.min, 10) }));
    $('sp-always').onchange = function () { spOpen({ always: this.checked }); };
    spOpen({});
    $('sp-go').onclick = async function () {
        const ext = $('sp-ext').value; if (!ext) { msg('Escolha um ramal.', false); return; }
        this.disabled = true; $('sp-out').classList.add('hidden'); $('sp-msg').classList.add('hidden');
        try {
            const d = await (await fetch('index.php?api_action=softphone_info&ext=' + encodeURIComponent(ext), { credentials: 'same-origin' })).json();
            if (!d.success) { msg('Erro: ' + (d.error || 'falha ao consultar a central'), false); return; }
            const f = $('sp-fields'); f.innerHTML = '';
            [['Servidor / Domínio', d.host], ['Usuário', d.ext], ['Nome de exibição', d.name || d.ext], ['Diretório de usuários', d.directory]].forEach(a => f.appendChild(field(a[0], a[1], false)));
            f.appendChild(field('Senha do ramal', d.secret, true));
            $('sp-dl-ini').href = 'index.php?api_action=softphone_ini&ext=' + encodeURIComponent(ext);
            $('sp-dl-exe').href = d.microsip.exe; $('sp-dl-zip').href = d.microsip.zip;
            $('sp-ver').textContent = 'MicroSIP ' + d.microsip.version + (d.microsip.live ? ' (versão mais nova encontrada hoje no site oficial).' : ' (não foi possível consultar o site oficial agora; confira a versão mais nova em microsip.org/downloads).');
            $('sp-out').classList.remove('hidden');
        } catch (e) { msg('Erro: ' + e.message, false); } finally { this.disabled = false; }
    };
})();
</script>
