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
    <div class="bg-slate-900/90 border border-slate-800 rounded-2xl p-5 space-y-4">
        <h3 class="text-sm font-extrabold text-white flex items-center gap-2"><i class="fa-solid fa-link text-brand-400"></i> Link de instalação para o cliente</h3>
        <p class="text-xs text-slate-400">O cliente abre o link, baixa o arquivo, dá dois cliques e o MicroSIP se instala e se configura sozinho, sem digitar nada. O link do ramal não expira e pode ser usado de novo (reinstalar, trocar de computador). Se ele cair em mãos erradas, use <b>Gerar novo link</b>: o anterior para de funcionar.</p>
        <div class="bg-slate-950 border border-slate-800 rounded-xl p-3 text-xs text-slate-300 space-y-1">
            <div><b class="text-white">Passo 1.</b> Confira o endereço da central usado pelo softphone (abaixo) e clique em Salvar endereço. Só precisa na primeira vez.</div>
            <div><b class="text-white">Passo 2.</b> Escolha o ramal do cliente.</div>
            <div><b class="text-white">Passo 3.</b> Clique em Gerar link do instalador.</div>
            <div><b class="text-white">Passo 4.</b> Clique em Baixar Prisma Softphone (para instalar agora, por exemplo conectado na máquina do cliente) ou em Copiar link / Enviar pelo WhatsApp (para o cliente instalar sozinho).</div>
        </div>
        <div>
            <label class="block text-[10px] uppercase tracking-wider text-slate-400 mb-1">1. Endereço da central usado pelo softphone</label>
            <div class="flex items-center gap-2"><input id="sp-server" class="w-72 px-2.5 py-1.5 bg-slate-950 border border-slate-800 rounded-lg text-white font-mono text-xs" placeholder="ex.: cliente.ipbxprisma.cloud ou 192.168.0.251">
                <button type="button" id="sp-server-save" class="px-2.5 py-1.5 bg-slate-700 hover:bg-slate-600 text-white rounded-lg text-xs font-bold">Salvar endereço</button></div>
            <p class="text-[11px] text-slate-500 mt-1">A porta SIP do ramal (5060, 5066, 5096...) é lida da própria central, você não precisa digitar. É o servidor que vai no MicroSIP e no link. Use o domínio da central (nuvem) ou o IP interno (central na rede do cliente).</p>
        </div>
        <div class="flex flex-wrap items-end gap-3">
            <div>
                <label class="block text-[10px] uppercase tracking-wider text-slate-400 mb-1">2. Ramal</label>
                <select id="sp-ext" class="px-3 py-2 bg-slate-950 border border-slate-800 rounded-lg text-white text-sm">
                    <option value="">Selecione...</option>
                    <?php foreach ($ext_rows as $r): ?>
                    <option value="<?php echo htmlspecialchars($r['extension']); ?>"><?php echo htmlspecialchars($r['extension'] . (trim((string)$r['agent_name']) !== '' ? ' - ' . $r['agent_name'] : '')); ?></option>
                    <?php endforeach; ?>
                </select>
            </div>
            <button type="button" id="sp-gen" class="px-4 py-2 bg-brand-600 hover:bg-brand-500 text-white rounded-lg text-sm font-bold">3. Gerar link do instalador</button>
        </div>
        <div id="sp-msg" class="hidden p-3 rounded-xl text-xs font-bold"></div>
        <div id="sp-linkbox" class="hidden space-y-2">
            <div class="flex items-center gap-2"><input id="sp-link" readonly class="flex-1 px-2.5 py-1.5 bg-slate-950 border border-slate-800 rounded-lg text-white font-mono text-xs">
                <button type="button" id="sp-link-copy" class="px-2.5 py-1.5 bg-brand-600 hover:bg-brand-500 text-white rounded-lg text-xs font-bold">Copiar link</button></div>
            <div class="flex flex-wrap gap-2">
                <a id="sp-dl-inst" href="#" class="px-3 py-2 bg-emerald-600 hover:bg-emerald-500 text-white rounded-lg text-xs font-bold"><i class="fa-solid fa-download"></i> 4. Baixar Prisma Softphone</a>
                <a id="sp-wa" href="#" target="_blank" rel="noopener" class="px-3 py-2 bg-emerald-800 hover:bg-emerald-700 text-white rounded-lg text-xs font-bold"><i class="fa-brands fa-whatsapp"></i> Enviar pelo WhatsApp</a>
                <button type="button" id="sp-regen" class="px-3 py-2 bg-rose-700 hover:bg-rose-600 text-white rounded-lg text-xs font-bold">Gerar novo link</button>
            </div>
            <p class="text-[11px] text-slate-500">Depois de baixar, abra o arquivo <b>Instalar-Prisma-Softphone</b>. Se o Windows mostrar o aviso azul, clique em Mais informações e depois em Executar assim mesmo.</p>
        </div>
    </div>
    <details class="bg-slate-900/90 border border-slate-800 rounded-2xl p-5 space-y-4">
        <summary class="cursor-pointer text-sm font-bold text-slate-300">Configuração manual (só para o suporte)</summary>
        <div class="flex flex-wrap items-end gap-3">
            <p class="text-xs text-slate-400">Use só se o instalador acima não servir. Aqui o programa é o MicroSIP comum, sem a marca e sem configuração automática. Escolha o ramal acima e os dados dele aparecem aqui.</p>
            <button type="button" id="sp-go" style="display:none" class="px-4 py-2 bg-brand-600 hover:bg-brand-500 text-white rounded-lg text-sm font-bold">Mostrar dados do ramal</button>
        </div>
        <div id="sp-out" class="hidden space-y-4">
            <div class="grid gap-3 md:grid-cols-2" id="sp-fields"></div>
            <div class="flex flex-wrap gap-2">
                <a id="sp-dl-ini" href="#" class="px-3 py-2 bg-emerald-600 hover:bg-emerald-500 text-white rounded-lg text-xs font-bold"><i class="fa-solid fa-file-arrow-down"></i> Baixar MicroSIP.ini pronto</a>
                <a id="sp-dl-exe" href="#" target="_blank" rel="noopener" class="px-3 py-2 bg-slate-700 hover:bg-slate-600 text-white rounded-lg text-xs font-bold"><i class="fa-brands fa-windows"></i> MicroSIP comum (instalador)</a>
                <a id="sp-dl-zip" href="#" target="_blank" rel="noopener" class="px-3 py-2 bg-slate-700 hover:bg-slate-600 text-white rounded-lg text-xs font-bold"><i class="fa-solid fa-file-zipper"></i> MicroSIP comum (.zip)</a>
            </div>
            <p id="sp-ver" class="text-[11px] text-slate-400"></p>
            <div class="bg-slate-950 border border-slate-800 rounded-xl p-4 text-xs text-slate-300 space-y-1.5">
                <div class="font-bold text-white mb-1">Alternativa manual (dados do ramal para digitar no MicroSIP)</div>
                <div>1. Baixe e instale o MicroSIP pelo botão acima (instalador).</div>
                <div>2. Feche o MicroSIP se ele abrir sozinho. Pressione <b>Windows + R</b>, digite <span class="font-mono text-brand-300">%AppData%\MicroSIP</span> e dê Enter.</div>
                <div>3. Copie o <b>MicroSIP.ini</b> baixado aqui para essa pasta (substitua o existente) e abra o MicroSIP. Ele já abre registrado e com os atalhos.</div>
                <div>4. Se preferir digitar na mão: Menu &gt; Adicionar conta e preencha com os campos acima (a presença publicada fica desmarcada).</div>
            </div>
        </div>
    </details>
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
    async function spLink(body) {
        const d = await (await fetch('index.php?api_action=softphone_link', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body || {}) })).json();
        return d;
    }
    function spShowLink(d) {
        if (!d.link) { $('sp-linkbox').classList.add('hidden'); return; }
        $('sp-link').value = d.link; $('sp-linkbox').classList.remove('hidden'); $('sp-dl-inst').href = d.link + '&dl=1';
        $('sp-wa').href = 'https://wa.me/?text=' + encodeURIComponent('Olá! Para instalar o telefone no seu computador, abra este link, baixe o arquivo e dê dois cliques nele: ' + d.link);
    }
    spLink({}).then(d => { if (d.server) $('sp-server').value = d.server; });
    $('sp-server-save').onclick = async function () { const d = await spLink({ server: $('sp-server').value, ext: $('sp-ext').value }); if (d.server) $('sp-server').value = d.server; spShowLink(d); this.textContent = 'Salvo'; setTimeout(() => this.textContent = 'Salvar endereço', 1500); };
    $('sp-ext').addEventListener('change', function () { $('sp-linkbox').classList.add('hidden'); if (this.value) $('sp-go').click(); else $('sp-out').classList.add('hidden'); });
    $('sp-gen').onclick = async function () { if (!$('sp-ext').value) { alert('Escolha o ramal primeiro.'); return; } spShowLink(await spLink({ ext: $('sp-ext').value })); };
    $('sp-regen').onclick = async function () { if (!confirm('Gerar um novo link? O link anterior deste ramal deixa de funcionar.')) return; spShowLink(await spLink({ ext: $('sp-ext').value, regen: true })); };
    $('sp-link-copy').onclick = async function () { try { await navigator.clipboard.writeText($('sp-link').value); } catch (e) { $('sp-link').select(); document.execCommand('copy'); } this.textContent = 'Copiado'; setTimeout(() => this.textContent = 'Copiar link', 1500); };
    $('sp-go').onclick = async function () {
        const ext = $('sp-ext').value; if (!ext) { msg('Escolha o ramal no passo 2.', false); return; }
        this.disabled = true; $('sp-out').classList.add('hidden'); $('sp-msg').classList.add('hidden');
        try {
            const d = await (await fetch('index.php?api_action=softphone_info&ext=' + encodeURIComponent(ext), { credentials: 'same-origin' })).json();
            if (!d.success) { msg('Erro: ' + (d.error || 'falha ao consultar a central'), false); return; }
            const f = $('sp-fields'); f.innerHTML = '';
            [['Servidor SIP (com porta)', d.host + (d.port ? ':' + d.port : '')], ['Domínio', d.host], ['Usuário', d.ext], ['Nome de exibição', d.name || d.ext], ['Diretório de usuários', d.directory]].forEach(a => f.appendChild(field(a[0], a[1], false)));
            f.appendChild(field('Senha do ramal', d.secret, true));
            $('sp-dl-ini').href = 'index.php?api_action=softphone_ini&ext=' + encodeURIComponent(ext);
            $('sp-dl-exe').href = d.microsip.exe; $('sp-dl-zip').href = d.microsip.zip;
            $('sp-ver').textContent = 'MicroSIP ' + d.microsip.version + (d.microsip.live ? ' (versão mais nova encontrada hoje no site oficial).' : ' (não foi possível consultar o site oficial agora; confira a versão mais nova em microsip.org/downloads).');
            $('sp-out').classList.remove('hidden');
        } catch (e) { msg('Erro: ' + e.message, false); } finally { this.disabled = false; }
    };
})();
</script>
