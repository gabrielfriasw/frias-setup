# Frias.dev PC Setup

Setup e otimização do Windows 11 com GUI, **em português e inglês**. Cobre tudo que o WinUtil do Chris Titus
oferece (apps, tweaks, recursos, correções, atualizações) e vai além:

- **Desfazer por tweak** de verdade: antes de mudar qualquer coisa, o valor ORIGINAL vai para um journal
  (registro, serviços, tarefas agendadas, arquivos, exclusões do Defender, DNS, recursos do Windows, comandos).
  Aplicar duas vezes não perde o original.
- **Ponto de restauração + backup `.reg`** das chaves envolvidas antes de aplicar (se o ponto falhar, ele para).
- **Modo simulação** (ligado por padrão): mostra cada valor `antes -> depois`, quanto cada limpeza liberaria e o
  `.wslconfig` que seria gravado. Vale para tudo: tweaks, apps, recursos, correções, DNS, desfazer.
- **311 apps** (o catálogo do WinUtil inteiro + extras como CapCut, Canva, Office, Valorant, LoL, NVIDIA App,
  Logitech G HUB, Ollama), com ícone, descrição em pt-BR e inglês, selo de código aberto, filtros por
  categoria, kits de um clique (Básico, Estudante, Escritório, Gamer, Pra jogo abrir, Streamer, Dev web, Privacidade),
  marcação de instalado e de atualização disponível, e instalar / atualizar / desinstalar app por app.
- **winget e Chocolatey**: cada app tem os dois IDs. Modo `auto` tenta o winget e cai pro Chocolatey se falhar
  (e instala o Chocolatey sozinho se precisar); dá para forçar `winget` ou `choco`.
- **~60 tweaks** em Seguro / Avançado / Agressivo, cada um com **etiqueta de impacto honesta** (alto / médio /
  baixo / conforto) e nota quando a evidência é fraca. Os de risco alto e ganho pequeno (desligar BitLocker,
  desligar IPv6, serviços em manual em massa e remover o Edge) ficam no Agressivo com o selo **risco**: nunca
  vêm marcados em nenhum perfil e explicam o que pode dar errado. Todos têm desfazer (o BitLocker abre a tela
  para religar, porque religar gera uma chave de recuperação nova).
- **Tela Sistema**: política de atualizações (padrão / só segurança / pausar 5 semanas), DNS (Cloudflare,
  Google, Quad9, AdGuard, Cloudflare Família), recursos do Windows (WSL, Hyper-V, Sandbox, .NET 3.5,
  OpenSSH...), correções com um clique (Windows Update, rede, DISM + SFC, winget, relógio, DNS, ícones,
  Store) e atalhos para os painéis clássicos.
- **Diagnóstico** (só leitura): EXPO/XMP da RAM, teto do WSL, pagefile, espaço e saúde dos SSDs, TRIM, plano de
  energia, apps gastando CPU em segundo plano, Adobe CC, driver da GPU, HAGS, Modo de Jogo, HVCI, Defender,
  memória do Chrome, apps na inicialização, reinício pendente e tempo de boot. Cada alerta marca o tweak certo.
- **Medição pós-reinício**: depois de aplicar, uma tarefa agendada mede o PC 3 min após o próximo login,
  compara com antes e se apaga.
- **Modo Foco** temporário: fecha WSL/Docker e apps de fundo e põe o plano de energia no máximo; ao
  desligar, reabre tudo.
- **Driver certo da placa de vídeo**: detecta NVIDIA, AMD ou Intel e marca o NVIDIA App (ou abre o site oficial
  da AMD/Intel, que não estão no winget).
- **Pacote "pra jogo abrir"**: Visual C++ de 2005 a 2022 (32 e 64 bits), DirectX legado, XNA, OpenAL e .NET Desktop.
- **Checagens de gamer** no Diagnóstico: monitor abaixo da taxa máxima (144 Hz rodando a 60), monitor ligado na
  placa-mãe em vez da placa de vídeo, RAM sem XMP/EXPO, driver velho, bibliotecas faltando e Windows não ativado.
- **Pra dev por linguagem**: a pessoa escolhe com o que programa (JS/TS, Python, Go, Rust, Java/Kotlin, C#/.NET,
  C/C++, PHP, Ruby, Android, Unity/Godot, Docker/WSL) e a ferramenta marca os apps, a limpeza de cache e as pastas
  fora do antivírus de cada uma.
- **Setup compartilhado**: "Copiar comando" gera `iex "& { $(irm frias.dev/setup) } -Config fs1.…"`; quem colar
  abre com as mesmas opções marcadas. Veja [docs/compartilhar.md](docs/compartilhar.md).
- **Perfis**: Uso geral, Jogos, Criação de conteúdo, Programação e Do zero; exportar/importar JSON.

## Rodar

```powershell
irm frias.dev/setup | iex
```

Ou local, a partir do repo:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup\frias-setup.ps1
```

Linha de comando (sem GUI):

```powershell
.\frias-setup.ps1 -Preset essencial -Run -DryRun    # simula o perfil Essencial
.\frias-setup.ps1 -Preset gamer -PackageManager choco -Run   # instala os apps pelo Chocolatey
.\frias-setup.ps1 -Config .\meu-perfil.json -Run    # aplica um perfil exportado
.\frias-setup.ps1 -Config fs1.H4sI...               # abre com um setup compartilhado (código, link ou arquivo)
.\frias-setup.ps1 -Preset gamer -Export gamer.json  # exporta um perfil pronto
.\frias-setup.ps1 -Undo all                         # desfaz tudo que está no journal
.\frias-setup.ps1 -Report                           # compara agora com a linha de base
.\frias-setup.ps1 -Diagnose                         # diagnóstico de desempenho no terminal
.\frias-setup.ps1 -Focus on                         # Modo Foco (e -Focus off para voltar)
.\frias-setup.ps1 -Lang en                          # em inglês (padrão: último escolhido ou o idioma do Windows)
```

O estado fica em `C:\ProgramData\FriasSetup` (`undo\`, `backup\`, `logs\`, `reports\`, `icons\`, `settings.json`).

## Código

```
setup/
  src/            # código-fonte, em ordem de carga
    00-header.ps1           parâmetros e contexto global
    05-i18n.ps1             T / Convert-FriasText (tradução), idioma salvo
    06-i18n-en.ps1          dicionário pt -> en (GERADO por tools/build-i18n.ps1)
    10-core.ps1             log, dry-run, journal de desfazer, helpers de registro/serviço/arquivo/Defender
    20-apps.ps1             instalação (winget/choco), Chocolatey, cache de ícones
    21-app-data.ps1         catálogo de 291 apps (winget | nome | categoria | foss | choco | ícone | pt | en)
    22-apps-more.ps1        parser do catálogo, categorias, kits, atualizar/desinstalar, atualizações disponíveis
    30-tweaks.ps1           tweaks da fase 1 + mapa de impacto
    31-tweaks-extra.ps1     tweaks da fase 2 (o que faltava em relação ao WinUtil)
    40-bloat-startup.ps1    Appx, "nunca remover", inicialização
    50-dev.ps1              .wslconfig, Defender, Docker, limpeza
    55-diag.ps1             diagnóstico, tempo de boot, medição pós-reinício
    57-focus.ps1            Modo Foco
    58-system.ps1           recursos do Windows, correções, atualizações, DNS, painéis
    60-report-profile.ps1   snapshot, relatório, perfis, execução do plano
    75-gui-perf.ps1         telas de Diagnóstico e Modo Foco
    76-gui-apps-system.ps1  telas de Apps e Sistema, side jobs
    80-gui.ps1              XAML + runspace de trabalho
    90-main.ps1             elevação, CLI, idioma, GUI
  tools/
    extract-i18n.ps1        junta os textos em português em tools/i18n-pt.json
    build-i18n.ps1          gera src/06-i18n-en.ps1 a partir de tools/i18n-en.json
  build.ps1       # junta src/ em frias-setup.ps1 (com BOM) e confere a sintaxe
  frias-setup.ps1 # GERADO: não edite à mão
  install.ps1     # bootstrap ASCII servido em frias.dev/setup
```

Depois de mexer em `src/`, rode `powershell -File setup\build.ps1`.

### Tradução

O texto de referência fica em português no código. `T 'texto'` devolve a tradução em inglês quando o idioma
é `en`; textos montados com variáveis (log, diagnóstico, diálogos) são traduzidos por padrão: a chave
`'já instalado: {0}'` traduz `já instalado: Steam`. Depois de mudar textos:

1. `tools\extract-i18n.ps1` (atualiza `tools\i18n-pt.json`)
2. traduza o que é novo em `tools\i18n-en.json`
3. `tools\build-i18n.ps1` e `build.ps1`

### Tweak novo

Um item em `Get-FriasTweaks` / `Get-FriasTweaksExtra` com `Reg = @(...)`. O apply, o teste de "já
aplicado", o dry-run, o backup e o desfazer vêm de graça. Para o que não é registro, use `Set-FriasService`,
`Disable-FriasTask`, `Set-FriasFileContent`, `Add-FriasDefenderExclusion` ou `Invoke-FriasAction -UndoCommand '...'`.

### App novo

Uma linha em `src/21-app-data.ps1`. Confira o ID com `winget show --id <ID> -e` e `choco search <id> --exact`.

## Publicar em frias.dev/setup

`irm frias.dev/setup | iex` precisa que `https://frias.dev/setup` devolva o **`install.ps1`** como texto
(`text/plain; charset=utf-8`), e que `https://frias.dev/setup/frias-setup.ps1` devolva o script completo.
O bootstrap baixa o script como bytes (para não estragar os acentos), salva com BOM em `%TEMP%` e abre
como admin. Se o site estiver fora, ele tenta o raw do GitHub.

O site (repo `friasdev`, na Vercel) não guarda cópia dos scripts: o `vercel.json` de lá reescreve
`/setup` (vindo do PowerShell) e `/setup.ps1` para o `install.ps1` deste repo, e `/setup/frias-setup.ps1`
para o `frias-setup.ps1`, direto do `raw.githubusercontent.com`. Ou seja: **push na `main` daqui já está no ar**
(o raw do GitHub guarda cache de até 5 minutos). Sempre rode `.\build.ps1` e comite o `frias-setup.ps1` junto.

## O que não tem desfazer

- Remover Appx: dá para reinstalar pela Microsoft Store (lista em `undo\_appx-removidos.txt`).
- Limpezas e correções: são cache e reparos.
- Instalar/desinstalar apps: use a própria tela de Apps.

Para todo o resto existe o journal, e para emergências o ponto de restauração.

## Créditos

Catálogo de apps baseado no [WinUtil](https://github.com/ChrisTitusTech/winutil) (MIT). Veja `THIRD_PARTY_NOTICES.md`.

Ícones da interface: [Tango Icon Library](http://tango.freedesktop.org/) 0.8.90, domínio público (`assets/tango/COPYING`).
Para trocar ou adicionar ícones: ponha o PNG em `assets/tango/16x16`, `22x22` e `32x32` e rode `tools/build-icons.ps1`.

## Licença

MIT, veja [`LICENSE`](LICENSE). Pode usar, mudar e redistribuir, desde que mantenha o aviso de copyright.
