from specs_common import *
# Figuras montadas fora do painel (pagina publica e janela do Windows): os PNG ficam prontos em img/manual/fig; gerar com --nocapture ou outro --only
F = {}
def add(sec, titulo, *figs): F[(sec, titulo)] = list(figs)
add('ramais', 'Instalar Softphone (MicroSIP)',
  fig('r5-link', 'index.php?module=ramais&action=softphone', 'Gerando o link de instalação do ramal.', ['Endereço da central: domínio ou IP interno. Só precisa conferir na primeira vez.', 'Ramal que vai usar o softphone.', 'Gerar link do instalador.', 'Baixar Prisma Softphone: para instalar agora, na máquina do cliente.', 'Enviar pelo WhatsApp: manda o link para o cliente instalar sozinho.']),
  fig('r5-pagina', '', 'O que o cliente vê ao abrir o link.', ['Baixar o instalador do ramal dele.', 'Os dois passos: abrir o arquivo e aguardar.', 'O que fazer se o Windows mostrar o aviso azul.']),
  fig('r5-conectado', '', 'Instalador no Windows, ao terminar.', ['A central confirmou que o ramal conectou. Se não conectar, o motivo provável aparece aqui.', 'Concluir fecha a janela; o softphone já está aberto.']))
