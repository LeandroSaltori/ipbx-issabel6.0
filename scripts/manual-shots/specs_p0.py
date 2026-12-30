"""Telas inteiras (img/manual/tela-*.png) usadas pelo manual no campo 'imgs', e figuras de artigos gerais."""
from specs_common import *
from specs_p3 import CHAT, D7
F = {}
def add(sec, titulo, *figs): F[(sec, titulo)] = list(figs)
def tela(id, url, steps=None, **k): return dict({'id': id, 'url': 'index.php?module=' + url, 'c': '', 'n': [], 'marks': [], 'steps': steps or [], 'tela': 1, 'vp': (1366, 820), 'full': 1}, **k)
TELAS = [
 tela('tela-dashboard', 'dashboard', D30), tela('tela-manual', 'manual&action=view'), tela('tela-ramais-painel', 'ramais&action=fop'), tela('tela-ramais-nomes', 'ramais&action=editar_nome'),
 tela('tela-filas-aovivo', 'filas&action=realtime'), tela('tela-filas-fluxograma', 'filas&action=flowchart'), tela('tela-wa-regras', 'whatsapp&action=regras'), tela('tela-wa-historico', 'whatsapp&action=historico', D7),
 tela('tela-wa-disparo', 'whatsapp&action=disparos'), tela('chat-envios-agendados', 'whatsapp&action=disparos', vp=(1366, 1060)), tela('tela-agenda', 'whatsapp&action=contatos'), tela('tela-cdr', 'relatorios&action=cdr_gravacoes', D7),
 tela('tela-rel-filas', 'relatorios&action=relatorio_filas', D7), tela('tela-rel-graficos', 'relatorios&action=graphic_reports', D7), tela('tela-rel-geral', 'relatorios&action=relatorio_geral', D7), tela('tela-rel-ia', 'relatorios&action=ia_analytics', D7),
 tela('pesquisa-1-relatorio', 'relatorios&action=pesquisa', [('clicktext', 'Tudo'), ('wait', 1800)], vp=(1366, 1060)), tela('tela-usuarios', 'configuracoes&action=usuarios'),
 dict(tela('chat-ligacao', 'dashboard', CHAT(('me', 'Ligação do ramal 204 com o cliente Carlos Almeida hoje às 9h42'), ('bot', 'Encontrei a ligação:<div class="ai-card" style="border:1px solid #475569;border-radius:12px;padding:10px;margin:8px 0;display:grid;grid-template-columns:90px 1fr;gap:6px"><b>Data e Hora</b><span>15/12/2026 09:42:11</span><b>Origem</b><span>Carlos Almeida</span><b>Destino</b><span>204 (Ana Costa)</span><b>Status</b><span>Atendida</span><b>Duração</b><span>3m 12s</span><b>Gravação</b><span class="ai-rec"><button type="button" class="ai-rec-play">▶ Ouvir</button> <a class="ai-rec-dl">⬇ Baixar</a></span></div>Quer ouvir a gravação?'))), full=0, marks=[m(0, sel='#ai-chat-head', nobox=1, pos='zz'), m(1, sel='.ai-rec-play', pos='t'), m(2, sel='.ai-rec-dl', pos='t'), m(0, sel='.ai-msg.bot:last-child', nobox=1, pos='zz')], minw=620, vp=(1440, 900)),
]
add('config', 'Supervisionar chamadas (escutar, sussurrar, intervir e derrubar)',
  fig('c32-sup', 'index.php?module=ramais&action=fop', 'Cartão de um ramal em ligação, no Painel do Operador.', ['Ramal em chamada e com quem está falando.', 'Botões do ramal: passe o mouse para ver o nome de cada um (Escuta, Sussurro, Interpolação e Desconectar).'],
      [m(1, t='^201$', closest='[class*="rounded"]', pos='tl'), m(2, sel='button[title*="Discar para Ramal"]', up=2, pos='b')], minw=560, delay=3000))
add('config', 'Atualizações automáticas do sistema',
  fig('c33-nov', 'index.php?module=dashboard', 'O que mudou aparece em Novidades, no rodapé do menu.', ['Novidades: a bolinha avisa quando há algo que você ainda não viu.'], [m(1, t='^\\s*Novidades', closest='a,button', pos='r')], minw=520))
