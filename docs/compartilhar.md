# Setup compartilhado

A pessoa marca o que quer e clica em **Copiar comando** (tela Início). Sai algo assim:

```powershell
iex "& { $(irm frias.dev/setup) } -Config fs1.H4sIAAAAAAAEAI..."
```

Quem colar isso no PowerShell abre a ferramenta com as mesmas opções marcadas. **Nada é aplicado sem a pessoa revisar e confirmar.**

## O que o `-Config` aceita

| Formato | Exemplo | De onde vem |
|---|---|---|
| Arquivo | `-Config C:\perfil.json` | "Salvar em arquivo" |
| Código | `-Config fs1.H4sI...` | "Copiar comando" (funciona hoje, sem servidor) |
| Link | `-Config https://exemplo.com/meu-setup.json` | qualquer link que devolva o JSON ou um código `fs1.` |
| Código curto | `-Config frias-x7k2` | **site novo**: busca `https://frias.dev/p/frias-x7k2.json` |

A base do código curto está em `ProfileBaseUrl` (`src/00-header.ps1`).

## Código `fs1.`

`fs1.` + base64 de URL (sem `=`) do JSON compactado com gzip:

```json
{ "v": 1, "n": "gamer", "a": ["Valve.Steam"], "t": ["ui.performance"], "b": ["Microsoft.BingNews"],
  "s": [], "ds": ["js"], "dc": ["temp"], "pm": "winget", "w": { "m": 8, "p": 4, "s": 4 } }
```

`a` apps, `t` ajustes, `b` apps de fábrica para remover, `s` inicialização para desligar, `ds` linguagens, `dc` limpezas, `pm` gerenciador (só se não for `auto`), `w` limite do WSL (só se ligado).

## Segurança

Perfil vindo de código ou link é tratado como de terceiros:

- **apps**: só IDs do catálogo; o resto é ignorado (ninguém instala pacote arbitrário por um link);
- **ajustes e linguagens**: só IDs conhecidos;
- **pastas fora do antivírus**: sempre descartadas (são da máquina de quem compartilhou e seriam um risco);
- tudo só **marca** opções; aplicar continua pedindo confirmação, com ponto de restauração e desfazer.

## Para o site novo (frias.dev/p/)

1. Página "publicar setup": recebe o código `fs1.` (colado ou enviado pelo app), gera um id curto `frias-xxxx` e guarda.
2. `GET https://frias.dev/p/<id>.json` devolve o código `fs1.` como texto puro (ou o JSON do perfil). A ferramenta aceita os dois.
3. Página pública do setup (`frias.dev/p/<id>`) mostra os apps e ajustes e o comando curto: `iex "& { $(irm frias.dev/setup) } -Config frias-xxxx"`.
