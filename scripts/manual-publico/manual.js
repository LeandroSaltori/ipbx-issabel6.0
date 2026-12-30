/* Manual publico: menu no celular, busca (sem acento, Ctrl+K) e imagem ampliada. Sem dependencias. */
(function () {
  var D = document, B = D.body, raiz = B.dataset.raiz, q = D.getElementById('q'), res = D.getElementById('res'), abre = D.querySelector('.abre'), menu = D.getElementById('menu'), sel = -1;
  abre.addEventListener('click', function () { var o = B.classList.toggle('menu'); abre.setAttribute('aria-expanded', o ? 'true' : 'false'); });
  menu.addEventListener('click', function (e) { var t = e.target.dataset && e.target.dataset.tudo; if (t) menu.querySelectorAll('details').forEach(function (d) { d.open = t === '1'; }); });
  var on = menu.querySelector('[aria-current]'); if (on && menu.scrollHeight > menu.clientHeight) menu.scrollTop = Math.max(0, on.offsetTop - menu.clientHeight / 3);
  function norm(s) { return s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, ''); }
  var I = null;
  function idx() { if (!I) I = (window.MANUAL || []).map(function (a) { return { a: a, t: norm(a.t), x: norm(a.x) }; }); return I; }
  function trecho(a, x, w) {
    var i = x.indexOf(w), s = D.createElement('small'); if (i < 0 || x.length !== a.x.length) { s.textContent = a.s; return s; }
    var ini = Math.max(0, i - 40); s.append((ini ? '…' : '') + a.x.slice(ini, i)); var m = D.createElement('mark'); m.textContent = a.x.slice(i, i + w.length); s.append(m, a.x.slice(i + w.length, i + 70) + '…'); return s;
  }
  function busca() {
    var v = norm(q.value.trim()); res.textContent = ''; sel = -1; if (v.length < 2) { res.hidden = true; return; }
    var ps = v.split(/\s+/), r = [];
    idx().forEach(function (o) { var p = 0; for (var k = 0; k < ps.length; k++) { var w = ps[k]; if (o.t.indexOf(w) >= 0) p += 10; else if (o.x.indexOf(w) >= 0) p += 1; else return; } if (o.t.indexOf(v) >= 0) p += 20; r.push([p, o]); });
    r.sort(function (a, b) { return b[0] - a[0]; });
    r.slice(0, 12).forEach(function (y) { var a = D.createElement('a'); a.href = raiz + y[1].a.g + '/'; a.append(y[1].a.t, trecho(y[1].a, y[1].x, ps[0])); res.append(a); });
    if (!r.length) { var n = D.createElement('p'); n.textContent = 'Nada encontrado para "' + q.value.trim() + '". Tente outra palavra.'; res.append(n); }
    res.hidden = false;
  }
  q.addEventListener('input', busca); q.addEventListener('focus', busca);
  q.addEventListener('keydown', function (e) {
    var l = res.querySelectorAll('a'); if (!l.length) return;
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); sel = (sel + (e.key === 'ArrowDown' ? 1 : -1) + l.length) % l.length; l.forEach(function (a, i) { a.classList.toggle('sel', i === sel); }); l[sel].scrollIntoView({ block: 'nearest' }); }
    else if (e.key === 'Enter') { e.preventDefault(); location.href = l[Math.max(0, sel)].href; }
  });
  D.addEventListener('keydown', function (e) { if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); q.focus(); q.select(); } if (e.key === 'Escape') { res.hidden = true; B.classList.remove('menu'); } });
  D.addEventListener('click', function (e) {
    if (!e.target.closest('.busca')) res.hidden = true;
    var z = e.target.closest('.zoom'); if (!z || e.ctrlKey || e.metaKey || !window.HTMLDialogElement) return;
    e.preventDefault(); var d = D.createElement('dialog'), i = D.createElement('img'); i.src = z.href; i.alt = z.firstChild.alt; d.append(i); B.append(d); d.addEventListener('click', function () { d.close(); }); d.addEventListener('close', function () { d.remove(); }); d.showModal();
  });
})();
