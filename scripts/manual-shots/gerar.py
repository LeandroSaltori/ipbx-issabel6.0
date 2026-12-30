"""Gera as imagens do manual e includes/manual_figuras.php (com o ambiente de demonstracao no ar: demo/ambiente.sh iniciar).
Uso: python3 gerar.py                 todas as telas e figuras
     --only=a,b                       so estas
     --nocapture                      so refaz o manual_figuras.php
Imagem que nao mudou de verdade (diferenca minima) nao e regravada. Se alguma captura falhar, sai com erro."""
import sys, os, asyncio, importlib, glob
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import shotlib
from PIL import Image, ImageChops
REPO = shotlib.REPO
IMG = REPO + '/src/front_api/img/manual/'
PHP = REPO + '/src/front_api/pabx_panel/includes/manual_figuras.php'
AQUI = os.path.dirname(os.path.abspath(__file__))
only = []
for a in sys.argv[1:]:
    if a.startswith('--only='): only = a[7:].split(',')
F, telas = {}, []
for f in sorted(glob.glob(AQUI + '/specs_p*.py')):
    M = importlib.import_module(os.path.basename(f)[:-3]); F.update(M.F); telas += getattr(M, 'TELAS', [])
# a secao vem sempre do manual.php: se um artigo mudar de secao, a figura acompanha; figura sem artigo e erro
import subprocess, json
S = json.loads(subprocess.check_output(['php', '-r', '$o=[];foreach(require $argv[1] as $s)foreach($s["itens"] as $i)$o[]=[$s["id"],$i["t"]];echo json_encode($o);', os.path.dirname(PHP) + '/manual.php']))
F2, orfas = {}, []
for (sec, t), v in F.items():
    onde = [x for x, y in S if y == t]
    if not onde: orfas.append(t); continue
    F2[(sec if sec in onde else onde[0], t)] = v
F = F2
if orfas: print('FIGURAS SEM ARTIGO (tire do specs ou corrija o titulo):', orfas); sys.exit(1)
# toda tela do menu precisa ter imagem no manual
import re
menu = set(re.findall(r'index\.php\?module=(\w+)&(?:amp;)?action=(\w+)', open(os.path.dirname(PHP) + '/sidebar.php', encoding='utf-8').read()))
fotos = {tuple(re.findall(r'module=(\w+)(?:&action=(\w+))?', f['url'])[0]) for f in telas + [x for v in F.values() for x in v] if 'module=' in f['url']}
faltam = sorted('%s/%s' % x for x in menu if x not in fotos and not (x[0] == 'dashboard'))
if faltam: print('TELAS DO MENU SEM IMAGEM NO MANUAL (criar artigo e figura):', faltam); sys.exit(1)
specs = telas + [f for v in F.values() for f in v]
def mudou(novo, velho, tol=0.004):
    """True se a imagem mudou o bastante para o leitor notar (relogio, data e contagens pequenas nao contam)."""
    if not os.path.isfile(velho): return True
    v = Image.open(velho).convert('RGB')
    if v.size != novo.size: return abs(v.size[0] - novo.size[0]) > 6 or abs(v.size[1] - novo.size[1]) > 6 or mudou(novo.resize(v.size), velho, tol)
    d = ImageChops.difference(v, novo).convert('L').point(lambda p: 255 if p > 48 else 0)
    n = d.histogram()[255] / (v.size[0] * v.size[1])
    return n > tol
falhas = []; novas = []
if '--nocapture' not in sys.argv:
    falhas = asyncio.run(shotlib.main(specs, only))
    for sp in specs:
        if only and sp['id'] not in only: continue
        src = shotlib.OUT + sp['id'] + '.png'
        if not sp['url'] or not os.path.isfile(src) or sp['id'] in [x[0] for x in falhas]: continue
        dst = IMG + ('' if sp.get('tela') else 'fig/') + sp['id'] + '.png'; os.makedirs(os.path.dirname(dst), exist_ok=True)
        im = Image.open(src).convert('RGB')
        if '--tudo' in sys.argv or mudou(im, dst, sp.get('tol', 0.004)):
            im.quantize(colors=160, method=Image.Quantize.MEDIANCUT).save(dst, optimize=True); novas.append(sp['id'])
def q(s): return "'" + s.replace('\\', '\\\\').replace("'", "\\'") + "'"
out = ["<?php\n/** Figuras do manual (gerado por scripts/manual-shots/gerar.py). Chave 'secao|titulo' => figuras com legenda numerada. */\nreturn [\n"]
for (sec, t), figs in F.items():
    items = []
    for f in figs:
        if not os.path.isfile(IMG + 'fig/' + f['id'] + '.png'): continue
        items.append("['f' => %s, 'c' => %s, 'n' => [%s]]" % (q('manual/fig/' + f['id'] + '.png'), q(f['c']), ', '.join(q(x) for x in f['n'])))
    if items: out.append("    %s => [%s],\n" % (q(sec + '|' + t), ",\n        ".join(items)))
out.append("];\n")
open(PHP, 'w').write(''.join(out))
# figura que nenhum artigo usa mais sai do repositorio
usadas = {f['id'] for v in F.values() for f in v}
for p in glob.glob(IMG + 'fig/*.png'):
    if os.path.basename(p)[:-4] not in usadas: print('removida (sem uso):', os.path.basename(p)); os.remove(p)
print('figuras:', len(specs), '| atualizadas:', len(novas), ' '.join(novas))
if falhas: print('FALHAS:', falhas); sys.exit(1)
