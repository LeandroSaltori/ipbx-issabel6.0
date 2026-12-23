<?php
if (!defined('IPBX_PANEL')) { http_response_code(404); exit; } // acesso direto pela URL e proibido
/**
 * Baixar gravação, igual em todas as telas: o arquivo é buscado pela própria página e salvo com o nome da gravação.
 * Não usa o gerenciador de downloads do navegador para buscar o arquivo (era ele que salvava "get_audio.php" com erro) e, se não houver
 * áudio, mostra o motivo na tela em vez de um download quebrado.
 */
?>
<script>
(function () {
  function aviso(t, m, k) {
    if (document.querySelector('dialog[open]') || typeof window.showToastNotification !== 'function') { alert(t + '\n' + m); return; }   // o aviso ficaria atrás da janela aberta
    window.showToastNotification(t, m, k);
  }
  window.ipbxBaixarGravacao = async function (url, el) {
    if (el && el.dataset.busy) return;
    if (el) { el.dataset.busy = '1'; el.style.opacity = '.5'; }
    try {
      var r = await fetch(url, {credentials: 'same-origin', cache: 'no-store'});
      var tp = r.headers.get('Content-Type') || '';
      if (!r.ok || /text\/|json/.test(tp)) {
        aviso('Gravação indisponível', r.status === 404 ? 'Esta chamada não tem gravação: não foi atendida ou o arquivo de áudio não existe mais na central.' : (r.status === 401 || r.status === 403 || r.redirected ? 'Sua sessão expirou ou você não tem permissão. Entre de novo no painel.' : 'A central não conseguiu entregar o arquivo (código ' + r.status + ').'), 'warning');
        return;
      }
      var b = await r.blob();
      var nome = ((r.headers.get('Content-Disposition') || '').match(/filename="?([^";]+)"?/) || [])[1] || 'gravacao.wav';
      var a = document.createElement('a'); a.href = URL.createObjectURL(b); a.download = nome; a.setAttribute('data-ok', '1');
      document.body.appendChild(a); a.click(); a.remove();
      setTimeout(function () { URL.revokeObjectURL(a.href); }, 60000);
    } catch (e) { aviso('Falha ao baixar', 'A conexão com a central foi interrompida. Tente de novo.', 'error'); }
    finally { if (el) { delete el.dataset.busy; el.style.opacity = ''; } }
  };
  document.addEventListener('click', function (e) {
    var a = e.target.closest ? e.target.closest('a[href*="get_audio.php"],a[href*="action=download_audio"]') : null;
    if (!a || e.button || a.hasAttribute('data-ok')) return;
    e.preventDefault(); window.ipbxBaixarGravacao(a.href, a);
  }, true);
  // Players das tabelas: o menu "Transferir" do navegador salvava "get_audio.php"; sai o menu e entra um botão Baixar que funciona
  function ajusta(raiz) {
    (raiz.querySelectorAll ? raiz.querySelectorAll('audio[controls]') : []).forEach(function (au) {
      if (au.dataset.dl || au.dataset.nodl) return;
      var s = au.getAttribute('src') || (au.querySelector('source') || {getAttribute: function () { return ''; }}).getAttribute('src') || '';
      if (!/get_audio\.php\?uid=|action=stream_audio/.test(s)) return;
      au.dataset.dl = '1'; au.setAttribute('controlsList', 'nodownload');
      var a = document.createElement('a'); a.href = s.replace('action=stream_audio', 'action=download_audio') + (s.indexOf('get_audio.php') >= 0 ? '&download=1' : '');
      a.title = 'Baixar gravação'; a.className = 'inline-block align-top ml-1 px-1.5 py-1 rounded bg-slate-800 text-slate-300 text-[11px]'; a.innerHTML = '<i class="fa-solid fa-download"></i>';
      au.insertAdjacentElement('afterend', a);
    });
  }
  function ini() { ajusta(document); new MutationObserver(function (l) { l.forEach(function (m) { m.addedNodes.forEach(function (n) { if (n.nodeType === 1) ajusta(n.parentNode || n); }); }); }).observe(document.body, {childList: true, subtree: true}); }
  if (document.body) ini(); else document.addEventListener('DOMContentLoaded', ini);
})();
</script>
