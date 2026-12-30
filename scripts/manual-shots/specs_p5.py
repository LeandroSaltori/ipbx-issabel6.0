from specs_common import *
F = {}
def add(sec, titulo, *figs): F[(sec, titulo)] = list(figs)
add('dashboard', 'Sincronização de ramais e filas',
  fig('d5-sync', 'index.php?module=ramais&action=editar_nome', 'Em Ramais & Atendentes: nome e tipo vêm da central; o resto é seu.', ['Número e nome do atendente: vêm da central.', 'Permissões e WhatsApp: ficam como você configurou.'],
      [m(1, t='^RAMAL$', up=0, pos='tl'), m(2, t='PERDIDAS EXT', up=1, pos='t')], minw=700))
add('dashboard', 'Desempenho (telas lentas)',
  fig('d6-perf', 'index.php?module=configuracoes&action=logs', 'Aba Desempenho em Logs & Diagnósticos.', ['Aba Desempenho: telas e chamadas que demoraram mais de 1,5 s, com o tempo de cada etapa.'],
      [m(1, t='Desempenho', closest='[class*="rounded"]', pos='tl')], steps=[('clicktext', 'Desempenho'), ('wait', 1200)], minw=700, tol=0.2))
add('whatsapp', 'Chamadas perdidas: quando avisar',
  fig('w1-perd', 'index.php?module=configuracoes&action=api', 'Aba 4, Avisos e teste de envio.', ['Aba 4: Avisos e teste de envio.', 'Limites de chamada perdida (duração mínima, etc.) ajustáveis aqui.'],
      [m(1, t='4. Avisos', up=1, pos='tl'), m(2, t='Perdida', up=2, pos='tl')], steps=[('clicktext', '4. Avisos'), ('wait', 1000)], minw=700))
add('assistente', 'Privacidade',
  fig('as10-priv', 'index.php?module=configuracoes&action=chat_ia', 'Conversas do Assistente IA (só administradores).', ['Escolha um usuário para ler as conversas dele; cada consulta fica registrada no log de ações.', 'A conversa: o que ele perguntou e o que o assistente respondeu.'],
      [m(1, sel='a[href*="usuario="]', pos='tl'), m(2, t='Qual foi a última ligação do Carlos', closest='[class*="col-span"]', pos='tl')], minw=700))
add('config', 'Status da Integração',
  fig('c26-st', 'index.php?module=configuracoes&action=status', 'Topo da tela Status da Integração.', ['Resumo: quantas partes estão OK, em Atenção, com Falha ou desativadas.', 'Verificar de novo refaz todos os testes na hora.', 'Tentar consertar sozinho: roda os reparos automáticos.', 'Copiar relatório para o suporte: copia o diagnóstico, sem senhas.'],
      [m(1, t='^\\d+ OK$', up=1, pos='tl', nocrop=0), m(2, t='Verificar de novo', pos='b'), m(3, t='Tentar consertar', pos='l'), m(4, t='Copiar relatório para', pos='l')], minw=1000, vp=(1440, 900)),
  fig('c26-lista', 'index.php?module=configuracoes&action=status', 'Cada parte do sistema em uma linha, com o resultado.', ['Grupo: Central, Bancos de dados, Gravações, WhatsApp, IA, E-mail e Rotinas.', 'Nome da parte e uma frase explicando o que foi encontrado.', 'Resultado: OK, Atenção, Falha ou Desativado.'],
      [m(1, t='^CENTRAL \\(PABX\\)$', pos='tl'), m(2, t='^AMI', up=1, pos='l'), m(3, t='^OK$', pos='t'), dict(n=4, sel='.__nada')][:3], vp=(1440, 1000), clip=(255, 230, 1185, 420)))