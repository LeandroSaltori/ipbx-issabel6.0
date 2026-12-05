from specs_common import *
F = {}
def add(sec, titulo, *figs): F[(sec, titulo)] = list(figs)
add('assistente', 'Auditoria de IA: como a central lê e avalia uma ligação',
  fig('a11-audit', 'index.php?module=relatorios&action=ia_analytics', 'Tela de Auditoria de IA, com o botão que processa as chamadas e o que configura as palavras-chave.',
      ['Processar Auditoria Global: transcreve e analisa as chamadas pendentes do período.', 'Configurar palavras: abre a lista de Riscos, Tópicos e Checklist.'],
      [m(1, sel='#btn-run-global-ai', pos='tl'), m(2, sel='button[onclick*="dlg-ia-rules"]', pos='tl')], minw=900),
  fig('a11-palavras', 'index.php?module=relatorios&action=ia_analytics', 'Janela de palavras-chave da auditoria (abaixo de Tópicos fica o Checklist, que forma a nota de qualidade).',
      ['Riscos: palavras que viram alerta.', 'Tópicos: palavras que classificam o assunto.', 'Salvar: vale na hora, inclusive para as chamadas já analisadas.'],
      [m(1, t='Riscos / Red Flags', pos='tl'), m(2, t='Tópicos / Assuntos', pos='tl'), m(3, t='Salvar', pos='tl')],
      steps=[('js', "document.getElementById('dlg-ia-rules').showModal()"), ('wait', 800)], minw=800))
add('ramais', 'Autoatendimento do ramal: Não Perturbe e desvios',
  fig('r9-desvios', 'index.php?module=ramais&action=editar_nome&aba=desvios', 'Aba Não Perturbe & Desvios, com Não Perturbe e os três desvios de cada ramal.',
      ['Aba Não Perturbe & Desvios, dentro de Ramais & Atendentes.', 'Não Perturbe: marque para o ramal parar de tocar.', 'Desvios: número para onde a chamada vai (sempre, se ocupado, se indisponível).', 'Salvar a linha do ramal.'],
      [m(1, t='Não Perturbe & Desvios', pos='tl'), m(2, t='^Não Perturbe$', pos='tl'), m(3, t='Desvio Incondicional', pos='tl'), m(4, sel='button[onclick*="afSave"]', pos='tl')], minw=900))
add('config', 'Mapa do Sistema',
  fig('c31-mapa', 'index.php?module=configuracoes&action=mapa', 'Mapa do Sistema.', ['Cada prédio é um arquivo do painel; a altura mostra o tamanho e a cor, a área.'], [m(1, sel='iframe, canvas, svg', pos='tl')], minw=900))
