# Manual público (www.prismatelecom.com/ajuda)

Versão pública da Central de Ajuda do painel. **Não se edita aqui nem no site**: a fonte é uma só, `src/front_api/pabx_panel/includes/manual.php` (textos) e `scripts/manual-shots/` (imagens).

1. Mudou o painel: o texto do manual vai no mesmo commit (AGENTS.md, regra 11).
2. A ação `Imagens do manual` (`.github/workflows/manual-imagens.yml`) tira as fotos das telas de novo, com dados de exemplo, e envia só as que mudaram.
3. No repositório do site, a ação `Manual público` roda a cada 2 horas, baixa este repositório, roda `gerar.php` e envia a pasta `ajuda/`. A Hostinger publica sozinha.

Gerar e ver no computador: `php scripts/manual-publico/gerar.php /tmp/ajuda` e abrir `/tmp/ajuda/index.html`.

Imagens (com PHP, MariaDB, sqlite3, faketime, Node e Playwright):
`bash scripts/manual-shots/demo/recursos.sh && bash scripts/manual-shots/demo/ambiente.sh iniciar && python3 scripts/manual-shots/gerar.py`

O gerador se recusa a publicar se achar marca concorrente, CPF, e-mail ou IP que pareça real, chave de API, imagem faltando ou manual pequeno demais.
Desfazer: `git revert` do commit da pasta `ajuda/` no repositório do site (ou, para o texto, do commit do painel).
