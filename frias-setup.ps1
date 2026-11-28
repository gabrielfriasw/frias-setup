<#
  Frias.dev PC Setup
  Setup e otimização do Windows 11 com GUI: apps via winget, tweaks em níveis,
  remoção de bloatware, perfil de dev, dry-run, relatório antes/depois e desfazer.

  Uso rápido (admin):  irm frias.dev/setup | iex
  Uso local:           powershell -ExecutionPolicy Bypass -File .\frias-setup.ps1 [-DryRun] [-Preset dev]

  Parâmetros:
    -Preset <essencial|dev|gamer|criador>  pré-seleciona um perfil embutido
    -Config <arquivo|código|link>      abre com um perfil marcado (arquivo .json, código fs1.… ou link)
    -Run                               aplica sem abrir a GUI (usa -Preset/-Config)
    -DryRun                            só simula e mostra o que faria
    -Export <arquivo.json>             exporta o perfil escolhido e sai
    -Undo <id|all>                     desfaz um tweak (ou todos) pelo journal
    -Report                            mostra o snapshot atual vs. a linha de base e sai
    -NoElevate                         não pede admin (útil para dry-run e testes)
    -ContinueWithoutRestorePoint       aplica mesmo se o ponto de restauração falhar
    -PackageManager <winget|choco|auto> como instalar os apps (padrão: o do perfil, ou auto)
    -Diagnose                          diagnóstico de desempenho (só leitura) e sai
    -Focus <on|off>                    liga/desliga o Modo Foco (fecha WSL, Docker e apps de fundo)
    -PostReboot                        uso interno: medição agendada depois do reinício
    -Lang <pt|en>                      idioma (padrão: o último escolhido, ou o do Windows)
#>
param(
    [string]$Preset,
    [string]$Config,
    [switch]$Run,
    [switch]$DryRun,
    [string]$Export,
    [string]$Undo,
    [switch]$Report,
    [switch]$NoElevate,
    [switch]$ContinueWithoutRestorePoint,
    [ValidateSet('winget', 'choco', 'auto')][string]$PackageManager,
    [switch]$Diagnose,
    [ValidateSet('on', 'off')][string]$Focus,
    [switch]$PostReboot,
    [ValidateSet('pt', 'en')][string]$Lang
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Off

$global:FriasCtx = @{
    Version       = '2026.11.28'
    BootstrapUrl  = 'https://frias.dev/setup'
    ProfileBaseUrl = 'https://frias.dev/p/'
    StateDir      = Join-Path $env:ProgramData 'FriasSetup'
    DryRun        = [bool]$DryRun
    IsAdmin       = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    Sync          = $null     # hashtable sincronizada com a GUI (log/progresso)
    Journal       = $null     # entradas de undo do tweak em andamento
    JournalId     = $null
    LogFile       = $null
    ScriptPath    = $PSCommandPath   # vazio quando veio por "irm | iex"
    Lang          = 'pt'
}

#region 05-i18n.ps1
# ---------------------------------------------------------------------------
# Idioma (pt-BR / English).
# O texto de referência fica em português no próprio código. Em inglês, T
# procura a tradução no dicionário Get-FriasEnStrings (06-i18n-en.ps1); se não
# achar, devolve o original. Uso: T 'texto' ou T 'já instalado: {0}' $nome
# ---------------------------------------------------------------------------

function T {
    param([string]$Text)
    $out = $Text
    if ($global:FriasCtx.Lang -eq 'en' -and $Text) {
        if (-not $global:FriasEnCache) { $global:FriasEnCache = Get-FriasEnStrings }
        $e = $global:FriasEnCache[$Text]
        if ($e) { $out = $e }
    }
    if ($args.Count) { try { return ($out -f $args) } catch { return $out } }
    return $out
}

# Como T, mas também traduz texto montado com variáveis (log, diagnóstico,
# diálogos): chaves com {0}, {1}... viram padrões. Ex.: a chave
# 'já está ok: {0}' traduz 'já está ok: HKCU:\...\X'.
function Convert-FriasText {
    param([string]$Text)
    if ($global:FriasCtx.Lang -ne 'en' -or -not $Text) { return $Text }
    if (-not $global:FriasEnCache) { $global:FriasEnCache = Get-FriasEnStrings }
    $e = $global:FriasEnCache[$Text]
    if ($e) { return $e }
    $tr = $Text.Trim()
    if ($tr -ne $Text -and $global:FriasEnCache[$tr]) { return $Text.Replace($tr, $global:FriasEnCache[$tr]) }
    if (-not $global:FriasEnPatterns) {
        $global:FriasEnPatterns = @(foreach ($k in ($global:FriasEnCache.Keys | Where-Object { $_ -match '\{\d(:[^}]*)?\}' } | Sort-Object Length -Descending)) {
                # {0} e {0:N1} viram grupos; cada marcador só uma vez por padrão
                $rx = '^' + ([regex]::Escape($k) -replace '\\\{(\d)(?::[^}]*)?\}', '(?<p$1>.*?)') + '$'
                [pscustomobject]@{ Rx = New-Object regex($rx, 'Singleline'); En = $global:FriasEnCache[$k] }
            })
    }
    foreach ($p in $global:FriasEnPatterns) {
        $m = $p.Rx.Match($Text)
        if ($m.Success) {
            $out = $p.En
            for ($i = 0; $i -lt 10; $i++) {
                $g = $m.Groups["p$i"]
                if (-not $g.Success) { continue }
                $val = Convert-FriasText $g.Value
                # troca {i} e {i:formato} pelo valor já formatado
                $out = [regex]::Replace($out, "\{$i(:[^}]*)?\}", $val.Replace('$', '$$'))
            }
            return $out
        }
    }
    return $Text
}

function Get-FriasSettingsPath { Join-Path $global:FriasCtx.StateDir 'settings.json' }

function Get-FriasSetting([string]$Name) {
    $p = Get-FriasSettingsPath
    if (Test-Path $p) { try { return (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json).$Name } catch { } }
    return $null
}

function Set-FriasSetting([string]$Name, $Value) {
    $p = Get-FriasSettingsPath
    $o = @{}
    if (Test-Path $p) { try { (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $o[$_.Name] = $_.Value } } catch { } }
    $o[$Name] = $Value
    $dir = Split-Path $p
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $o | ConvertTo-Json | Set-Content -LiteralPath $p -Encoding UTF8
}

# Ordem: parâmetro -Lang > escolha salva > idioma do Windows
function Resolve-FriasLang([string]$Requested) {
    if ($Requested -in 'pt', 'en') { return $Requested }
    $saved = Get-FriasSetting 'lang'
    if ($saved -in 'pt', 'en') { return $saved }
    if ((Get-UICulture).Name -like 'pt*') { return 'pt' }
    return 'en'
}
#endregion

#region 06-i18n-en.ps1
# Dicionário pt-BR -> English. GERADO por tools/build-i18n.ps1 a partir de
# tools/i18n-en.json: edite o JSON, não este arquivo.
function Get-FriasEnStrings {
    $h = New-Object System.Collections.Hashtable   # diferencia maiúsculas
    $h['(com backup do atual)'] = '(current one backed up)'
    $h['(medido pelo próprio comando)'] = '(measured by the command itself)'
    $h['(não existe)'] = '(doesn''t exist)'
    $h['(não existe: o WSL usa até 50% da RAM)'] = '(doesn''t exist: WSL uses up to 50% of RAM)'
    $h['(se falhar: choco install {0})'] = '(if it fails: choco install {0})'
    $h[', de {0} dias atrás'] = ', from {0} days ago'
    $h['.wslconfig (teto de RAM do WSL/Docker)'] = '.wslconfig (WSL/Docker RAM cap)'
    $h['[DRY-RUN: nada será alterado]'] = '[DRY-RUN: nothing will be changed]'
    $h['[simulação]'] = '[simulation]'
    $h['{0:N0} dias'] = '{0:N0} days'
    $h['{0:N0} GB livres de {1:N0} GB ({2}%)'] = '{0:N0} GB free of {1:N0} GB ({2}%)'
    $h['{0:N0} GB no {1} (pico de uso: {2:N1} GB)'] = '{0:N0} GB on {1} (peak usage: {2:N1} GB)'
    $h['{0:N0} s até a área de trabalho + {1:N0} s até assentar'] = '{0:N0} s to desktop + {1:N0} s to settle'
    $h['{0:N1} GB agora'] = '{0:N1} GB now'
    $h['{0} ~{1}% de um núcleo'] = '{0} ~{1}% of one core'
    $h['{0} alteração(ões) · aplicado em {1}'] = '{0} change(s) · applied on {1}'
    $h['{0} app'] = '{0} app'
    $h['{0} app(s)'] = '{0} app(s)'
    $h['{0} apps'] = '{0} apps'
    $h['{0} apps no catálogo, {1} instalados aqui. {2}.'] = '{0} apps in the catalog, {1} installed here. {2}.'
    $h['{0} com atualização: marcar'] = '{0} with updates: select'
    $h['{0} exclusão do Defender'] = '{0} Defender exclusion'
    $h['{0} exclusões do Defender'] = '{0} Defender exclusions'
    $h['{0} fora da inicialização'] = '{0} removed from startup'
    $h['{0} item(ns) na inicialização{1}'] = '{0} startup item(s){1}'
    $h['{0} ligados'] = '{0} on'
    $h['{0} não tem pacote no Chocolatey; usando o winget'] = '{0} has no Chocolatey package; using winget'
    $h['{0} pasta(s) node_modules fora da indexação'] = '{0} node_modules folder(s) excluded from indexing'
    $h['{0} remoção'] = '{0} removal'
    $h['{0} remoções'] = '{0} removals'
    $h['{0} terminou (código {1})'] = '{0} finished (code {1})'
    $h['{0} vai deixar de abrir com o Windows ao aplicar.'] = '{0} will stop launching with Windows when you apply.'
    $h['{0}% de {1} GB'] = '{0}% of {1} GB'
    $h['{0}: {1:N2} GB liberados'] = '{0}: {1:N2} GB freed'
    $h['{0}: liberaria ~{1:N2} GB{2}'] = '{0}: would free ~{1:N2} GB{2}'
    $h['{0}: precisa de admin'] = '{0}: needs admin'
    $h['~{0} min'] = '~{0} min'
    $h['+ serviço automático'] = '+ automatic service'
    $h['A busca do Iniciar fica só local: mais rápida e sem mandar o que você digita para a web.'] = 'Start search stays local: faster, and what you type isn''t sent to the web.'
    $h['A config vale no próximo start do WSL (ou rode "wsl --shutdown").'] = 'The config takes effect the next time WSL starts (or run "wsl --shutdown").'
    $h['A gravação em segundo plano custa GPU e disco em jogos.'] = 'Background recording costs GPU and disk in games.'
    $h['A GUI precisa de PowerShell em modo STA (powershell.exe -STA).'] = 'The GUI needs PowerShell in STA mode (powershell.exe -STA).'
    $h['A interface responde mais rápido; não muda FPS nem tempo de build.'] = 'The UI responds faster; doesn''t change FPS or build times.'
    $h['A RAM está na velocidade nominal.'] = 'RAM is running at its rated speed.'
    $h['A Store vai abrir sozinha quando terminar.'] = 'The Store will open on its own when it''s done.'
    $h['A tela azul passa a mostrar o código e os parâmetros do erro em vez da carinha triste. Ajuda a descobrir qual driver causou.'] = 'The blue screen shows the error code and parameters instead of the sad face. Helps find which driver caused it.'
    $h['A varredura agendada pode usar até {0}% da CPU (o padrão é 50%). Dá para limitar a 25% sem perder proteção.'] = 'The scheduled scan can use up to {0}% CPU (default is 50%). You can cap it at 25% without losing protection.'
    $h['A varredura agendada usa no máximo 25% da CPU (o padrão é 50%) e roda com prioridade baixa. A proteção em tempo real não muda.'] = 'The scheduled scan uses at most 25% CPU (default is 50%) and runs at low priority. Real-time protection doesn''t change.'
    $h['Abas paradas liberam RAM (com 20+ abas, são GBs). Por ser política, o Chrome passa a mostrar "Gerenciado pela sua organização".'] = 'Idle tabs release RAM (with 20+ tabs, that''s GBs). Since it''s a policy, Chrome will show "Managed by your organization".'
    $h['Abas paradas podem devolver RAM. Você também pode ligar em chrome://settings/performance sem usar política.'] = 'Idle tabs can give back RAM. You can also turn it on at chrome://settings/performance without a policy.'
    $h['Abrir configuração'] = 'Open settings'
    $h['Abrir pasta'] = 'Open folder'
    $h['Abrir pasta de estado'] = 'Open state folder'
    $h['Acelera npm install, go build e o Docker. Exclua só código e caches, nunca Downloads.'] = 'Speeds up npm install, go build and Docker. Only exclude code and caches, never Downloads.'
    $h['Acertar o relógio pela internet'] = 'Sync the clock over the internet'
    $h['Acessa pastas compartilhadas de servidores Linux e NAS por NFS.'] = 'Access shared folders on Linux servers and NAS over NFS.'
    $h['ACOMPANHAR'] = 'MONITOR'
    $h['Adicionar pasta'] = 'Add folder'
    $h['adicionaria exclusão do Defender ({0}): {1}'] = 'would add Defender exclusion ({0}): {1}'
    $h['Adobe Creative Cloud em segundo plano'] = 'Adobe Creative Cloud in the background'
    $h['Adobe Creative Cloud só quando você abrir'] = 'Adobe Creative Cloud only when you open it'
    $h['Adobe Creative Cloud, OneDrive, Google Drive, Dropbox. Reabrem ao desligar o foco.'] = 'Adobe Creative Cloud, OneDrive, Google Drive, Dropbox. They reopen when Focus Mode is turned off.'
    $h['Adobe não encontrado nesta máquina.'] = 'Adobe not found on this machine.'
    $h['Agendado: 3 minutos depois do próximo login a ferramenta mede o PC sozinha.'] = 'Scheduled: 3 minutes after the next sign-in, the tool will measure the PC on its own.'
    $h['Agendamento de GPU por hardware (HAGS)'] = 'Hardware-accelerated GPU scheduling (HAGS)'
    $h['Agendar a medição precisa de admin.'] = 'Scheduling the measurement needs admin.'
    $h['Agendar medição pós-reinício'] = 'Schedule post-restart measurement'
    $h['agendaria a medição 3 min depois do próximo login'] = 'would schedule the measurement 3 min after the next sign-in'
    $h['Agora: {0}{1}'] = 'Now: {0}{1}'
    $h['Agora: padrão do Windows'] = 'Now: Windows default'
    $h['Agora: pausadas até {0}'] = 'Now: paused until {0}'
    $h['Agora: só segurança'] = 'Now: security only'
    $h['Agressivo'] = 'Aggressive'
    $h['Agrupar os processos svchost'] = 'Group svchost processes'
    $h['Ainda não havia linha de base; salvei a de agora ({0}).'] = 'There was no baseline yet; saved the current one ({0}).'
    $h['Ainda não tem relatório. Clique em Simular/Aplicar ou compare com a linha de base.'] = 'No report yet. Click Simulate/Apply or compare with the baseline.'
    $h['Ainda tem uma política que não foi aplicada por esta ferramenta. Remova em Configurações > Windows Update.'] = 'There''s still a policy that wasn''t applied by this tool. Remove it in Settings > Windows Update.'
    $h['Algumas placas-mãe e notebooks (ASUS Armoury Crate, Lenovo...) reinstalam um app a cada boot direto do firmware. Isso impede.'] = 'Some motherboards and laptops (ASUS Armoury Crate, Lenovo...) reinstall an app on every boot straight from the firmware. This prevents it.'
    $h['Antes'] = 'Before'
    $h['Antes de mudar qualquer coisa: ponto de restauração e backup do registro.'] = 'Before changing anything: restore point and registry backup.'
    $h['Antes x depois'] = 'Before vs. after'
    $h['Antes x depois (dry-run: nada mudou de verdade)'] = 'Before vs. after (dry-run: nothing actually changed)'
    $h['Antes x depois de cada execução. Salve uma linha de base e compare depois de reiniciar.'] = 'Before vs. after each run. Save a baseline and compare after restarting.'
    $h['Antes x depois desta execução'] = 'Before vs. after this run'
    $h['Antes x depois do reinício'] = 'Before vs. after restart'
    $h['Antes: {0}   Depois: {1}'] = 'Before: {0}   After: {1}'
    $h['Ao plugar mouse, teclado ou headset (Razer, Logitech...), o Windows não baixa mais o app do fabricante sozinho. Os drivers continuam vindo.'] = 'When you plug in a mouse, keyboard or headset (Razer, Logitech...), Windows no longer downloads the manufacturer''s app on its own. Drivers still come through.'
    $h['Apaga o hiberfil.sys (vários GB no C:) e desliga a Inicialização Rápida, que às vezes segura drivers e WSL. Em notebook pense duas vezes.'] = 'Deletes hiberfil.sys (several GB on C:) and turns off Fast Startup, which sometimes holds on to drivers and WSL. Think twice on a laptop.'
    $h['Apertar Shift 5 vezes (comum em jogos) não abre mais a janela das Teclas de Aderência.'] = 'Pressing Shift 5 times (common in games) no longer opens the Sticky Keys window.'
    $h['Aplicar'] = 'Apply'
    $h['Aplicar de verdade?'] = 'Apply for real?'
    $h['Aplicar política'] = 'Apply policy'
    $h['App removido não tem desfazer automático. Dá para reinstalar pela Microsoft Store.'] = 'Removed apps have no automatic undo. You can reinstall them from the Microsoft Store.'
    $h['App Xbox'] = 'Xbox app'
    $h['Apps (winget)'] = 'Apps (winget)'
    $h['Apps da Store (Appx)'] = 'Store apps (Appx)'
    $h['Apps da Store não rodam em segundo plano. Economiza RAM, mas notificações de apps como Teams/WhatsApp (versão Store) podem atrasar.'] = 'Store apps don''t run in the background. Saves RAM, but notifications from apps like Teams/WhatsApp (Store version) may be delayed.'
    $h['Apps da Store que vieram de fábrica. O que está em "Nunca remover" fica protegido, mesmo se você marcar.'] = 'Store apps that came preinstalled. Anything in "Never remove" stays protected, even if you select it.'
    $h['Apps de inicialização para desligar: {0}'] = 'Startup apps to turn off: {0}'
    $h['Apps de inicialização: desligando {0}'] = 'Startup apps: turning off {0}'
    $h['Apps gastando CPU direto'] = 'Apps constantly using CPU'
    $h['Apps na inicialização'] = 'Startup apps'
    $h['Apps para instalar: {0} (via {1})'] = 'Apps to install: {0} (via {1})'
    $h['Apps removidos não têm "desfazer" automático: reinstale pela Microsoft Store se precisar (lista em undo\_appx-removidos.txt).'] = 'Removed apps have no automatic "undo": reinstall from the Microsoft Store if needed (list in undo\_appx-removidos.txt).'
    $h['Área Restrita do Windows (Sandbox)'] = 'Windows Sandbox'
    $h['armazenamento reservado desligado'] = 'reserved storage turned off'
    $h['arquivo {0} restaurado'] = 'file {0} restored'
    $h['Arquivo atual'] = 'Current file'
    $h['Arquivo de paginação automático'] = 'Automatic paging file'
    $h['As barras de rolagem não somem mais quando o mouse sai de cima.'] = 'Scrollbars no longer hide when the mouse moves away.'
    $h['Assistência Rápida'] = 'Quick Assist'
    $h['até {0}%'] = 'up to {0}%'
    $h['Ativa o plano Alto Desempenho (desktops). Em notebook gasta mais bateria.'] = 'Turns on the High Performance plan (desktops). Uses more battery on laptops.'
    $h['ativado'] = 'activated'
    $h['ativando'] = 'enabling'
    $h['Ativar'] = 'Enable'
    $h['Ativar este recurso? Depois é preciso reiniciar o PC.'] = 'Enable this feature? You''ll need to restart the PC afterwards.'
    $h['ativo'] = 'active'
    $h['atualização disponível'] = 'update available'
    $h['Atualização esperando reinício'] = 'Update waiting for restart'
    $h['Atualizações do Windows'] = 'Windows updates'
    $h['Atualizações, DNS, recursos do Windows, reparos com um clique e atalhos para os painéis clássicos.'] = 'Updates, DNS, Windows features, one-click repairs and shortcuts to the classic panels.'
    $h['Atualizações: pausar 5 semanas'] = 'Updates: pause 5 weeks'
    $h['Atualizações: só segurança'] = 'Updates: security only'
    $h['atualizado: {0}'] = 'updated: {0}'
    $h['Atualizando {0} app(s)'] = 'Updating {0} app(s)'
    $h['Atualizando tudo pelo Chocolatey (choco upgrade all)...'] = 'Updating everything with Chocolatey (choco upgrade all)...'
    $h['Atualizando tudo pelo winget (winget upgrade --all)...'] = 'Updating everything with winget (winget upgrade --all)...'
    $h['automático'] = 'automatic'
    $h['Automático (operadora)'] = 'Automatic (ISP)'
    $h['Avançado'] = 'Advanced'
    $h['Backup do registro em {0}'] = 'Registry backup at {0}'
    $h['Baixa cópias boas dos arquivos do Windows e troca os corrompidos. Para erros estranhos, travamentos e telas azuis. Demora.'] = 'Downloads good copies of Windows files and replaces corrupted ones. For odd errors, freezes and blue screens. Takes a while.'
    $h['Baixados uma vez dos sites oficiais (favicon via Google) e guardados em cache. Quem não tem ícone aparece com a inicial.'] = 'Downloaded once from the official sites (favicon via Google) and cached. Apps without an icon show their initial.'
    $h['Baixando os ícones de novo...'] = 'Downloading icons again...'
    $h['Baixar ícones de novo'] = 'Download icons again'
    $h['Barra de tarefas alinhada à esquerda'] = 'Left-aligned taskbar'
    $h['Barra de tarefas limpa + "Finalizar tarefa"'] = 'Clean taskbar + "End task"'
    $h['Barras de rolagem sempre visíveis'] = 'Always show scrollbars'
    $h['Básico'] = 'Basic'
    $h['Bloatware para remover: {0}  (sem desfazer automático)'] = 'Bloatware to remove: {0}  (no automatic undo)'
    $h['Bloquear apps da Store em segundo plano'] = 'Block Store apps in the background'
    $h['Bloquear programas embutidos na BIOS (WPBT)'] = 'Block programs embedded in the BIOS (WPBT)'
    $h['Bloqueia anúncios e rastreadores em todo o PC.'] = 'Blocks ads and trackers across the whole PC.'
    $h['Bloqueia malware e conteúdo adulto. Bom para o PC das crianças.'] = 'Blocks malware and adult content. Good for kids'' PCs.'
    $h['Bloqueia sites de golpe e malware conhecidos.'] = 'Blocks known scam and malware sites.'
    $h['Boot até a área de trabalho'] = 'Boot to desktop'
    $h['Boot até assentar'] = 'Boot until idle'
    $h['Botão Iniciar e ícones à esquerda, como no Windows 10.'] = 'Start button and icons on the left, like Windows 10.'
    $h['Brave sem cripto, VPN e IA'] = 'Brave without crypto, VPN and AI'
    $h['Busca do Iniciar mais rápida, sem web.'] = 'Faster Start search, no web.'
    $h['Busca do Windows sem node_modules'] = 'Windows Search without node_modules'
    $h['Cache da Otimização de Entrega (Windows Update)'] = 'Delivery Optimization cache (Windows Update)'
    $h['Cache de build do Go'] = 'Go build cache'
    $h['Cache de módulos do Go (baixa de novo depois)'] = 'Go module cache (downloaded again later)'
    $h['Cache de shaders (NVIDIA/AMD/DirectX)'] = 'Shader cache (NVIDIA/AMD/DirectX)'
    $h['Cache do npm'] = 'npm cache'
    $h['Cache e temporários. Não tem desfazer.'] = 'Cache and temp files. No undo.'
    $h['Cada app na inicialização atrasa o boot e fica ocupando RAM.'] = 'Every startup app slows down boot and keeps using RAM.'
    $h['Cada tweak guarda o valor original antes de mudar, então dá para desfazer um por um.'] = 'Each tweak saves the original value before changing it, so you can undo them one by one.'
    $h['Cancelado pelo usuário.'] = 'Canceled by user.'
    $h['Cancelado.'] = 'Canceled.'
    $h['Cancelando depois do passo atual...'] = 'Canceling after the current step...'
    $h['Cancelar'] = 'Cancel'
    $h['chave não exportada (pode não existir): {0}'] = 'key not exported (may not exist): {0}'
    $h['choco falhou: {0} (código {1}) {2}'] = 'choco failed: {0} (code {1}) {2}'
    $h['choco upgrade terminou (código {0})'] = 'choco upgrade finished (code {0})'
    $h['Chocolatey instalado.'] = 'Chocolatey installed.'
    $h['Chocolatey já está instalado.'] = 'Chocolatey is already installed.'
    $h['Chocolatey não instalado (instala sozinho se precisar)'] = 'Chocolatey not installed (installs itself if needed)'
    $h['Cliente NFS'] = 'NFS client'
    $h['Cliente Telnet'] = 'Telnet client'
    $h['Clima (Bing Weather)'] = 'Weather (Bing Weather)'
    $h['Clique nos apps para marcar. Ponto verde: instalado. Ponto azul: tem atualização.'] = 'Click apps to select them. Green dot: installed. Blue dot: update available.'
    $h['Clique nos apps que quer instalar e tente de novo.'] = 'Click the apps you want to install and try again.'
    $h['Cloudflare Família'] = 'Cloudflare Family'
    $h['código aberto'] = 'open source'
    $h['Com a Inicialização Rápida, "desligar" não reinicia o kernel. Reiniciar de vez em quando libera memória presa.'] = 'With Fast Startup, "shut down" doesn''t restart the kernel. Restarting now and then frees stuck memory.'
    $h['Com ele, o Windows segura atualizações e prioriza o jogo aberto.'] = 'With it, Windows holds back updates and prioritizes the open game.'
    $h['Com muitas abas, devolve GBs de RAM.'] = 'With many tabs, gives back GBs of RAM.'
    $h['Com um jogo aberto, o Windows segura o Windows Update e dá prioridade de CPU/GPU para o jogo.'] = 'With a game open, Windows holds back Windows Update and gives the game CPU/GPU priority.'
    $h['Como o Windows vem de fábrica. Também desfaz o que esta ferramenta mudou aqui.'] = 'The way Windows ships. Also undoes what this tool changed here.'
    $h['Compactando {0} disco(s) virtual(is) do WSL/Docker'] = 'Compacting {0} WSL/Docker virtual disk(s)'
    $h['Compactar discos do WSL/Docker: {0}'] = 'Compact WSL/Docker disks: {0}'
    $h['Compactar os .vhdx (fecha Docker e WSL)'] = 'Compact the .vhdx files (closes Docker and WSL)'
    $h['Compactar precisa de admin.'] = 'Compacting needs admin.'
    $h['compactaria {0} ({1} GB)'] = 'would compact {0} ({1} GB)'
    $h['Comparar com a linha de base'] = 'Compare with baseline'
    $h['Componentes antigos do Windows (WinSxS, demora alguns minutos)'] = 'Old Windows components (WinSxS, takes a few minutes)'
    $h['Componentes legados (DirectPlay)'] = 'Legacy components (DirectPlay)'
    $h['Comunicação'] = 'Communication'
    $h['Conexões de Rede'] = 'Network Connections'
    $h['Configura servidores de hora confiáveis e sincroniza agora. Relógio errado quebra sites (erro de certificado) e jogos online.'] = 'Sets reliable time servers and syncs now. A wrong clock breaks websites (certificate errors) and online games.'
    $h['Configuração do Sistema'] = 'System Configuration'
    $h['Configurações abrem direto em Sistema'] = 'Settings opens straight to System'
    $h['CONFIGURAR'] = 'SET UP'
    $h['Configurar'] = 'Configure'
    $h['Confirmar'] = 'Confirm'
    $h['Consertar o Windows Update'] = 'Fix Windows Update'
    $h['ContentDeliveryManager: para de instalar apps patrocinados sozinho e de mostrar sugestões no Iniciar, Configurações e tela de bloqueio.'] = 'ContentDeliveryManager: stops installing sponsored apps on its own and showing suggestions in Start, Settings and the lock screen.'
    $h['Continua usando IPv6, mas tenta IPv4 primeiro. Resolve sites e jogos lentos para conectar quando o IPv6 da operadora está mal configurado.'] = 'Keeps using IPv6, but tries IPv4 first. Fixes sites and games that are slow to connect when your ISP''s IPv6 is misconfigured.'
    $h['Continuar sem ponto de restauração'] = 'Continue without a restore point'
    $h['correção desconhecida: {0}'] = 'unknown fix: {0}'
    $h['Correções com um clique'] = 'One-click fixes'
    $h['Correções de segurança chegam com 4 dias de atraso (tempo de a Microsoft corrigir uma atualização quebrada) e versões novas do Windows (24H2, 25H2...) esperam 1 ano.'] = 'Security fixes arrive 4 days late (time for Microsoft to fix a broken update) and new Windows versions (24H2, 25H2...) wait 1 year.'
    $h['Correções de segurança com 4 dias de atraso e versões novas do Windows só depois de 1 ano. É o que o WinUtil chama de "Security".'] = 'Security fixes 4 days late and new Windows versions only after 1 year. It''s what WinUtil calls "Security".'
    $h['Corrige tela piscando, cintilação ou tela preta com mais de um monitor em algumas placas NVIDIA. Use só se tiver esse problema.'] = 'Fixes screen flickering or black screens with more than one monitor on some NVIDIA cards. Only use it if you have this problem.'
    $h['CPU da varredura do Defender'] = 'Defender scan CPU'
    $h['CPU em uso (média 3 s)'] = 'CPU in use (3 s average)'
    $h['Cria e ativa o plano escondido "Desempenho Máximo": a CPU não economiza energia em nada. Para desktop, nunca para notebook.'] = 'Creates and turns on the hidden "Ultimate Performance" plan: the CPU never saves power. For desktops, never for laptops.'
    $h['Criação'] = 'Creative'
    $h['Criando ponto de restauração (pode levar 1-2 min)...'] = 'Creating restore point (may take 1-2 min)...'
    $h['criaria ponto de restauração "Frias.dev PC Setup"'] = 'would create restore point "Frias.dev PC Setup"'
    $h['Dá para deixar só 4-8 GB no {0} e pôr o resto no {1} ({2} GB livres).'] = 'You can keep just 4-8 GB on {0} and put the rest on {1} ({2} GB free).'
    $h['Data e Hora'] = 'Date and Time'
    $h['de {0:N0} GB'] = 'of {0:N0} GB'
    $h['de {0} apps'] = 'of {0} apps'
    $h['Defender não disponível'] = 'Defender not available'
    $h['Defender: varredura com até 25% de CPU e prioridade baixa'] = 'Defender: scan with up to 25% CPU and low priority'
    $h['Deixa só 4-8 GB de pagefile no C: (o bastante para dumps de erro) e põe o resto no SSD secundário com mais espaço (até o tamanho da RAM, no máximo 32 GB). Libera dezenas de GB no disco do sistema.'] = 'Keeps just 4-8 GB of pagefile on C: (enough for crash dumps) and puts the rest on the secondary SSD with more space (up to the size of RAM, 32 GB max). Frees tens of GB on the system drive.'
    $h['Depois'] = 'After'
    $h['Depois de reiniciar, a ferramenta mede o PC sozinha (3 min após o login) e o resultado aparece em Relatório.'] = 'After restarting, the tool measures the PC on its own (3 min after sign-in) and the result shows up in Report.'
    $h['Desativa autenticação e salvamento na nuvem do Xbox. NÃO use se joga pelo Game Pass/app Xbox.'] = 'Turns off Xbox authentication and cloud saves. DO NOT use if you play through Game Pass/the Xbox app.'
    $h['Desativa o Windows Copilot e a captura de tela do Recall para todos os usuários.'] = 'Turns off Windows Copilot and Recall screenshots for all users.'
    $h['desativado'] = 'disabled'
    $h['desativando'] = 'disabling'
    $h['Desativar'] = 'Disable'
    $h['Desativar este recurso? Depois é preciso reiniciar o PC.'] = 'Disable this feature? You''ll need to restart the PC afterwards.'
    $h['desativaria tarefa {0}{1}'] = 'would disable task {0}{1}'
    $h['Desde as {0} · ~{1:N1} GB de RAM liberados. Desligue para reabrir tudo e voltar o plano de energia.'] = 'Since {0} · ~{1:N1} GB of RAM freed. Turn off to reopen everything and restore the power plan.'
    $h['Desfazendo: {0} ({1})'] = 'Undoing: {0} ({1})'
    $h['Desfazer'] = 'Undo'
    $h['Desfazer marcados'] = 'Undo selected'
    $h['Desfazer tudo'] = 'Undo all'
    $h['Desfazer?'] = 'Undo?'
    $h['desfeito: {0}'] = 'undone: {0}'
    $h['desinstalado: {0}'] = 'uninstalled: {0}'
    $h['Desinstalando {0} app(s)'] = 'Uninstalling {0} app(s)'
    $h['Desinstalar'] = 'Uninstall'
    $h['Desinstalar?'] = 'Uninstall?'
    $h['Desliga "Aumentar precisão do ponteiro": o movimento fica 1:1, o que é bom para jogos.'] = 'Turns off "Enhance pointer precision": movement becomes 1:1, which is good for games.'
    $h['Desliga a gravação em segundo plano da Xbox Game Bar, que come GPU e disco. A Game Bar continua abrindo com Win+G.'] = 'Turns off Xbox Game Bar background recording, which eats GPU and disk. Game Bar still opens with Win+G.'
    $h['Desliga Brave Rewards, Wallet, VPN e o assistente de IA (Leo). O bloqueio de anúncios continua igual.'] = 'Turns off Brave Rewards, Wallet, VPN and the AI assistant (Leo). Ad blocking stays the same.'
    $h['Desliga o envio de pedaços de atualização para outros PCs pela internet (Otimização de Entrega). Os downloads vêm direto da Microsoft.'] = 'Stops sending pieces of updates to other PCs over the internet (Delivery Optimization). Downloads come straight from Microsoft.'
    $h['Desliga o Startup Boost e o modo em segundo plano do Edge, que ficam ocupando RAM mesmo sem você usar o Edge.'] = 'Turns off Edge Startup Boost and background mode, which keep using RAM even when you''re not using Edge.'
    $h['Desliga o túnel IPv6 antigo (Teredo). Reduz tráfego de fundo, mas o chat em grupo do Xbox e alguns jogos P2P podem reclamar de NAT.'] = 'Turns off the old IPv6 tunnel (Teredo). Reduces background traffic, but Xbox party chat and some P2P games may complain about NAT.'
    $h['Desliga recursos que alguém pode usar. Só ligue se sabe que não precisa.'] = 'Turns off features someone might use. Only enable if you know you don''t need them.'
    $h['desligada'] = 'off'
    $h['desligado'] = 'off'
    $h['Desligando o Modo Foco{0}'] = 'Turning off Focus Mode{0}'
    $h['Desligar a localização'] = 'Turn off location'
    $h['Desligar aceleração do mouse'] = 'Turn off mouse acceleration'
    $h['Desligar Copilot e Recall por política'] = 'Turn off Copilot and Recall by policy'
    $h['Desligar Game DVR / captura em segundo plano'] = 'Turn off Game DVR / background capture'
    $h['Desligar hibernação (libera hiberfil.sys)'] = 'Turn off hibernation (frees hiberfil.sys)'
    $h['Desligar ID de anúncios e rastreio de apps'] = 'Turn off advertising ID and app tracking'
    $h['Desligar indexação da busca (WSearch)'] = 'Turn off search indexing (WSearch)'
    $h['Desligar o armazenamento reservado'] = 'Turn off reserved storage'
    $h['Desligar o histórico de atividades'] = 'Turn off activity history'
    $h['Desligar o Multiplane Overlay (MPO)'] = 'Turn off Multiplane Overlay (MPO)'
    $h['Desligar o OneDrive (sem desinstalar)'] = 'Turn off OneDrive (without uninstalling)'
    $h['Desligar o Teredo'] = 'Turn off Teredo'
    $h['Desligar serviços de telemetria'] = 'Turn off telemetry services'
    $h['Desligar serviços do Xbox'] = 'Turn off Xbox services'
    $h['Desligar SysMain (Superfetch)'] = 'Turn off SysMain (Superfetch)'
    $h['Desligar Widgets (notícias)'] = 'Turn off Widgets (news)'
    $h['Desligar WSL e Docker'] = 'Shut down WSL and Docker'
    $h['desligaria a VM do WSL (~{0:N1} GB)'] = 'would shut down the WSL VM (~{0:N1} GB)'
    $h['Desligue o que não precisa abrir junto com o Windows. Funciona igual ao Gerenciador de Tarefas, então dá para religar a qualquer momento.'] = 'Turn off what doesn''t need to start with Windows. Works just like Task Manager, so you can turn things back on anytime.'
    $h['desprovisionado {0}'] = 'deprovisioned {0}'
    $h['Detalhes do SFC em {0}'] = 'SFC details in {0}'
    $h['Dev web'] = 'Web dev'
    $h['Devolver RAM ao Windows'] = 'Give RAM back to Windows'
    $h['Diagnóstico'] = 'Diagnostics'
    $h['Diagnóstico: {0} pontos de atenção  →'] = 'Diagnostics: {0} issues  →'
    $h['Diagnóstico: 1 ponto de atenção  →'] = 'Diagnostics: 1 issue  →'
    $h['Diagnóstico: tudo em ordem  →'] = 'Diagnostics: all good  →'
    $h['DiagTrack (Experiência do Usuário Conectado e Telemetria), dmwappushservice e MapsBroker (mapas offline) desativados.'] = 'DiagTrack (Connected User Experiences and Telemetry), dmwappushservice and MapsBroker (offline maps) disabled.'
    $h['Dicas'] = 'Tips'
    $h['Diferença'] = 'Difference'
    $h['Disco'] = 'Disk'
    $h['Disco esparso: o .vhdx encolhe sozinho'] = 'Sparse disk: the .vhdx shrinks on its own'
    $h['Discos do Docker e WSL'] = 'Docker and WSL disks'
    $h['diskpart falhou em {0} : {1}'] = 'diskpart failed on {0} : {1}'
    $h['DISM terminou (código {0})'] = 'DISM finished (code {0})'
    $h['DISM: baixando e reparando a imagem do Windows (pode demorar)...'] = 'DISM: downloading and repairing the Windows image (may take a while)...'
    $h['DNS de {0} -> {1}'] = 'DNS from {0} -> {1}'
    $h['DNS dos adaptadores de rede'] = 'Network adapter DNS'
    $h['DNS: {0}'] = 'DNS: {0}'
    $h['Do zero'] = 'From scratch'
    $h['docker builder prune: {0}'] = 'docker builder prune: {0}'
    $h['Docker Desktop fechado'] = 'Docker Desktop closed'
    $h['Docker Desktop não encontrado'] = 'Docker Desktop not found'
    $h['docker image prune: {0}'] = 'docker image prune: {0}'
    $h['docker não encontrado'] = 'docker not found'
    $h['Docker não está rodando: abra o Docker Desktop para limpar.'] = 'Docker isn''t running: open Docker Desktop to clean up.'
    $h['Docker: imagens sem uso e cache de build'] = 'Docker: unused images and build cache'
    $h['Documentos e PDF'] = 'Documents & PDF'
    $h['Downloads do Windows Update'] = 'Windows Update downloads'
    $h['Driver com mais de 6 meses: versões novas costumam corrigir desempenho em jogos recentes.'] = 'Driver is over 6 months old: newer versions usually improve performance in recent games.'
    $h['Driver recente.'] = 'Driver is recent.'
    $h['Driver: {0}'] = 'Driver: {0}'
    $h['Economia de energia segura o clock da CPU.'] = 'Power saving holds back the CPU clock.'
    $h['Economia de memória do Chrome'] = 'Chrome Memory Saver'
    $h['Economia de memória do Chrome sempre ligada'] = 'Chrome Memory Saver always on'
    $h['Edge sem propaganda e distrações'] = 'Edge without ads and distractions'
    $h['Edge sem rodar em segundo plano'] = 'Edge without running in the background'
    $h['Editor do Registro'] = 'Registry Editor'
    $h['efeito completo depois de: {0}'] = 'full effect after: {0}'
    $h['Efeitos visuais em "personalizado" com só o essencial: mantém fontes suavizadas e miniaturas, desliga animações, sombras e transparência. Menus abrem mais rápido (MenuShowDelay 100).'] = 'Visual effects set to "custom" with only the essentials: keeps smooth fonts and thumbnails, turns off animations, shadows and transparency. Menus open faster (MenuShowDelay 100).'
    $h['Em CPUs recentes o ganho é pequeno; o consumo parado aumenta.'] = 'On recent CPUs the gain is small; idle power draw goes up.'
    $h['Em desktop Ryzen/Intel recente, o Equilibrado já sobe o clock na hora. Ganho pequeno, mais consumo.'] = 'On recent Ryzen/Intel desktops, Balanced already ramps up the clock instantly. Small gain, more power draw.'
    $h['Em desktop, Equilibrado ou Alto desempenho já sobem o clock na hora.'] = 'On desktops, Balanced or High Performance already ramp up the clock instantly.'
    $h['Em GPUs NVIDIA 10+ e AMD RX 5000+ costuma reduzir a latência.'] = 'On NVIDIA 10+ and AMD RX 5000+ GPUs it usually reduces latency.'
    $h['Em ordem'] = 'All good'
    $h['Em SSD/NVMe o ganho do SysMain é pequeno e ele usa RAM e disco. Pode deixar a primeira abertura de alguns apps um pouco mais lenta.'] = 'On SSD/NVMe the gain from SysMain is small and it uses RAM and disk. It may make some apps a bit slower the first time they open.'
    $h['Em vez de "Aguarde", aparece qual etapa está rodando. Útil quando o PC demora para desligar.'] = 'Instead of "Please wait", shows which step is running. Useful when the PC takes a long time to shut down.'
    $h['Enquanto não reinicia, o Windows Update fica trabalhando em segundo plano.'] = 'Until you restart, Windows Update keeps working in the background.'
    $h['erro em {0}: {1}'] = 'error in {0}: {1}'
    $h['erro nas exclusões: {0}'] = 'exclusions error: {0}'
    $h['Erro: {0}'] = 'Error: {0}'
    $h['Escolha um perfil para começar. Ele só marca as opções nas outras telas: você revisa tudo e nada muda até clicar em Aplicar.'] = 'Pick a profile to get started. It only selects options on the other screens: you review everything and nothing changes until you click Apply.'
    $h['Esconde a página "Início" das Configurações, que mostra propaganda de serviços da Microsoft.'] = 'Hides the Settings "Home" page, which shows ads for Microsoft services.'
    $h['Esconde o botão de Copilot e Visão de Tarefas, deixa a busca só como ícone e liga "Finalizar tarefa" no clique direito dos apps da barra.'] = 'Hides the Copilot and Task View buttons, shows search as an icon only and turns on "End task" when right-clicking taskbar apps.'
    $h['escreveria {0}{1}:'] = 'would write {0}{1}:'
    $h['Escritório'] = 'Office'
    $h['Espaço livre em {0} {1}'] = 'Free space on {0} {1}'
    $h['Espaço no disco do sistema.'] = 'Space on the system drive.'
    $h['Espere um pouco'] = 'Please wait'
    $h['Esquece endereços de sites guardados. Ajuda quando um site mudou de servidor e não abre.'] = 'Forgets cached website addresses. Helps when a site moved to a new server and won''t open.'
    $h['Essa é a velocidade padrão (JEDEC). Se o pente for vendido como mais rápido (veja a etiqueta: {0}), ligue o EXPO/XMP na BIOS.'] = 'That''s the standard speed (JEDEC). If the RAM was sold as faster (check the label: {0}), turn on EXPO/XMP in the BIOS.'
    $h['Essencial'] = 'Essential'
    $h['essencial'] = 'essential'
    $h['Essencial + Git, Node, Go, Docker e WSL com teto de RAM.'] = 'Essential + Git, Node, Go, Docker and WSL with a RAM cap.'
    $h['Essencial + OBS, Audacity, HandBrake, GIMP e Figma.'] = 'Essential + OBS, Audacity, HandBrake, GIMP and Figma.'
    $h['Essencial + Steam, Epic e Discord, HAGS e prioridade para jogos.'] = 'Essential + Steam, Epic and Discord, HAGS and game priority.'
    $h['Esses serviços quase sempre ficam parados de qualquer jeito.'] = 'These services are almost always idle anyway.'
    $h['Esta máquina agora'] = 'This machine now'
    $h['Estabilidade para quem gerencia os próprios drivers.'] = 'Stability for people who manage their own drivers.'
    $h['Estabilidade: evita pegar versão nova do Windows no lançamento.'] = 'Stability: avoids getting a new Windows version at launch.'
    $h['Estável e rápido no mundo todo.'] = 'Stable and fast worldwide.'
    $h['Este Windows não oferece o plano Desempenho Máximo.'] = 'This Windows doesn''t offer the Ultimate Performance plan.'
    $h['Estudante'] = 'Student'
    $h['estudante'] = 'student'
    $h['Esvaziar a Lixeira'] = 'Empty the Recycle Bin'
    $h['Evidência fraca: economia de RAM mínima; se um serviço travar, leva outros junto.'] = 'Weak evidence: minimal RAM savings; if one service crashes, it takes others with it.'
    $h['Evidência fraca: em SSD o ganho é pequeno e alguns apps abrem mais devagar.'] = 'Weak evidence: on SSDs the gain is small and some apps open slower.'
    $h['Evidência fraca: em testes com jogos atuais a diferença fica dentro da margem de erro.'] = 'Weak evidence: in tests with current games the difference is within the margin of error.'
    $h['Evita erros de "caminho muito longo" com node_modules, repositórios git e projetos aninhados.'] = 'Prevents "path too long" errors with node_modules, git repos and nested projects.'
    $h['Evita programas pesados instalados sem você pedir.'] = 'Prevents heavy programs from being installed without you asking.'
    $h['Evita travamentos e "memória insuficiente" com WSL/Docker e jogos.'] = 'Prevents freezes and "out of memory" with WSL/Docker and games.'
    $h['Excluir ''{0}'' do antivírus deixaria muita coisa sem proteção. Escolha uma pasta de projeto ou de cache.'] = 'Excluding ''{0}'' from the antivirus would leave too much unprotected. Pick a project or cache folder.'
    $h['exclusão do Defender ({0}): {1}'] = 'Defender exclusion ({0}): {1}'
    $h['exclusão do Defender removida: {0}'] = 'Defender exclusion removed: {0}'
    $h['Exclusões do Defender'] = 'Defender exclusions'
    $h['Exclusões do Defender ({0} pasta(s))'] = 'Defender exclusions ({0} folder(s))'
    $h['Exclusões do Defender precisam de admin'] = 'Defender exclusions need admin'
    $h['Exclusões do Defender: {0}'] = 'Defender exclusions: {0}'
    $h['executaria: {0}'] = 'would run: {0}'
    $h['Explorer para dev'] = 'File Explorer for devs'
    $h['Explorer sem "descobrir" o tipo de cada pasta'] = 'File Explorer without "detecting" each folder''s type'
    $h['Exportar perfil'] = 'Export profile'
    $h['exportaria {0} chaves do registro para {1}'] = 'would export {0} registry keys to {1}'
    $h['Faça backup e planeje trocar este disco.'] = 'Back up and plan to replace this drive.'
    $h['Falha ao criar ponto de restauração: {0}'] = 'Failed to create restore point: {0}'
    $h['falha ao desprovisionar {0}: {1}'] = 'failed to deprovision {0}: {1}'
    $h['Falha ao instalar o Chocolatey: {0}'] = 'Failed to install Chocolatey: {0}'
    $h['falha ao remover {0}: {1}'] = 'failed to remove {0}: {1}'
    $h['Falha ao restaurar {0}: {1}'] = 'Failed to restore {0}: {1}'
    $h['falha em {0}: {1}'] = 'failed on {0}: {1}'
    $h['falhou: {0}'] = 'failed: {0}'
    $h['faria: {0}'] = 'would do: {0}'
    $h['Fecha o Docker Desktop e a VM do WSL (devolve a RAM dela). Containers param.'] = 'Closes Docker Desktop and the WSL VM (gives its RAM back). Containers stop.'
    $h['fechado: {0} ({1} processos, ~{2} MB)'] = 'closed: {0} ({1} processes, ~{2} MB)'
    $h['Fechar'] = 'Close'
    $h['Fechar agora cancela depois do passo atual. Quer fechar mesmo assim?'] = 'Closing now cancels after the current step. Close anyway?'
    $h['Fechar apps de fundo'] = 'Close background apps'
    $h['fecharia {0} processo(s) de {1} (~{2} MB)'] = 'would close {0} process(es) of {1} (~{2} MB)'
    $h['fecharia o Docker Desktop'] = 'would close Docker Desktop'
    $h['Ferramenta antiga para testar portas e equipamentos de rede.'] = 'Old tool for testing ports and network devices.'
    $h['Ferramentas pro'] = 'Pro tools'
    $h['Filmes e TV'] = 'Movies & TV'
    $h['Frias.dev PC Setup {0} - {1}{2}'] = 'Frias.dev PC Setup {0} - {1}{2}'
    $h['Frias.dev PC Setup {0} iniciado ({1}).'] = 'Frias.dev PC Setup {0} started ({1}).'
    $h['Frias.dev PC Setup: mede o PC 3 min depois do login e compara com antes. Roda uma vez e se apaga.'] = 'Frias.dev PC Setup: measures the PC 3 min after sign-in and compares it with before. Runs once and deletes itself.'
    $h['Game DVR desligado por política'] = 'Game DVR turned off by policy'
    $h['Ganho visível em pastas grandes.'] = 'Noticeable gain in large folders.'
    $h['Gerenciador de Dispositivos'] = 'Device Manager'
    $h['Gerenciador de Tarefas'] = 'Task Manager'
    $h['Gerenciamento de Disco'] = 'Disk Management'
    $h['Gerenciamento do Computador'] = 'Computer Management'
    $h['gravado {0}'] = 'wrote {0}'
    $h['Gravador de Som'] = 'Sound Recorder'
    $h['Hub de Feedback'] = 'Feedback Hub'
    $h['ícone vazio'] = 'empty icon'
    $h['Ícones dos apps'] = 'App icons'
    $h['ID de publicidade, rastreio de inicialização de apps e sugestões de "experiências personalizadas" desligados.'] = 'Advertising ID, app launch tracking and "tailored experiences" suggestions turned off.'
    $h['Importar perfil'] = 'Import profile'
    $h['Impressoras'] = 'Printers'
    $h['Inicialização'] = 'Startup'
    $h['Inicialização: {0}'] = 'Startup: {0}'
    $h['Iniciar sem arquivos recentes'] = 'Start without recent files'
    $h['Início'] = 'Home'
    $h['instalado'] = 'installed'
    $h['instalado: {0}'] = 'installed: {0}'
    $h['Instalador de Aplicativos registrado'] = 'App Installer registered'
    $h['instalando {0} ...'] = 'installing {0} ...'
    $h['Instalando {0} app(s) via {1}'] = 'Installing {0} app(s) via {1}'
    $h['Instalando o Chocolatey...'] = 'Installing Chocolatey...'
    $h['Instalar o Chocolatey precisa de admin.'] = 'Installing Chocolatey needs admin.'
    $h['instalaria o Chocolatey (script oficial de community.chocolatey.org)'] = 'would install Chocolatey (official script from community.chocolatey.org)'
    $h['instalaria o Chocolatey antes'] = 'would install Chocolatey first'
    $h['Instale pelo catálogo de apps (Docker Desktop).'] = 'Install it from the app catalog (Docker Desktop).'
    $h['Integridade de Memória (HVCI)'] = 'Memory Integrity (HVCI)'
    $h['Interface leve (efeitos visuais)'] = 'Lightweight UI (visual effects)'
    $h['já aplicado'] = 'already applied'
    $h['já desligado'] = 'already off'
    $h['já está desligado: {0} ({1})'] = 'already off: {0} ({1})'
    $h['já está ok: {0}'] = 'already ok: {0}'
    $h['já está ok: {0}\{1}'] = 'already ok: {0}\{1}'
    $h['já está ok: Alto Desempenho'] = 'already ok: High Performance'
    $h['já está ok: armazenamento reservado desligado'] = 'already ok: reserved storage off'
    $h['já está ok: Desempenho Máximo'] = 'already ok: Ultimate Performance'
    $h['já está ok: exclusão {0}'] = 'already ok: exclusion {0}'
    $h['já está ok: hibernação desligada'] = 'already ok: hibernation off'
    $h['já está ok: menu clássico'] = 'already ok: classic menu'
    $h['já está ok: menu F8 ligado'] = 'already ok: F8 menu on'
    $h['já está ok: OneDrive não está instalado'] = 'already ok: OneDrive isn''t installed'
    $h['já está ok: pagefile automático'] = 'already ok: automatic pagefile'
    $h['já está ok: serviço {0} ({1})'] = 'already ok: service {0} ({1})'
    $h['já está ok: tarefa {0} desativada'] = 'already ok: task {0} disabled'
    $h['já está ok: varredura leve'] = 'already ok: light scan'
    $h['já instalado: {0}'] = 'already installed: {0}'
    $h['Jogos'] = 'Games'
    $h['Journal mantido em {0} ({1} falhas).'] = 'Journal kept on {0} ({1} failures).'
    $h['Junta os serviços do Windows em menos processos svchost. A lista do Gerenciador de Tarefas fica bem menor.'] = 'Groups Windows services into fewer svchost processes. The Task Manager list gets much shorter.'
    $h['Kit "{0}" marcado: {1} apps.'] = 'Kit "{0}" checked: {1} apps.'
    $h['Lendo o estado do sistema (apps, tweaks, inicialização)...'] = 'Reading system state (apps, tweaks, startup)...'
    $h['lendo o estado do sistema...'] = 'reading system state...'
    $h['Leva uns {0} minuto(s). Continuar?'] = 'Takes about {0} minute(s). Continue?'
    $h['Libera espaço no disco do sistema; o desempenho fica igual.'] = 'Frees space on the system drive; performance stays the same.'
    $h['Libera os ~7 GB que o Windows guarda para atualizações. Se o disco estiver muito cheio, uma atualização pode falhar.'] = 'Frees the ~7 GB Windows keeps for updates. If the drive is very full, an update may fail.'
    $h['Libera upload da sua conexão, bom para jogos online e chamadas.'] = 'Frees up your upload bandwidth, good for online games and calls.'
    $h['Libera vários GB no C: (hiberfil.sys).'] = 'Frees several GB on C: (hiberfil.sys).'
    $h['Liberar o PC para jogar ou renderizar'] = 'Free up the PC for gaming or rendering'
    $h['Liga o tema escuro do sistema e dos apps.'] = 'Turns on dark theme for the system and apps.'
    $h['ligada'] = 'on'
    $h['Ligada por política.'] = 'Enabled by policy.'
    $h['ligado'] = 'on'
    $h['Ligando o Modo Foco{0}'] = 'Turning on Focus Mode{0}'
    $h['Ligar e desligar pedem reinício. Dá para desfazer na tela Desfazer.'] = 'Turning on and off requires a restart. You can undo it on the Undo screen.'
    $h['Ligar o agendamento de GPU acelerado por hardware (HAGS)'] = 'Turn on hardware-accelerated GPU scheduling (HAGS)'
    $h['Ligar o Modo de Jogo'] = 'Turn on Game Mode'
    $h['Ligar o Sensor de Armazenamento'] = 'Turn on Storage Sense'
    $h['Limita a RAM da VM do WSL/Docker (sem isso ela pega até 50% da memória).'] = 'Caps the WSL/Docker VM''s RAM (without it, it takes up to 50% of memory).'
    $h['Limpa o cache da Store. Para download travado ou Store que não abre.'] = 'Clears the Store cache. For stuck downloads or a Store that won''t open.'
    $h['Limpar'] = 'Clean'
    $h['Limpar o cache de DNS'] = 'Flush DNS cache'
    $h['Limpar seleção'] = 'Clear selection'
    $h['Limpeza ({0} item(s)) - não tem desfazer, é só cache/temporário'] = 'Cleanup ({0} item(s)) - no undo, it''s just cache/temp files'
    $h['Limpezas: {0}  (sem desfazer, é cache)'] = 'Cleanups: {0}  (no undo, it''s cache)'
    $h['Linha de base salva agora ({0}). Rode -Report de novo depois para comparar.'] = 'Baseline saved now ({0}). Run -Report again later to compare.'
    $h['Linha de base salva: {0}'] = 'Baseline saved: {0}'
    $h['Linha de base x agora'] = 'Baseline vs. now'
    $h['Livre no {0}'] = 'Free on {0}'
    $h['Mais privacidade e menos apps instalados sozinhos.'] = 'More privacy and fewer apps installing themselves.'
    $h['Mantém o disco limpo com o tempo.'] = 'Keeps the drive clean over time.'
    $h['Mapas'] = 'Maps'
    $h['Máquina'] = 'Machine'
    $h['Máquina (32 bits)'] = 'Machine (32-bit)'
    $h['Máquinas virtuais da Microsoft. Só nas edições Pro, Enterprise e Education.'] = 'Microsoft virtual machines. Pro, Enterprise and Education editions only.'
    $h['Marca as pastas node_modules dos projetos no seu perfil como "não indexar". A busca para de ler milhares de arquivos de dependência a cada npm install.'] = 'Marks the node_modules folders of projects in your user folder as "don''t index". Search stops reading thousands of dependency files on every npm install.'
    $h['Marcar os seguros'] = 'Check the safe ones'
    $h['Marcar tweak'] = 'Select tweak'
    $h['Marque o que quer desfazer.'] = 'Select what you want to undo.'
    $h['Marque os apps que quer atualizar (ou clique em "com atualização: marcar").'] = 'Select the apps you want to update (or click "with updates: select").'
    $h['Marque os apps que quer desinstalar.'] = 'Select the apps you want to uninstall.'
    $h['Marque pelo menos uma opção do Modo Foco.'] = 'Select at least one Focus Mode option.'
    $h['Média desde que abriram: {0}. Se você não estava usando esses apps, eles estão rodando à toa em segundo plano.'] = 'Average since they opened: {0}. If you weren''t using these apps, they''re running in the background for nothing.'
    $h['Medição agendada ✓'] = 'Measurement scheduled ✓'
    $h['Medição agendada: 3 minutos depois do próximo login (roda uma vez e se apaga).'] = 'Measurement scheduled: 3 minutes after the next sign-in (runs once and deletes itself).'
    $h['Medição pós-reinício salva.'] = 'Post-restart measurement saved.'
    $h['medido ao rodar'] = 'measured at run time'
    $h['Medido pelo Windows em {0}. O segundo número cresce com cada app na inicialização.'] = 'Measured by Windows on {0}. The second number grows with every startup app.'
    $h['Medindo o sistema (antes)...'] = 'Measuring the system (before)...'
    $h['Medindo o sistema (depois)...'] = 'Measuring the system (after)...'
    $h['médio'] = 'medium'
    $h['Memória'] = 'Memory'
    $h['Memória comprometida'] = 'Committed memory'
    $h['Menos disco/CPU com muitos arquivos, mas a busca fica lenta. Prefira "Busca do Windows sem node_modules".'] = 'Less disk/CPU with many files, but search gets slow. Prefer "Windows Search without node_modules".'
    $h['Menos latência em GPUs recentes.'] = 'Lower latency on recent GPUs.'
    $h['Menos latência em GPUs recentes. Em alguns jogos dá stutter: por isso tem desfazer.'] = 'Lower latency on recent GPUs. Some games stutter: that''s why there''s undo.'
    $h['Menos RAM; notificações de apps da Store podem atrasar.'] = 'Less RAM; Store app notifications may be delayed.'
    $h['Menos um app sincronizando em segundo plano.'] = 'One less app syncing in the background.'
    $h['Menu de contexto clássico (sem "Mostrar mais opções")'] = 'Classic context menu (no "Show more options")'
    $h['menu de contexto clássico ligado'] = 'classic context menu on'
    $h['Menu de recuperação no F8'] = 'Recovery menu on F8'
    $h['menu de recuperação no F8 ligado'] = 'F8 recovery menu on'
    $h['Mesma coisa do tweak seguro, mas por política da máquina, para o Windows não religar sozinho.'] = 'Same as the safe tweak, but as a machine policy, so Windows doesn''t turn it back on by itself.'
    $h['Métrica'] = 'Metric'
    $h['Mexe em serviços e políticas da máquina. Leia antes de ligar.'] = 'Changes machine services and policies. Read before turning on.'
    $h['Modo de Jogo'] = 'Game Mode'
    $h['Modo escuro no Windows e nos apps'] = 'Dark mode in Windows and apps'
    $h['Modo Foco desligado: tudo voltou como estava.'] = 'Focus Mode off: everything is back as it was.'
    $h['Modo Foco ligado'] = 'Focus Mode on'
    $h['Modo Foco ligado: ~{0:N1} GB de RAM liberados.'] = 'Focus Mode on: ~{0:N1} GB of RAM freed.'
    $h['Modo simulação'] = 'Simulation mode'
    $h['Mostra extensões de arquivo e arquivos ocultos, abre em "Este Computador" e mostra o caminho completo na barra de título.'] = 'Shows file extensions and hidden files, opens to "This PC" and shows the full path in the title bar.'
    $h['Mostrar o que o Windows faz ao ligar e desligar'] = 'Show what Windows is doing at startup and shutdown'
    $h['Mudar a política de atualizações?'] = 'Change the update policy?'
    $h['Multimídia'] = 'Multimedia'
    $h['Na inicialização'] = 'At startup'
    $h['Nada aplicado ainda (ou tudo já foi desfeito).'] = 'Nothing applied yet (or everything has been undone).'
    $h['nada é alterado'] = 'nothing is changed'
    $h['Nada marcado'] = 'Nothing selected'
    $h['Nada marcado. Você escolhe item por item.'] = 'Nothing selected. You choose item by item.'
    $h['Nada para corrigir'] = 'Nothing to fix'
    $h['Nada para desfazer em ''{0}''.'] = 'Nothing to undo in ''{0}''.'
    $h['Nada rodando pesado em segundo plano.'] = 'Nothing heavy running in the background.'
    $h['Nada selecionado'] = 'Nothing selected'
    $h['não'] = 'no'
    $h['não atualizou: {0} (código {1})'] = 'didn''t update: {0} (code {1})'
    $h['Não baixar apps de fabricantes ao conectar dispositivos'] = 'Don''t download manufacturer apps when connecting devices'
    $h['não desinstalou: {0} (código {1})'] = 'didn''t uninstall: {0} (code {1})'
    $h['Não deu para abrir: {0}'] = 'Couldn''t open: {0}'
    $h['Não deu para agendar: veja o Log.'] = 'Couldn''t schedule: see the Log.'
    $h['Não deu para ativar a Restauração do Sistema: {0}'] = 'Couldn''t turn on System Restore: {0}'
    $h['Não deu para importar'] = 'Couldn''t import'
    $h['não deu para registrar: {0}'] = 'couldn''t register: {0}'
    $h['não deu para renomear {0}: {1}'] = 'couldn''t rename {0}: {1}'
    $h['não disponível nesta edição'] = 'not available in this edition'
    $h['não encontrado na inicialização: {0}'] = 'not found in startup: {0}'
    $h['não está instalado: {0}'] = 'not installed: {0}'
    $h['não instalado'] = 'not installed'
    $h['não instalado: {0}'] = 'not installed: {0}'
    $h['não reabriu {0} : {1}'] = 'didn''t reopen {0} : {1}'
    $h['Não use se não tiver Linux instalado.'] = 'Don''t use if you don''t have Linux installed.'
    $h['Navegador'] = 'Browser'
    $h['Navegadores'] = 'Browsers'
    $h['Necessário para jogos antigos (anos 2000) rodarem.'] = 'Needed for old games (2000s era) to run.'
    $h['Nenhum .vhdx para compactar.'] = 'No .vhdx to compact.'
    $h['nenhum acima de 3%'] = 'none above 3%'
    $h['Nenhum adaptador de rede conectado.'] = 'No network adapter connected.'
    $h['Nenhum app acessa sua localização e os mapas offline param de se atualizar. Clima e "Localizar meu dispositivo" deixam de saber onde você está.'] = 'No app can access your location and offline maps stop updating. Weather and "Find my device" no longer know where you are.'
    $h['Nenhum app de inicialização encontrado.'] = 'No startup apps found.'
    $h['Nenhum app marcado'] = 'No apps selected'
    $h['Nenhum disco do Docker/WSL encontrado.'] = 'No Docker/WSL disk found.'
    $h['Nenhum SSD secundário com espaço de sobra: o pagefile fica onde está.'] = 'No secondary SSD with spare space: the pagefile stays where it is.'
    $h['Nenhuma atualização por 35 dias (o máximo do Windows). Bom antes de uma viagem, prova ou campeonato.'] = 'No updates for 35 days (the Windows maximum). Good before a trip, exam or tournament.'
    $h['Nenhuma pasta node_modules nova para marcar.'] = 'No new node_modules folders to mark.'
    $h['Notícias (Bing News)'] = 'News (Bing News)'
    $h['Num Lock ligado ao entrar'] = 'Num Lock on at sign-in'
    $h['O .wslconfig limita a VM.'] = 'The .wslconfig caps the VM.'
    $h['O arquivo não parece um perfil válido.'] = 'The file doesn''t look like a valid profile.'
    $h['O básico para qualquer PC: sem propaganda, telemetria e bloatware, mais leve.'] = 'The basics for any PC: no ads, telemetry or bloatware, and lighter.'
    $h['O clique direito volta a mostrar o menu completo direto.'] = 'Right-click shows the full menu again right away.'
    $h['O Creative Cloud e seus ajudantes costumam gastar CPU e RAM o tempo todo, mesmo sem nenhum app da Adobe aberto.'] = 'Creative Cloud and its helpers tend to use CPU and RAM all the time, even with no Adobe app open.'
    $h['O Creative Cloud em segundo plano pode ocupar um núcleo de CPU direto.'] = 'Creative Cloud in the background can keep a CPU core busy.'
    $h['O Edge para de ocupar RAM quando está fechado.'] = 'Edge stops using RAM when it''s closed.'
    $h['O Explorer para de analisar o conteúdo das pastas para escolher um modelo (Imagens, Músicas...). Pastas com milhares de arquivos, como Downloads, abrem muito mais rápido.'] = 'File Explorer stops scanning folder contents to pick a template (Pictures, Music...). Folders with thousands of files, like Downloads, open much faster.'
    $h['O Iniciar e o Explorer param de mostrar os arquivos abertos recentemente.'] = 'Start and File Explorer stop showing recently opened files.'
    $h['O mais rápido na maioria dos lugares, com foco em privacidade.'] = 'The fastest in most places, with a focus on privacy.'
    $h['O Modo Foco já está ligado.'] = 'Focus Mode is already on.'
    $h['O Modo Foco não está ligado.'] = 'Focus Mode isn''t on.'
    $h['O que realmente pesa nesta máquina, medido agora. Só leitura: as correções marcam o tweak certo e passam pelo fluxo normal (simulação, confirmação e desfazer).'] = 'What really weighs on this machine, measured now. Read-only: fixes select the right tweak and go through the normal flow (simulation, confirmation and undo).'
    $h['O Recall usa disco e CPU quando ativo; o Copilot quase nada.'] = 'Recall uses disk and CPU when active; Copilot barely any.'
    $h['O SSD é avisado do que foi apagado e mantém a velocidade.'] = 'The SSD is told what was deleted and keeps its speed.'
    $h['O teclado numérico já vem ligado quando você entra na sua conta.'] = 'The number pad is already on when you sign in.'
    $h['O Windows limpa temporários e a lixeira sozinho (arquivos com mais de 30 dias).'] = 'Windows cleans up temp files and the Recycle Bin on its own (files older than 30 days).'
    $h['O Windows para de registrar e enviar os apps e arquivos que você abre (Linha do Tempo).'] = 'Windows stops recording and sending the apps and files you open (Timeline).'
    $h['O Windows prioriza o jogo aberto.'] = 'Windows prioritizes the open game.'
    $h['O Windows Update para de instalar drivers (por exemplo, trocar seu driver de vídeo por um mais antigo). Você passa a atualizar drivers pelo site do fabricante.'] = 'Windows Update stops installing drivers (for example, replacing your graphics driver with an older one). You update drivers from the manufacturer''s site instead.'
    $h['Obter Ajuda'] = 'Get Help'
    $h['OneDrive desinstalado'] = 'OneDrive uninstalled'
    $h['Opções de Energia'] = 'Power Options'
    $h['Os pentes aguentam {0} MT/s mas estão rodando a {1}. Ligue o EXPO (AMD) ou XMP (Intel) na BIOS: é o maior ganho de desempenho grátis que existe, principalmente em Ryzen.'] = 'The RAM supports {0} MT/s but is running at {1}. Turn on EXPO (AMD) or XMP (Intel) in the BIOS: it''s the biggest free performance gain there is, especially on Ryzen.'
    $h['Outros apps instalados'] = 'Other installed apps'
    $h['Padrão'] = 'Default'
    $h['padrão do Windows'] = 'Windows default'
    $h['pagefile -> automático'] = 'pagefile -> automatic'
    $h['Pagefile no disco do sistema'] = 'Pagefile on the system drive'
    $h['Pagefile no SSD secundário'] = 'Pagefile on secondary SSD'
    $h['Pagefile: "mover para o SSD secundário" e "automático" estão marcados; fico só com o de mover.'] = 'Pagefile: "move to secondary SSD" and "automatic" are both selected; keeping only the move.'
    $h['Painéis clássicos'] = 'Classic panels'
    $h['Painel de Controle'] = 'Control Panel'
    $h['Para de indexar arquivos (menos disco/CPU em pastas cheias de node_modules). A busca do Iniciar e do Outlook fica bem mais lenta.'] = 'Stops indexing files (less disk/CPU in folders full of node_modules). Start and Outlook search get much slower.'
    $h['Para dev, praticamente obrigatório.'] = 'For devs, practically a must.'
    $h['Para ícones brancos, trocados ou que não aparecem.'] = 'For white, mixed-up or missing icons.'
    $h['Para mudar o disco de lugar, use Docker Desktop › Settings › Resources › Advanced › Disk image location. Ele move os dados sem perder as imagens.'] = 'To move the disk, use Docker Desktop › Settings › Resources › Advanced › Disk image location. It moves the data without losing images.'
    $h['Para os serviços, troca a pasta de downloads e o catálogo de assinaturas por pastas novas e liga tudo de novo. Resolve atualização travada ou com erro.'] = 'Stops the services, swaps the download folder and signature catalog for new ones and starts everything again. Fixes stuck or failing updates.'
    $h['Para quem tem Windows e Linux no mesmo PC: o relógio para de ficar errado ao trocar de sistema.'] = 'For people with Windows and Linux on the same PC: the clock stops being wrong when switching systems.'
    $h['Para valer tudo: {0}.'] = 'For everything to take effect: {0}.'
    $h['pararia {0}, renomearia SoftwareDistribution e catroot2 e ligaria tudo de novo'] = 'would stop {0}, rename SoftwareDistribution and catroot2 and start everything again'
    $h['Parei: sem ponto de restauração. Marque "continuar sem ponto de restauração" para seguir mesmo assim.'] = 'Stopped: no restore point. Check "continue without a restore point" to proceed anyway.'
    $h['Pasta ampla demais'] = 'Folder too broad'
    $h['Pasta de código ou cache para o Defender ignorar'] = 'Code or cache folder for Defender to skip'
    $h['Pasta de temporários'] = 'Temp folder'
    $h['Pasta Inicializar (todos)'] = 'Startup folder (all users)'
    $h['Pasta Inicializar (usuário)'] = 'Startup folder (user)'
    $h['pasta não existe, pulando: {0}'] = 'folder doesn''t exist, skipping: {0}'
    $h['Pausa todas as atualizações por 35 dias (o máximo que o Windows permite). Depois disso ele volta a atualizar sozinho.'] = 'Pauses all updates for 35 days (the maximum Windows allows). After that, it resumes updating on its own.'
    $h['pausar 5 semanas'] = 'pause 5 weeks'
    $h['pede reinício'] = 'needs restart'
    $h['Pedido por jogos e programas mais antigos. Baixa pelo Windows Update.'] = 'Required by older games and programs. Downloads through Windows Update.'
    $h['pendente'] = 'pending'
    $h['Perfil carregado. Revise as telas e clique em {0}.'] = 'Profile loaded. Review the screens and click {0}.'
    $h['Perfil com schema desconhecido: {0}'] = 'Profile with unknown schema: {0}'
    $h['Perfil de dev'] = 'Dev profile'
    $h['Perfil EXPO/XMP da RAM'] = 'RAM EXPO/XMP profile'
    $h['Perfil exportado: {0}'] = 'Profile exported: {0}'
    $h['Permite acessar este PC por SSH de outra máquina. Libera a porta 22 no firewall.'] = 'Lets you access this PC over SSH from another machine. Opens port 22 in the firewall.'
    $h['Permitir caminhos longos (mais de 260 caracteres)'] = 'Allow long paths (over 260 characters)'
    $h['personalizado'] = 'custom'
    $h['Personalizado'] = 'Custom'
    $h['Pessoas'] = 'People'
    $h['Plano de energia'] = 'Power plan'
    $h['plano de energia -> Alto Desempenho'] = 'power plan -> High Performance'
    $h['plano de energia -> Desempenho Máximo'] = 'power plan -> Ultimate Performance'
    $h['Plano de energia Alto Desempenho'] = 'High Performance power plan'
    $h['Plano de energia Desempenho Máximo'] = 'Ultimate Performance power plan'
    $h['plano de energia já está no máximo'] = 'power plan is already at maximum'
    $h['plano de energia no máximo'] = 'power plan at maximum'
    $h['Plano de energia no máximo'] = 'Power plan at maximum'
    $h['plano de energia restaurado'] = 'power plan restored'
    $h['Pode custar um pouco de desempenho em vídeos e janelas.'] = 'May cost a bit of performance in videos and windows.'
    $h['Política AllowTelemetry no mínimo permitido pela edição e desativa as tarefas agendadas do Programa de Aperfeiçoamento (CEIP) e do Compatibility Appraiser.'] = 'Sets the AllowTelemetry policy to the minimum the edition allows and disables the Customer Experience Improvement Program (CEIP) and Compatibility Appraiser scheduled tasks.'
    $h['Política de atualizações: {0}'] = 'Update policy: {0}'
    $h['Política que impede o OneDrive de sincronizar e de iniciar com o Windows. Os arquivos já baixados continuam na pasta.'] = 'Policy that stops OneDrive from syncing and starting with Windows. Files already downloaded stay in the folder.'
    $h['Política que impede o Windows de instalar sozinho jogos e apps de parceiros (Candy Crush e afins) em contas novas.'] = 'Policy that stops Windows from installing partner games and apps on its own (Candy Crush and the like) on new accounts.'
    $h['ponto de atenção'] = 'issue'
    $h['Ponto de restauração criado.'] = 'Restore point created.'
    $h['Ponto de restauração precisa de admin.'] = 'Restore point needs admin.'
    $h['pontos de atenção'] = 'issues'
    $h['Por padrão, se o Windows não criar o ponto de restauração, nada é aplicado.'] = 'By default, if Windows doesn''t create the restore point, nothing is applied.'
    $h['Portal de Realidade Misturada'] = 'Mixed Reality Portal'
    $h['Pouca CPU/RAM de verdade; vale mais pela privacidade.'] = 'Little real CPU/RAM gain; worth it mostly for privacy.'
    $h['Pouca RAM livre: o Windows começa a comprimir e paginar. Veja o que está aberto e o teto do WSL.'] = 'Low free RAM: Windows starts compressing and paging. Check what''s open and the WSL cap.'
    $h['precisa de admin'] = 'needs admin'
    $h['precisa de admin: {0}'] = 'needs admin: {0}'
    $h['precisa de admin: {0} ({1})'] = 'needs admin: {0} ({1})'
    $h['precisa de admin: {0}\{1}'] = 'needs admin: {0}\{1}'
    $h['precisa de admin: serviço {0}'] = 'needs admin: service {0}'
    $h['Precisa de permissão de administrador. Rode de novo e aceite o UAC (ou use -NoElevate para só simular).'] = 'Needs administrator permission. Run again and accept the UAC prompt (or use -NoElevate to only simulate).'
    $h['precisa rodar como admin'] = 'must run as admin'
    $h['Precisão de mira, não velocidade.'] = 'Aim precision, not speed.'
    $h['Preferir IPv4 ao IPv6'] = 'Prefer IPv4 over IPv6'
    $h['Prioridade para jogos (MMCSS)'] = 'Game priority (MMCSS)'
    $h['privacidade'] = 'privacy'
    $h['Privacidade'] = 'Privacy'
    $h['Privacidade; ganho de desempenho pequeno.'] = 'Privacy; small performance gain.'
    $h['procurando atualizações...'] = 'checking for updates...'
    $h['Programas e Recursos'] = 'Programs and Features'
    $h['Pronto.'] = 'Done.'
    $h['Pronto. Escolha um perfil ou marque o que quiser.'] = 'Ready. Pick a profile or select what you want.'
    $h['Propriedades do Sistema'] = 'System Properties'
    $h['Protege contra drivers maliciosos e custa de 5 a 10% em alguns jogos. A ferramenta não desliga isso sozinha: se quiser, a decisão é sua, em Segurança do Windows.'] = 'Protects against malicious drivers and costs 5 to 10% in some games. The tool won''t turn it off by itself: if you want to, that''s your call, in Windows Security.'
    $h['protegido'] = 'protected'
    $h['protegido (nunca remover): {0}'] = 'protected (never remove): {0}'
    $h['protegido, não desligo: {0}'] = 'protected, not turning off: {0}'
    $h['pulado: precisa rodar como admin'] = 'skipped: must run as admin'
    $h['Quantidade razoável.'] = 'Reasonable number.'
    $h['RAM em uso {1} GB · {2} apps na inicialização.'] = 'RAM in use {1} GB · {2} startup apps.'
    $h['RAM em uso agora'] = 'RAM in use now'
    $h['reaberto: {0}'] = 'reopened: {0}'
    $h['Reabrir o Chrome'] = 'Reopen Chrome'
    $h['reabriria {0}'] = 'would reopen {0}'
    $h['reativaria tarefa {0}{1}'] = 'would re-enable task {0}{1}'
    $h['Recriar o cache de ícones'] = 'Rebuild the icon cache'
    $h['Recurso do Windows: {0}'] = 'Windows feature: {0}'
    $h['Recursos do Windows'] = 'Windows features'
    $h['Reduz a latência em GPUs NVIDIA série 10+ e AMD RX 5000+. Precisa reiniciar.'] = 'Reduces latency on NVIDIA 10 series+ and AMD RX 5000+ GPUs. Requires a restart.'
    $h['Região'] = 'Region'
    $h['Registra de novo o Instalador de Aplicativos e reseta as fontes do winget. Para quando a instalação de apps não funciona.'] = 'Re-registers App Installer and resets winget sources. For when app installs don''t work.'
    $h['registraria o Instalador de Aplicativos e resetaria as fontes do winget'] = 'would register App Installer and reset winget sources'
    $h['Reiniciar o Explorer'] = 'Restart File Explorer'
    $h['Reiniciar o PC'] = 'Restart the PC'
    $h['Reiniciar o WSL no fim (fecha Docker e distros)'] = 'Restart WSL at the end (closes Docker and distros)'
    $h['Reinicie o PC para terminar.'] = 'Restart the PC to finish.'
    $h['reinicie para terminar'] = 'restart to finish'
    $h['Reinstalar o winget'] = 'Reinstall winget'
    $h['Relatório'] = 'Report'
    $h['Relatório salvo em {0}'] = 'Report saved to {0}'
    $h['Relógio do PC em UTC (dual boot com Linux)'] = 'PC clock in UTC (dual boot with Linux)'
    $h['Relógio/Alarmes'] = 'Clock/Alarms'
    $h['Remove o app do OneDrive. Arquivos que estavam só na nuvem deixam de aparecer no PC; os que já estavam baixados continuam na pasta. Desfazer reinstala pelo winget.'] = 'Removes the OneDrive app. Files that were only in the cloud no longer show on the PC; already downloaded ones stay in the folder. Undo reinstalls it with winget.'
    $h['Remove o painel de Widgets/notícias da barra de tarefas pela política da máquina.'] = 'Removes the Widgets/news panel from the taskbar via machine policy.'
    $h['Remove os atalhos Início e Galeria do painel lateral do Explorer. Seus arquivos não mudam.'] = 'Removes the Home and Gallery shortcuts from the File Explorer side pane. Your files don''t change.'
    $h['Removendo bloatware ({0} item(s))'] = 'Removing bloatware ({0} item(s))'
    $h['Remover também para novos usuários'] = 'Also remove for new users'
    $h['removeria {0} {1}{2}'] = 'would remove {0} {1}{2}'
    $h['removeria {0}\{1}'] = 'would remove {0}\{1}'
    $h['removeria {0}\{1} (hoje: {2})'] = 'would remove {0}\{1} (currently: {2})'
    $h['removeria exclusão do Defender {0}: {1}'] = 'would remove Defender exclusion {0}: {1}'
    $h['removido {0}'] = 'removed {0}'
    $h['removido {0}\{1}'] = 'removed {0}\{1}'
    $h['removido {0}\{1} (não existia antes)'] = 'removed {0}\{1} (didn''t exist before)'
    $h['renomeado: {0}'] = 'renamed: {0}'
    $h['Reparar arquivos do sistema (DISM + SFC)'] = 'Repair system files (DISM + SFC)'
    $h['Reparos comuns do Windows. Não mudam suas configurações nem seus arquivos.'] = 'Common Windows repairs. They don''t change your settings or files.'
    $h['Reseta Winsock e TCP/IP e limpa o cache de DNS. Para internet que caiu "do nada" ou sites que não abrem. Precisa reiniciar.'] = 'Resets Winsock and TCP/IP and flushes the DNS cache. For internet that dropped "out of nowhere" or sites that won''t open. Requires a restart.'
    $h['Resetar a Microsoft Store'] = 'Reset Microsoft Store'
    $h['Resetar a rede'] = 'Reset network'
    $h['Restauração do Sistema'] = 'System Restore'
    $h['restaurado {0}\{1}'] = 'restored {0}\{1}'
    $h['restauraria {0}\{1} = {2}'] = 'would restore {0}\{1} = {2}'
    $h['restauraria arquivo {0}'] = 'would restore file {0}'
    $h['restauraria serviço {0} para {1}'] = 'would restore service {0} to {1}'
    $h['Revisar'] = 'Review'
    $h['Roda Ubuntu e outras distros Linux. Necessário para o Docker Desktop.'] = 'Runs Ubuntu and other Linux distros. Required for Docker Desktop.'
    $h['rodando agora'] = 'running now'
    $h['Rodando o diagnóstico...'] = 'Running diagnostics...'
    $h['Rodando SEM admin: o que precisa de admin será pulado.'] = 'Running WITHOUT admin: anything that needs admin will be skipped.'
    $h['Rodar'] = 'Run'
    $h['Rodar de novo'] = 'Run again'
    $h['Sair e entrar de novo'] = 'Sign out and back in'
    $h['Salvar linha de base'] = 'Save baseline'
    $h['Salve suas escolhas para usar em outro PC, ou carregue um perfil exportado.'] = 'Save your choices to use on another PC, or load an exported profile.'
    $h['Saúde: {0}'] = 'Health: {0}'
    $h['Seguindo sem admin em modo dry-run.'] = 'Continuing without admin in dry-run mode.'
    $h['Segura o Windows Update e prioriza o jogo enquanto ele está aberto.'] = 'Holds back Windows Update and prioritizes the game while it''s open.'
    $h['Segurança'] = 'Security'
    $h['Segurança da execução e onde ficam os arquivos.'] = 'Run safety and where files are kept.'
    $h['Segurança e Manutenção'] = 'Security and Maintenance'
    $h['Segurança e privacidade'] = 'Security & privacy'
    $h['Seguro'] = 'Safe'
    $h['Self-hosted e streaming'] = 'Self-hosted & streaming'
    $h['Sem admin'] = 'No admin'
    $h['sem admin'] = 'no admin'
    $h['sem admin: só simulação'] = 'no admin: simulation only'
    $h['Sem apps e jogos promovidos no Iniciar'] = 'No promoted apps and games in Start'
    $h['Sem custo de desempenho em jogos.'] = 'No performance cost in games.'
    $h['Sem efeito colateral relevante. Bom para qualquer PC.'] = 'No meaningful side effects. Good for any PC.'
    $h['Sem o arquivo do script (veio por irm | iex?): não dá para agendar a medição.'] = 'No script file (did it come via irm | iex?): can''t schedule the measurement.'
    $h['Sem o aviso das Teclas de Aderência'] = 'No Sticky Keys prompt'
    $h['sem pacote no Chocolatey, usaria o winget: {0}'] = 'no Chocolatey package, would use winget: {0}'
    $h['Sem permissão de admin para {0}'] = 'No admin permission for {0}'
    $h['Sem sinal de problema.'] = 'No sign of problems.'
    $h['Sem sincronização constante em disco e rede.'] = 'No constant disk and network syncing.'
    $h['Sem sugestões, dicas e apps patrocinados'] = 'No suggestions, tips or sponsored apps'
    $h['Sem teto, a VM do WSL pode pegar até 50% da RAM ({0} GB) e demora para devolver.'] = 'Without a cap, the WSL VM can take up to 50% of RAM ({0} GB) and is slow to give it back.'
    $h['Sem TRIM o SSD fica mais lento com o tempo. Rode como admin: fsutil behavior set DisableDeleteNotify 0'] = 'Without TRIM, the SSD gets slower over time. Run as admin: fsutil behavior set DisableDeleteNotify 0'
    $h['sem winget'] = 'no winget'
    $h['Sem winget. Instale o "App Installer" pela Microsoft Store ou use o Chocolatey.'] = 'No winget. Install "App Installer" from the Microsoft Store or use Chocolatey.'
    $h['serviço {0} : início {1} -> {2}{3}'] = 'service {0} : startup {1} -> {2}{3}'
    $h['serviço {0} -> {1}'] = 'service {0} -> {1}'
    $h['serviço {0} não existe nesta máquina'] = 'service {0} doesn''t exist on this machine'
    $h['Serviços'] = 'Services'
    $h['Serviços rodando'] = 'Running services'
    $h['Servidor OpenSSH'] = 'OpenSSH Server'
    $h['Seu Windows, do seu jeito.'] = 'Your Windows, your way.'
    $h['SFC: verificando os arquivos do sistema...'] = 'SFC: checking system files...'
    $h['sim, teto de {0} GB'] = 'yes, {0} GB cap'
    $h['Simulação do Modo Foco: veja no Log o que seria fechado. Desligue o modo simulação para valer.'] = 'Focus Mode simulation: see the Log for what would be closed. Turn off simulation mode to do it for real.'
    $h['Simulação: nada foi agendado. Desligue o modo simulação para agendar.'] = 'Simulation: nothing was scheduled. Turn off simulation mode to schedule.'
    $h['Simular'] = 'Simulate'
    $h['Sistema'] = 'System'
    $h['Só ajuda se os projetos estão dentro do seu perfil (a busca não indexa outros discos por padrão).'] = 'Only helps if your projects are inside your user folder (search doesn''t index other drives by default).'
    $h['Só código aberto'] = 'Open source only'
    $h['Só faz diferença se você tem esse problema.'] = 'Only makes a difference if you have this problem.'
    $h['Só garante que o Game DVR não volte sozinho.'] = 'Just makes sure Game DVR doesn''t come back on by itself.'
    $h['Só instalados'] = 'Installed only'
    $h['Só segurança'] = 'Security only'
    $h['só segurança'] = 'security only'
    $h['Som'] = 'Sound'
    $h['SSD escolhido: {0} ({1}, {2} GB livres)'] = 'SSD chosen: {0} ({1}, {2} GB free)'
    $h['SSD muito cheio fica mais lento para gravar e o Windows não consegue atualizar direito.'] = 'A very full SSD is slower to write and Windows can''t update properly.'
    $h['Store do pnpm (só pacotes sem uso)'] = 'pnpm store (unused packages only)'
    $h['SystemResponsiveness 10 e prioridade alta de GPU/CPU para a tarefa "Games" do agendador multimídia.'] = 'SystemResponsiveness 10 and high GPU/CPU priority for the multimedia scheduler''s "Games" task.'
    $h['Tamanho razoável para o disco do sistema.'] = 'Reasonable size for the system drive.'
    $h['Também fecha uma porta usada por malware de firmware.'] = 'Also closes a door used by firmware malware.'
    $h['tarefa {0} desativada'] = 'task {0} disabled'
    $h['tarefa {0} restaurada'] = 'task {0} restored'
    $h['tarefa {0}{1} não existe'] = 'task {0}{1} doesn''t exist'
    $h['Tela azul com detalhes do erro'] = 'Blue screen with error details'
    $h['Telemetria no mínimo + tarefas de coleta desligadas'] = 'Minimum telemetry + collection tasks turned off'
    $h['Tem uma tarefa rodando'] = 'A task is running'
    $h['Tem uma tarefa rodando. Quando ela terminar você pode continuar.'] = 'A task is running. You can continue when it finishes.'
    $h['Tem uma tarefa rodando. Quando ela terminar você pode trocar o idioma.'] = 'A task is running. You can change the language when it finishes.'
    $h['Tempo do último boot'] = 'Last boot time'
    $h['Tempo ligado sem reiniciar'] = 'Uptime without restarting'
    $h['Temporário: ao desligar, tudo volta como estava. Não precisa reiniciar.'] = 'Temporary: when turned off, everything goes back as it was. No restart needed.'
    $h['Temporários (usuário e Windows)'] = 'Temp files (user and Windows)'
    $h['Temporários acumulados. A limpeza na tela Dev resolve.'] = 'Accumulated temp files. The cleanup on the Dev screen takes care of it.'
    $h['tentando pelo Chocolatey: {0}'] = 'trying Chocolatey: {0}'
    $h['Teto de RAM do WSL/Docker'] = 'WSL/Docker RAM cap'
    $h['Tipo de entrada desconhecido: {0}'] = 'Unknown entry type: {0}'
    $h['Tira a barra lateral (Copilot/Ferramentas), Rewards, assistente de compras, recomendações e o envio de dados de navegação. Por ser política, o Edge mostra "Gerenciado pela sua organização".'] = 'Removes the sidebar (Copilot/Tools), Rewards, shopping assistant, recommendations and sending browsing data. Since it''s a policy, Edge shows "Managed by your organization".'
    $h['Tira o Creative Cloud e seus ajudantes da inicialização e deixa os serviços de atualização da Adobe em manual. Photoshop e cia. continuam abrindo normal (e chamam o CC quando precisam).'] = 'Removes Creative Cloud and its helpers from startup and sets Adobe''s update services to manual. Photoshop and co. still open normally (and call CC when they need it).'
    $h['Tira um processo de fundo (Widgets).'] = 'Removes a background process (Widgets).'
    $h['Tirar "Início" e "Galeria" do Explorer'] = 'Remove "Home" and "Gallery" from File Explorer'
    $h['Tirar o Bing da busca do Iniciar'] = 'Remove Bing from Start search'
    $h['Todos'] = 'All'
    $h['Todos os adaptadores conectados vão usar: {0}. Dá para voltar na tela Desfazer.'] = 'All connected adapters will use: {0}. You can revert it on the Undo screen.'
    $h['Top processos agora (MB):'] = 'Top processes now (MB):'
    $h['Totalmente respeitada nas edições Enterprise/Education; no Home/Pro ajuda junto com "Sem sugestões".'] = 'Fully honored on Enterprise/Education editions; on Home/Pro it helps together with "No suggestions".'
    $h['TRIM dos SSDs'] = 'SSD TRIM'
    $h['Trocar'] = 'Change'
    $h['Trocar o DNS?'] = 'Change DNS?'
    $h['trocaria o plano de energia para {0}'] = 'would switch the power plan to {0}'
    $h['Tudo que dá para medir daqui está em ordem.'] = 'Everything that can be measured from here is fine.'
    $h['Tudo que foi aplicado, com o valor original guardado. Com o modo simulação ligado, só mostra o que voltaria.'] = 'Everything that was applied, with the original value saved. With simulation mode on, it only shows what would be reverted.'
    $h['Tudo que foi feito (ou seria feito, no modo simulação).'] = 'Everything that was done (or would be done, in simulation mode).'
    $h['Tudo que não está na lista acima nem em "Nunca remover".'] = 'Everything not in the list above or in "Never remove".'
    $h['Tweak marcado na tela Tweaks. Clique em {0} quando quiser.'] = 'Tweak selected on the Tweaks screen. Click {0} when you''re ready.'
    $h['Tweaks desconhecidos ignorados: {0}'] = 'Unknown tweaks ignored: {0}'
    $h['Tweaks: {0} (seguros {1}, avançados {2}, agressivos {3})'] = 'Tweaks: {0} (safe {1}, advanced {2}, aggressive {3})'
    $h['Um pacote por linha, aceita *. Vai junto no perfil.'] = 'One package per line, * allowed. Saved with the profile.'
    $h['Um Windows descartável para testar programas suspeitos. Fechou, apagou tudo.'] = 'A disposable Windows for testing suspicious programs. Close it and everything''s gone.'
    $h['Usa Desempenho Máximo/Alto desempenho durante o foco e volta ao plano atual depois.'] = 'Uses Ultimate Performance/High Performance during focus and goes back to the current plan afterwards.'
    $h['Usa o DNS que o roteador entrega. Padrão do Windows.'] = 'Uses the DNS your router provides. Windows default.'
    $h['Usar este DNS'] = 'Use this DNS'
    $h['Use -Run junto com -Preset ou -Config.'] = 'Use -Run together with -Preset or -Config.'
    $h['Usuário'] = 'User'
    $h['Utilitários'] = 'Utilities'
    $h['vai aplicar de verdade'] = 'will apply for real'
    $h['Vai desinstalar: {0}. Isso não tem desfazer.'] = 'Will uninstall: {0}. This can''t be undone.'
    $h['Varredura do Defender mais leve'] = 'Lighter Defender scan'
    $h['Varredura limitada.'] = 'Scan limited.'
    $h['Varreduras agendadas deixam de travar o PC.'] = 'Scheduled scans no longer bog down the PC.'
    $h['Ver diagnóstico'] = 'View diagnostics'
    $h['Ver medição pós-reinício'] = 'View post-restart measurement'
    $h['Visualizador de Eventos'] = 'Event Viewer'
    $h['VM do WSL desligada'] = 'WSL VM shut down'
    $h['VM do WSL/Docker'] = 'WSL/Docker VM'
    $h['VM do WSL/Docker (vmmem)'] = 'WSL/Docker VM (vmmem)'
    $h['Volta {0} item(s) para o valor original.'] = 'Reverts {0} item(s) to the original value.'
    $h['Volta o menu clássico do F8 ao ligar o PC (Modo de Segurança, Última configuração boa). O boot fica 1-2 segundos mais lento.'] = 'Brings back the classic F8 menu at boot (Safe Mode, Last Known Good Configuration). Boot gets 1-2 seconds slower.'
    $h['Volta o pagefile para "gerenciado pelo sistema". Tamanho fixo pequeno causa travamentos com Docker/WSL e jogos pesados.'] = 'Sets the pagefile back to "system managed". A small fixed size causes freezes with Docker/WSL and heavy games.'
    $h['voltaria o plano de energia para {0}'] = 'would switch the power plan back to {0}'
    $h['Windows Update resetado. Rode "Verificar atualizações" de novo.'] = 'Windows Update reset. Run "Check for updates" again.'
    $h['Windows Update sem compartilhar sua internet'] = 'Windows Update without sharing your internet'
    $h['Windows Update sem drivers'] = 'Windows Update without drivers'
    $h['winget falhou: {0} (código {1}) {2}'] = 'winget failed: {0} (code {1}) {2}'
    $h['winget instalado de aka.ms/getwinget'] = 'winget installed from aka.ms/getwinget'
    $h['winget não encontrado; tentando registrar o App Installer...'] = 'winget not found; trying to register App Installer...'
    $h['winget primeiro; se falhar, Chocolatey'] = 'winget first; Chocolatey if it fails'
    $h['winget upgrade terminou (código {0})'] = 'winget upgrade finished (code {0})'
    $h['WSL (Linux no Windows)'] = 'WSL (Linux on Windows)'
    $h['WSL e Docker com teto de RAM, antivírus fora das pastas de código e limpeza de caches.'] = 'WSL and Docker with a RAM cap, antivirus kept out of code folders and cache cleanup.'
    $h['wsl --shutdown (para valer a nova config)'] = 'wsl --shutdown (to apply the new config)'
    $h['{0} item(ns) na inicialização'] = '{0} startup item(s)'
    $h['driver {0}, de {1} dias atrás'] = 'driver {0}, {1} days old'
    $h[' + serviço automático'] = ' + automatic service'
    $h['{0} a {1} MT/s ({2} pentes)'] = '{0} at {1} MT/s ({2} sticks)'
    $h['{0} a {1} MT/s ({2} pente)'] = '{0} at {1} MT/s ({2} stick)'
    $h['sim (fecha o Docker e o WSL)'] = 'yes (closes Docker and WSL)'
    $h['{0} limpeza'] = '{0} cleanup'
    $h['{0} limpezas'] = '{0} cleanups'
    $h['{0} tweak'] = '{0} tweak'
    $h['{0} tweaks'] = '{0} tweaks'
    $h['Abrir o Docker Desktop'] = 'Open Docker Desktop'
    $h['Ajustes'] = 'Tweaks'
    $h['Arquivos'] = 'Files'
    $h['Atualizar'] = 'Update'
    $h['Atualizar todos'] = 'Update all'
    $h['Calcular tamanhos'] = 'Calculate sizes'
    $h['Carregando...'] = 'Loading...'
    $h['Desenvolvimento'] = 'Development'
    $h['Ferramentas Microsoft'] = 'Microsoft tools'
    $h['Instalar'] = 'Install'
    $h['Limpeza'] = 'Clean-up'
    $h['Lista conhecida'] = 'Known list'
    $h['Modo Foco'] = 'Focus mode'
    $h['Nunca remover'] = 'Never remove'
    $h['Ociosa (s)'] = 'Idle (s)'
    $h['Pausar 5 semanas'] = 'Pause 5 weeks'
    $h['Perfil em JSON'] = 'Profile as JSON'
    $h['Remover'] = 'Remove'
    $h['{0:N0} GB livres de {1:N0}'] = '{0:N0} GB free of {1:N0}'
    $h['{0:N1} de {1:N0} GB em uso'] = '{0:N1} of {1:N0} GB in use'
    $h['{0:N1} de {1:N0} GB em uso agora. Esses são os que mais pesam.'] = '{0:N1} of {1:N0} GB in use right now. These are the heaviest.'
    $h['{0} a menos na inicialização'] = '{0} fewer at startup'
    $h['{0} apps para escolher, {1} já instalados nesse PC.'] = '{0} apps to choose from, {1} already on this PC.'
    $h['{0} coisas para olhar no diagnóstico →'] = '{0} things worth a look in Diagnostics →'
    $h['{0} de {1} apps'] = '{0} of {1} apps'
    $h['{0} mudança(s) · aplicado em {1}'] = '{0} change(s) · applied on {1}'
    $h['{0} não vai mais abrir com o Windows depois que você aplicar.'] = '{0} won''t open with Windows anymore once you apply.'
    $h['{0} para remover'] = '{0} to remove'
    $h['{0} pasta fora do antivírus'] = '{0} folder skipped by antivirus'
    $h['{0} pastas fora do antivírus'] = '{0} folders skipped by antivirus'
    $h['• Compactar os discos do WSL e do Docker (fecha os dois)'] = '• Compact the WSL and Docker disks (closes both)'
    $h['• Instalar {0} app(s)'] = '• Install {0} app(s)'
    $h['• Ligar {0} ajuste(s): {1} seguros, {2} avançados, {3} agressivos'] = '• Turn on {0} tweak(s): {1} safe, {2} advanced, {3} aggressive'
    $h['• Limitar a RAM do WSL e do Docker a {0} GB'] = '• Cap WSL and Docker RAM at {0} GB'
    $h['• Limpar: {0} (é cache, não volta)'] = '• Clean up: {0} (it''s cache, it won''t come back)'
    $h['• Remover {0} app(s) de fábrica (não tem desfazer, mas dá para baixar de novo na Store)'] = '• Remove {0} preinstalled app(s) (no undo, but you can get them again from the Store)'
    $h['• Tirar {0} app(s) da inicialização'] = '• Take {0} app(s) out of startup'
    $h['• Tirar {0} pasta(s) da varredura do antivírus'] = '• Skip {0} folder(s) in antivirus scans'
    $h['1 coisa para olhar no diagnóstico →'] = '1 thing worth a look in Diagnostics →'
    $h['Abrem com o Windows'] = 'Open with Windows'
    $h['Abrir a pasta'] = 'Open folder'
    $h['Abrir a pasta dos relatórios'] = 'Open the reports folder'
    $h['Abrir a Restauração do Sistema do Windows'] = 'Open Windows System Restore'
    $h['Abrir perfil'] = 'Open profile'
    $h['Agressivos'] = 'Aggressive'
    $h['Ainda não tem comparação. Aplique alguma coisa ou clique em Comparar com agora.'] = 'No comparison yet. Apply something or click Compare with now.'
    $h['Ainda tem uma tarefa rodando. Assim que ela acabar, dá para trocar o idioma.'] = 'A task is still running. Once it''s done, you can switch the language.'
    $h['Ainda tem uma tarefa rodando. Assim que ela acabar, você continua.'] = 'A task is still running. Once it''s done, you can carry on.'
    $h['ajuda um pouco'] = 'helps a bit'
    $h['antes'] = 'before'
    $h['Antes de mexer em qualquer coisa, a ferramenta cria um ponto de restauração e guarda uma cópia do registro.'] = 'Before touching anything, the tool creates a restore point and keeps a copy of the registry.'
    $h['Antes e depois'] = 'Before and after'
    $h['Antes x depois da última execução'] = 'Before and after the last run'
    $h['aos poucos'] = 'gradually'
    $h['aplica de verdade'] = 'applies for real'
    $h['Apps de fábrica'] = 'Preinstalled apps'
    $h['Apps que abrem com o Windows'] = 'Apps that open with Windows'
    $h['Apps que vieram com o Windows. O que estiver em "Nunca remover" fica, mesmo se você marcar.'] = 'Apps that came with Windows. Anything under "Never remove" stays, even if you check it.'
    $h['Arquivos temporários acumulados. A Limpeza, em Pra dev, resolve.'] = 'Temp files piling up. Clean-up, under For devs, takes care of it.'
    $h['As conexões ativas vão passar a usar {0}. Dá para voltar em Desfazer.'] = 'Active connections will switch to {0}. You can go back in Undo.'
    $h['Atalhos do Windows'] = 'Windows shortcuts'
    $h['Atualizações, DNS, recursos do Windows e reparos.'] = 'Updates, DNS, Windows features and repairs.'
    $h['Atualizar tudo'] = 'Update all'
    $h['Automático'] = 'Automatic'
    $h['Avançados'] = 'Advanced'
    $h['Baixar os ícones de novo'] = 'Download icons again'
    $h['Buscar: chrome, obs, vscode…'] = 'Search: chrome, obs, vscode…'
    $h['Cache e temporários. Apagou, não volta.'] = 'Cache and temp files. Once deleted, they''re gone.'
    $h['Cada ajuste guarda como estava antes, então dá para desfazer um por um.'] = 'Each tweak remembers how things were, so you can undo them one by one.'
    $h['Clique em Medir tamanhos para ver quanto cada limpeza libera.'] = 'Click Measure sizes to see how much each clean-up frees.'
    $h['Como está hoje'] = 'Current file'
    $h['Compactar os discos (fecha Docker e WSL)'] = 'Compact the disks (closes Docker and WSL)'
    $h['Compara o PC antes e depois do que você aplicou. O número que mais importa vem depois de reiniciar.'] = 'Compares your PC before and after what you applied. The number that matters most comes after a restart.'
    $h['Comparar com agora'] = 'Compare with now'
    $h['Configurações'] = 'Settings'
    $h['Consertos comuns do Windows. Não mexem nos seus arquivos nem nas suas configurações.'] = 'Common Windows fixes. They don''t touch your files or your settings.'
    $h['Criação de conteúdo'] = 'Content creation'
    $h['dá para liberar {0:N1} GB'] = '{0:N1} GB can be freed'
    $h['Deixa npm install, go build e Docker bem mais rápidos. Só código e cache, nunca Downloads.'] = 'Makes npm install, go build and Docker much faster. Only code and cache, never Downloads.'
    $h['depois'] = 'after'
    $h['Desfazer os marcados'] = 'Undo selected'
    $h['Desliga em (s)'] = 'Idle off (s)'
    $h['Desligam coisas que alguém pode usar. Só ligue se tem certeza de que não precisa.'] = 'They turn off things someone might use. Only turn them on if you''re sure you don''t need them.'
    $h['Desmarcar tudo'] = 'Clear all'
    $h['Detalhes'] = 'Details'
    $h['Devolver RAM pro Windows'] = 'Give RAM back to Windows'
    $h['Diagnóstico: tudo certo →'] = 'Diagnostics: all good →'
    $h['Disco {0}'] = 'Drive {0}'
    $h['Disco que encolhe sozinho (sparse)'] = 'Disk that shrinks by itself (sparse)'
    $h['Discos do Docker e do WSL'] = 'Docker and WSL disks'
    $h['Do jeito que o Windows vem. Também desfaz o que a ferramenta tiver mudado aqui.'] = 'The way Windows ships. Also undoes anything this tool changed here.'
    $h['Entendi'] = 'Got it'
    $h['Escolha um ponto de partida. Ele só marca as opções nas outras telas, e nada muda até você clicar em Aplicar.'] = 'Pick a starting point. It only checks options on the other screens, and nothing changes until you click Apply.'
    $h['Espaço livre no {0}'] = 'Free space on {0}'
    $h['Esse PC agora'] = 'This PC right now'
    $h['Estado guardado x agora'] = 'Saved state vs now'
    $h['faz diferença'] = 'makes a difference'
    $h['Fecha o que roda em segundo plano enquanto você joga ou renderiza. Desligou, volta tudo.'] = 'Closes background stuff while you game or render. Turn it off and everything comes back.'
    $h['Guardado: {0}. RAM em uso {1} GB, {2} apps abrindo com o Windows.'] = 'Saved: {0}. {1} GB of RAM in use, {2} apps opening with Windows.'
    $h['Guardar o estado de agora'] = 'Save current state'
    $h['hoje: {0}'] = 'now: {0}'
    $h['hoje: normal'] = 'now: normal'
    $h['hoje: só segurança'] = 'now: security only'
    $h['Instalar agora'] = 'Install now'
    $h['Instalar apps com'] = 'Install apps with'
    $h['já está assim'] = 'already set'
    $h['já não abre'] = 'already off'
    $h['Juntos, ocupam {0} de RAM agora. Desligar aqui libera isso no próximo boot.'] = 'Together they''re using {0} of RAM right now. Turning them off frees that on the next boot.'
    $h['Kits prontos:'] = 'Ready-made kits:'
    $h['lendo…'] = 'reading…'
    $h['Levar pra outro PC'] = 'Take it to another PC'
    $h['Ligado desde as {0}, liberou uns {1:N1} GB de RAM. Desligue para voltar tudo como estava.'] = 'On since {0}, freed about {1:N1} GB of RAM. Turn it off to put everything back.'
    $h['Ligar ou desligar pede reinício. Dá para voltar em Desfazer.'] = 'Turning these on or off needs a restart. You can go back in Undo.'
    $h['Limitar a RAM do WSL e do Docker'] = 'Cap WSL and Docker RAM'
    $h['limite de RAM do WSL'] = 'WSL RAM cap'
    $h['livre {0:N0} GB'] = 'free {0:N0} GB'
    $h['mais conforto'] = 'more comfort'
    $h['Marcado ✓'] = 'Checked ✓'
    $h['Marcado em Ajustes. Clique em {0} quando quiser.'] = 'Checked in Tweaks. Click {0} whenever you''re ready.'
    $h['Marcar o ajuste'] = 'Check the tweak'
    $h['Marcar os {0} com atualização'] = 'Select the {0} with updates'
    $h['Marque o que quer instalar.'] = 'Check what you want to install.'
    $h['Marque os apps que quer atualizar.'] = 'Check the apps you want to update.'
    $h['Marque os apps que quer instalar.'] = 'Check the apps you want to install.'
    $h['Medindo o PC...'] = 'Measuring the PC...'
    $h['Medir de novo'] = 'Measure again'
    $h['Medir depois de reiniciar'] = 'Measure after restart'
    $h['Medir tamanhos'] = 'Measure sizes'
    $h['Mexem em serviços e regras do Windows. Leia antes de ligar.'] = 'They change Windows services and policies. Read before turning on.'
    $h['Modo teste'] = 'Test mode'
    $h['Modo teste: nada foi agendado. Desligue o modo teste para agendar.'] = 'Test mode: nothing was scheduled. Turn test mode off to schedule.'
    $h['Modo teste: o Log mostra o que seria fechado. Desligue o modo teste para valer.'] = 'Test mode: the Log shows what would be closed. Turn test mode off to do it for real.'
    $h['Mudar o Windows Update?'] = 'Change Windows Update?'
    $h['na hora (dropCache)'] = 'right away (dropCache)'
    $h['Nada de atualização por 35 dias, o máximo que o Windows deixa. Bom antes de viagem, prova ou campeonato.'] = 'No updates for 35 days, the most Windows allows. Handy before a trip, an exam or a tournament.'
    $h['Nada marcado ainda'] = 'Nothing checked yet'
    $h['Nada marcado.'] = 'Nothing checked.'
    $h['Nada marcado. Você escolhe tudo na mão.'] = 'Nothing checked. You pick everything yourself.'
    $h['Nada para desfazer. Quando você aplicar alguma coisa, ela aparece aqui.'] = 'Nothing to undo. When you apply something, it shows up here.'
    $h['Não atrapalham nada. Dá para ligar em qualquer PC.'] = 'They don''t get in the way. Fine for any PC.'
    $h['não devolver'] = 'don''t give back'
    $h['não mexe em nada'] = 'changes nothing'
    $h['Não tinha nada guardado para comparar, então guardei o estado de agora ({0}). Compare de novo depois de aplicar ou reiniciar.'] = 'There was nothing saved to compare with, so I saved the current state ({0}). Compare again after applying or restarting.'
    $h['No automático, tenta o winget primeiro e, se der erro, o Chocolatey.'] = 'On automatic, it tries winget first and falls back to Chocolatey.'
    $h['Normal'] = 'Normal'
    $h['Normalmente, se o Windows não conseguir criar o ponto de restauração, a ferramenta para e não aplica nada.'] = 'Normally, if Windows can''t create the restore point, the tool stops and applies nothing.'
    $h['O básico mais Git, Node, Go, Docker e WSL com limite de RAM.'] = 'The basics plus Git, Node, Go, Docker and WSL with a RAM cap.'
    $h['O básico mais OBS, Audacity, HandBrake, GIMP e Figma.'] = 'The basics plus OBS, Audacity, HandBrake, GIMP and Figma.'
    $h['O básico mais Steam, Epic, Discord e ajustes para o jogo rodar liso.'] = 'The basics plus Steam, Epic, Discord and tweaks so games run smooth.'
    $h['O básico que todo PC merece: sem propaganda, sem telemetria e sem app inútil.'] = 'The basics every PC deserves: no ads, no telemetry, no junk apps.'
    $h['O que abre junto com o Windows. Desligar aqui é igual ao Gerenciador de Tarefas: dá para religar quando quiser.'] = 'What opens with Windows. Turning it off here works like Task Manager: you can turn it back on anytime.'
    $h['O que está pesando nesse PC agora. Aqui é só leitura: o botão de cada item só marca o ajuste certo.'] = 'What''s weighing this PC down right now. Read-only: each item''s button just checks the right tweak.'
    $h['O winget não foi encontrado, então vai pelo Chocolatey.'] = 'winget wasn''t found, so it''ll use Chocolatey.'
    $h['Onde ficam os arquivos'] = 'Where files are kept'
    $h['Os de sempre'] = 'The usual suspects'
    $h['Os ícones dos apps vêm dos sites oficiais e ficam guardados nessa pasta. App sem ícone aparece com a inicial.'] = 'App icons come from the official sites and are kept in this folder. Apps without an icon show their initial.'
    $h['Outros apps da Store nesse PC'] = 'Other Store apps on this PC'
    $h['para olhar'] = 'worth a look'
    $h['parado'] = 'stopped'
    $h['Parando assim que o passo atual terminar...'] = 'Stopping once the current step finishes...'
    $h['Parar'] = 'Stop'
    $h['Pastas que o antivírus ignora'] = 'Folders the antivirus skips'
    $h['pausado até {0}'] = 'paused until {0}'
    $h['Pra dev'] = 'For devs'
    $h['Pra mudar o disco de lugar sem perder imagens: Docker Desktop › Settings › Resources › Advanced › Disk image location.'] = 'To move the disk without losing images: Docker Desktop › Settings › Resources › Advanced › Disk image location.'
    $h['Pra que você usa esse PC?'] = 'What do you use this PC for?'
    $h['precisa abrir como admin'] = 'needs admin'
    $h['Processos rodando'] = 'Running processes'
    $h['procurando atualizações…'] = 'checking for updates…'
    $h['Programação'] = 'Programming'
    $h['Pronto, já marquei as opções. Dê uma olhada nas telas e clique em {0}.'] = 'Done, the options are checked. Look through the screens and click {0}.'
    $h['Pronto. Escolha um ponto de partida ou marque o que quiser.'] = 'Ready. Pick a starting point or check whatever you want.'
    $h['Quanto cada um ocupa de memória'] = 'How much memory each one takes'
    $h['Quem está usando a memória'] = 'What''s using the memory'
    $h['RAM em uso'] = 'RAM in use'
    $h['Recebe as correções de segurança (com 4 dias de folga) e só pega versão nova do Windows depois de um ano.'] = 'Gets security fixes (4 days late) and only takes a new Windows version after a year.'
    $h['Remover não tem desfazer. Se precisar de volta, é só baixar na Microsoft Store.'] = 'Removing has no undo. If you need one back, just get it from the Microsoft Store.'
    $h['Remover também para contas novas'] = 'Also remove for new accounts'
    $h['Reparos'] = 'Repairs'
    $h['Salva o que você marcou num arquivo e abre lá.'] = 'Save what you checked to a file and open it there.'
    $h['Salvar perfil'] = 'Save profile'
    $h['Se fechar agora, ela para depois do passo atual. Fechar mesmo assim?'] = 'If you close now, it stops after the current step. Close anyway?'
    $h['Seguir sem ponto de restauração'] = 'Continue without a restore point'
    $h['Seguros'] = 'Safe'
    $h['Sem admin não dá para ver nem mudar esses recursos. Abra a ferramenta como administrador.'] = 'Without admin you can''t see or change these features. Run the tool as administrator.'
    $h['Sem limite, a VM pega até metade da memória. Isso grava o .wslconfig.'] = 'Without a cap, the VM takes up to half your memory. This writes .wslconfig.'
    $h['Só Chocolatey'] = 'Chocolatey only'
    $h['só dá para medir na hora'] = 'measured when it runs'
    $h['Só marque o que você reconhece.'] = 'Only check what you recognize.'
    $h['Só os instalados'] = 'Installed only'
    $h['Só um instante'] = 'One moment'
    $h['Só winget'] = 'winget only'
    $h['tem atualização'] = 'update available'
    $h['Tempo de boot'] = 'Boot time'
    $h['Testar'] = 'Test'
    $h['Tirar da lista'] = 'Remove from list'
    $h['Tudo que a ferramenta fez (ou faria, no modo teste).'] = 'Everything the tool did (or would do, in test mode).'
    $h['Tudo que dá para medir daqui está certo.'] = 'Everything we can measure from here looks good.'
    $h['Tudo que foi aplicado, com o valor de antes guardado.'] = 'Everything that was applied, with the previous value saved.'
    $h['Um nome por linha. Aceita *.'] = 'One name per line. * works.'
    $h['usado {0:N0} GB'] = 'used {0:N0} GB'
    $h['usando {0:N1} GB'] = 'using {0:N1} GB'
    $h['Usar essa opção'] = 'Use this option'
    $h['Usar esse DNS'] = 'Use this DNS'
    $h['Uso geral'] = 'Everyday use'
    $h['Vai desinstalar {0}. Não tem como desfazer.'] = 'This will uninstall {0}. It can''t be undone.'
    $h['Vendo o que tem nesse PC...'] = 'Looking at what''s on this PC...'
    $h['Ver a medição pós-reinício'] = 'See the after-restart measurement'
    $h['Volta {0} item(s) para como estava antes.'] = 'Puts {0} item(s) back the way they were.'
    $h['Voltar'] = 'Back'
    $h['WSL e Docker'] = 'WSL and Docker'
    $h['WSL e Docker com limite de RAM, antivírus longe das pastas de código e limpeza de cache.'] = 'WSL and Docker with a RAM cap, antivirus kept away from code folders, and cache clean-up.'
    $h['Windows Update'] = 'Windows Update'
    $h['Vale olhar'] = 'Worth a look'
    $h['em ordem'] = 'all good'
    $h['{0} ajuste'] = '{0} tweak'
    $h['{0} ajustes'] = '{0} tweaks'
    $h['efeito pequeno'] = 'small effect'
    $h['Privacidade.'] = 'Privacy.'
    $h['{0} desmarcado.'] = '{0} unchecked.'
    $h['{0}: {1} app(s) marcado(s) em Apps, mais a limpeza do cache.'] = '{0}: {1} app(s) checked in Apps, plus the cache clean-up.'
    $h['{0}: o que precisa já está instalado. Limpeza do cache marcada.'] = '{0}: everything it needs is already installed. Cache clean-up checked.'
    $h['Cache do Composer'] = 'Composer cache'
    $h['Cache do Gradle (baixa de novo depois)'] = 'Gradle cache (downloads again later)'
    $h['Cache do pip'] = 'pip cache'
    $h['Cache do uv'] = 'uv cache'
    $h['Cache do Yarn'] = 'Yarn cache'
    $h['Com o que você programa?'] = 'What do you code in?'
    $h['Docker e WSL'] = 'Docker and WSL'
    $h['Downloads do Cargo (baixa de novo depois)'] = 'Cargo downloads (downloads again later)'
    $h['Escolha suas linguagens e a ferramenta cuida do resto: instala o que falta, limpa cache e tira as pastas certas do antivírus.'] = 'Pick your languages and the tool handles the rest: installs what''s missing, cleans caches and keeps the right folders out of antivirus scans.'
    $h['Já tem nesse PC: {0}.'] = 'Already on this PC: {0}.'
    $h['Jogos (Unity, Godot)'] = 'Games (Unity, Godot)'
    $h['Marcar essas'] = 'Select these'
    $h['Marque quantas quiser. Cada uma marca os apps dela em Apps, a limpeza do cache dela e as pastas que o antivírus pode pular.'] = 'Pick as many as you like. Each one checks its apps in Apps, its cache clean-up and the folders antivirus can skip.'
    $h['O básico mais Git, VS Code e terminal. Depois você escolhe suas linguagens em Pra dev.'] = 'The basics plus Git, VS Code and a terminal. Then you pick your languages under For devs.'
    $h['Pacotes do NuGet (baixa de novo depois)'] = 'NuGet packages (downloads again later)'
    $h['Pronto. Agora escolha suas linguagens em Pra dev.'] = 'Done. Now pick your languages under For devs.'
    $h['{0} aguenta {1} Hz em {2}x{3}, mas está em {4}. É só trocar em Configurações › Tela › Tela avançada; o jogo fica bem mais fluido.'] = '{0} supports {1} Hz at {2}x{3}, but it''s running at {4}. Just change it in Settings › Display › Advanced display; games will feel much smoother.'
    $h['{0} Hz (aguenta {1} Hz)'] = '{0} Hz (supports {1} Hz)'
    $h['{0} instalado'] = '{0} installed'
    $h['Abrir arquivo'] = 'Open file'
    $h['Abrir ativação'] = 'Open activation'
    $h['Abrir o site do driver'] = 'Open the driver site'
    $h['Abrir um setup compartilhado'] = 'Open a shared setup'
    $h['Adaptador Básico da Microsoft'] = 'Microsoft Basic Display Adapter'
    $h['Apps fora do catálogo ignorados: {0}'] = 'Apps outside the catalog ignored: {0}'
    $h['Ativação do Windows'] = 'Windows activation'
    $h['Bibliotecas que jogos pedem'] = 'Libraries games ask for'
    $h['Colar código ou link'] = 'Paste code or link'
    $h['Cole o comando, o código (fs1.…) ou o link que te mandaram. Ele só marca as opções: você revisa tudo antes de aplicar.'] = 'Paste the command, code (fs1.…) or link you got. It only checks the options: you review everything before applying.'
    $h['Comando copiado ({0} caracteres). É só mandar: quem colar no PowerShell abre com o seu setup marcado.'] = 'Command copied ({0} characters). Just send it: whoever pastes it in PowerShell opens the tool with your setup checked.'
    $h['Compartilhar o setup'] = 'Share your setup'
    $h['Copiar comando'] = 'Copy command'
    $h['Driver com mais de 6 meses: versões novas costumam corrigir desempenho em jogos recentes. O {0} mantém atualizado sozinho.'] = 'Driver is over 6 months old: newer versions usually fix performance in recent games. {0} keeps it up to date for you.'
    $h['Esse código ou link não funcionou.'] = 'That code or link didn''t work.'
    $h['faltam {0}'] = '{0} missing'
    $h['Faltando: {0}. Sem elas, alguns jogos não abrem e reclamam de DLL (MSVCP140.dll, d3dx9_43.dll...).'] = 'Missing: {0}. Without them, some games won''t start and complain about DLLs (MSVCP140.dll, d3dx9_43.dll...).'
    $h['Gera um comando com tudo que você marcou. Quem colar no PowerShell abre a ferramenta com as mesmas opções marcadas, e nada é aplicado sem confirmar. Serve também para levar para outro PC.'] = 'Creates a command with everything you checked. Whoever pastes it in PowerShell opens the tool with the same options checked, and nothing is applied without confirming. Also works to move to another PC.'
    $h['Marcado em Apps. Clique em {0} quando quiser.'] = 'Checked in Apps. Click {0} whenever you''re ready.'
    $h['Marcar o {0}'] = 'Check {0}'
    $h['Marcar o pacote'] = 'Check the pack'
    $h['Monitor abaixo da taxa máxima'] = 'Monitor below its max refresh rate'
    $h['Monitor ligado na placa-mãe'] = 'Monitor plugged into the motherboard'
    $h['Monitor na placa de vídeo'] = 'Monitor on the graphics card'
    $h['Não deu para abrir'] = 'Couldn''t open it'
    $h['Não reconheci "{0}": use um arquivo .json, um código fs1.… ou um link.'] = 'Didn''t recognize "{0}": use a .json file, an fs1.… code or a link.'
    $h['No máximo que o monitor aguenta.'] = 'At the most the monitor supports.'
    $h['O {0} já está instalado e mantém o driver em dia.'] = '{0} is already installed and keeps the driver up to date.'
    $h['O básico mais Steam, Epic, Discord, o driver da sua placa de vídeo, as bibliotecas que jogo pede e ajustes para rodar liso.'] = 'The basics plus Steam, Epic, Discord, your graphics card driver, the libraries games ask for and tweaks so everything runs smooth.'
    $h['O driver dela não está no winget. O site oficial ({0}) reconhece a placa e baixa o certo.'] = 'Its driver isn''t on winget. The official site ({0}) detects the card and downloads the right one.'
    $h['O driver e as atualizações dela vêm pelo {0}.'] = 'Its driver and updates come through {0}.'
    $h['O monitor'] = 'The monitor'
    $h['O monitor está ligado na placa de vídeo, como deve ser.'] = 'The monitor is plugged into the graphics card, as it should be.'
    $h['O Windows está usando o driver genérico. Descubra o modelo da placa e baixe o driver no site do fabricante.'] = 'Windows is using the generic driver. Find your card model and get the driver from the manufacturer''s site.'
    $h['O Windows está usando o driver genérico: sem aceleração, jogo nenhum roda direito. Instale o driver do fabricante.'] = 'Windows is using the generic driver: without acceleration no game runs right. Install the manufacturer''s driver.'
    $h['Placa de vídeo sem driver'] = 'Graphics card without a driver'
    $h['Pra jogo abrir'] = 'Game runtimes'
    $h['Salvar em arquivo'] = 'Save to file'
    $h['sem ativação'] = 'not activated'
    $h['Sem ativação aparece a marca d''água e não dá para personalizar o Windows.'] = 'Without activation you get the watermark and can''t personalize Windows.'
    $h['Setup aberto: {0} apps, {1} ajustes. Revise as telas e clique em {2}.'] = 'Setup opened: {0} apps, {1} tweaks. Review the screens and click {2}.'
    $h['Sua placa de vídeo: {0}'] = 'Your graphics card: {0}'
    $h['Taxa de atualização do monitor'] = 'Monitor refresh rate'
    $h['Tem monitor ligado na saída de vídeo da placa-mãe ({0}) em vez da {1}. Assim o jogo roda no vídeo integrado, bem mais fraco. Passe o cabo para as saídas da placa de vídeo, mais embaixo na traseira do gabinete.'] = 'A monitor is plugged into the motherboard''s video output ({0}) instead of the {1}. That way games run on the much weaker integrated graphics. Move the cable to the graphics card outputs, lower down on the back of the case.'
    $h['Tudo certo.'] = 'All good.'
    $h['Ver o driver certo'] = 'See the right driver'
    $h['Visual C++, DirectX 9, XNA e OpenAL estão aí.'] = 'Visual C++, DirectX 9, XNA and OpenAL are installed.'
    $h['Windows não ativado'] = 'Windows not activated'
    $h['Tela'] = 'Display'
    $h['instaladas'] = 'installed'
    $h['Baixar driver'] = 'Download driver'
    $h['DirectX (runtime antigo)'] = 'DirectX (legacy runtime)'
    $h['Kits prontos'] = 'Ready-made kits'
    $h['Escolha um ou mais. Cada kit marca os apps dele; clicar de novo desmarca.'] = 'Pick one or more. Each kit checks its apps; click again to uncheck.'
    $h['Kit "{0}" desmarcado.'] = 'Kit "{0}" unchecked.'
    $h['1 kit marcado'] = '1 kit checked'
    $h['{0} kits marcados'] = '{0} kits checked'
    $h['{0} app(s) instalado(s), {1} falharam: {2}.'] = '{0} app(s) installed, {1} failed: {2}.'
    $h['{0} de {1} atualizações instaladas.'] = '{0} of {1} updates installed.'
    $h['• Atualizar o Windows (pode levar um tempo)'] = '• Update Windows (may take a while)'
    $h['• Atualizar o Windows e os drivers (pode levar um tempo)'] = '• Update Windows and drivers (may take a while)'
    $h['• Fuso e relógio no automático'] = '• Automatic time zone and clock'
    $h['• Renomear o PC para {0}'] = '• Rename the PC to {0}'
    $h['• Teclado ABNT2 como padrão'] = '• ABNT2 keyboard as default'
    $h['• Tema claro'] = '• Light theme'
    $h['• Tema escuro'] = '• Dark theme'
    $h['Alguma etapa deu erro. O Log mostra o motivo.'] = 'A step ran into an error. The Log shows why.'
    $h['alguns ajustes'] = 'some tweaks'
    $h['Às vezes é só a internet ou o instalador do fabricante fora do ar. Tente de novo; se continuar, o Log mostra o erro.'] = 'Sometimes it''s just the internet or the vendor''s installer being down. Try again; if it keeps failing, the Log shows the error.'
    $h['até 15 letras, números ou hífen'] = 'up to 15 letters, numbers or hyphens'
    $h['atualizações do Windows'] = 'Windows updates'
    $h['Atualizações do Windows e drivers'] = 'Windows updates and drivers'
    $h['Atualizar o Windows e os drivers'] = 'Update Windows and drivers'
    $h['Baixando {0} atualização(ões)...'] = 'Downloading {0} update(s)...'
    $h['Compara o PC antes e depois de aplicar'] = 'Compares the PC before and after applying'
    $h['Configuração básica'] = 'Basic setup'
    $h['Configuração básica do Windows'] = 'Basic Windows setup'
    $h['Configuração básica: {0}'] = 'Basic setup: {0}'
    $h['Escolher navegador e apps padrão'] = 'Choose default browser and apps'
    $h['Falta reiniciar para terminar ({0}).'] = 'A restart is needed to finish ({0}).'
    $h['fazendo agora…'] = 'working on it…'
    $h['Fuso e relógio no automático'] = 'Automatic time zone and clock'
    $h['Instalando apps...'] = 'Installing apps...'
    $h['Instalando as atualizações...'] = 'Installing updates...'
    $h['Instalar apps'] = 'Install apps'
    $h['já tinha'] = 'already there'
    $h['Manutenção ▾'] = 'Maintenance ▾'
    $h['Modo teste ligado: nada vai ser aplicado'] = 'Test mode on: nothing will be applied'
    $h['Modo teste: nada foi mudado no PC.'] = 'Test mode: nothing on the PC was changed.'
    $h['Mostra no Log tudo o que seria feito, sem mudar nada no PC. Bom para conferir antes.'] = 'Shows in the Log everything that would be done, without changing the PC. Good for checking first.'
    $h['na fila'] = 'queued'
    $h['nada a fazer'] = 'nothing to do'
    $h['Não mexer'] = 'Leave as is'
    $h['Nenhum app marcado.'] = 'No apps checked.'
    $h['Nome de PC inválido: {0} (até 15 letras, números ou hífen)'] = 'Invalid PC name: {0} (up to 15 letters, numbers or hyphens)'
    $h['Nome do PC'] = 'PC name'
    $h['nome novo do PC'] = 'new PC name'
    $h['O Log mostra cada coisa que seria feita. Para aplicar de verdade, desligue o modo teste em Configurações.'] = 'The Log shows everything that would be done. To apply for real, turn off test mode in Settings.'
    $h['O que abre junto com o Windows'] = 'What opens with Windows'
    $h['O que está pesando no PC agora'] = 'What''s weighing the PC down right now'
    $h['O que foi mudado está em Desfazer, com o valor de antes guardado.'] = 'What changed is in Undo, with the previous value saved.'
    $h['O que todo PC recém-formatado precisa. Roda antes dos apps, quando você clicar em Aplicar.'] = 'What every freshly installed PC needs. Runs before the apps when you click Apply.'
    $h['O Windows já está em dia.'] = 'Windows is already up to date.'
    $h['O Windows pede reinício para terminar as atualizações.'] = 'Windows needs a restart to finish the updates.'
    $h['ok, troca depois de reiniciar'] = 'ok, changes after a restart'
    $h['Para o Windows de mostrar, depois das atualizações, aquela tela que empurra conta Microsoft, OneDrive e Microsoft 365.'] = 'Stops Windows from showing, after updates, that screen pushing a Microsoft account, OneDrive and Microsoft 365.'
    $h['Parado no meio'] = 'Stopped halfway'
    $h['Pode deixar rodando. Dá para acompanhar cada etapa e cada app aqui.'] = 'You can leave it running. Follow each step and each app here.'
    $h['Pode levar de 10 a 40 minutos na primeira vez.'] = 'Can take 10 to 40 minutes the first time.'
    $h['Ponto de restauração'] = 'Restore point'
    $h['Pra dev (WSL e antivírus)'] = 'For devs (WSL and antivirus)'
    $h['Primeiros passos'] = 'First steps'
    $h['Procurando atualizações do Windows (pode levar alguns minutos)...'] = 'Checking for Windows updates (may take a few minutes)...'
    $h['procuraria e instalaria as atualizações do Windows'] = 'would check for and install Windows updates'
    $h['procuraria e instalaria as atualizações do Windows e os drivers'] = 'would check for and install Windows updates and drivers'
    $h['Pronto, com alguns problemas'] = 'Done, with a few problems'
    $h['Reiniciando em 15 segundos (para cancelar: shutdown /a).'] = 'Restarting in 15 seconds (to cancel: shutdown /a).'
    $h['Reiniciar agora'] = 'Restart now'
    $h['Reiniciar agora?'] = 'Restart now?'
    $h['Remover apps de fábrica'] = 'Remove preinstalled apps'
    $h['Renomear o PC para {0}'] = 'Rename the PC to {0}'
    $h['Renomear o PC precisa de admin.'] = 'Renaming the PC needs admin.'
    $h['Salve o que estiver aberto. O PC reinicia em 15 segundos.'] = 'Save anything open. The PC restarts in 15 seconds.'
    $h['Sem a tela "Vamos terminar de configurar"'] = 'No "Let''s finish setting up" screen'
    $h['Teclado ABNT2 (com ç) como padrão'] = 'ABNT2 keyboard (with ç) as default'
    $h['Teclado ABNT2 como padrão'] = 'ABNT2 keyboard as default'
    $h['Teclado ABNT2 já é o padrão.'] = 'ABNT2 keyboard is already the default.'
    $h['Tema do Windows:'] = 'Windows theme:'
    $h['Tentando de novo...'] = 'Trying again...'
    $h['Tentar de novo os que falharam'] = 'Retry the ones that failed'
    $h['Teste concluído'] = 'Test finished'
    $h['Tudo certo: {0} app(s) instalado(s).'] = 'All good: {0} app(s) installed.'
    $h['Ver o log'] = 'See the log'
    $h['Ver o relatório completo'] = 'See the full report'
    $h['Você parou a execução. O que já foi feito ficou feito, e dá para desfazer em Desfazer.'] = 'You stopped the run. What''s done stays done, and you can undo it in Undo.'
    $h['Windows Update falhou: {0}'] = 'Windows Update failed: {0}'
    $h['Windows Update precisa de admin.'] = 'Windows Update needs admin.'
    $h['Aplicando...'] = 'Applying...'
    $h['Testando...'] = 'Testing...'
    $h['Etapas'] = 'Steps'
    $h['esperando'] = 'waiting'
    $h['pronto'] = 'done'
    $h['falhou'] = 'failed'
    $h['simulado'] = 'simulated'
    $h['instalando…'] = 'installing…'
    $h['Pronto!'] = 'Done!'
    $h['Claro'] = 'Light'
    $h['Escuro'] = 'Dark'
    $h['Reiniciar'] = 'Restart'
    $h['Apps da Store (desta conta)'] = 'Store apps (this account)'
    $h['velocidade não informada'] = 'speed not reported'
    $h['O Windows não informou a velocidade da RAM (comum em máquina virtual).'] = 'Windows didn''t report the RAM speed (common in a virtual machine).'
    $h['risco'] = 'risk'
    $h['Desligar o BitLocker (descriptografar o disco)'] = 'Turn off BitLocker (decrypt the drive)'
    $h['Descriptografa o disco do Windows e impede que a criptografia de dispositivo ligue sozinha de novo. A descriptografia roda em segundo plano e pode levar um tempo.'] = 'Decrypts the Windows drive and stops device encryption from turning itself back on. Decryption runs in the background and can take a while.'
    $h['Risco: se o PC for roubado, os arquivos ficam legíveis. Ganho de desempenho pequeno (alguns % em SSD). Desfazer abre a tela para religar, e o Windows gera uma chave de recuperação nova.'] = 'Risk: if the PC is stolen, your files can be read. Small performance gain (a few % on SSDs). Undo opens the screen to turn it back on, and Windows creates a new recovery key.'
    $h['BitLocker desligado em {0} (a descriptografia continua em segundo plano)'] = 'BitLocker turned off on {0} (decryption continues in the background)'
    $h['já está ok: o disco do sistema não usa BitLocker'] = 'already ok: the system drive doesn''t use BitLocker'
    $h['faria: desligar o BitLocker do disco do sistema (o estado só dá para ver como admin)'] = 'would do: turn off BitLocker on the system drive (its state can only be read as admin)'
    $h['já está ok: o disco do sistema não está criptografado'] = 'already ok: the system drive isn''t encrypted'
    $h['Desligar o IPv6'] = 'Turn off IPv6'
    $h['Desliga o IPv6 em todos os adaptadores (DisabledComponents = 0xFF). Se marcado, substitui o "Preferir IPv4 ao IPv6".'] = 'Turns off IPv6 on every adapter (DisabledComponents = 0xFF). If selected, it replaces "Prefer IPv4 over IPv6".'
    $h['Risco: a Microsoft não recomenda; alguns recursos do Windows, VPNs e jogos usam IPv6. Na maioria dos casos "Preferir IPv4 ao IPv6" (nível Avançado) resolve.'] = 'Risk: Microsoft doesn''t recommend it; some Windows features, VPNs and games use IPv6. In most cases "Prefer IPv4 over IPv6" (Advanced level) is enough.'
    $h['IPv6: "desligar" e "preferir IPv4" estão marcados; fico só com o de desligar.'] = 'IPv6: both "turn off" and "prefer IPv4" are selected; keeping only turn off.'
    $h['Serviços em manual (em massa)'] = 'Services to manual (in bulk)'
    $h['Coloca em Manual serviços que vêm em Automático e raramente são necessários desde o boot (telemetria, mapas, rastreamento de links, assistente de compatibilidade, uso de dados, IP Helper, Windows Update Orchestrator, BITS, dispositivos conectados, diagnóstico e atualizadores do Edge, Google e Adobe). O Windows liga cada um quando precisar.'] = 'Sets to Manual services that start Automatic and are rarely needed from boot (telemetry, maps, link tracking, compatibility assistant, data usage, IP Helper, Windows Update Orchestrator, BITS, connected devices, diagnostics and the Edge, Google and Adobe updaters). Windows starts each one when it''s needed.'
    $h['Risco: algum serviço pode demorar para ligar na primeira vez que for usado. Ganho pequeno no boot. Desfazer volta cada serviço ao que era.'] = 'Risk: a service may take a moment to start the first time it''s used. Small gain at boot. Undo puts each service back as it was.'
    $h['Remover o Microsoft Edge'] = 'Remove Microsoft Edge'
    $h['Desinstala o navegador Edge pelo desinstalador oficial dele. Seu perfil (favoritos, senhas) fica guardado, e o WebView2, que outros apps usam, não é tocado.'] = 'Uninstalls the Edge browser with its own official uninstaller. Your profile (favorites, passwords) is kept, and WebView2, which other apps use, isn''t touched.'
    $h['Risco: links de alguns lugares do Windows (widgets, ajuda, pesquisa) param de abrir até você escolher outro navegador; atualizações grandes do Windows podem trazer o Edge de volta. Tenha outro navegador instalado. Desfazer reinstala pelo winget.'] = 'Risk: links from some parts of Windows (widgets, help, search) stop opening until you pick another browser; big Windows updates may bring Edge back. Have another browser installed. Undo reinstalls it with winget.'
    $h['Microsoft Edge removido'] = 'Microsoft Edge removed'
    $h['já está ok: o Edge não está instalado'] = 'already ok: Edge isn''t installed'
    $h['o desinstalador do Edge terminou com código {0} e o Edge continua instalado'] = 'the Edge uninstaller exited with code {0} and Edge is still installed'
    $h['seu Windows pronto depois de formatar'] = 'your Windows ready after a fresh install'
    $h['abrindo a interface'] = 'opening the interface'
    $h
}
#endregion

#region 07-icons-data.ps1
# Ícones (Tango Icon Library 0.8.90, domínio público). GERADO por tools/build-icons.ps1.
function Get-FriasIconData {
    $h = @{}
    $h['applications-accessories/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QscFzgiOK624AAAAzZJREFUOMtdk0tMXHUUxr//Y+beeYBzQWBmgKITBJpJUxMXxVfdGErSjalVGx+rNsFUa9XSZkhDGmKiDZRYmzSsTIiPhRtcERK7qKY0XRi1dQwdqDTymCllGMYOM3Dnzv3/jxvASb/VOd/J98tJTg7DtkZGL/YC+M40zYenPvg4jiqNjF4ck1K+9cnp/rpqf3oc7/GdRggx8eHJ05Zt24tXx64M7viXvxrNHOrp7QNw57HwywC+3gUopcx787P8xPG+HqXUfgAYvvTFK9HmaKRY2mBa6+6qcDvjYpIx4dkFcM5LCwv/wDQMVi6X41fHrgxKKa/FYjGsPFjRWuv57bDFhbje0f1pUHhqVPUGPalUCsvpJXbieF+nbdvvd3V1eRg45u/PA8AP0+PwcCGmWuNHm+paDjEA2AWc6x+4xTlfnJubhWmYzApZUdJAdm1VA5g8eybxGRdivL75wP5ox5seUAlE9D8AALTWR2buztDq6gpc5WJjo4BkMukAGLr5DT/vD7W9FnvulOkWJ6HdDQCPAc6eSfzGOf92di6lQ6EQMg8yRETjz9cnnvJ4a893dg/43dI0KluL0MoGiMCqARPh8KhLdNLN5024Lp4ONyFNejN40Pa+cGlASr6GYu4GDNOEN/QGbv+UUAIAJiKRwSOVyvVOy+oOCSGVcqnsOqgL1LBG0/AYyyb/dXgKnsYcslt3EWpsAve2Y/X+z8R/jEbfdXK5oc5wWM8sLV0rbG06+cIG9x3WLUIy/GuXUIiZaG+oRzIxh/yURMVxoN0yCATuOs7wvtZWSi0vXzimVG+t6VPC51ONr/Pv/86sIBgMIP5lA/Ivrbl7oxEq3vBCVSpw3U2ACBzlcr3jOOqYUp9PBgKXPVKawkLBb7UfCD27B36SuDf0F8xXtyQYMV3QcB0HqrIJgCDh9WaCfv+e221tZa21nFlLF5svPOFv2XvUCJz7BcmP/kDHnTAqv9dAa4KslVDa3QYA4m3LyqXX119cdxyZZ8TC/Vo8c/gdg3MPjIYnYUTrkF7IIpst4JFXIT5yEL5IDEQMjx7+SazqQfYBuMWYNIX0OwABRNtT2j017dREUMr2/QcRpnNCx+7vqgAAAABJRU5ErkJggg=='
    $h['applications-development/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QsSDykasZ+olQAAAopJREFUOMutk01sFnUQxn/z/+9uqVBepNXa1hDKRwwRSfCDeGiMRIPRS40JCeFgSuKBg8ajB8MFEhLOEj1gTOPBk+HIQcPBWA4i6s1GAyUaJQYp6Xbb3ffd3Znx8La14NU5zWGeZ+aZeUZ4KOZmmRAJF5BwzN2GAURk0d0u435uaoY/N9fLQ+B3QD45cmIxCTEDWwKgu3Kbn68eb+ryLwPenZrh03VM2AQ+DVyafP5sjIlA+ys030NzjSz+wsieI+nE028H4FK/0SaCuVkmQC5OvnCGx/a8IXiD610gwz3BDEJMGNv3evrkM6cU+LiPWZ9A5OzAtrEwvOs1tPcbbiXmKao9tK2ou8tIDEg6Tufx7TEdHHbg/Q2CEJLp3c9+IPXqT2hboM0i2uS0TUHbLKNtgWlNU92i7d1ldN/RFOQEQAJgpjuzR4Zp6pvE2EWbb0HAvcGtwrRgqLOLMr9GXf5OTFKBvoRk7RjiVtF079BKxKzAdQVBcAzVAquXcK8wa3BrAA//ErjSrRZYWbyKWcHQyDTuPVSXsTanbZa4f/9vOtsjboq7bZw+WU9ispNqdQEJkXLpBt1yHlmziePUPaXuOW7KwVeMewvyoA+27niJJ/ZfwK2lbXNMu6hWqFaYdtf2oYzuPf+Ac9d3oCGOxyQbY/fhr6jy66jmVPl1quIGWx89yuj+abZ1DoFAb/UP3EXB+zPOzfI18Opzb92izK8gYQCRDAkZEtK1PgEwsi2H+OHyXoAvp2Y4vvELc59nP2L14ZHJk4wfeI/BzgFiOgSANgVVPs+d+Y+4d/sLWo/fvXxKX/zPM33zGW/WKmcGB3c8hZVbsDr2FQ6oklV1Xd50bT88dpor/F/xD94hPsMoW0q7AAAAAElFTkSuQmCC'
    $h['applications-games/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QoRESYiJ2gE4AAAAOdJREFUOMudkzEOgkAQRd+qiQkNR7DUQ9gbvAm9xTaaWEAICY31hs4jeAkOQUFFS2mMGQsCUVhR+N1OZt782Z1VURycgDPTdCWKA+nKFrMpigNZNKiqqnp4W6yR67oAzJpAWZYYY0bP0DowxpAkCY7jjAK0DtI0RUTQWk8D5HmOUoqiKD4SZLdDtlvkcEA8D/E8+wgAYRj2WzyfsFxClsHjAfO53QGA7/sWjzO43+vioRG+6nKB1aruvF5D56V+AtRmA8djDdG6Po9y8AbpFv8NaCGT7uDfTWx227bvg86iOLgB+6nf+QUkEXgAG2sE0wAAAABJRU5ErkJggg=='
    $h['applications-graphics/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABHNCSVQICAgIfAhkiAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAINSURBVDiNpZLNaxNRFMXPSzLTMZM0xmnSdJxOcZFasLUqtkrRKgZT2qK70EX/AZGCCyESglgRQjeCq+jO4EptwaWbBqFaJaIrLdUgkQ5+dDKTCInp1CYzz00Vm9q04oW7uI/7O5x7eIRSiv8p278sXxrkPPVvZKcOJk5wR3plz+nBTmaWM403HTcKdMcOLgxwIanFnQyfPNzt4hxH7TbSv3RV2A0Aju3gydjEeNvA2L19LWyVrC1QR9Uw4PQ0a9q3wPR5/t22Am5fe0ySZBsBbXq41HH8DPN4j9RMxPnXeu8H3bzWUGDq5lQfa7fLQ+FhmKaJp8/mMPsenYHFR76P+bXkneerSsMMHIRcOdhziHe5XMjlclg1fiDQJtEvvrDbIPwtoEGIiUSi1bKs0f6+YzZN06CqKkAo8pq6YjqaQsknut5QwM6Qi90HeojT6UQ2m4Ve0PDps1KpWtbZeGxy7rfLepAQwoiieL2ra//lhbeLbK1qoVgsQC/mv1u1WigWjb/csP/nRyKE7BIEYSYSiYyIooh0Og1FUTB6bnilfa94KhqNv9qUU918l2GYkWAwCFmWkclkwLIsph/M3F9eVjfBGwQIIVEAY5VKBalUCoIgoFwuo1QqQVXzL7bKCusnDAGoAaAAKM/z1O/3U6/XSwHoAPyUUvytAWAcgPELXu+vAOYB3AbQuhVMKcVPlk7iJh8cvQ0AAAAASUVORK5CYII='
    $h['applications-multimedia/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QQcCSAeATJLlQAAAd1JREFUOMulk7+qGlEQxn/7Rzc3Ru41IEENqM02wlbLgs02CoJo5zvkIZIiEPQRNA9gEazFRisb20giCQuCjaWKcCWS1Z0U6uaapEhuBs5hZr6ZOfMNZxTLdl4lE3fvAQLhLHK+BQREBFBOHjlhh8Mh+O77r7FsR3q9nmy3WxkOh1Iqla5s13X/iLdaLbFsR7BsRw6Hg6xWK0mn0+K67l/ZzWZTLNsRlf8U7UU68zb5PIFpmjiOw2QyIRaLhfZ4PCYej/+GbzYbPn/5imLZjiQTdzxmiPff9qoOkHmZ4X67/afWn93eBh8/zVQV4IlhANDtdqlWqxiGQTQaJRKJUK/X0TQNVVWp1+soisI5RwdQAaLRKCJCEARks1lyudz1oDQtTBQ50dB1HYBTlTM4nU7J5/OYpkmtVgPA8zwqlQqmaeJ5HoZhsN/v0TWNsIOnNzeICO12m9lsxmg0otPpsFgs8H2fTCZDNptlMpng+z4iEtJWASKRCADlcpn1ek25XKZUKpHL5SgUCiyXS1KpFMVikePxyIV2SOF4PCIiDAaDkCdAv98HIJ/P02g0rmYQBMHPAhfn5YS/4azP5/NQ/zVOvwTbth1SeZgMhK891He7HQCKZTvvgDePXIUPPwDQMiN35T2oQwAAAABJRU5ErkJggg=='
    $h['applications-system/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1gEFDSACcV9azQAAAB10RVh0Q29tbWVudABDcmVhdGVkIHdpdGggVGhlIEdJTVDvZCVuAAABsElEQVQ4y8WTwUobURSGv1ixTpKWjtEEbSWlMBKQgIIIA8Wi0EDpMpY6T9AXKKT0AaR5kY4h5AE6goHZBFy4ySY4ghmxi5kmjC0z3igtdtHOdGJNNy56Vufec/k55z/fhVtGYlTh+fu9qzDf3d4Y+W48TNRX77bSSkkH8C1DA6iUFaoNa6h2XSwSSCslvVJW2D/0aFLS81kJ+4sgn5WwKenrxWlWF2Rg7youMh5X2z/0yMmTbK09iu7UQga18Kd+PcbCxLcMrdnuAXDsBNTMbvDpwKFmdoPPfQFAs92LxhsyMTQsn5VQCxlqZjf4/vXEEO5RfeJ+bi05u/h68+ljudXpY7tiyNiog0pZQS1kAHiQllLCPaq36h/0y2+OeS8pyeE4lbJy8xaqDSvq4Pzi8mK++OwtQHKu+ObMFwGQanX67Jjibw92tzcSvmVotivIz0gsPZm6e/5jYnF++eXHO6mZlRcrD1MAtivwLUOLbyERB2e9OE1OnhxJneMNaLZ7QyyMxR+sLsg43oAd85RWpw/Ar7ZPcbzBbw7+gXK4Dd8ytBCsasOKzjeReOu/8P/jJ35PtIQR7i45AAAAAElFTkSuQmCC'
    $h['camera-video/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QQBEBYbScA50gAAAkpJREFUOMuNk79rU2EUhp/v5mL0Cpm1QYoWLYl0aoc6VDo5GhzsZpXSwdBUnNUIWuxqrYpIlZL8C26FggmNFZ3SCkXSbgm2aXJv8+vmJrn3+xyKsQUrOeM5vA/veTlH0GPFYjG/T9d2XLcTPNoXADOx6DPgaa+wYF+Q/v6LfFlfQ5+JRdXknXuMjIwo0zSF53n4/X5c10XTNIQQAGiahpSSUqnEq8WXVCqVwz7A8PAwS0tLIhwOMzQ0RDqdxjRNDg4OsCwLy7Iol8tYloWUkgezD6k36gDoALlcjng8TiKRIJlMMj09zcrKCqn0Z4rFIpp26AIFCoUQ4o+j5/rR3XK5HFNTU6yuruJ5HpZl8uRxnEKh8M8sFl8vPO0C5ubmiMfjAGQyGbLZLD6fztbWFo+WfxzmLUAgEAIWZ0f/rrCxucH4+DipVArDMCgUCmzvbFMul5BSki+3OXNKRyqQSqGU6rrQACZuT9BoNLphNZtN9vZ+Ebl5CwDpebhuG7fTxGvbtOzqcYBpmhiGwfz8C6LR+9TrdaSUNJtNFKA6VbxWFc+pYFf3qR0UjwMSyWV8Ph+hUJixseu0Wi2UUuTzeVBAu4pTK1Oz9mk3LLROrQvQAQavhLAsi0gkguM47O7ucv5cHxubWUZHr/Fp4e6JV6kDlEolbNsmEAjgOA6O42AYZ9E0wYeP708UDw6GpA7w7ftXgn0X7EAgcNrv92u2bQMwcOnyieLc9k9iMzGfnllbHwhfDUVd153Udd3o9aHevnl3439zDfD1AvoN8+sZVdUFQkAAAAAASUVORK5CYII='
    $h['computer/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAJSSURBVDiNnZPLa1NREIe/OefcNGmTeNPim1ZUEATdqCtBQVRaKhR0I4iIulDBrYtu3atbQRHcFXQj2gui4EKk/4MPEJ/1gb1JW5Lc3HvuuIgJ1geIv83AwPlmfjNzZHx8HICJiYlj1tpbImL4i1QVYDqKouu9nPQAk5OTywcPHxgqlyukaf7bY+eELO0QzT70xpihKIoSANcnidhaLeTUmXsUKyACSjcCJEvCrRtHEYGFhQXpg1fWETLxuJEUQRABEWFxucW3z8rSUoL+2lnfH4qqkmSwnBYQgTTzfFlYIulk2KSI9zlJO/kzoFFvoKpkuaWpA2RZTruTYgeHGRyEvO1RVeI4plgs/gHQaACCpMLy6/RH1tAz69pKpTJAvV63YVjeCzxZAajX63kn6XD/zrHfNtBTmqbEcayr19Rm9u/fe/Lp07nHfUAcxxfPn7twU1FB1ah2i6tqb/8elFJp8HKlXH7ngsIl4HH/DnoKSsHBPbt2Pzpz+qwZGR6msdggimb9g9loutPuXAGYmpoqu0DiUrEcyrU710ojSfiyWBrYaIzBWIORbrTGYoxgjO11gTEGhOfz7+a/zszc3ec6b5qH1u/avnrnjp0EQQHnHIELsNZhjAVVcs1ptVo0W02sMczNPdvm1d8GcM4VjofVWqHZbPNx/hWVoSpd99I9osVFNo2N4b3nw8f3jI5uohrWeP7iZQrgrDFHwjAEVUY3jJHlfsVMVlWrpGkKCFs2b6WdJKxfu04GCsEJ4Krz3r99MHvfiAj/KlUF5RP89Bv/V98BBk73xGR9Q48AAAAASUVORK5CYII='
    $h['dialog-information/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QMCBiAyOlCc9wAAADV0RVh0Q29tbWVudAAoYykgMjAwNCBKYWt1YiBTdGVpbmVyCgpDcmVhdGVkIHdpdGggVGhlIEdJTVCQ2YtvAAACq0lEQVQ4y5WSS0hUcRTGv//cO+O9OtdHJllqZlI+CEUiE8ShBiXUpKKQbGLKcGG0CBOyRcsQMapFj02ii4igAgMDJcgQSXQmSkrNijSVTJ1xdJy5d6739W/loDURfqtz4Pt+nHM4BBFUXNnUTCkcBiUpIISYiDHLEPq0/2Vr459edn1TVN6UwTCk72JtZVq5vQBxAg9VN+DxBVN7ej9cISbmLKV6SX9X69eIAJYlb++11G/fk7ljLBBSRmd9khJaVVlF06NtJflZ6enJe1tuPXYBiF/LMGtFSdXV2/Xnj5YVH8z5rKi6m7eYFQBEpyCqTg3vSmiWi+YQzXM7dSYlc3L8bScAmMIkhj1Xbi9AIKSOsSxDLWbGIIRQUBiabiiUwuganOwuKswBw3Kn1nJhwKpC4wUrD1nRV1XNSDQzpguJsZxzV7LgyN+91QElkDrlEf08zyEgqVxtXYNpww0IIUTRdEiyajIMKiZYo+D1Sy5RCjErQUkbnpaGFUU3qaqxFuEBiGFADM9KXl8gRpRVy4qk+jOSYzH6w/deVHQ6tyQp7m+LHsFqSfD6g4gTeLWjrVncsIKZ0QZ63gyDj2JzJ34tiwDw0yfqHye8/t7hmYUlUTZX7E+rGHKNwcph4q8bbBNCxzu7+uWZ6fnstCTroWvtAzfPHM665P4yH2JYkui0Z1X7F5dy3IMjqsD6SsOrr/+DY6cbq2QqPC8rLbIUHshGNM9B1XX4lkUMucbxzjWixXHS5SftNx5EBABAbV1DYohucQVkpDtOJDGEACwLdHXPBRnNv6+j7c4U/qeaGrvV6bRRz2IfFWUX/T75jDqdNhrJy/6DoQLA/bsPkZ2bjempaWxaTqeNzsy+MgLSEP00+sLY7AQAUFV98nqNIMQfWVhYeJ2XF/sokuk3Vkw2XnyKHQQAAAAASUVORK5CYII='
    $h['dialog-warning/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1gIQDictt+6SdwAAAehJREFUOMuVk8FKG2EUhb87mc40iTODEJlK7UZDxCCGQUqaMASCSGODdBe6ECJddOcwG/EJXBt0ZcBCwEVJVgWtr1AIPoBQXAQKhRZc1EBJMX831hLItPbAvYvL4Ttnc4UIhfDIgLcAA3jdgC/jfHoUwISjeXgOcAFHQHWcT4tI91KwWlhY0J6kUloKVkPw7g0wYS8NemJ3l0yzSRp0E/buBQihOAXFbLksej6Pns+TLZdlCoohFPmXdqB7AsNep6M8z1Oe56lep6NOYLgD3b82CGHFhaWM74vh+ziOg+M4GL5PxvfFhaUQViIBJuxnwUgEAaJpWJaFZVmIppEIArJgmLA/FhDC+jSk5woFjFIJEcG2bWzbRkQwSiXmCgWmIR3C+gggBDGgsXibruk6IvKngQiarpMIAhbBMKARgsDtCuHVLLReLC8bk2dnEIuhlKLf7wOQTCYREbi54WptjQ/n54NLqDfgnYQQewxXT8GaPz7mYbWKUgqlFLVaDYB2u42IICL8OD3lYmODLnz/DJOawGYczJlcjnilcmcUEVzXxXXdkVu8UmEmlyMOpsCmbMPXl5CaPThgol6/S/89wAhARLhutbjc2uI9fJNDGD4DecD/6SfwEZT+CQ4H8GYi4i+idA3DHjR/AZfefQgctOETAAAAAElFTkSuQmCC'
    $h['document-new/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/ADpAE8017ENAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QISDiYc07YZKQAAAWpJREFUOMutkE9LW1EQxX9z741WJH0lgtDKWxbc1O5cZqkb8w2ycVm/Rd6y3XcjBMSC38BNN90qhVJKslJKSVqEEP9FYpved8eFJsYYk1R6NjMMc+acM1Iul7drtVqREZid/cvcXJtn0W/yy5/f5aJvH+HPvmTDGaVSScfh/HhTL0/faOe8oJcnK52LxuKutrLr2jIzrqvSbDYJIQAgIj31jNlj2n4h474iZgnrTCbY9mrHt1tTzld7BwbJ3WrkCGvqiHmFuAJgMSpG01+L4F66/qyD5OtebzoLTIE4EAuCABduNFkIOk/Q59hQRdNpQNC0ot6besamFffQ57uHAq/x4SfgsVoBFO9f6OlZ69PM/PeDkRFEBOUpHV1DdYE0/QE8YWvn0GxsbL8FcKPItzWL1zwiQhRFNBpJT9QwIfp/0497EYY5eIh8x8GwpcHZsB0zqd2xEXK5HI+Bi+P4Q5IkxX8hxXH8nv+FK8w9mWB7rBTJAAAAAElFTkSuQmCC'
    $h['drive-harddisk/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QQFDzUI6898dwAAAIx0RVh0Q29tbWVudABNZW51LXNpemVkIGljb24KPT09PT09PT09PQoKKGMpIDIwMDMgSmFrdWIgJ2ppbW1hYycgU3RlaW5lciwgCmh0dHA6Ly9qaW1tYWMubXVzaWNoYWxsLmN6CgpjcmVhdGVkIHdpdGggdGhlIEdJTVAsCmh0dHA6Ly93d3cuZ2ltcC5vcmdnisdHAAABUElEQVQ4y6WTTW7CMBCFv6BApCDLySZqJPZwNyTEDdrekBUnQCzYQWwQ+ZnpIuAo7aJVmYXtGc97fjO24UWLNtv1B/D+T/wnm+1a/2POOd1s1xoDiAjn8xlVhSgC1bFMQJ9DBKDMZjMAYgAVpRPps0UGABARIap9jKjH985AICpIJ0QPkAKoPgDKUxiqPbHQqw0KVMnzjNPp9KfOZVlG13UATJ5B5xxFUfwKLoqCuq6DH5rovQ8JANfrlaqqADDGkKYpk8mEy+WC9x5jzECQJAmLxWJ0krUWay0A3nvquuZ2u/1QFAPsdjuaphlttG1LHMdh/d3yPB/3oG1b9vs9x+ORqqpQVVSVJEk4HA4YY8LsnMM5NxCoKiLCfJ4ynU7DIwFomgaVnkxF+tzHDYQSsizDWktZlgDc73eA0O3laomIsFytEBHeyjKU/PpnetW+AJdV7Sa2bLULAAAAAElFTkSuQmCC'
    $h['edit-clear/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABHNCSVQICAgIfAhkiAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAKXSURBVDiNlZJLaJRnFIaf75uZ6EwSm9tIQpNIvNWoFCsmiwrSgotKS3aCl4WL0Y2CIvwLBV0YFwYckFIQhI7GhWBLdaEL6Y0WMS20aTQxijGNmnFGSZPJZcw/80/+//uOK0VjIfisz/twzstRR75gczjEBRGixrL31A35kfdAhzTfr22OrdqworwxpLl6dJva+l4CYHFFVLO0KsLHLbFYSHP29H6lU0nVmUqq2gUFVugcfFJ0fSPU15QRXazqqxrpBY4DSxcUiPCN65mLtwbz7kzJp6mdypWtGzfE400vgLqFBEpEAOjap07EV3L8k7bPVXNLOz2nu73pf8Zy7FSTxsglEc4nHBn/X0EqqXZprb79dHNHtK6ugX+//punVx+y/ux2atdVkR7t9+7f/UOM9b4zRo4lHMnOF+zRmmRTfWs5lyRqJl22dG9lUY0GFYVQNX5Qzr3BX/2B/t8N4v9gDCng5usTUkm1KHKOOxXNtas6Lh8Oaf0cQg1gxsBksUEez7bgzdWQyQzI45EBd2oyW9SvVkk4UvJ301V7sLGkI2VgZyEYAZMF8x9e4RmzuevMjJ0jXo3a1P5VhVZKwm81UsHP2UxaW6tQ/ggiPv6ch1eapViYoVCYRkTQ4UrST3oDlPym38wnHHnmz02PpNN3mXFjTEyMksulmcxlcN0pRIRY9TYKRc3Qg/6SMThvCQACI4f6en8p+qzGdT2KxTzWBuhwDZXxHeTdmNy6eSVvTPBlwpHM6xLfpPuM6ln9UXvb8hWtES//J2WxNejIMh4N9wRDQ33j1vJZwpGHAOF30oAxdAw9+Ot25ZKGDz+oatOjo/f84eGfAmu869ZyIOHIxDufOJ9UUi1Tij6lEOCatZxMOPJ4/txLfgdDCCiEEtoAAAAASUVORK5CYII='
    $h['edit-undo/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1gcaCg4AFiOWIQAAAhdJREFUOMuVk09okmEcx7/P877P1OX+6MYa0ojWwfIQFIRBgxUEQrBDeAiCYkRQXTuMPHgox4wdIrp0qVhBEDTpUCwWwVKMWnaKlLRoDXITXL4654bv6/M8HcKlm5Z9b88Xvp/neX7P9wGaKDoFiRakbjXm7qGXKciiRdHahd/HbExB1u0NtZr/cwK/j9k8TiPn9oaAwtXNa+ikJ8MFzYC2xcPJ7MXxCb1UCyBbw0ZuHCrVAIsXkBVwLgGI8pvZx18ZBXmVKHgCQeNHFaD4fazd4zRW3d4QjJ/XQShFuQyAL0JfT0FbiUHKkjroOtFntii9NuRPD+yrvI5ExTIAKBMXhF4NU6r8pqoMUkoIwSGEgOBrKK+nYLKYyI6uXZ2dYu3Q7v36o0hUGPRlktnnQ16wjpMAAM51LHz7iMXvcaTTX+oGVtTisPe7YG5nB4ad3eHtMxgZw0LiJva4rkDwYl1YFO8ik2Uo6xw9jkv49Ha6dPxs2qoCQCBoaPAxOzCZc4+MAQBiM3fq38tC4DpyGYXMA5jMOgiRal0PAkFDm00y+/yzyc3M0CjI0CgIgIOlvDyVmLv9vm/gHLjoAJHShL/VuFGVw/fheDdN5eryDRF5aJPbmli7cyN/+DyWFGGVG8U4hGrPNwU0g0SnMNjtOCy07BIA3Gr4mf6ho1079858jj2pHDujXftvgGzrt6Y+PH9Bde1p1fsFBRbiJSu+JBQAAAAASUVORK5CYII='
    $h['emblem-favorite/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAKRSURBVDiNpZNLSJRRFMf/595v/GbmS4XyQRQUCWEQJT1BRO2BYrQoWgUR1SZatC0oJirNli2iTa0kgiCSCJGwbCFliD2IohcUpZSpozPTNzPf6957Wthba9OBA2fx//05nAcxM/4nrO9FB9FuS9BekqKWma1ImZMAugAstggdEGKbEJQB87NQmYsp5l4AIGbGGUFH40n7xPrWtcmyynL4hQiP+4aD3JSbY7Czoq4msbxxtQjyHjIf03jc/8SLlO48pnQHnQZ2Oo59pW3f1oRtC3DoAwyIhIOx0QzshI35FQ60mwWEhHRK4WuJW5d6/ELePyJbJJ1auaGmrqq6FDo3DQ58cOBDu1/gxAlxRFCZSbDnwRQL0NkpWIbgJOdZn0bGl1oMal20pBIqmwEHPsAMZgaYgWIBMAwTKARjOWjXh/YikHyHqvpmGH66zGJmSUbA5F2wUjMwZgzYAFE6j/CzCzY/t8Vag2IlYLCwLElvM+PTqysSBO3NdAAArAyCMRe6EM1aXWxBBdITk5CED0IZvvz8yTtPllfCBCGMFyJKF+C9z84JkxVDvG4dhgaGipHBUaE1n8tlvdcvHr3XZC+EP+oiTHtgZWbDsRhKG5oxeOdeEIVRd4q5W6SYjTK88+Wb0YlXI9ORs2oNSMpZsLBtlDW1YKD/vp+emLqjGAd+HBIAtBNVWIJuV1fNr93YuCFeGH4A43kzcDIJp2Ez7t7s8/M594Zi7Ekx698MvpnYFuHqvFKnddOOtoT/cBAchojXN6H/eq9fLHpdmnEo9QtEfz5TOxFJwtmSktjhLbu2J6UUuH2txw+C4Pwxw0dmzeVv39hBtN+S4oIQgiKl2o8b7pxTyN8ub648DTS3Awf/pfkKvceKsypI9XkAAAAASUVORK5CYII='
    $h['emblem-readonly/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QwDADo5I84zogAAATtJREFUOMudk19OAkEMxn/tzAXkEfnrosFjqHeRd++AQTyBhyFgvIiwyyFInNaHBVxkTZAmTSadztev/ToymY4fgTfOMFV9YjId+7k2mY497tCKovhX9WazCUCsu8zzFcU6P4i1Ltu0252j3FqAYp3TbnXodnsgsFx+kucrOp0euOP4zxyqD0WEEMrQVT8jhEDQQNbPympB0aCICmZ2yEBE0KAEKQE0KoIgwr6exoiYIVbTgqqiEnj/mAMwn8+OWlssZtzfPQBCSqkGIOgJ2gdwO25BRVCRU5YHd2ez2fxSQQWRExiI4JW8/Wk3sOxq8Ofj68ENonqg3Z6BV5KGw9tSwq2bGSklvlLCUqKyBhUZtwviOO6Om2FbDQ0rY1uv3cSLRqOWtpmV7amgZmiMxBgPhjh6eX0+6zsDo2+j7Ki+Z+dAYAAAAABJRU5ErkJggg=='
    $h['folder/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAHCSURBVDiNpZAxa5NRFIafc+9XLCni4BC6FBycMnbrLpkcgtDVX6C70D/g4lZX/4coxLlgxFkpiiSSUGm/JiXfveee45AmNlhawXc53HvPee55X+l2u/yPqt3d3Tfu/viatwt3fzIYDI5uBJhZr9fr3TMzzAx3B+D09PR+v98/7HQ6z5fNOWdCCGU4HH6s67oAVDlnV1UmkwmllBUkhMD29nYHeLuEAkyn06qU8qqu64MrgIyqYmZrkHa73drc3KTVahFjJITAaDRiPB4/XFlQVVMtHH5IzJo/P4EA4MyB+erWPQB7++zs7ccYvlU5Z08pMW2cl88eIXLZeDUpXzsBkNQ5eP1+p0opmaoCTgzw6fjs6gLLsp58FB60t0DcK1Ul54yIEIMQ43Uj68pquDmCeJVztpwzuBNE2LgBoMVpslHMCUEAFgDVxQbzVAiA+aK5uGPmmDtZF3VpoUm2ArhqQaRiUjcMf81p1G60UEVhcjZfAFTVUkrgkS+jc06mDX9nvq4YhJ9nlxZExMwMEaHJRutOdWuIIsJFUoBSuTvHJ4YIfP46unV4qdlsjsBRZRtb/XfHd5+C8+P7+J8BIoxFwovfRxYhnhxjpzEAAAAASUVORK5CYII='
    $h['folder-open/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAHuSURBVDiNpZM7T5RBFIafme/bXcNHsiFeEhsttTAhVtR2Flps4T8wsaMmxM6S+AsspIF/ocZQGC1MiMTESoxIIrALGNjLnDPnWCyLLCgUnmSqOe9zLu9McHf+J8L8/PxLd3/4l7uuiDxaWFh4fy5gbm5ur9VqNc0MM2PUUafTYWVl5VVVVQ9Gyevr6wAsLi4O/CixFBFXVba3t8k5j0FqtdpMu90+cHfcnaqqcHdmZ2c/AXdPAARVxczGINPT05NTU1NUVUVRFMQY6Xa7LC0t3Rl1VaqqqWZy/nNGABGh2+0SQiCEQIwRgJTS8eZLEfGU0hgg58yobXc/A1DV4yWWKSVTVXLOLH+M7PUiUDvXOqvu12aeLPdCjF9LVUVEyDmz24s8fXyPIoYjj4B/vJOkdunZi7e3SxExEcHMCDgTjYK1779wH+oJp3wHYgzcuDxBCFgpIqY6BBQxUMRADOGM8ERl+v1MvAqAH9k4XFpZFBQx0CjjGeFAjF7KZHMaRRyNaaWqWkqJgwE0J+ts7Q/op4z7sNpAM0ltbBVlEdja6w9HCCGYmfFlp871a012D4W+GL2kx6LTI8UQ2Ng5JIa4VbrD6ias/qxzq1nnzeoPsl38QzvtfbLb6zI3rrz7sFndBGft87cLhSdiA7PnvwHfolGj0Ct3mAAAAABJRU5ErkJggg=='
    $h['go-home/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QoOFCUTUyrSOwAAAetJREFUOMuVk79rU1EUgL97+95L00DyJKBVh2RRexNoVawRXByMQhOnh9RKJ5GioxhcOrRuwan+GOrUJYv1x2AT8A/wPxB5W1zEWtvwYlGJIXnXIfbZl1AhZ7pczvfdcw7nwgHhKVWsgK6A9pR6yDCxB3tKaU+pPUlxaHixOKPLN2/8VyL64ZrrbhSUYv3cWbYnTnHk8DgnvCZTa2vUXJeCUtcOuW51QLAfflOcYff4MZTKMhaN0mq1GNv8SrZcHpCIfrh6+xadZJJ0Kk0qlQJAa2i32+zW65wslUISsR9+96BExzDJ5S5g23bQmtYaAN/3+bm1RXJuLpCICuiCUrx/VMZrNjk/nSMejyOECAl83w/OhhCM5vPUXBcDuAOsTp0+w/3SPTaqbwPwycozVh4/RYsRdKeFMEbR3d8sLy3R7qXMynl4vjCZIRFPAKDUBJmMIpvN9F4UkpH0ld7EU3mQFlprFiYzzMO67O/TsixM08QwjOD+S+MHAB/qO3S7fpALMCCQUiKlxJKfAehg8fFTA4Bv3i86IhJaJGNgs/4Oz+coAJcuTnM1GkPqcS5Lk+1NQhUY/RX8m37vpe/eDqLZOHD1A0EkEsG2bRKJBAKJEBCLxXAcZwCyLCv8F67POq8Ah+Fi9eWL13f/AFb41aOFu4AaAAAAAElFTkSuQmCC'
    $h['input-gaming/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QArABNAAA01td7AAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QQHDwonssmjmQAAAIx0RVh0Q29tbWVudABNZW51LXNpemVkIGljb24KPT09PT09PT09PQoKKGMpIDIwMDMgSmFrdWIgJ2ppbW1hYycgU3RlaW5lciwgCmh0dHA6Ly9qaW1tYWMubXVzaWNoYWxsLmN6CgpjcmVhdGVkIHdpdGggdGhlIEdJTVAsCmh0dHA6Ly93d3cuZ2ltcC5vcmdnisdHAAACIUlEQVQ4y5WSy2tTQRTGf5Pc5CbW0qSxNvXRh6C4SbAU/4KCexGKiIKoIFgIwYWtD7TdiC5ECgqCSBZd1boTRNCFuyJUsxNEFCoVNTW3afTmdW/muLhpmkKy6IEDw/DNN7/55ig61MezhP+q3TNhKV8CfOsqsmBQvzo+Xyi16lSnw3V83/oO7Y0b4RCiNY5dZu37urWhegZPzOftTa2vnYFGpWNDsbivK4zr92MVa9iuj4Ej/b3A/Vatr8MLUoFdYfymiREMEAwa/F61iA7GicjGmVahkUpPzgB3WjfLVganVMHK2XRHuyjm/+HWHNyqQ0WZ0VT6sjSksyqVnpS5h4+2Xf/r5T2qy3NYuSL5tRKiYN/wHqKxLuqHL3Dw1G1s2+bGrSkMAK01hUJhC+v4OXJvHtM/1MfIaA+GGaD48w+5VYcD5y9iWRZBM7iVgWjxWrxWgRAD15dY1Kf5uvSFz+8+8ao0zv6b71GBECICjUd4BKLRIiDifawAhokb6mXkwSorKyvk376GgInWGsAzaRKIYL24xo/pYdYXpxpEGrfutiQjSF0jutENA6OZ/PICUitRWl6g++RdAI4lR3n67ElzXRfdRG/mtRliaGyCyofnhMYm0FqjREgkkiQSSUQUSomH3zDYRmCaJkevZIBM26mybW9yy+UyAJVKZTtBNpvFdV12UkqpLYNIJNJEAqhWqwDUarWOBo7jeEbtRnkHNfsfqMAAn2HmrMwAAAAASUVORK5CYII='
    $h['internet-group-chat/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QYGDQU74KgDcgAAATNJREFUOMuVk0FOhDAYhd9Pm7BtIhL3E29h9B7GlcQDmDgZgzqLiRBg9ARGY+IRNC71ApyEoDArF2OpG0oqA4h/wqK07+t7/VuCUVESHAF4wviaowVQ/6koCRTvwuZ5DqUUlFK9W7uuCwDgURJcAVjoiXgZDnre3zvAZLLbjDmAxWzqjw4dL8MNAAAgy7JeERGBiOA4TjPeAAwJTcFogCluQ7STTkCXsO1An0VVKY/32R0D8c8vH/hflrsARquJm7mKogARQQgx2Er5LU8YZ3cAFIXR9bFl0f1s6qMsSymEYEOXaXtr59bzvLPGgn4D+jLFyxCfH8Xhy/Pru17EGKts25YA1mmafgFYm10gM9eqXJ0m8c1bPWcBkACq+lP1/18ApXNd+PNHAKwWsnpN1YJIM9IPjQyRoGSUxmsAAAAASUVORK5CYII='
    $h['internet-web-browser/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QQaBywH5hnejwAAADV0RVh0Q29tbWVudAAoYykgMjAwNCBKYWt1YiBTdGVpbmVyCgpDcmVhdGVkIHdpdGggVGhlIEdJTVCQ2YtvAAAC7ElEQVQ4y62TXWhbZRyHn/ec95xjkzRpm+ajjW3W0KIsuHWyyMSrKagwFG+UKd1FZTgQb4ShoLdSEMX7XYgVR0HE6Y1MhjezMLWzlo12K67rXD+znCwfTXKSc5Kc1wvZxO3W5/r/ey7+/H6CBzj+3uwp4C1dyv0KLOX7DaVY0HTt7NzM1BcP3ov7wfe/nDR17ceJsWTiyIE0Y6koAcuiXG+ytmmzuLLJjY3CZSHEybmZqav/Ebz27ue5YLjnt1eOHhQHJ+KU603snQ1kKA49/eDYpBJRFla2OT+/chchnr0nkQDRaOin55/JiicyA5SKeQZHs0QGh3BabfKb60jfQ+s2eS6Xoeur6IVL188ATwNob3741UfJeH/4aG4cQ/PpyBBoAkNKTEMSsCSJaC9D8RixviC57KOkhweOvPHB2WkALRwJnDycHaVSLnLHDRAf3odS4CtAaAjfY7fU4PuLy1yYXyRiKfaPDwO8CiBrTjuWTvazcKNAZiKOr/79bL1S4qnJLEIIlFJs796h1WwyFIsAHAbQWl5HsywTLRSnUm9h1zwct0vN8fDqNkL8oxNCkIhFubp6E8uQAAMAUtc1v9poacHWDiFpUWgMUjRMOl2fVqnDZLuN63r0hoI4jsO+VIxC0wMoAUhD0/K3torDh8aTZEaGuL25zfzaHh4mTS/Ip99ewRJd3n75ALVajaVrN6E3DfA7gKa63XNLq1t4vgQgPZLi2KEYu4USd6sNqq7gdtnHtm2q1SqP9KdYXc8DfAOgL/187vx47qXTQtfNSNCgx9T5ZXGZ5byi1nDZa7jsOS65EZ3CnsdW2efa2s6vczNT79wvUqVQPHHxsv+d78OTjyX44UqVsmfidbq4XgfLEGxUFH8V2lz6Y60shDj10BaOTX/8+mhmZDYc6TMfzyRJDoaxLAOn1WbXrvDnrTxbO8XrQpfHH9rCPfoGxswXTpye1a3Ai+iyD4RQyu+oTntdCe2zrz+ZPsP/zd9wbDf3MdodlQAAAABJRU5ErkJggg=='
    $h['mail-forward/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1gELDiIFP5RkhgAAAjZJREFUOMulk09I02Ecxj9btab7TVG3UKploGXZIRPm6lB06VgE4aEk8eSl6FCEdmmHriKJh+gSFGXmwYOyNQ06to0C6TjMQJoKmaAH/b1/fx3mv0Eh1AMvfHng+3mfh5cX/lM+gOGhgcfWekljDMZotDFYYzCbR+ud2RiLMbrkG5NkE+D9TdZaT2vtaa09KaUnhPCMMZ4QwhseGvD8W1Ey6RQAUkqEELiuixACKSVKKZRSaK2x1uL3+5nOvAfAD6CUorn5BJl0ikAggLUWa+2u2AZrLT6fj2AwSCadou1cO0qpEsB1XY7EYhw+FGJ64i0VFRVlEDbnYDDI5OQEJ1taiESjuK5bAkgpAdi3Oke0pop0ahLHcfA2VgiHw4TCYRzHYWx0hDOtrdTU1mzX3Q8glQLgVLEXGm7Q0D7I2OgbLv+8RSY0gDxQh/EMiY4LZU8olSoBrLUAfFtQVK+OUPRfp7LSYW4BYtyn/naONeHj1/IKVdVV2wmsteUVjIVIWx/6QyfRT9cAiHePs/Syg9pqh7pah6XFRYo/iuUVtrTuAvPPiF99smOuzBC/+Zr889M03Znl2MVLzBYKzBYKACXA8cbG5KP+B8nOg0CoBb4PQiACeg3kMoRbiXePkx9u4p24u3Ph+kbStzvB16H2VxuLX7riicS2tzyfJRJLkM9mWa3vabty78XM7p2yCvP2/MNYA+Sz2a4tL55I8Dn35+U9levHy/XjTT3tOftPX3Wq7+jHvZZ/A4WmTRhDiMgAAAAAAElFTkSuQmCC'
    $h['media-playback-start/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QwGESQhztmtXgAAAiFJREFUOMudk0trEwEUhc88MskkTSYxmWliExNaSTAjukrR1EhSbIoFwWd0J1gQwUK23fkHXPQXSJeCL7pyo4ggLgxCTRWxWGygEUr60KQzTTIzuS7EpmIpsXd17uaDc+85QHd4HGC4XToCwAGgCYB6BbC7l/z42OtgMJgG4OsVwPwRiiwfGT6V+sYwTMeyzC/lD59utlqtz7VaTe/JQjQWk7w+qfjs6RzvkTz+anVlsr9fGekw9GYgNFCv1Wq0LyCpqpIoOorXCzfYSGSAnTg/wfW53eGN9fXbolNMOkXXu2TyWGN5ubI3YDiVkjiOKV69co0FAa4+N9SkyqVPpwWXU0z8qP+cNC1rdWhwqLK0tNT8B5DLZqW22S5euniZ3dLrMIw2DKMNu8OOeCLB5fPjDiK6QDBTiXj8feZMplEqlcyd3wdkBQ2tDgDQdA0gAgGw8TZ4PT7opIPIYvyH/IbXE5B4jnUDaO4AFEVG9ftvf7q+BZvNjsPBMCzTxOzsA2vx6+JmLBa9owRCbwFauzs1ZfyVPlmWySYIAAjR8CB4nsfjJ4+shY8LRjxx9F5mJPuw0+msFgqFFvaKrywrEAQbdYjw8tULKpfnLbfH8zx7dnRaEOyVXC6r7fXGLkAJQBTtNDNz39J0bWU0O3orIIfmj6vqxn5B6t4gIGN7u7V5biw1fUI9OQcwm4qiUM9RJqIwAAPAGsMw1n/XkojYg9T5FzBGwR9B4E5iAAAAAElFTkSuQmCC'
    $h['network-server/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QAYABgAGBlFGZKAAAACXBIWXMAAAsSAAALEgHS3X78AAAAB3RJTUUH1QUYDSkN4UWnOQAAAD50RVh0Q29tbWVudABDcmVhdGVkIHdpdGggVGhlIEdJTVAKCihjKSAyMDAzIEpha3ViICdqaW1tYWMnIFN0ZWluZXInM+9YAAABxUlEQVQ4y42SvYoiURCFv+s22gYGYqygkQgD/rEGwuI+wMZGA/cFjIYNfAIfwBcQ9hE2FmQCAzeRNTWR9i8QMdGLTXfXBjvdq6Mye+BCce89p+pUleIaT1rr33yAwWDwGfjFHbIsl0vxfV983xfP88R1XXFdV4wxYoyR8XgsWmsBvl6xtdZyPp+vyPcETqeT7Pf7UATrUkQpxWg0+sgBrVYriq33j6fTiXK5/JA8nU4xxvwT0Fp/Ab6HF8lkEmMMIoKIEAQBIoLv+38JlkUQBKHtn1a32wWg1+sBcDwemc/nAIhIlCmMQyGATqczs0JiiEajEX0KK1BKISIYY4jH4yilAOj3+0/WYDB4BV611mJZFsPhkNVqRT6fp1Qqsd1u8X0/qkBEyGaz4T58i71vkuM4FItFZrMZSini8TiFQiE6lxZupiAiFAoFJpMJ7XYb27ZxXZfFYhFVYNs2h8Ph8Rjr9TrVajXqfC6Xu9vMN3y6seB5HkEQRN4dx8HzPBzHAYhG+IZE7NHC7HY7ADabDYlEgvV6TSwWizY23LsrC4fDgUwmA0ClUiGVStFsNkmlUtRqNdLp9E2iS4Hnl5eXH/w/ngH+AHxQEf76cwWTAAAAAElFTkSuQmCC'
    $h['network-workgroup/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsSAAALEgHS3X78AAAAB3RJTUUH1QUZDCwJIiGaNwAAAZJJREFUOMuNkr9rIlEUhT/hIWy/acYqa2UVlsCApDNYuEw92OSx5bajaJFgikkR/wFZuw0zE5BU2yyotdWkSLu76AYxmIGptXgwTor8IOpMNrd8h3Pe/e69GQApZQuwSa9Tx3HOkgQhpWwVi0XbNM1U92AwsAGSQgRgm6ZJGIa4rrtlLhQKlEol+v2+DSQGkM1mcV2X4+OTF+Hy0mM0GjGbzRgOhzyhxq+8R47jeAIgiiIAWld/AMj+/knp8IC3sHzfd4FdAbBardbE+f0tum4RBEEqlmEYeJ5nC4A4jhN/eY11fX0DwP7+Hu32OYZhrM+gWq3S6/W2Qp6xzszPQEzr6i8fNob4Tyn1SdM0arUaAJZlbQUtFovELgVwYVnWW0cEQPvXXWqA3el0iKKI6XSKpmnU63WAVKxyubx+B/P5nCAIWC6XhGGIUgrf99F1nUajkbZGADI7Ox9/VCpfvm7oXeAb/69uJulVShlvYgFMJpOXo8vn8zSbzUeEpNrEAlBKkcvlEEIwHo8fEVI6+P5ehAekVrI72/mtlQAAAABJRU5ErkJggg=='
    $h['package-x-generic/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QYQEhgJtRvS4AAAAalJREFUOMutkjFoVEEQhr/Z2913d8k9YgxBrhARBJEgSSOKTcTGUgkoh41YKJYRCzuvSCkepBGUFLEJaBUsBEUPtRT0mohibIyYIipRouFd3tuxeDkVI3hRp5nZgf+b2ZmBfzQBaNTMMPBsk9qR8ZnQkkbNNIHRs1cX9P38YxVbNqAAGCO5F0g+L2JKAxlpIi+e3jNzD6cB6hbg9OVWliy/MbOTp8Q7B8DaWhsfRQiCcw5TcPi4Wjh28Q5Lb5+z+8AYr1v3Ry2wQ4yYkKViCp405P1FvQMAVPqrIAaA6q59tFfeEShQ2bINDdmwBfqSlQ+8fHKbkxemQLMNn1UFUAht0o+vSFY/4YoxABYoPro5IYePnoP0C2SroAHVDEKKash9WAdrYM/e/TyYvQ5o0QJ+cPuQYozgK0Dlx3pQJK+9/qYzX4ZGDrIw14ykUTOXgPpfnkG9cwd65MR5luebXaninYe4e+sK4zNBbCfpozI98dauAM5H3+OfACWI+7sCmKi4EeBKPdguAan7XQdxleB7/yDN9xGC/AKw5WvTE8fPbGb8XxO9wf+wb+DSh8wTKaW0AAAAAElFTkSuQmCC'
    $h['preferences-desktop/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABHNCSVQICAgIfAhkiAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAFKSURBVDiNlZO9SgNBFIW/e/cnIWBwsctzCNbWKdIHwoKk0EobUTG2QkoRTDNGkhdIF9jnSS2xSqVzLWSTjEmUHFiYvXfuN2cOjAyHw2szezCzhD0kIl+qOojNrNfpdA5EZJ95AEaj0VVsZmmSJMxmM0SEErS+XpeZAdBoNAAkLhtFUWw9pdlscnZ+EdReBy/Ldbze6Ha7wUbnHKpKWqkG9XVnAQBgPn8HIMuOAH4A1RCgqrsBv7XNwZ+A8uRSk8mE05PjoDadTsnzfBPgnNtwUKvVaLfby3/vPePxeOWgDKTVanF51wuGn/uPFEWBmefjY46IUK8fBnuWDkTkz7R3KQAklUrQLMMS0WU23vvdgCgOM1VVFovFRjZJsno2AaB/f4OqBl+e54gIZoaZ4b0PXMTAJ0CWZf/ed5viKIqenHO3QLTnrE/T9O0bZJJd7CAqdBYAAAAASUVORK5CYII='
    $h['preferences-system/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QkaDBM5i2PCSAAAAfBJREFUOMulkktoE2EUhb+Z+EyKTRQKgkqwzMaFtt1FrC40FGJm60JwIVSkqLUtElICFQNDQqBrQXRlQIriwomN0GJXgtI2iUkXFYJVadOXhiBERDozbmaGMR3rwrP7ueece++5P/wnBOcjnVGigArI8Vgi9xdNNJ1RbI7YUlT7r/YDqKaZq/j6tQHNbLQd6YxiNBp1I51RDPdaw6pFAcR0RolaZKur19vmZhwFePDwPvFYQgZyACKgDt4cMp4+mzAA9fatETbX15A6Jer1r/das4ndGRUsMYBgFW8MDBqatiXoum7oukZhfk4ovC8CyDsFK7R0sBHpu0i5UmG59gUgGY8l7v7zjE68yr80SpUS3Sd7KJYLmBNMArqrQTCSOgzUrPeVkE7XCYmjR47RbDZ5N/cWtzU8TvH4cJi+UCcdAS/ZmU2Ot39LLn1eOtd9qoeAP8BKbfnyhfD5+emp11XAABCDkVQXUHs0JjNbXmS2vEjHQR8A5t5yLv8CSZI4e7rX+mR2HiJQHB8OM/WmxJamI+7zs1Fv2iOaI8vZJ4850O7nTKgXYMxpAMDuXR72+A7x88cvsvkFgHCrSS6vUv1Y/SNsEWBl4zv7fQHa9np4PvMBIPxpcnTaSTRNkmvrqwtA0r5CMJK6BEw4uNvEO+E3N+LV9uq8VLwAAAAASUVORK5CYII='
    $h['preferences-system-session/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QkOCwMbzvVHsAAAAj9JREFUOMudkj1ME2EYx39373u9K7TSwB12wJRi6oLGQRl08AOoGEdnEwcGow4mxqB8GGLwK05u7uqCMqEJ0QVd+ZwMXwGibRMTh3LpJXfljqtDSRPS6sCbPNP7f3/v78nzKKmrT18rqrjHIY9UVHHv+5sbrKz8ACCdTpPP5/F9n0wmQ1dX138BSue1F5XsWQvP8w9nAFBSk2wWi+gibBgKQoVQEf8GCKnSHNVw3KBhKBKREIaoqlp3pwJIIXDcgP4zxxoCdncDhFCRUtQXgBBVvYnB80wM1gPO3ZlEk6KWq2tByqpaLveLhcV5Zr/NHgj1RAC/WkEIQctJiko7bmjsA4RKQi+ztLwIisLL56/QNK32o+M4BEGAbduUSiVyuZ9Mz3zFbs+i3L57qwLQ3d1Na2sbV7IDJFoSAJRKJQqFAqtrqxSLO9j2Dju2TbavH8cp8WX5d9Xg8eg4qtAwdA0pJa7rAmAYBh0dHZimia7rjIw9wog2MTc/R+/lXhJyHXVmu5OJZ0+Ix5rwfR/XdfE8D8/zcByHSqVCvpBjbHyMpuYYR2JxNKkB8Ce3Vh2jdfo6D4buo2ka5XIZ13VxXRdd19na3uTd+7e0WxbJo0nMNgvDMA7uQWiYkBpgePQhzbE4pmliWRYLi/N8+DiJ7++SOX4Cq80iHo8fAEgAVQiCaJJIqo+hkWGkskdYUUinO7l44RKfPk8TjUYbbuL+GBWkFITxFPLUzZra1NIGU+tFeiKwsDRPuLdXe7i5tQHAX7D0xgcGHBEoAAAAAElFTkSuQmCC'
    $h['system-installer/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QYcDRIvwFXkYgAAAiZJREFUOMuNk9FLU2EYxn/f8ZyjdObcBm0gXdWFUlBB2k1LxSAMM5S5pH8ggvoHchB1KREh4q4iIgqyNfCiQLoSdjEm4pXQhUwhYRMvcm4HOUfPd74udNNgmA+8Nw/f8/ve9/34BEdKTiRuAMucQZm5bCdQBtBPhl++eOVJKfUzMEp1iF4Pz0zPqnw+r0kp/f+l37x+q9UhOrD8/t0HXNcV8XhcANi2TSwWOxUyMz0LUNLqRq1Ww7ZtbNsmnU6zv79/agkhaOzAcRyUUiilAEgkEpxVjYVJKQFQSpHNZkmlUv8c3Nz8zcrKCusb6+zs/AEgEo4cA3zfbwBGR0f5Hgo1wuv9fWjdXdy73c+Dx09oj0YBqFQqx4B6+0op5ufnuXbk/xoZpq+nl8HJFGtra2xsbeGXShiGgWVZaCc7qNfw0FDj5r7em/Q8fUYul6NcLmPbNp7n4XkeUsrmI/xYWOBiLIrW3cXg80lWV1cxDINqdZdqbRchwDAMzvvR5oC7AwPklwqM3B9he3sbTdPQNEEg0I6u6wQCAVpbW7Esqzng5+Ii/oVOLt2Ks1OrYZomB94BAaudYrFIYSkPwMPkRPMd3InHcYNBzgWDmKZJW1sbQkA4HKZQyHP542ceXblK5tvXww6klIROPJvjOAhdRwiBaZr4vo+u61iWRUuLxvWpKXzHOfQzc9meZt84Eo6wt7fXAHR0hHBdl7GxcT5lviClZDyR9P8CyIEYtXCgBmkAAAAASUVORK5CYII='
    $h['system-software-update/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QMCAAYJTAiKRQAAADV0RVh0Q29tbWVudAAoYykgMjAwNCBKYWt1YiBTdGVpbmVyCgpDcmVhdGVkIHdpdGggVGhlIEdJTVCQ2YtvAAADEElEQVQ4y3WT3WtbdRjHP79zTpO2SZtmTdImadouW2eJsEW0wxcUsaCTuoIXGyodQxiI05uBF/4BUhAFL0VB7EUZiMwLLQiDwaQ4cGVoOmunS7s1WZeXY15OXk6Sc3LO8cJV3KCf2+fhw8PzPF9x/MSHrwE/sA+HkomG43BdkqXli4sLXz9aFwCPSmaefIwL787T73ZTabRIZ1VubGS5nSmuCSHOXVxcWH9IcPrCVzO2Zf7iskzx1uvPEo0FUe9nULwh6PODrhIdGeb6xi4/rm6UEOKlPYkCINO9qlimOH92ln63xXBoDF8gjN42yWe3UWwDyWoxOxPHsp3hy9c2vwCeAZDnz332TXb7XvKdsy+TOBSkZsp4fX5kScJxwNQ1Ar5eouFRBr199Pb2kMlXx8aTr2Zurn73myLLYm5qaozE4QCFTj+hSATHAQdASAjbIFe2uZH+HX+fw7HpSRKHI+zcL59ahjWlUq57nnrhKKlMg/hUFNt5sBigUS1zPPk4Qggcx2E3V6DdahEO+hjM330aOCDp9SbTR2JI3hDVRhu1bqB3LOq6gdFQEeJfnRCCkeAw67e2cPco9NbKPiCiROLjjtZoiXDfPbyKm2IzwN89LrqWTbvcJWmadDoGA14Puq4zGQ1SbBk4klQHjijeAU+xZVgjUxOjxGNhdrK7rKZrGLhoGR4+vZTCLSzOzx+lXq/z6x9bMDBBcCtVBGYlRZYu7ZabGLYCwEQsytwTQXLFMiWtidYR7FRsVFVF0zR6/VH+vHWX4HZKB65KS4tn3ssVtca1mxm2d1Xa7TZrqU3KDRO10qRU1SnVWmiaRkHrUGk6iCsrtz2V4jFgTQY4mHhxM1dtvWGjoCgS3/6cpdS0qOsd6noHSdhMhrykCx3WL/9US37/eVrumu8vwMrexZh7++M3x+OxpUHfkGs6PspoYBC3uwe9bZJTq/x1J09n9cpOcuXLHVe7+ckCrPyXhT2GDhx0vXLmgyXZ3X8CWRkCIRzH7jpdc/u55Y8K/vyd5//XfvKhCfZj+cFT7sPJfwALI13UMqLIFgAAAABJRU5ErkJggg=='
    $h['text-x-generic/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QQWFA84umAmQgAAANpJREFUOMutkj1uhDAQhb8HSLtbISGfgZ+zbJkix0HmFhwhUdocBnMBGvqtTIqIFSReWKK8aix73nwzHrVt+zEMwwvH9FrX9TsA1trpqKy10+yUzME4jnjvAZB0LzXHkojjmDRNVyh3A+89zrlVwlKSqKrqVy/J8lAUxSZBSMny4ZLgp54iyPM8UPHGNJ2IomibAKDv+9VlWZbABbgB5/0WQgSSkC4PF2JF4JzbHN430c4vhAm0TyCJruuClefph4yCBCGT3T3Isoy/KDHGfDZNcz2SZIx547/0BVRRX7n8uT/sAAAAAElFTkSuQmCC'
    $h['user-trash-full/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QATgBQAE16UU7KAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QQWDyoD8+tTEAAAAp9JREFUOMuVkk1oXGUUhp/v3rkzox2TMPkxJqElTCc07UJdJRhbV1KqSa3tEITBUJRQcGPNphQFFxH8IRpdCa0ILtIuktQKKkFIBEGG7FJokv4kcWIVIwk6TnpzZ+79vu90Y+JPQeILZ3feh5f3HPh/evPP2ZEC6H+x/aS1zuR/OYPNFgYGTnGos4uhoTeoaVg5NzH2w3tuLp/pP3jwyfGhsx/z3cwtdLWBmNtGc9Oj+OUUYZAm5rQSbFneGv6Ih2rqmbs2x9pPPP1YF9+Ty2fkdnFRzrwyKAsL8xIEgfj+XTl+ok+ee/64bGysy5GnDovv+1IqlWR2dla++HJSnnn2mOTyGYltRyyurLK6+iNra79ixdLzRA/TM9OMjLzPO2+/y9TUFChwHIcPRkf59LOLnH+9F5XLZ+Sl08Nks4+TiCd33Wah8BXjV0ZRuXzmAjB4oDONtWBFsFYwWtBaMNoShpYoMuhIsBa0MRhjEJGLCiCXz8irr52gfHcFAGuFcqmKUilibi2/le6wWQ7Y8jWVqqEhnaVQKDAxtqxi/7ooACJQn25jb+vLAPj+AvM3p/Af3CQIhKb6DFAAwNk2OcrdAbQ09uG4SZaKn7C1tYjjuAjgxR4gmUxQV5fa2f0L4Li4TpxEvI5kYi9tzXkiXWF59RuWit/S3HgIKxZjDF7cux9Qm8rieTUo5SDAL+uTKBT72npRuLQ+0o0VIaxq3L+l3elAKRcRg4iwtn6FdE038dh+UnseprPjBa4vTqB1hBWDNuZ+gBGDiMFaSxj+QfHnr4lCg1IeN25/Tlg1WKOx1mDtPwEJgFs3r0fZ/Uc8KxarQYvBaMGYCh3tRzFG0FbQVcPvpXIEeEA8BoTVij576fLVD+Hqbh/Rq1aiEUDfA2QGRV+p6I0jAAAAAElFTkSuQmCC'
    $h['utilities-system-monitor/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QoTETo0n8IkZwAAAfBJREFUOMulkz1oFEEYhp/dmZ3dvcIUIhLRS2EMQtBIAgEhYGFzYBEkarQRUliJwUYRDy6FpLCyMYKVVoaTSIhYnEIqG0FEPUm0CYIH8c40CoJ3O38WMTEhJ0p84WW6Z57h+yYolYoPgHNsI977aUqlom+1mr7Zavq/xTnnM52tt1QqerlGm7g7T7lS/aebRwuHuXCiBwAJEEWKcqWK6gAlY4gUZ44uQxAy+6YLnAc8GIs2hnKlyvjpPgDCjWQVp0RpytmhOheHBxFKkiYJaS5FJSkil5AkCQDWmN8GaxEqRiQx/T17CHMF+rsbqOgTjxcOILwDI8lCDYCxdqtBlChGBmvs29XBy6UGXflTiEiSJDFRohBxhIrVnw1ODtQIA4nIFeDbLEEwgpCCq8efs1DfjbMO6yxTbwOMbQO4PHqdgICPtRneL38lvxcO5XdypNMw2DeO9wCeqfu32gNuz9xEKIGUEUIKPjfm6N0/ysPXNcz3O1hjscb+eoLdCnjyrpsoVahYEcUKIT9wsPMZvlkjDAKeLvXS/JEBi+0NYHXeFkfoHc45Lj3qwPkdaG3QVmNxqwYbAVpnjA0PcG/u1Sbc4jzAi7abuPJlZbPBlfNDXBs7htYZWStDG43Wa+eGGk2jUV+HSWB6cvLG9n/j/+YncEMAU9mo9IEAAAAASUVORK5CYII='
    $h['utilities-terminal/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QoSFSUbRvzYGQAAAilJREFUOMt9k89LVFEUxz93fDMqZEGG0cLAEgpXrly1qEXLNu2C0mqRuggXQWCtgja1DkqwRWKC/gG1LSUIwqI0UCOdsRgrHX2Ome/dX6fFG2dGLQ8c7r3ccz/3ew7nqKHngweNsf3W2u44jhuMMVTcYmz1OXFn3XoUx4+11g8CpdT9o03Hek62tKYztXWAgPBP896xXiySX8o3jk+8vp1bzKYD4PqJltb0la5Opj9Ns5+JJOTTbafo7enN5BazPYGI1CmV4svcHKMvH+HFISJ4cXjvEUnceUHE4b2j80I/qZRCRA4FFXnC1MdZwOG9lEDJ422QF8F5C4B1yVoF8DQ2NSTB3uOxeO/wJUBstgjXlwk3CwA453YCRISpDzP09d7l2cgTlgt5BME5SyH8SRRtJoFKJR/uAXihviHDqzcvuNHVR2FtmcGRh6wVfkGNpf5AbQlAKYVdAC+e2el5Vn/8oaP9HJmglveTnxHvy49Qle2eFBAgcNzsvsXw2ABvJycI0gqoKSlXOxS43UUE+Dr7jUtXL4IIKHg3PlO+0zrmzPn28tk5v6sGgPMuqZFKAdBxtq1KukKlUvsoECiubv2/Davy31EDpZQGqW8+3szCwkK5XfezxiOHieIIpdTvANRwNjd/bWxsNNjYKBKGIWG4RhRFGGuw1mK3J9FarDVoo1lZKWjgaSDi7+SXvpPNzV82xmS01pVRNqYM2R5lrTVGm9hYOyQi9/4C16KCF5hN9R0AAAAASUVORK5CYII='
    $h['video-display/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAITSURBVDiNpZPLahRBFIa/U1VzbUgyIAZiEiMmC7feNrpwYwYd8Bl8BDeCuFFQBPExfINsXAgJESLi3mC8gSYQg2FInOnq6Z7uOi46ERMDQTybKqrq/893zqGk3W7zP+E6nc4dEXmoqrV/EYqIV9W7TlUft29cj5qNJnmux2d0grWGbrdbX1p89cSpam10dIT5m89J6QOgeoTR3lFNIl6+uM3I6ChAw+3fp6HPhatjiMgeIoCUqwBa7t8sb7P67j1TU5MlUZqmgKDiiNNQChRE5IBJNszZ7v4EHGdnZzESSgPvPSEUGGMY5FJmK5sElMLNHzvEPgWgYVp8WFtjenqSJElwSZJQFAGMI8nLbIogQJyk7PQSVB2V+l61iWV65jQVZ/De4+I4RoNiTIVBcPsAJOmQbGhwtejg+Kzl88dPzM3N0u/3SwJFEWtJgwMFRVFrqdgjhmGHTJyawBjKErz3ABjjsNXob8WhGJo+RVGgCHEc40Iou9lqOLLNwbEGUdUhRjEiJYFzrrf+baP17NH5Y8W/KdKc9fUNgB3pdDq3arXaAxGNQAwwU6k4V6lWxRoDQBECWZZpPsyHwFfQoMqu98l9l+f5Qp7nCwCqGrVOjL2db7fPXbp4mfGT46gqW1vfWXm9okvLS6tJb3AlyzK/TyOHv7MxZqTerD9tRs1r1pozgBah+DLwg8Xebv+eiMR/vv8Fd4/yRrmTDR4AAAAASUVORK5CYII='
    $h['view-refresh/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABHNCSVQICAgIfAhkiAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAMiSURBVDiNbVJNbFRlFD33e++V+a0zbQdbqLYKhhKmoaIzjX/RmEY3xGBYqLxEjJCB8LNhBxsMTQwRdGGi4AOjMUwlmDQBN/wEIZLUwqtx0dCS1NLGAUY7tB3ozLTz3vu+66LzkllwkpvcxT0nJ+dcYmb4SGWyzzTo2hEQ3vSkatWEmCfCuOPKEwAu2Jbp1t0eBHCCfIF0JrtF08RAT9cqfV1ns9HWFAGYUShWMDJ2v3xn+qEnFe+2LfNselc2w4zvAMSImZHKZNcbuhjZ2tcdiseC0InQHA0gHNARDRkIGgIzxUUczw5XCsWKHQ019D4uVw1mNBEz49U9Z0/1rGv7NBgwxK3RHKquB0PX5JrVscW+9PPh3vWtpAmCEIRfrk2ot15sFwe+vuo4rmzRAYCZP7wzXRCup1gxLzLjM8eVZ8anZ5MT9+aPXu9o7tq3dVMoEQvh43e7RC0GAqAEAEipwlXH85IvPPuDlOoRgEHbMvO2ZV7549uPXhqdLOzdfewS7j8sYXqmDKkYAAMACyyvqumpSH9jJPBVZ/vKbgBTdWnruiZ2bnsn6XY+HUWicQU0Qb4D1mt38V8/37yAJ+O0J9VrF4cnq1ftqSXfvOOqAAD2W6gCMGoErpvfAOwE4D5BWLct854v4J0/+r4GEJgZF+1/1Knzf+WkVD22ZRbrWYezY6tK5aWO30fGbwCI6QBABBAR7v5XhiEYJwf/JABf1JNTmWyYiO72blx7Jj8zlwKgAagKABBEBAAdiRBWt4Tx5f63qa0lcuyVPT/fSmWy6ZrG9hWGrufyswfyheLrmkaubZmuWHZAeFxxcWFoij2P0b4yisM73gh90Jd8ubU5ci29a8A1dPGNVDI+92gBTY1B0oQYBAD/kaj/x6Glidzc5KXhyc7Mlk3hRCyI7rUJeq49HiqWXfw7W4LjeBQJGjh3ebTiSXUEAJYfSTFN5OZO3zy5LfmgsPBJ//c35o8P3CwN384jP1tG1ZUQRCjMl+S5y6OLUqmMbZljAOC38BOA7bZlci0wA8B7DYa2VzFvkFLFDV2bIcJQ1ZGHbMv82w/3fy5VdmoTZczGAAAAAElFTkSuQmCC'
    $h['x-office-document/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1QsODQcBKbZUHAAAARVJREFUOMutkbFKxEAQhr9JcignGAhbCyImHHjY2VlaCYJY+DCCIWl8hgNfQLHU9xAElXSnEdNExOYEz10LuSO5xHgR/2p2mPnnmx0ZDAYXWZYd0E6HYRieAxBFkWmrKIrMxMmZBHmeo7UGQESmoyaxiGDbNq7rllCmBlprkiQpNRQlIvR6vcouTvERBEEjQZ2cYmGRYFZzEfi+XzPxHWMWsCyrmQDg5DJtvN3x/mrzCgBba5/sbHa5eXwhSdW08P559DsBwPB2yOmdICKM364BsBeXYak/n0H68MQ3jGD0mPHHCGNe6W70az+4skJnfbtU0Jm5RCPB0d4KIlK5RDH3o4HnefxFjlLqKo7j3TZNSqkz/ktfVat0fzhGfscAAAAASUVORK5CYII='
    $h['x-office-presentation/16'] = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1gELCzgrVaRReQAAAcRJREFUOMudkk9IFGEYxn/fzLTtEia07WGnUsiKXfsHSxkbgrelg50iRDaFILyJskJkXW3JbObgbbeku+apCIOILum5Dg1Iwkxh46HWUzM4fux0aI2NnGL9Lt/7vXzvw4/nfcRgcWBSSllmD0fTtLvi+sC18HFlDsexWxp2XZe5p08QxaHBShAEI3shiMViVQHw4OH9cPjGTTzPQ1UUBBD4PqGU7G9rAyFQVBVFURBCoOs60zNl7ty+J7QdtXQ6jeM4fJmf5/DKCic7OkBKbNvG7enhWLFIHfj8dR1d139TKM1I3yyLi65LprOTuufhb25ySNvHqXfLvC//8rmr68SfRjY/apZFXVXxNzbYQvL6SoGF9Qyh3CL7tsJ5YG3tUzTB8UKBl4uLuL5P7dJRDuZtjmg12j+8Idt3GoBMJhtNcCCZJD07y7OpKWoLr/ixvM13+wK5XI6+W5MEnsfqqkUqldpdIB6P093bS/fS0q5rSyQStCeT0QSW9fHfixdw9sy5aIF8/nLrcW7c1emZcqtprP73x9j46IhhPNoeGx9tPeqmafSbphE26tA0jf4IW/4eBJ4DlEoToqkfNsqrpdLEi53+T49VmPwrl5RfAAAAAElFTkSuQmCC'
    $h['applications-accessories/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1gcMCjIgK8zHVQAABUVJREFUOMt9k39sldUZxz/nvO9777m9vYXC7S1wb0uBgVVggEhboPyoouBmpnMzLksc/oELanRkCaV6jZE/TJwukW0xGjRYjTH8kJahRowro6yLQgyMtQroZDAqN7TW9vb+fO993/fsDy61sM5v8uT88Zx88uRzniMo5cU//P5jz/OaisXiqrbWeA//J889/+wW4EWlAl9vefy3sev7Pe3c1vwgXfLqZSll47JljYSnhj/ie6KUeuFHd96FlDL63PPPdl4HrQbeBpAAwWDwkTtu3yDqamdhSEO9+tor2yeC/umlHbujM6Jm5eQprF61lmnV0xaOg0ppmJ1AZAzsOE40PLUKgFWr1wLEJ1Aw07bt+5saV+C6LkopMtlMzdW+kPKZSZHFSxAmY2Dbtr84+G6n5/P5sEyL6urpxltvv3l4PDgUCh1Y3rQCx3GRUnKku4tUKrWtNO1aw6rYOrfpSSUQ34GBewa/GRT5fA6tNT9cuIh0OtUybtpm13UXx6K1aK25PHAZ2y6MtLXGd/S0E5HS6Ji/5hllWJPGBpEAba3xC8CuAwc7dDAYRGvNkkVL2btv91mA8vLy929tWYfjOJimSffRw+Ry2cUlrx11izaG/GUVfPLOetD6molpa41vyufzydNnPtNCCMLhKlKp0Xmv7dq5Y/KkygrlD6C15uQ/TuD3+/e0tcYvCCmfrqiaf3Nk9l2msLtouHs3WnAtuJTNnxz7WJSVXYEsb2omFAr9pqZ2JlprpBT0f/2fwmOPbvlFTzurDTPYOrdha8DLduEWhynp/V9wW2t8j+d53X/rOeoZhoFlWfj9CtdxEELw4UeHSKVSt/W0UyWl7KxfuTWAe47Rb05QsHMc6/g5+noV47Lxq3P/0giN1pr6eTeSyaQ5d/4cpmF83hyJ/10axv7YjfeGAuVh7GQ3/+47hfY8bvlJO0KIicFtrfELnue98JfO/SiluPJ4IYbPnuGhTZvnCyGfClbOWRqZdadlJw/R/+XnBTuXxXU9tFucWMXV1D+1vWCfP0/fqZPU19eLXCrF4BdneXeO+bo01BOzb36krJDqZmTgK4YHL2cAioUCJz54eGwrxnS/BXWTlNouhbjPdhy1YMF8MRQIcPHYcWoaG5iay9HX14cKKsIb5hD5lebS0Gd5z3XvAQ7NXbIMVfkzev8ap3mje+X/HfD5NluG8fTMysrpyrKwpISRJBf/2asBcfHYcT2jtlYsjdVQ9DzyRwc5fWRYywbx6fqDfNjTDq7joPG+U9ERi65ztd52Q1XV9JFcbqgvkRgeymYZSKcpuO7vzPvu3WkscI8OpNMMZbOcTg+QNPLM9VWJ9AfUdMSi666q6Dv85LityGY3rairqxvKZBhIp/cWXPelgGVxaXQU4GRkw743QivN5ZdGRwlYFpV3l5O8IekNZTKsqJs1U5rpbQBoj/qVbeO2olj8gTJNMoWC43jePmVZvw76fBhS9te10yWE+PNND/3SF5gWJOjzMfJeirIGmc84Nso0kWXFFsvvz3uui+fkx1SY0nGjo/k8FUoRMM3DsSlT6E0kErZbfEVIuXdKtLFCBSNU/NjPmYODLApF6X/52zJLmYzm80hbGOEZNYbjOHx5/I+gS47LTXNXfzJJuWWZAb+f3kQC4L3qV13Hp8LLp8bW+LT2MfvxB5i8Zh69iQQBv59yw6I/mST204WoyS0EKluoWfgAlFQIgPcDgW2e1uu01nhad4R3Fk4B3SBMxLWrnjsiKJ4UCAS+mzT+9d61n0C7ND+IKfj+CMBXKn+pVOmUQBGwJyjnv8fAM/XFLIKtAAAAAElFTkSuQmCC'
    $h['applications-development/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QsSDycGOx3ZVAAABLlJREFUOMuVlVuIndUVx39rf9+5zZmZM5mZ5IzjZLwRTbU0GEST1luND2LjhRRBRaFPpQ8iXhB8U9s+lCKKFEoLfZjKaBUfImiqoiJlziTeEkvVGqKhNF4m48mcMznX7/v2ZfkwpyHazIMLFmz2Zv/3f6/9/68trBO1Z89+jBB2ibZLIkyLicvB21SltEo0dBbqD15555fX8H2jNl892m/9N7RXPtK0+6nabEmz/rKm/RPaXPqHLs4PL9fmMOvtP+PC/vn8oxtnrz3fRLHkzCHEvYP2X0fTfWTtfSSrrzJ14S83mbhYr81RPROGfIvlHHFcGDlaHL5wdvOPHmBs+npCcgARQQRULRp6NI4fpTyxC5v0+PebN2Hi3N6dd/b2rMs4igsL3iazP/jpX6hULwMCSAnIoRoBgmLQ0EPtIqVyxvZb3qUydcOti09HPzsj8OJfzdWqcvn2WxZAO7j0U4JrgJQJqvhg8c4SvEVDwJgI1S5RLmLynBvFmMLztTni/wM2Uf5vF+z8g1FdxWXHUHUEt4KqEnxG8CnBJ3jXJ87nCT5BZBjbPUh5bANn//DhshjzxLeAa0+P/mZsZnd1ZHIrtn+Y4Ht418FlX+FsA+86BNfF+y42a5Er5PGujw8JSecgnRPPMLJpK8YUbq/Nj+0+jXE2Ud6wLbLJZ3jXxttVvG3gbQOXfol3TZxdxduTBNsmhC7e90m7H2LTr3DZCUQ6jE3fOEEIPwbWaiJi7hifvYlO/U+YqIQxRcTkEIkGFwuoOlRT1PVRTQm+hXef4Owy6jOS9tuMn3ubWfni77tOAQOjJhK8XSH4IsYUCL4DOLxrgoAoqHpQi3NNNLjBgR5VT/vEy4zP7ACRbQBxbY4hCKIhod/5GEEJbhUlMD5zDz6r430LdS2CP4n3bbxLWV5usnEydwpY1VMY2QIauHQrcXzlL8gW53Mhzk9FSecIIgISIWLorR6gu7rwHR8poGSZw1lBNaAaEInQkOG9c8CYAYoh+F63+TYTm+8lBDeQVQ+bNXC2jbOt07KNsx00rEkv+BQwDFV+ggZIM5c0WwwZYCRf2VFPWscZGr2MDWfdhZjC2pOF3rpNSuR/bq0wuvFm4vwU3gbqDb5YqhNiIDr43v69lfHZB63rkS9UGarsxNuVtcdaJ4qlCUYnd5ArnovimJi5n9bX/+K1RV5ILV6ATcD0+y9dcWjL5b+W5tJToA4xRcQU16qqKRosaCDOV4kLVQSDoqCO8obrkWiGQy9utz9/wF5Vb3IkBjpA89jRDxaGK89ePX3x/fRbNdLOh4jEA01PIqaAmDwi+TV9iyAaGNm4Byjyn3cfYv8/7eP1Jp8DXRm4rwxMvfbn3L6ZC27YsnnbQ5jIkLTfIe0dHoCvpYkK5EoXUSxfgkTDdFc+5vjhP3Lko5cXbr1P7wAaQCKn9YwhYPKZ3/HbmWp+zzmXPlIcqmyV4sh5RHEJE+UAwfuU4FJOLr1Bq75fV47ty/a+kf3qyXleAVpACgT5TtPPD9gP//7B0t3VCbkuH4fpyFAyhnwcEfVT+t2+1MXISr2hbz38ZP854CSQAHatiaOyzq8SATmgOMgCUAI8kA0AksE4G8yHU+4BvgFD44RttKjXpQAAAABJRU5ErkJggg=='
    $h['applications-games/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAOvSURBVDiNhZXNb1RVGMZ/77kfM8QI7ZBMh4WWBITKR1hgQARJJDJGYth3ZYwuCjsSmyZdwcJiZWW6ciPRv6AboyZo2q20pfhBWTCjbQJtM3SgKdPOvfd8uOi0vbcd5SRv3nNv8j7ned7nfIhzjpeN4VtDOeAE8JaIvOacGxvoH/z5/2pkO/DwraEQOA6c9P3gXRE5o3XSXejc2zx48I2gWCyGY+O/RisrK2cG+gen/xP4y6++8IBe3/cvKFFnE6337y0UmocOv5nr2L0n9/uf91laesr6+g7nHNZajDEJYFrkBBBAAj+YjZP4Mz8Igl96eo6cOnbk2K5CYS/5fB6lVGiM4ceffuDM2+/Q/fr+LBsRgKAVpFU/X35+4Lvvv/3GN8ac/fCDS34cxxhjWF1dRWuNc45nz56xr7SPJEnQWpMGaZdFhD2792CtLflKqboxppgkCcYYRkZG0FrT19fXYiZYa7HWZpilATfmLSUA4iulJhqNxqUwDJmcnOT69esYYxgfH+eTTz9uC/RSYIeoOI7Ha7WaVUoxOjqKMQaAmZmZTOH2ADIqNlS1LEYBd/+ZrTY9z6Ovr4+hoSHK5TITExMIsoOZrddJZmex1qLn5tALC1uAW4uKD0w9fDgTXHjvfUqlEleuXKGjo4MgCNY3UEp2MjfHys2buLU1VLGInp3Fac0rV68Snj+fboeogf7B5TiJn1pr8TwPEaG3t5cwDFuMt9gk09O4Fy9wzSa6WsVFES6KaN65s8Nc1VplYnW1ged52/YrOLcl0Tt6FNtsYqNoPTca6MVF1IkTWWCHUgBxHI/Vlp4apdTGqUJrjbVu0xRjDF53N97x40SVCmv377M6NYUtlfDL5c2atHkAdx/89UdTRFhbWyOKIpIkAVlna4whSRKiKCJ37Rr+xYvYRoPw3Dk6bt9GwjCzWzbMA7hXqVYC3/dJD2m5lylSildv3CA4eZKwXEby+UxvMz0e6B98Ya2taa3JgMu6sPTYAMlfvozkcm1PIyBqcyby2/Lyc8IwzOBa27ZwB8tt31vAcRyPzS/M6yxjaVv4ElCATfMAJqp/V6N8Pk9nZyddXV2EQUi7VohI+sJBRFBKbf53bss8gKlq5dHKvempXKPRMJXqI12v13fVajV1+HAPhUJhB6s0241cr9dRSuYzT9PwraED1tqPms0mjx8/eVBfqnP69KmvEQ6lsdrM1y8IxCE8WVxY/HzHm5eSpwAfCFuRa0Ue8AANxECUygmQOOfMvyH7YLygEtgEAAAAAElFTkSuQmCC'
    $h['applications-graphics/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAMHSURBVDiNrdNRaFtVHMfx77k5bW6uydJuWdcuppuW1nWMbGpX2uCLE2TomDJ88cW+SZwyhDEtQ5DCBJ2+KGxEUFBxiIi+CUKR4UMjirCtrNM1m20KS5pmSbqENLc3N/f4kshW17RrPfCHcw7n/+HH4RyhlGKzIxrR3QLGNEHu3IT5IYD2P6BeAb9s0cVJIXi5sb8pOBrRtwG/H3g0cMDv0aq2wzebhqMRPQRcOrivt/epJ/e6UyUXwIVNwdGIHgARD+/tCx5+oktOXL+NbVuTsbiZ2jAcjegGcPGRnt7OY2FDm0ze4a/ZhTJw/u5zDwRHI7oEfgx07eo9ss8rrybmuJaTmKW8A3y/YRj40h/oHHw2vN1dzkwzbe5gMZs2wfkoFjfLG4KjEf0D75atLwz3h4yd9k0uzbsoOh7y2XnHUXy88vy64GhEf8Pt8b6+p6/noWF/kt9myszWgqjirWWBcz4WN++s7BFr/bwzp0+8haq+34olDrkmyGbS/Jrfzs6An6tTU1nboScWN0sPBI+NjWmGV7+157H+TtuuqhuJP4V15Tu2+n1MX5tcqixbR2Jx8+L9emWztIbR+pyuuz2Hnn6GUqkklAM31Evkr3xr1Wzr69VQWOOOhXSdHhwY8re0tDAzM8PSUoWOzqDS+g47Vo03m/WuCp89e6YfpfaHw/tJp9NkMhlcUlO53O2C5vY9HoublWbw6lchW04OHhxq1TSNRCJBYTHv5HLZgnKqw2+Pvptoht4XllL6gsHgJ7t373rl8h+XteTsHBVzySmWFvPKqQ6dOvXOzbVQWPEqhBDbOjo6fhoZGRnw+/2Mj4+TTCY5+uLzha4dDw+Mjo7+vR70nsRCCAn8IKUcCIVCtLe34/F4kFLy1RcXPisUCutG70kshDgHHPf5fHR3d9PW1ka5XCaVSrGwsHAc+BlwALteVcCq17JSyv4PLIR4Ffi0sWkYBoZhYFkWxWIxDbwGmE2qApSVUrV/YeAE8F59reqp5oE5YAr4HFgGavWUjaSNefVusDH+AW80QuNoH7zyAAAAAElFTkSuQmCC'
    $h['applications-multimedia/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QQcCRMi2jZSIgAABIlJREFUOMullV1oFFcUx3/zsTOz2TVZm9QkrpAPdY2VSFETYgQlbHQ1iVE0rYV9MAj60ocifWgpLbTSh5ZCzUNR8mTVNkmlWkm2Bm0QKaWKFQkLgkRj0mrGJJvErhuz33P7kN2QtNtC2wNn5szcy2/O/Z975kr8R9u4ueagJElv2lS1qqAgXystLrZbqeT7XV1dJwGkfwH6XNe0Na6C/EpdN0qdDrujafdutb6+Xuno6ODixYusqlid+OXnn/S/BW/cXHNCkljhyMtb73K5VgnLKlldXqYeO3ZM0zQNn8/H5OQkN27cQNd1GhoaMAyDynXrU5GZKS0YDAo1A9qvqspr+cvy17lc+aWeysq8oqIih9/vtwUCAY4fP07JoUMYhkFfXx+madLe3s7Ir7/x6NGweHVLrSWENWdZVk8wGBQLGTfs9E2e/OzTovPnz0vj4+N0d3fT2dlJc3Mze/bsYWRkhEAgwBPzKT0XvrFCoWkhYDSdSl1NpVPfpWPRH4PBYGLxqlUASZaYnZ2VvF4vpmly//59Wltb6Q0EqFr/SqqopDT5wYmPB+Px2Pdz0ehTEvEvg8Gg9U81UQEikdnfI5HIy+FwmKqqKnw+X2pn814FSAohUsALYA3wFgA2/ZPqzTVZxpI6SZL0RfDO7Y9UgFg8vvzs2bOJxsZGbXp6mg0bNqihUEhIkqTY7XZl06ZNtsLCQjE6Oio/fPhQLigoENu2bbPi8TjXrl1TLcti3759aV3XxdvvvrcfmAcD8pEjR7T+/n5UVUWWZdxutzQ4OKhcvnyZ7du3K9evXyccDlNdXY1pmvT39ytNTU0EAgE6OzuJRCLqmTNnUBS5BEABKF7pfudQ20Fd0zTp0qVLRKNR/H4/hw8f5vnz54TDYRwOBx6Ph9raWkzT5MGDB9TX17Njxw6ePXvG1NQUbrebqz8MzJhPHndIABu31PYBLSsKXyKVTiEhIUvz0lkiq57IXAUIEEJk5BWZGJKptPUiGpWDd25LCsCEOdZdvNL94bq1a3EYOvnLnLTubWEqFKKn62skYRGamMCRZ8dht9N24ADm2BPy7Aavt7Ux9vgxeYZB6crS9PhkSJ4wxxY0BsDpdDATm8PpdNLe3o4QAsuyKCsro7y8nJGRkYW5iqKQTqfnVyHms3Y6HEu3W9Y0TcNms1FXV8etW7fw+/3cvXuXiooKPB4PLS0tAAwNDeHz+fB4PAwNDaHrOrFYDFVRFnjyUrCNRCLBwMAAdXV1HD16lFOnTnHv3j0GBgY4ffo0o6OjJJNJ3G43ZWVl3Lx5k2QyiRACQ9dTOTO2GwbpdJpdu3Zx7tw5vF4vADMzMzQ2NgJQXl6+kLXX62Xr1q309vYCoOt6bikMXUcIwZUrV/7SotnKBwIBACoqKmhra1uisWVZucHZQUmSckIXx8PDwwtxFrx43hKwLMvU1NTkBP75eXF22TgajYpc4J6vLnz7Bv/PbEBPrhPEBjgBF7A840Zm99gyvwAVSAIxYA6YAaYy92i2RXMdTUrGjYzri96ri/o7kfF45gPJhb4H/gBvqPOHVexdEAAAAABJRU5ErkJggg=='
    $h['applications-system/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1gEFDR4WKkCVzQAABV1JREFUOMuNlV1sVMcVx38z9979XnvXS/yxxCY2NbgkwcFeJw0hmNCkaZUUNURNpcRNi4ilfqjpU/pWWU2e6FNVqWolK7Qui9JWbSChL8UKFW1qCqwdMAZMgwOYhfWu17te7/e9u/f2IbvGTquq52l0Zs7v/HXOnBnB/2E7X/5pXHcHm9e44pHRodb/FaN+1hEaDvcDREaHJus+3R1sfunRZvLFEnpBZ3yu1PKZ80eBV9bGyHXQ1458Ez1/blOz61xoOHxgfUqTG9EkRkVfBYaGwwPCKPzlQb/ZDZysiwIQq9CDYwNNMvvhG68O2uajcX55amEV+cUd7WwJKJw6e42Hujbwp4vZe3udgk33BYimipy8nl+JjA41rgcfOJz5+q52b1fQLwI+D8IyUaXFzdgKqeU8kZlbCCHQVIXmJi+5lRT+wAYSySxdbU20eO0cnUoaqULl8cjo0OS9Uqi27//59NX0Bp8TsFjOlkmkS0zN3GZ69g4OTcOhaWhSIZMpYgkX6XSRVn8DesXi7TMLZh26TvGnNf5tKOAwz40c2CWS6TxL6RyXZu/QEfTT1XEfAKWyQSKZ5cbtJFIIOoMBTkzOW4u6OhIZHXrrvzZPKS4FN7V4sEwLVZF43Q52D3Tjc0nrgw+nqv+MzJBOLeOwaTzW24lD00hlCgxudguqlVfWskRoOPx3YBdAT0cTLw92olgm2VyJcrlCJpM0x05Hz1Q19/OR0aHlvft++NLXvvp02Ovxa4oiKRR02pq9vHXs6lrum0qwf//h17+0kWd6W3hqexABxOIZCoUyWzoD/Pz3E8WyzR+KjA4tA9y4dvay6ri/9dH+7QPbtm7E7bRj1zS2t7jYEXSyI2hjMloclAAdwSCGoRJPFrg+l2BxMcvCwgqWaZJXGh11aN2ymaUjhUKOxgYnpYLBtX/FWVnRqVZUfI2BezWeujBrxWKLLKXypNJ5qhUTu01FSIHNLBmh4bBvLdjl9T++besD6OUKsdgyHredBo/EMvNWPH7XBFCCfS/0XIrrD1+8WyRyc5k9PS1YVQtNUfA1eHCSU2cTlVCw/8UTd6feLe3c/+PNT4Z6/vhY/4PanWiaYt7A63Fw+L3x/N/idtvFBV0Ab667bs+98Po+++adx7+8rU1IIZBC8EhvO/+YmuHkxKzlddlFX3eQ/c8/iZSC8+duIoUgvrTA2JnozNmx7zz8HyNdeys+2BF07vlKX6cs5HSkEAghuL/dT2tLI1IK8rky1YoJQPR2Gk1TOH95hvc+rmQtq7p38u1vTwLWKrj/tSOnfC5113f3PqAIwyYt01oFSylqa1AVyabOACCI3kohhaCKzvQnUX43nTHMSvmJqV8fjKgA/Qd/ExKWuftbT3QIt+aRhlnB47MjhaRUMD7tcg0uhSC9VKS1rQHTKuN1NWJZdpobHMhqQjX0kgIIBRCxj44vtPU+94W5eG7zns+3i3wpy8j7Vzg/PZ1aXMk5+rqDwqaoqFJis0mm5qLWyNEJffxyNOfSsNmcDjE5PVP9OFn8RdUoXU1cGb+r1OqsxC6cONa45antkfns1mvxAkvp1EcTYz/4Xq7xIf56S+99caALLIFAcuzCHTE7M/GzK8dHDsW9vb5L84vdl+aT4ek/vHEocWX8BlCtN1AB3EBbz76RHz3y6q/OA4PAM8CzoeGwNXc9YUVOf2LNXU9YoeGwBTwLPA3sBvqAzwGtQANgq39NFlBRNGdp9v2fvAOcAByAvZYUAP9Gz7oBrCnTgTxQAEpABTDVGhSgUjWKRaAqVbtuczc5S5mYBGR5ZfHdbxw6ub9ONAqZd4B4XVANWK4lMQDz3/ARVoJwIQs7AAAAAElFTkSuQmCC'
    $h['camera-video/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QQHDg0apCITeAAAA3hJREFUOMvtlE9MJEUUh7/q6ZlpmGEEDrjqAZc1y8yY7IXNxkTXC5c1JhJJJBBdg1wMmYl3d4HEJeoV9WRi3ITV6ME70ZMu4ACyGGANYvBgwuAMCC0IPT39p8pDNzAjJptsPPqSSr1Ud3313qtfPfjfQhMPsymfz8cjuvar57lP1K5H9djtiYkPhgD02g+5/PA7wNiDwAofz/PJZDI8kmqmubkFpRRffzP1BhCAc/nhW8AowOvXB+nq6sI0TXzfJx6P43kemqYhxGlymqZRKHzP/Z9WWVtb40LHBTo7M3WH68Do+K13AVhf/5n+/n6Ojo5Ip9P09vbS1taGrutnor54sZPz5zsQQvDhRxOkUs1nwACYpsmdO5/R19dHMplkcnKS+fl5uru7+e7ut2xvb6NporYe4aRoaWlheeXH43Iq4M26UJRS5HI5RkZGGBoaYmNjA8uyMM09Rm6OUiwWH3ix5XKZL778/OMTsO/7DAwMUCqVmJqaolAo8Nr1V9na2iIS0VlYWOD9r347FZM49gRCgBACgeDtV9rrSzE7O01jIsn4+DjFYhHDMHBdl9XV++zu/oHn+WzuOgA0xHRkWAqpFEoppFRI6dfXeGVlmcHBIQCWlpZIJpMYhoFpmpTLv9Pz0svBRj/Y6HnyBKKkxHVdKraN67rA06fgSqXC/v4+vu//Zy9PB8hms3x6+xMAXrj2ImNjo+zs7HDjxk2klFQqFWJxA+UeBPchBdL3ALBtG7vqgJJoyHpwU1OKTDqLlIpIJEImkyWdVlSrVZRSbG5u8mTHU+AEYNvzqFadsBQempKgJAKJ4wvOPOljPff09GDbNqVSicfOPc7K6jJNLY9i7e+EugxAQBBlDdiI6fXgvT0Tz/OwLItUKhWkaNs0NiaIx+NI55D3hp8Pm42OHo0GAF0nFo2iaRoNDQ34XpCJHo3FmJ69S3t7oL+ZmRkSiQSGYWBZFgCtra38sDiPlBKlFEJoKuwdQgjwPK8u68Lc4jmRfyt3Tdf1KYDDvw557tmrWJZFNBqlUqmQSqVIJpMAxONxAKrVKgCO4+A4DgcHB6z/ssb03L0ssPPn3t6RuHT5SgQwgMTVZ7rKDyuv6bl7aeAgHFVx6fIVAWhANBwGEAv/j9S3nBNfwIm2JOACHlAN/UAbIbwWpNXM6h/gf7PjQ3yAlcUF9TefuI3uY/R9EgAAAABJRU5ErkJggg=='
    $h['computer/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAOkSURBVDiNlZVPaBxVHMc/v/fm7fzZ7jZpI5RmabP9Y1sFsaW1FmovQrcYE2MOHjznohcPCoJ4KCgFES96FRFBkFpbbzp6KVIQtLSC2EQ8qU1q0q6JNTszuzM7z8Ouy65JGvuDH29+M+993vf3m9+bkVqtRr9NT08HURQVuA+z1jbDMIz776n+YHJy8q0kSVa01n/cp69MTEy81s9y+oMsy16aenbCJIlQ/zPZVOnwsMvISMDK8gpffvHVy8C5dcHWWu16LqfHP4BgdfMaxEUufz2D63mADLCcdReYJocfG0EAEQEEkc6jzigg8N03dWZvzFGpjK5BDIBFBEGw4hC18i7QIkgPKiI0ooTby3eBAvv27wfam4PzPEcphzhVHXW2QxSBKG6xWP+LpJkC4Ksic7NzjI3tujfYWktuc9CapK0GSnB3NeHvKAHlYny3IyRxqO6pYoyi0WhsDI7jGGstSjkkue7uBlEzpZ1rjFccWCxK8fPsHAcPHSCKoo3BSRJjLSjt0MxNNwtQxqDMmmyxTovde8bQjiKKooEzMRBEUdxV4uC4RRy3iPE2dtEOWZZ2RSXFI0cffSUMQ1m3FCAcqJRZbeRrJf7Hgh0ljFGICHEcN7YOb3n+7BuvH/z2yvczA+BWq3nnxk+zO16cqQymbHtXa+CLt27zW/OmjeN4wWjvVNH3fj1z5syb0v8RKhQKj3ue9yrYIaAAHPN83wkCX5TqvMw8bxM1IhvFcYrlKtDK8/xOkiTn8jy/PvnMU++bgvllQPH0c1NPOFqf1FqJVoo8tzjGiCk4ONpBicJ24CJipWC8A0prRMjbWXb5nbffvV4MisfbSj7sgcvlsl6u188+PT4eeEGAcQxO141jOmClyG1OlmVkWWrSLNvezlKSZsy169fOTU1N1C345z8+f6UH3rt31xHP85Q4QittkmWtzhEX1R1lIM7SjIWFearVPbiuy52lerGVtt4zRp+GbruFYShaO0/u2/egGdm2g6HSNm7+vsDSYp2lpT5frDM/v8DW0jDbtz2A7wcE/hZKW4bYObpTz8/f/Ghm5oUf+ttN/CAYX15Z1hcvXkBEKJe3krbSTkuI9FqjNFTis9lPAahWd3Pp80soBZ7n4/reYUAA2yvF6Gjl6KmTpyiYe/+VLBbb3UQQHj70CABJkhBH8bF/50mtVuPEiRMFXZCrge8/dE/qJra62vjx/CcXjlcqlVavj8MwVN001hf6P61Wq+UA/wC1FnKOntcwEAAAAABJRU5ErkJggg=='
    $h['dialog-information/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1gEJEy8JPXuuSAAABEFJREFUOMudlV1sFFUUx/937nzsTmfbbveDUqpVW4FQkEohaUARRGrUalIj5QF9IOFBTQwh6oMk+uCTMZLVYNSElY1CYtA0RhQlPqCIIRRDoWXBAHGlQLv92O+dnZ2dmTvXB9cEqrsQ/8nJzcnJ/Z1/zs29l6CGtu/YJQLkRULlpznny+HaYQjSLCEkzpn1LcA/iUUjTq39pAb0YQjS5+s3blrYtaRb0TQViixBL5lIZfL488pFc/T0yRnXqbwQi0ZO3BF4+45djwTDrd9vHtiq2tSD+EQOmhdgnLkV23Fcl/Cl7X6xvUmmw4cOlpOTN56IRSPH64K379i1EIIYf2nn6y2XkxauzmWwqsvvah6RcXCHc7ipQsWMT2StgM+jbVq+UNv7/p6caZS6Y9FI8maWcGsbYefglm1NKZ0jfm0OGx8Is1CTYjZ4xJLmlUs+r1RsD6qVFp+cThfK+oUbeePxgUENRNg537FwK1fqbw6G6djVHNrDsk0pMQkhZUEgJUpIkVJSkESh0KCIKZ8qzU3njHznvR2cUHHzfLB4c8JdZ4nH48Fs/hoEwVsE4BICQxCIQQkxCSFWTq+kNa+kuxxOwbCEkL8xzJmztC4YgpjMFoqdjapsOC7Pz+TKZqtftSVKDMZ5TjfspOWwos8ryw7jRAAJlMpmRaB0qu4oAH4ik57lC5q9lkeipVWdwZZQk0fM6JVLWd0616CIqd6uYM9DyxasNy1GFwU1Oj0zawI4Vd8xsyJjJ3/a+uTQ8+LF63mLCoSFm9WOjpDWBQIQwHU5ypbNJu4OadM994Qf27v3Q9d17I/ng+nNybnRUzP3L+0JU/CVfb3LxaxemQg0KupYIrPHcdwfi6Z9oFGVVuumc1yVPAOnR05ZZ0ZHD+/ft+ej24wCgOu8NvrbyJXMzKSXucQxKmxK84oEBFPNqmwDiIOLbdlU0jpy5Ltplzmv/NfN+xc4Fo3YnDlD3wwPS0Gft3X89z8ShcxcCxWIc20iEYjHL/xMibD24IGDLS5jW2PRiHlH4Co8YZTLyamp6w0UxqNnRn54Wc+d/eLs2WMfqA3iG0U9axaLxWQsGknUeoSEWgXXsV89PHyoTeA00N//rBzwrxQ2bHzOw5i0aH/ss7sYY2+ijsRahQs3lFSrniaXLh+DUbT+diEA07PA5ORVIRbd93U9cE3Hp4++M7LuwQp8SpyvWzeADRuewrJlKxBopujsILidaL1iW5vfUJRQv0ivQ1ZklPQ8fj0xjvPnE2+Njyd++V+jAEC7u+97t6+vFT2rnoGsyJCkFHp7TQ7gbQDvAbAAsDv9QRQAKgB19erFKwYH1x4YGysFg6EmzM6k9TVrQtru3Z/2McbSAMoADAClapO64IZqqABaAISGhrYczWZzl/3+5sVffvnVNgApAHMAslVwBoBz2z+veqgyAG91larBqgC76tacD/xHfwGv5OG6CIeA6AAAAABJRU5ErkJggg=='
    $h['dialog-warning/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1gIQDi0C5tBHpAAAA0dJREFUOMullM9rVFcUxz/nvh/zZvLe/Miok5mJNkMmSRsdpm1SMqFCF6PSxUDr62yEuBGhkI2LQha11AbcCP0Luu6qUAk03RSkIHUxgdChGgvStChoqAZiaxIzOpnrYiahiZ1kag8c3uXedz73ew+HL1prOsnTYHT6r9YaRQfhi4wfg+Vpw7jni/R3UmN2AHXfgB/fHh0NrNRq4cbNmzeAnv3q9lVswFS4r6/R7ziMJpPKtu1uX+SD/epEa72X2viwyINSsWjb8/OoSIQ/EwluVCp/3YL4Va03X0mxBZ8fyGR08PFjzOPHUYUCadfFCwaDAudeSbEvkh4W+aNULFp2tYo3MwO2zeqZMzxJp/nh+vWnt5uqn/4nxW/B96/FYiq4vEygXMZIJjHicexSibgIh1zXNOCTtpLbzGz2M6WezZ08qedTKf1btao9z9OZTEb/vrCgf85mdeXECf0p1E5Dd8dz/CZ81zcwoKylJYLnz6PCYVzXxfM8VFcXwYkJutbWOBKNKgumO2qFL5LfNIz+/OHDht7YwJmYAMB1XVzXRUQInj3L85UVxsbHzUGRj32RI/uC8zCTHRoyjPv3CV64gFgWIoLneYTDYUQEIxDAnZzEfPiQ/njcCMCXe4J9kXcxzfRwMqkkFMIplZqj0wJ7nodSChEh5Ps0Gg3eKRTUoGF86Ivk2o7bFyIPXs/lkoMbG3iXL2OPjW2D19fXsW0bx3EQEUSE2rVrPLlyhduG0fi1Wr13SevMS4p9kfeVZR0YPHgQI5PZAa3X6xSLRcrl8jZUKUXo1CkIh8n19iplWSlf5L0dYF9EcvD1saNHLe7exZ2a2gEwTZOenh4SicT23tZ57OJF6nfuMDIyYufgm93uVg7YdrgvGsVKpbAGBpq3tgCmaTI7O7sDuJWhQoGV7m6y8Ti/OE7UF/noqtbfitaaSyLLI/l8vHdtDb24CHsYU7sIDA2xFInw09zco2mtD5mtRlriOBCLYWSziMh2f2Xr+8+9XWulFKI1jdXVltO2WnFL68nNSuWrLIT4H7EIqwst13vJ3UREAZFWujQvCzRdFAU0gOdADVgH/gYe6V0u19Y2pflep5WBVkoL+mwLrLWu/1v9C3nOQejMt5dkAAAAAElFTkSuQmCC'
    $h['document-new/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/ADpAE8017ENAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QISDiUwykMmCQAAAkFJREFUOMutlc1rE2EQh5+Z3VSa4gdNmzUInjyIeBLEVvAf8NKDJ2/i1bMIYi+i4sc/4cGLeJDcRREENaUXC3qyudSQGCgiMabZZMfDfmZT7Wp9IWR32Pd5Z36/mV1hn2vUWRGgBPiuV7c4LvHF/Yd3bwOrfwNVCagcGVBb7OGosTPUxxcvNK+5Xr3vZp5bvXH9ZmGomQ/+R4L+S3yrYJTZ/vrpiuG8GnVWnrr5Dc1mE8dxMDNEBJGwqOw1GCVpUdYXOKVZbOYS4sxzaOE1Fjy7LPZtXfPgGBBDzAzMMDMsMMwAxqj0ENnBZAF0HlDgADAuA4f3BCNAHFNBFUQcAjlIwCIy2gT/DQQdhoMGYj82gO3fglU1/BdBRNPDRFFxCDjKgGWGdgKGa7j+czY/byEET4CWuxtYVVONEZCsxgIqCDOYHMOnwphTzM6VaGx858zJ1gfg51TGa+uNSbMy2Sc/4iocTOcw5zgyc5pev4Tr1fuuV7cp8LmzS9RqtZympHKoRPdRdaJhVZNjwa5StNvtcJNpKENSPkkVkadED0wt909dYWJJdvleTg4QQSkATjYBGpkVagqi0X0cj5IN47lxzwfevX87lZFIKEUMzWossQl7gZeXzlOtVtMe1shENDJOEBTVbJdoMY273e5EuzHxnpDkgGxlhTROT9GMeRGQeMRJ9C8MTrLR1LiIF1uZTqNJpo8LZpy4Ho82k8aFVVAsY8/z+B8rAQdBcOfBo3u39gP7stW6OvXNy6vwj+zkY/oLI/uTo02YtuAAAAAASUVORK5CYII='
    $h['drive-harddisk/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QQFEgAVPgbiOwAAAf1JREFUOMvtlEFrE0EUx3+zu8l2M9smS9i4W4kSU5fE0li9Vf0EHnoR9QN48BAIuYhSPIvWiwhCIZ/ALyVahEhCWBqyaTdpMl6aEhu0aeNF8A/DPN6b+fF4b97AvyYxMWr16nNgb0Hey48fPu0CGCdQH9h7++b9QtRXOy/eAbsA2olv3XVd+v0+AFEUXWjtf98niiJc16VWr25Og4ue5wPQi3pIKefOshN2sJYsABzHAQimwdt3bt/l8PAQgSCKornBmXSGlJUC4P7WA4CNafDD1dWrl6qrrumndj5/HeA1gFarVzctK0UymSSbzV66cZPyOU6WWr26qQHBlZwHQBiGSCmRUqJp2txAKSVhGAKQXkkDBAawcau8znA4VIahi4ODA8bj8aQR52oCHI2O6fWGqnijKL5++7JlxHFc8TwP27ZFt9uduTCPRqNjEOA4jsjnr3F0FC8bpmluB0Ew/VwWUqlUYmnJfGYAtNttOp3Obw8rpeaOua7L6UgDDAYDKpUKjUYD0zSRdoplewVN07AsCyEElmVh2zZhGJLL5Wi1WjP7BDzTel3XUUqhCZ04jhkMBiilSCQSf8z8rIyzjnK5hFJgGL+GksnkhWptALRaLeX7vmi326yt3Tx/jDMZAAqFwszebDYVIMTjp4+e+L73+W9+8s3mj3v810Q/AYVRvLhhyNRQAAAAAElFTkSuQmCC'
    $h['edit-clear/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAARnSURBVDiNpZN9aNVVHMY/5/d67/3d3Tu3trl5p22+zRnpclhiQ3uTYiVGgjTIf/JqUKkRRCHNXIWVmFNKIRU1GVFSGWiKYGaKuk2n082XTUXXci9tc2/33t2X3+/0R1fJWqD4hYdz4HA+5+HhOWLdy4ofWKQIsVwKkSqks2Fplb2C+xxFCN7NGVP48ay5wcCTpa94Pb4RyyrL1AX3DVZVPVhYPNsMXztIvPcKUx+dYymCdZVlqn5fYMeOx5xEAkU1GGw7i2V5yBo11g8s2bpSvLDjI/PYV0vEPT+iANvP1RyI+PJnY2VNpr+lhoKiEo+ZxhrDlfKtlEwTOeTdu2PJiu72a5VH9n8zpI2YgJn2IC2dR0gbm+6at3C5Ozt3XFQkePhewUJKCUBlmTpf07Wv0yd63b4MixlPPYfL8HLmrT30/NRsC1tsKrXtN+/a8a2Nf6JT586L9T0QMGXRjMlEfj9FzbPb4HAnhSMDqq3I1zaXi4Wby+8ubwVga7mYKaGucOq4jElTC0RvbRMN886S1q0TsFK5+OcNUhcXaDm5uRtVTVzfXC7m31UU21aJvVLoc1LT/GFPY8zj7AhpBRmjGIrHuNrXxZhPxpP1TAB3SjF9Pe3U/rY/3NfT0RiPO2XBCnn5f8EAW1aJAA6TRn6mfDchbWRqdzREtxYlb73EM1rFND3ohoXL+wiap4g/rl2Qxw/uCceig6sdR34arJCJYcG3Zq+qvm+r8oOUWfki553rQnFJNM3END0YpgdNM9E1L7o1jbjM53T1L5ErDUd6Y7HoKmB7sEJGhwUDbFkpoqVlrxuhrp1IJ4SmGZimhWFa6HoayChutwdVTwWziP4Bi/rqfeGrF2rjUjprHYc1yn+ogKLSGh7sRjUyAZBSIvnbgKIMoZkBIqEo0o4hoifxu+p5/OlSz/Nly/xSKCtut+LfIx12d7W1OIZrPCBJxBNI2wFM7ISNrobQPRPp7enHkQYgUVQvlxuro5pCVbBCDg0Ldhy+bz5/Jqy7JyCECykdYrEEUkpsJ4VIqBeXW8HlK6SzrQ9bL+Fi/fFE07nqlnjceWNYx0IIZfGH1EdC4UsdrU3S8E5BUSERt4mGe9Fd6QxFJOHeK3j8+bj8JdQe2hk/8euPl3p67ZJghYzcARZCKEIIH5AFZB8+ydqztdVR0ypG1TMxPJmEB4eIha+SkjGd7m6VgX7J8cN7oqfrGk+s3JhY8PbnKEIInxBCKEmoAKykUgBf1c/caO/oabhQdyBhpc/FceK4fWPpuwmqkYdhjWP/rvWxk6ea9i1dHS9v7cBM3rUA63bdhBDe5IE3qZRAFlnvvcoXj816IiM7N1MYrmz62htpvd5sXzzfEt531Nmw+xDHgEFgILkOAl139FgI4QL8gCcpd3Eho4MviW0z58xLiUXaOFNdG+vsco6ur5Ib2rq4CUSSCgM3gQEppT3sB0lGZAAuwFj0IlOmP8QPcZtTDc18uWkXNUAciAFDQBRIyH/A/gKsw+YozFwLnwAAAABJRU5ErkJggg=='
    $h['edit-undo/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1gcaCjgAnz8HVAAAA4BJREFUOMutlF9oW1Ucx7/n/slNe5u0qY3NXeyfdOlcdT7MlyJbhdWiosiK+jKRMcqEPu1R8UVBpj6Kij44KKEvGxOhogzELVtjdOZh08kE3azapH+SdclC/t7knnuOD55bLlkaoXjgx7333B+f8z3f3+8coMO4dG7sZDIGjl0MaacfSwtDRzTzzzPY5ZB2gg5Imfjks8/gfwNvQ2fGAXtt12BlJ6jFR6Aq3QB+RTIG3rBww7TwU4OR89c31MTp95rVTmC5HZTTVcDzOAih2DOqIzwWRjBshPr8cqWYL+195EH7xfCE+kMiyUodwRcWRw4FkF6enBlH3RqD5D0IAOBQAckApAEo2h7oPWx4dN/Dj6oa3T/A7z0ZnlCvJZJssy340tm9x3X611eTM+OoWSOQiAJZ0VwpNqxmGY16Dpn0VXB4ofv9xB8cDnuraXv0gHolkWRWK5gAwJcLQ0ceEDaYNArAAogXtcoG8lu/3F8YBRh86Glc//7Hn+vlQuq5ecy3Bbd6nLvTRKm0jvFoBJBDAADTrKNaycKsFEAUAk/XEBrWfqxcW7r51Ek8tmNXzM5lLi8tDE1fjW/Gn5g2UBM1T33z3XZyifcgZAzz3r51gkYJeg8FPMFRYKtzH8/OZS4XaGA6dfE2IpHI9vzhEyCHT4AUyt5jxfzdrXp1kNvUBocFi8k9NHfUoLmjRscDMjuXubJWN55PXbwNKGPuPOnVU3fPZwvktfX1IrSuXk6tPGe2Ccq8oMz7nydRBqAufhR6IRkDF5eQxxXqt7FAMf/7AfuPVIhe+MzH3bVqVUwcVcJ3z/FT2fjN3OBL4r8brMmEQ5LUZqnc3bTtxqYQI7UrngNWRZICQJp/I7cMYACA162qzrQsUXSjnP9NsihZFQtSEcwBkzaKFZcK550AIGdO9876fCTUpOrG2iYLVouNcwC6AdQFlAPgSktPty6iunYh+3xQovv0NyPRWvaLz5fVOzn+7tsf4msA2r+nCpYDl1ugkvtiEnMyABKNSvriB4FPAn1mOb5csTdW2VvvfIqE2L4DdazgpMVjxeWxrKpQpg5pgamDsuHXWb9XsyeqNSq9/j6PiS3bIpoiqPhmjsd45ZiHdHVxj2kq5NYtxmybEXDYL09Zen8/C66krfTfK7jx8VncE1AIdcy1gOPxff1H2nhNWu4V58ldwdyFA4B/ANW9dTHXQUUsAAAAAElFTkSuQmCC'
    $h['emblem-favorite/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAPhSURBVDiNtZRdiJRVGMd/533f+djd2Q/brXZdaNUk0jDL0sgVNcQioQi8MKRQgm4EoYuoyErMC+mmi7qxvOqqItELoSjJzCBXVtSCtrHoY3Qc1nXV2W1n5/08/y5mdtzcsTsPPBzOeTm/c87vPO9jJHE7mnNbqIB388ReY17yPPcJL+UuS6KkF2tPRFYfvi398IUxbh62pV3zshULDJyPpWErvnxH+m42x8yo2GOM4xkOtOVati4dXJptv7OLtvZWSvmifjk54od+eAjD4vaO1uXLNqzIdvV2Ux67Trl0Rfnh834cJXt2Wb03B7zPdQ51zsttenL7xoxDAkmMFGOcFNbLcurIqagt1+Iu3/iQo8oESix4Hk6mDT9x+PrAEX96yv/8zcRub4D3GHNPNu3mN+/Y1GIiHxv6IEAWAQaDm+sCIC6Pg4QkjAQSTnsnpquPg+9/5vth/Phu6ZwH4MLT8/vvcEwcEk9ONBYIwFokkVQqs+YFVlgrkmqASuO4XT793Z1OYfTq80ANnPKcLX0LejLJ5AQ28DH2xolqqoREbWxFeHmS+FqFeDoEW1PpdfoM3LcofXH06lbgjZmsSHmeh61UUeAjUwMYQLYGRhBXQoJimaQazUkvyYKXwhgz1Ui32GqoPFZe3dvV4ygIaqesq5AVGBGNVwmvVGrum7RUdw/FYkmJdAzqP0hidWb00nXfSbdigwgFETaIsUGE9UP8wgTh2K2hxvNwB+7l9z+LvsTBBlhwuHy9Ml74+5qctg5sEJFUA8IrU/iFSZLK3KvPbrmHVzJ8YsiP4viTt6TjDfBuyU8SbT59Mu9X6Saa8ghKFeKJqO74f6ArVvLbxbHk8uj4pQ7xysx8o1bskk7L6tVvj56cDvoWkr57/v8CMYb2xwYZKYzF+Z9/LYZWa3dKQePzzdXtXWOeSTnm01WrV7T2uNZUz4/MhToOnYPrOHsuHxb+KPwVWq3ZLY3/Z99mZXOvMY+4jjn6wINLOhYP9LpTp4dQktQWeB4dg+sZPnUuvHShNOJYrX9dmphzoWZgY0zmBVh0v2O+GljQ3/fomlXpyRPHUBLTuXYDPx4fCkqlsZ8OS8+dgUkgkBQ3BRtjHCALtNT77ELoftHwUW/3vCXrnn0q40QR339zPCiOXT27X+wchykgAKqAD1RV92wkYYwxQGuTaMlAbofhtf5sZjCTzXCh/M+ZD6R9QQ1aBaZn9dPAlKRwBuwAbbeAtwKt2wxbcnDXfvFxcgPSLMqS4tkqXCBXV9HQAaTr4UKtfAARENY1+PWoAJOSoqaPV98gPQueqkNncl6ABeK6gmqzx/sXWJNAOe8V+OkAAAAASUVORK5CYII='
    $h['emblem-readonly/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QwDADkHyYJ9ygAAAjhJREFUOMudlM1qFEEQx39VMSBGr9ndxAdQLyrZ5AlE9Blc8BFUEEEQwUMgRCTixZOEYMCr6NGPo4ckR9nkATaZmfVg0KwKZqY8dM3OzG4+3BQMPV3T/Obf/+ouwWNhcb4J3AFanCxWVfXlg/sPv1CCzrx7/9aiaMdOGlG0Y8srr+zZ0tNrAKecfXe2Ocf+fkqn00EQRMBEEECAkDAMCNnwbmbgsxvXb7Lyevk28FEd3KrXGwCICoggoqgIolLkVFBVREBEwqM+IjijVVYMEEAIaBiTbwndbsLu7veKmRMTZ5mePk+9VsfMMAwRqazR6syhPh4EBej19tje7vSVq6svR1UxvsCV59CLFy7l2ySOIza32vR6eyCKYKEW7vUhitXxWlHQaEz1lTWmpirWqYZa6FFWiORuCEkSl/K5PYpSAJJu0i8iR1kRVCoIbG61+/lPnz8ceCPa7a803KLBqIL9/IrKf1+3IFSgavGAx34ZhFHAYYcDTgx4rBoqLaOABUGHyFWwGSMwix0ep9hGpRaVyTvKIYpL25ucrB2LrNXqoW5yzKmwHG5w5fLV0nXV0GxKXS3LstAnLGPoSJQUr8ZxBKUWWLTDYp6ZkXmrLPJhkfl1B1bLip+vb6y1Zptz/Z4wasRxxPrGGmmavijbysLi/IyZ3RORWycBp2n6Jk3TpcePnqwzVMoQY76T08AZ4Bww4fNxIAP+AD+BH8Av4Dew7984DJx7L/6Tcf/RmOcMSB3019+HKvgP/Yn9oHbSEPMAAAAASUVORK5CYII='
    $h['folder/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAALNSURBVDiNtZQxbyNFGIaf2V3bZye3SgQpkjQnTjmJMkiHEiGEoIgpEBVtSn4D5VHxA2jIf7iawg0ChGSlIaC7JkFKcpKP3CUhjh3venf2m/ko4vg2xBExEm8zGs18j955Z+YzzWaT/0MRQBzH4fLy8v3bNs3NzfXb7bafGryysvLMGPMQ0Emb8jzvrK6uPt7Z2elOBRaRdzc3N3HOoap4f2lOVTHGsL29vbS3t/fl+vr6t+Xiw8NDAI6OjrLbwCoiptPpICJ47/Hej8GLi4v1/f39r7vd7jdXhapKHMdX48+7u7uf3AA759R7b0QE59w1sKpirWVtba0+Pz/PzMwM1WoVYwxBEOC9Z2tr66NbHBcqUuCcwxZvwGV4boX+RYIxBoAgCMbw3IqJH34+e5I25McHL2yz3fYRgLUFRSEcnApPd4QgCAADhKNzv3Gi/7hfVY9WPjaIOacK7x89Omm1niyNM3bOcXzh+fC9B3z2wSO0VD8yOVGlpTC1wpPvflhoNj/VccYiQporC/Uax72Ml2fD22kTdK8S8vb9CkEYDEoZi4oISQHvzNRAIQqCqcBeIbeOwAS9MbgoLi8vLQxxo4YqROHdwUkm1Ksh1gomoDsGX0bhSC3MNioARHfgOq+kuUOcp16tkA0twGnZMc45sgLAYMXfAHhl9Csv51Y8Xq+/kF6So15flx17EWFoFeuUQeZIcsGKnwiYGEcecnyeIt7/ec1xIYJ1SndQ0Dkb4vy/w8rqVwLOelmhzh+PwYBPc0etEnI+FGRKKEBeKN1BbjHmrzKYQeZZfCtmrhExe2+6pwYQGEOS5KJezwCiVqsVbWxs6N6rnNNexk+/HkwNBXDqGSRpVZLuiyvHtTRNv//tj5MvikYtukhutNY7yKiqSt5/9cvzp18d/D7qAhVgCVigFM1/kAf6wGGz2cwiQICXwGuu9ZSppSN4AfA3HMLOCbULw4oAAAAASUVORK5CYII='
    $h['folder-open/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAMGSURBVDiNtZRNa2RFFIafU337I2njdDO4MbpR/4KSjQgugj9AsuudC0Fwk0UWWfRkIVlHECIicaMb1/6ACWQg4EaG6JgBJ4w9GTVfk+70162qc1zcvm2nnWRmBA8UXIpznnpvveeUmBn/RyQAS0tLhfn5+bmrkmq1WrvZbOqLgMXMWF1d/VlE3gSeKl9VW2b29vr6+tkLgVdWVqzRaBBjxMxQzcSZGSLC7u5uf39//1atVvt8svjg4ACAra2twVPBy8vL2mg0pNVqEUJAVVHVMThJEnZ2dvre+1JemHszytne2Nh4fxKcAMQYTVUlhECM8RLYzEjTlIWFhZl6vU61WqVUKiEiOOdQVTY3N9+bVpwAhOAtBE+M8RJ4Eh5CoNvtIiIAOOfG8DRNZW1tLWk2m+ESOE093mdXcBU4/3URQURQVZxzuSdhb2+vAlxMKQ6Wq50G5/BLxozgzjmcc8QYY5Ik/wbHGG3StKGPDLyOO2RScQ7OrsJwzkgtsdPia6+/88k3CUC1x5Ox4knw93fLFIplRMAsW2DkbBt1Q76vNz+YUZM7MyKGwaAS/0wAvM/My8HdFD776F0KzmGAjLUaCMhoJz9YAISKILS7Q259fbs2cRUTbUZW8OthZ7qLro1y0RF8wIk7zhWPpy5GxYnQ6QeGaXxuaFSjPxQ6Fz0EDnPFGkLAzHgyEOZmS3QGgb5/PrAPxnnPU3+pyB+nXdT04VhxDv7rwlG/McvZRcogvfpB81EZeGWQRqJmrlZKBR4fddIQuZeM8lQ1U/fLSYU33qrT7nuiGj4qISpRjaiGmhEVVA35x1UKBWHoA78/PolOw3c5mBiV/WNHPxa5WZtlriwMnAFutK4PJ/Bb60wNftz9qvEgEZFkcXHR7j3qsf3wZao3Svx0/xGFglx6nSdnb3JY8q/olaPj86HvnHwM2eSVe73eD7fvHn0YqrPJ+Umb82fqmw4xM/On9+988WD7y0P59lMRoAi8CrwyOui/hgJt4MDMBkI2OIURVK6rfEbYCO7NzP4G0rhDOIynl/cAAAAASUVORK5CYII='
    $h['go-home/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QoOFCMCb8BVTwAAAyVJREFUOMullcFvG0UUh7+Z7Dq1G+NtnEBdRG0hVTSiqkAoNFIvHCCgKmotWVUiCMpf4FO1FQKVf2CFVEgFJyCIHIKg0jpSLz330AMHGkI5EEEPkRM1iZ1CXLvx7gyHXa/WTZ1E6kij3Z2Z9703v3lvVnCINg85oBp+vjkNv/G8bR7emge9Y9t6x7b1POjQ0b5NHAQFfi3adte46zgAJ6ZhrZetPAz00Z070XhtcZHQUXW/yOVB0Na9ewxks13zh4GL/aDeygrSMJCFQmf7FG2bzUoFKQSDFy/2lEX2gupqFZlOR9A/Jy6w+uEUruMwdOkSntb7Ri5i0Gngx6Jto+v1YPLYMVzHofHxR2ycfo2XXjzOqfo2q1evUrRt1isVEj0ij4N10bah2YTdXchkcB2HJ/YV/n35BCMjr5NKJmm1WqTW1nkwMxPAXZeElBF8OmQaIfRIx4FuNhGDg7iOg/7CQWazvJEvkM/ng3kNu6+cxLx1i4VSialymXXX3XN4RvhMRdqE0L7vv8UzTM6fG8OyrMhAaw2AZVlk795lYWyMqXL54HS7fvMX/LnvaBsGo6NvMzAwgO/7Xb3dbuP7Pv3ZLOP377MwOxtPANml8e2zZ2ceLi3NnVv5i08/+2RPBDe++hqlFNe/nEWLPrTXQhhH0P4TPr92jUo6zdCZM+UPlpdvxKVgfGnph8uTpbkLg0ExjIycRgiBEIFv3/fRWqOFpK8wjreyiMi/h35wG601lckShZOvfsPy8rOl6GiYSCQwTRPDMDBNE6VUBK9u7QDw+9+b+L6KbBzH0c/S2IiDpZRIKUnIVQxRQymFUgqPBH/8swXAw/pjPNEf2RBkl4hL0QccjYM7EihyNFsBNJfL8c75Ud5PHkXq47wrTTbWiIOzBAXiGaEHoxcY+kkmQSkFwKP6JmJ7q/tSqtX2VLIRG5AdbS3LIpPJIJAEfMHw8DCNRoOJiYk9GZNKRWXQAHQHKEIp0pcnS7Xn+dv8/NNNE/DioXfk6A8P4IVQryEgGc754dqd8L0NbAP/ARvA49iarvtYPCWLAMzYrogZ6rD7YddPR/8/aWZWKFzoJj8AAAAASUVORK5CYII='
    $h['input-gaming/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QArABNAAA01td7AAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QQHDwgoEEDcigAAAyxJREFUOMutlV1oHFUYhp9zdmZ2Zjc/26xaRTFuqYKILCZCrwrFiuCdGCvWP5AlJRfSm95oC6JiJAR6KQREb1rEtll/brwTAqJNtRSKP1iCpSSt7Xaz02ZndnZnZ+aMN7ubLNlsNPjBx/dxhvc973m/ORzBNnHpdfKOGJiz4vrTgLwjMtc0otcOnrq72A8ntiONkOfv3XOfpVkmsVIEtTrl5TtqTQzvf+5U5aetsLIfsUJ8mB3NWjJtESYS2NUmtVDywGO7JfB5P6zcxomDesoikUyiGTqGoVG6brPr4fvJxGt7+wG1/j7FKvAa2LdrDO5KU624hM2A0A+AONqxYgHfy4RE+nWWf11m7fZdHnrkHjx7jRDthx0rBt63r946sPuJ0UzuqWG0pE715io3f192TOJjO1Y8dprLwIEz4cvNv84vcWXhD77znlGuGHi29W3Hw2PsNJfr2qCbO3kdefRHKoOP8oV1+LftcF1WfPTxB/s0TVvsD4nlnr2jtZnZ6a7VXy5cerBYLP69iXhmdnocWJwsTG2iOjf/ZafPDGc49NIrPTacuzE2nt934vh7P3esaJFenCxMUa1WcRwHx3EAaDabpNMDHbiuG0RRRBRFOI7D6uoq5XKZycIUCS1xocWFbJMW3jpCcOUb9G+fp3F1kXQ6jZSS4tdnu42IY87Nn0EIQSqVwjAMNE3Dtm1ap704Mzs9LmZmp+PJwhRLS0sN5+R+s02Q/+QGUkrCMGD+q7MopVAqRgCvHn4DIQRKKVzXJY5jfN/H8zw/l8slP/1sbt1jXdfNkXfW57ayssLIyAjJZJIXXzjUpToIAnzfx7bt7gslRLLRaKwPz3Ecstlsz3+g2Wz2vpVC9MT4vr9ObNt2VKlUEm0PlVKd+l/6MAzJ5/MBoMvW7mLjcNq1X98rAUqlUthR7LquGhoakhuJ2yq26rfKMAwFgBZF0ZsLCwvv6kn5OP9DlEu2OzBkvS0AJiYmRBiGT3qeZ9brdbPRaKR8309HUWQopXSllB7HsWw9ZbEQQkkpAyllYBhGzTRNN5VK1S3L8k3T/LNYLHriX4gQGxIgbiUb6qb4B/4PxYf7AzaNAAAAAElFTkSuQmCC'
    $h['internet-group-chat/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QYGDQMTg0cMDgAAAaRJREFUOMvtlE1LAkEcxp/Z1eziOuoGXYIore9R+CU6Cb1Axw6+pNRBWtldE6JTBUGfobdjEXT0K+QHECrNQ4jOTpedRZdx1W5BDwzMy39+8/DMMMBfEwlaNG3jCEBlBt5FMV/en1hl2gafRaZtcLE3NAne6/XAGBuZ45yDcz7S1zRtpEaZNTsZVIyHFZqU59l5XXrA5kYGa+n1yWAAlUKuNLVzq1ZFajXtOQ8CAwBardb4J0QICCHQdV0aTSA4CEgIkeb9K/Aw1A8X0GQyOT1YBvQ7TiQSXt4AMBeePxwL9kOC4FatCnHhxXyZBL7jYYCiKFAUZSy4+9XdE26z2WzKNUqkYF3XPWA8HgelFJRSxGIxaJqGaDTq1Ron5kPzrZnp9/u3yytLOwDCgulF4Th826pVrwu5EgghjFKqCjcyLSQX6wDaV5fXrwBeADgAmPR3M22Di8ysWhUf759b93ePz2JdVVUnEokwAP1Go/ENYACAyw4O+b9Q4bLT7hzY1umTW6O4bhy3cXd+xOU4MAcANmC75dLxDQDVBaoiLR+c4V/T6AfYN9daeCH6sgAAAABJRU5ErkJggg=='
    $h['internet-web-browser/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QQaByshe1XNtQAABLRJREFUOMu1lVlsVGUUx393maUt7XSbaelCp3ZKG0rLKpSICwISooaQ+IAEiInxVX2RRB58MuXFGIn64Jsii5qIRCNoRVQWCUpDFJmWpbbo0OlMt5l779y5c2fu/XzooBSCxAe/5J+cLyffLyfnOwv8T0e6l2P7ngMRYBewQQjRBZQDmiRJUeAEsP9Q347r/wn87Ksf7vOoyosrFi2gPRwkWFWOz6OSsXKMT+oM/zHJr1djFBx336G+HS/fF7x9z4E613H6l3e19DyxppO84+J1dLo62jjWfxJ/4xJSRpYSxaXUp3B24BqDw/FzkiRtPdS3I3E7S779IgrOmXWrO3o29UZIaynS0xMYpsWX3/9MfWQZimsT8Mt0hmQqJIMNq9pYsTi8Rgjx2Z0RK7eMbbvff29ZV3jjUw93ouk6a5a0k5hK09y2iNrQfGRZxcrqSNkZTDNL18JWQgE/pSU+Zoxcc2P3pqpLp498NQe8fc+BiMejfrBt8wo6F9TSVFdN/3dnqG9uw+v3oyoyjhDIqo9w0EdbSyOlpSXIsoxH5MBXxuBwvHfx2q0HL50+Mg2gAuRN65WVqzqINFYhyxJHv/6B5b2PIUkgBAhAlmSsqRucuRlH9ldC3uCRBxejqgpNlTLt4TqGhuO7gNf+zrHX73m6rakWyzQ4euxbWrsfQgCuKIIFOK5AVb088+TjrO1poba6ivOXbyBJEqprMT9YCbDhVipUAFlVQrWVZfRHDSpDnWRyDn6vik+VEBI4jouppVjZHUEIQShYQyhYQ2xsnOi1UWI34wRCCxFCLJpTFY6L4vGqVDhJbOHFMHMk01mmDRvDtNHMHKY2iRBizs/XVAWIJaapr6nAoyoAFXMilqBgZPOqbuaoUMYIqB5ik1Ba3TCbBschpwkcx0VR/qlQy7Jobw7y6Tc/sWx1CATGHLCTL8wkp7TgeKGG3pZyIuEmFqbSfH5+FKUsSMFxydl+3vroFNm8y/qeOno6wpimiUeRuT4hCGsmSETnpMLOWmdHYpPM80Ek3ARAVWWAnRt78BujzGgmKT2LrlSjiQC/XB9H13UMw+DkjxdpbA4TT6aQJKl/Dti1869Hh+OEa/ycOH0B13VnnbJEwc4yo2WZ0bOkdYt0xiI2bZNOp9F1HdO0WN3dwsifSYD9cxpkaOB4vH3ppkfzLq1yWQ0FPUFZiY98Pk//ucskc34yVp5M1sbI5vC7GpGQj1Q6TVqdz++xKVIp453De3cevKulB89/8XF9x7qXKsr9Pq/PR6mS58jxU1ycrsLMFTAtm0x2VkmtQE+9S8IqIZl2uHJ1ZPiTN55/AdDuAgPVdiZzgdKGLbZQPFJJgCtjGRKGQM/YmFYey7JQhU1rsJRgQwvR0Wmi0WvJs0ff3p1JT2iADhTuHJshoBFo3Pxc35u1TeH2BxaEqA9WUlFegkdVydkFUnqGxESK0dgEY8O/DZw8vPdd4GZRQ4BzJ1gBmoF6oL6lo3d129L1WwLBhlZ/2TwvsiwLx3GtjJ6diY+ODA0c/ypxIzoIJIAx4Apg/tsGqQQagJqiPQ8oATzMzqN8EaABU8AIMFn03X/nFZvHV5S/CC4ANmAVlb/X478AYzEct5VYdT4AAAAASUVORK5CYII='
    $h['mail-forward/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1gELDiAVEBUWYAAAAwpJREFUOMvVlV1om1UYx39vkjekGW3EykpWZmQya7O07E27i6m7s63o0F2M0ovAUBAmnVTwRjrWudbMuTvdRUt7oWOoF/bCXjjGKANxaQVLMrIJraZr66b9JK39yBLfc96zm+TtR4KC9sYHDufhcM7vnOf5P+cc+L+ZVnD6+z6LplfXOv8rcOb+dE9v30CXPXDpclTthl26HFUArgLYNE3i8Tj19fVomoaUEqWUvbFSCk3TbH/ruNOpk81mSKVSmKYJgGMrOBwOk0wmAbAsC6UUUkosy7IhW30pJZqm4XTCzZs3CIfDpcACgGAwyNjYGLqu23DLspBS2k0IgZQSl8uFrju5fv07mptf2caxwUKIfG8RCoVIJpM2vFTTNA2320Xy5xRHj75op6fAcexUVUoTc2WSp62fmP6mFTn6PuWpL/NhKybbfaR//wWv10MsFuNAYB+6rhdVhy1eLpfbFKbMT1mghf3VL+ERK3DnPL7Db9uLli8eYfzE59Q2HCsCFjiOzZNKWzTtzwnk/CiekQhk0ixODjNyO8bI7RgAxsejVH37Jm5rjeKIZelUKKUwy59nSjuEXE7AyjhCQjAUIhgK5ZXewOi+xdx5g5XZVMmLsq3cCidez6xT+1wN4w+A9AgVXlgdqOReTyWeg4DIwh+3MDoHSUcbt8ELHDvHhfoUQlDtr2ZpcQmHA8hMsyfwBnscHgINXqgIwdwPgAVrUxjnhkj0NMLZMXy+BptTBPb7/XY/jkFtZgqyD5GPFpFWXnEnOFxecFeCx4/xwdckoo0ErqlisFFX193adrJra558rmrEQoKmV48jHt3A5RDkbzWWyCByGdy5BTaWfwOgte0kT/qe+HDb61Yi9zrgHOwIXPHrM2+98Fo7yAz8lYa5IUwJesWziGfeXbp75b2n7lYaTac+TQwXPZt/Z99fqOkt/3XitB1dWwtkZzH3vj5/r/+jqp3Qf2XxCEr9+IkyYxcX4hHU1Q7j5V35GeIRVHb4zMyuQgvgeAT1VUfwnV39y+IR1Bcd4YZ/mvcY5f3YZocdNHMAAAAASUVORK5CYII='
    $h['media-playback-start/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAANTSURBVDiNtdXfaxRXFAfw77mT2dnMLtsE6+oqbZPdTa2NGEvfKkIh1BBsC4ZaY9SC9aXqi/gLQQQFwdouGGtbahtiWrP98Q+U2ibxF6JJVm1BK+hTKZlNsptkdpPs7MyOc3yIu+zmF6nVAwfufZjP3HvO3DvEzHgeUVY8IaJlAGQAI8w88cxgAN6GxneaEkMjd4noTwAJZjafBYyKiopjfr8fwXD1r7G+W6eI6B8ASWa2/xcMAr4916b80XXxfVmW17++auXZrt+7O4goCWCUF9oUZi4kgFc3t2zKMjNbOYvT42k+82Wr0bK1Ob7u7bU7AQQB+IqfmSvnhAeHNU6ldbZtmwe0f3n/oX2ZLS2b++rqatcDeAWA+tTw4LDGQ4k4T0yOs23bfOevO86Ojz/KNH2wMRoIBN4EsAyAaza4pMZut3tm/RiYzEzAyBp4bcUKOvdNW/nFrt82KW7lvZSuR3pv9P/s8/nGhBCjuq4/KrSquBe1tbWh1WtW3fsp+ouSHE2AnjSzpNuSDFX1wDJNtHe0G719NxNjydRhTdNuCiFGiSgdi8W4ZMWhUMjJjyVJAoFKYGaG/SiHMX0ELlnBrk92lzdtbHr5zBetbYterOzPTGb3E9EAgEFRDAeDQScP5WxrKnNTaZpZWJYJ27bhOA6yZgammUVgaQAbNrzrztnWWz6fujQYDDIw7TsOhULOcDIOABAQICEgiEBEAFF+2ZBlF8rdKrS4hiORI4aeHrv20vLlR8PhlfcBTMyAq6urnRu91xkApLIySEJACAlCCBARiARkWYaZNfHV12eNW7djWuULlQe2Nm+/KoRI1dfXF5pXAtfU1BRqLIggnsCSJEEukwEA3T3d1g8Xvjc8Hu/xfXsPdqqqmgqHwxamRQlcVVVVgB3HARFBliW4ZBcePHzgRCKfmZIkXdjWsv3ThoaGIQCZ6eCssKIohbEQAh7VCz2VQmvraSMeH+h/Y03doT179ubr6GCemHkJ5V/iKkdntNPoudSTCCxZcqDtu/PdAMYB5OYD54EZl6/02Oc7OrJer+fk56ci7X6/PwXAWAg4J6wo7nvRH6N/N3+45URjY+MgFrDt2aLkSANYDEBgartpAP/pcp8PdmHqED/V76g4HgOyO8DvUiocTQAAAABJRU5ErkJggg=='
    $h['network-server/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAAsSAAALEgHS3X78AAAAB3RJTUUH1QUYDScEBhoyEwAAAD50RVh0Q29tbWVudABDcmVhdGVkIHdpdGggVGhlIEdJTVAKCihjKSAyMDAzIEpha3ViICdqaW1tYWMnIFN0ZWluZXInM+9YAAACsUlEQVQ4y7WUTUvkWBSGn5uOmRJhHAYRAyooWotID6IiuHP2vW3cXtxX7+aPdP2B7Gc7W0FmBheOggy4UISx/ELQtqkuK7eS1M2ZTRLSlrY1i3nhktyT8OQ9HzeKQb3VWv/NkArDcB3467X33mqt5erqSqy1Yq2Vfr8vSZJIkiQSx7H0ej0xxogxRvb29kRrLcDP36RqrSWO46+gT8FxHJfgKIrk4eGhgH8l92lAKcXu7u6wlWBzc/PZuPtcMIoilpeXX4UeHR1hjBkePDo6ijEGEUFEyLKsvC8WgOu6ZFk2PLjb7XJ2dgZQQqoqYtbaF7MZAGdZxtjYGEEQDICqVxHh5OQEx3FeBP+gtf4J+KUKuru7e7YE1ZWmaek6n4zfwjBsAv+4h4eHAG3g12az+Q7AGMPNzc2LpSji1lqUUgA0Go1d4I9Go9EGvrirq6vjwLjW+j2A4zisr6+XTormKaWI4xgAz/MwxuB5XgluNpubwGMYhn8CygVaQCsMw9+11uK6Ljs7O1xfXzM3N0cQBNze3mKtHXAvIszMzBRHW706FZeXlwRBwMHBAUtLS3ieh+/7A808PT0dfipEhPn5efb399na2qJWq5EkCa1Wa8BxrVYbClzOzdraGisrK2WDZmdnvznPud4AAmRVsMofANDv9wE4Pj5mYmKCi4sLpqenub+/Z3JykvPzczY2NkjTtAr+DjBPHTuAVwSLRokIU1NTdDodfN8nSRJ836fdbpOmaWmgwnIAW01fASPVFEWEkZERkiSh1+threXx8ZEkSYii6LnjLDlnwPF48dus1+sA1Ov1cq+UYmFhAaUUi4uL5fxWjvSPwCegC4hbKfybrul83N7e/sB/VNd0PgLf59AIEFUpxSgwBtTyvZt/MMuX5Jk5lSz7+XsCdIDPQMz/qX8BxHS1qLM5SKEAAAAASUVORK5CYII='
    $h['network-workgroup/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsSAAALEgHS3X78AAAAB3RJTUUH1QUZDDEgn/9uRwAAAD50RVh0Q29tbWVudABDcmVhdGVkIHdpdGggVGhlIEdJTVAKCihjKSAyMDAzIEpha3ViICdqaW1tYWMnIFN0ZWluZXInM+9YAAADDElEQVQ4y5WUPUxTURTHf62vxfSLikhMWDUSamKlqSEi6uIHCwsh0YGyNIZEB74S4kcsuujmIokRTPWxGGo7GAgmQkQTAoEKLKBLo02jDIUUBZ4QePc5wGuoFVr+0z255/7veef9zjX4fD4P4AeayK2nwEtZlj/nSpQAf2NjY5Pb7c7pOjs7e6unp+cYUJOPcZPb7SaRSBAKhXZNrKysxOPxAFzN48uQAEwmE6FQiDt37jI5OQ2A13s6vfZ4TvH48SOqq6vJVxKAEAKATx8+g8GwtR6Z4vzFCkDjzeth9qsMYw0woLG5KTAaIf4jCcDbHwWUAZqm7c9Y14spJWOz5egfUstr6XjfxrsdeDIY58hmDOv3cRJAc3MzAD6fb7cb3gO3ZVmekgDMZjMNDQ309vZmZSYSCfx+Py6XK2eVw8NDl/r7BzTgigTMzczMlJeXl9Pa2pqV3NLSgsvlIpVKEQwG98Sxquoc/f0Dl/VWvO7u7n5otVpwOp0UFx/JOmQ2mwkGg/vCUQKaOzo6UFUVTdMoLS3N6HlbWxuqqu6JY+DZEAX/+XlFkiSxsLCAoigkk8msinfDcXV1lYUlhW+rB7NwlGRZPgCo+SD0L46FRxcz4gxjwCTLsikQuL9RU1PD4OAgDx48vA6Yt9F6tReOexmv64HVatOX7/TcXDjqqq2tzR6QQOD+cYBIJAxAXV1dWTgcntYvHR0dxev1/hfHnZqbm8sa6efXrl1HCMH09BTA2MmTWwPR19f3HLgRiUSw2204nYcyzJaWUiiKwsrKCgaDESC80/isEIKSkhKKig5jNMaoqPAQi8Xwes/c6OrqQlVVlpeXsVgs6V6Oj49htzuw2awUFjpxOBy0t7fX7Xwrxr5+/XIhHo8zP/8TIQTR6GS6qmQyycbGBgBra2tI0lY9J06UIYTAYrGkx1/vhASQSqVuRqPRF5IkVayvr38fGfl4b2JiYhQ4WF9f/6azs9Od76umKMoIYDNsx0bADji3SfgFrGwj5wAEYABsQCFQsKONKvAbWAQ29db/BWS9Vx/yNssXAAAAAElFTkSuQmCC'
    $h['package-x-generic/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QYQEhoWCiW9lwAAAkRJREFUOMvtlctrU0EUh7+ZO7kxSRNSI6Y+NupSfFQQ3LjoQuyyKyUrXxgK3Rgp+gcoBWsxO6GFLnRhBFEUkZYiFIq46aKtigotiLpoK8FaYvO8d8ZF0vTWVGjqTjyLYebH8J3DzO/MwP+ohfAu0gl5FJjaIqs9ldHTDeBVaPLuF7JzE+Rzy4ABQAqQsrrVEiCEQEiB8LeCW8YOx3l44/Q6uPBCLw5MU1n+zOTTPrLzn6ogCbH4XnyWQFmCcHQnyhIEWlqJn+jBju4jN/uC7PclRoZ763ArnZC7gNkLAzNYymbx/SjZrx8oFnIAGAPSsnCcCpVyGcd1KZUKlIplSlpRLhYI7DnGwtQTTnb18Pb18+7OQ+KZSCekOdc/haX8vBu9zeFT3RjtYIxG2qGGg5QqsG6tnQKmkufjqwcEo20oO8jIcC8KYH5uEoCDHZfR2TdgNMZoXKMxxgWj61p9rt0quaYfON7FzMTjekIFMDaUBOBS33jturYWMy8H18CpjBaZK21HFha/Tbv4jNzRLrx2WfOj8YyeMFXFLa8A0BoJWucHf2qv3a4Bt/6yL66nMrp/owYxnWev8mNuvClaZH8HY4/ukMqsFap+32T7g4QisabAPtvfoG0ADkBke1Ng6d/2R7AAIgC+QAjVJNjx1SuOAUuAVp4EPgA7shttt2wSaQCBMZYGZI0hvBVXgBwqOHTv5pnkFtwg8yVzH8gCboMrVu8CCABhIAj4awVYq10MOEAByAErQLGmbfweb/LdNv/m1/QL6dbXtotj6aIAAAAASUVORK5CYII='
    $h['preferences-desktop/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAGSSURBVDiNtZS/bsIwEMa/M+aPGrUgJNh4gw59gD4EiL1CBdS1W4dW6ozUvVRJIDMDI8/DA6CKERXwdSjnJnGiDg0nnWzlu/v5fLFNzIxzmDoL9ZxgHUXR9HA4jAtcxGitffi+f+SCzff9o5ZK1+s1iMguK/P0mJ7Lz5ex0+kAgNLx4M1mg91ulwsR8zwPrVYrEyxmwUoplEolKKX+BEscM1udmRPwBLjdbluYeF470tUSUTaYiLBarZzqxLrdro27Gz84evTxng8GgOHw3kkKwxmUUjbOu7xyYuI7TIB/ExW2208b0Gg0EzoAXGSApee5Fcdh6UQAWCwWuL25dvTlcol+v58PDoLASUpXPBqNHD0IguxWEBF6vR4eX16dpOnbxNlVVrtywUSEaq3mgNPHj9mgXm9Yndk4u3LAulxxwHJpBByGMycmt2IRJs9PFhQHig8Gg1OVbN0YY8c42ABQzaZ7Ev5hhubzedHvMSulQpJDTT8N0icvA6jEvHr6RgAOAPYAvmK+F2fmIwBQ+rkryr4B09jkZJcD0LoAAAAASUVORK5CYII='
    $h['preferences-system/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsRAAALEQF/ZF+RAAAAB3RJTUUH1QkaCxgledlRSQAABAxJREFUOMullX9MlHUcx1/PcQIp4KGWcoSIzWlWwgmjDe4WhbgWCs5labKmFstq/eFYCxnu25PEUf/QBuTI1ppjLcwtc9omsWkt2JQfZzupQyV2uziQHpEuQLg7nqc/5Lkd50Ftfbdnez7Pvs9r7+/n834/j0TEEkII4P258j2gV5bldv7vEkJoo7dHtJmZac3l+k0TQmgVFRXFgPQvr0qAQS8MUTaYmz49gaaqpJrN7Nu3l4SEhPOAthA8p7wl5YMT59Sc8pZTkWBJCJEFIMvyMGC2133EzPQ9MjIyIlVFQrMA77HDOzEvZ01OeUu7Dpaqq6tlwCGEOK7DrVYrkvTAgdQogh1dn+2np6eHg/nLCi3p8YUARmBJTEzMsTcPl2OIiX0XqN6yZQubNm1E01QkScI/M3lFCJEly/K1KGoZGBjA4/Hw4feTAObQ0Zqbm52lJTufXLr0IQJ+P5qmoWlaCJBkSqa21g5gnmuVDnV0Nr1E3tun9a2W7pNl10JgIURKfHz8r89vLzQ9/sRTSJIUmpVv/O59+HITtfY6APMF74bVgONq8yvB3De+MgJF3SfL2qMOQwiRlZ6e/rnb7c7Wn+Xm5ga2bStc8vdf42iaxrLEJFpbW2nqjOXnhhexvnNmnspwrrSIn1MAG9BaVXWUsTsK12/+wcdn3Xx7vJiCI2cXhAKa9B8CkwU41lqKOXHhBt9U5VP1RTclmwO4XP2WsIHq/Yvuy3DTK0Mer16vSk3jcv0uDtS1scsSz8slRdTU1OgDHQVmFzV8OHTP9o1kbl6PoozxScsVVqWmUbEjBbPJyPqMdaQ+moYsywCWSCsaFoO+WmpFnVBINJkotCShDHlw9f6EzWYjPi6WO3/e5v43C4ee3KhgHfr67kwO7X6Gtos/8GNPPxiMzAaDIa/KsszKh1cjSdKCcEMk9OhrVvYX53H6u3a6+gbJs9lwuW4R8E8D4PP5FL/fny3LMitWPQIQgsfFxYXgBj1FypDHK7/1LHu2Z3PqzEUGPV6KiktwuW7hdd+ko1/FGBzdUF9ff9dut98YGRmx6spn/H4OHjxAZWUlgCMEVoY8jiNlT1NakEnrucsMerzYniucBw2M9lqmFHcSsAJY6XQ6A06ns1iWZcypaTQ2NuLz+UKdMOp36evSmFU1RocGH4BO/N5WoLguBeaEJAOGzs7OIDA8MTGxt6Gh4euxsTFUVb0aCATsoeSte8Gu7cg3Y8m28FiKiV/6bnG1q4uOfpUp96X80b42JWImaphVZ4EZYBKYBoLArBFgxZqUrec7vL16g+5NTdDRrxJnmCxQk1PHASXM9zpQ/6Ooc/CgDp0X6a2HvrSMjQz36nVCYuza660VI+ExDYNKUWKszl0aoP0DjPbe8WKg6ioAAAAASUVORK5CYII='
    $h['preferences-system-session/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QkOCy0P3yia4QAAA3tJREFUOMullV9MHFUUh7+Ze2eHpfxZKhHQtbhYCKDWVGmijaUPktqkgSL2ySBWKAW0pg+mrY3BF/pgjTFGbZuqJdQ3tVBCqtEHjbUao7GamBDwwWJTUBphN+wMu+wye8eH3S6tzIYmTjLJzDn3fPfe3z3nXK1y57G3NV0c5H8+rnJOXP2i/8CNf6np4uDFU+1MTIwDEAqFmJ6eZnl5merqaqqqqtaEKuVyX/PxF4EVMMCxM1+ytLScMU2tRHw9dVurDZavX2WTAJZezh+RCKZQnoGO0lCayAnOKy3xBgups85vYMcdz0CfT4JS6Lru6ZdytV0HkEJgxx2aHrnHMzCZdBBCR0rh+XpNmF6xSG9zoGsrA12rwY+98DGGFNlxqyAiB/jGVhKJRE4dTdOX0yekyAHOzJhMJj0DA2aCB4siXP3tG0//tT9hSyE07m3/vb6+rvWVw69O3CKFF3hufo7KokUaN21g+4FBDMPIjrdtG8dxWFhYwLIszg1/UjM5OflTT193R0aK9MDIwiKalgb29x/Owvt6+9j2+Ha0jNOyLGZmZrh8+Wdmr19nKR5jPhzm6bY9jF0YLQiHw69lpNCoDN7Bs2/+kIWFgMEPz7IYi2MYkkQigeu66bzNyyMYDFJaWoppmuzv3Yff72d45FOe3LGTkdFzoawU+fl+6mqCN4nwEp37nmNo8CNisRjx/+S4lJLpmWscf+N1AoEAwbuDCF0CEI1axVkppMfJVjz6PHs7O/jg9Bls20apdGUGAgEufXeRobND1NbUUlZegRRpaHl5xUpW6MIbHGc9ZVu76e7p4v3Tg5g+A03TOHL0EI4oQAhBXd39noee1dgLDJCihLu29bK/p3Ol6dRuIb/sASKzU/j9/tyVZ0iBIXM3GVeWUNF09KbJIJY5G9M0vasRYF2eZGNFgXef+OsXfvxqeJW9IFDKvZWV+Hy+bBreAnZdd+Ctk+f7c6228c5xTrx7CqUUqVQqaz905GVamrswDCNr0zSNK1NX0t9r9HCtveMZ1dDQQNMTO5j9exalFK7rMjf/D599foHmXS1s3vwwQghisRjvnXwHx3HWBgPaU227fy0sKty0u6U1YllWiUqpFOAWFxdr0WgUwzCWksnk/KXvv90QCUfGR8+PPaTdxs2jAaJtT+uwYRj1SqmN3t3PjNq2PTI6MtYJ8C8W+ic48ewKSAAAAABJRU5ErkJggg=='
    $h['system-installer/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QAiACKAIUJpanVAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1gcFDA0rnUUH2QAABEZJREFUOMullP9P1HUcxx+fz33u+hwH550Cd4ArvljQbGsSlitDhk5xphKXmj+4rLWmSb/1g8mc/QFtrVk0V2tJahqSulWiqeCXdeCKZmvlAkE4h4DACfdh9/n+6Qfghu7ctF7ba3vvtdcee+71fL1fAjOxaUvkOeBX/ltUNB9r+W1uQZgL3bf3Q9O2belhaYIoGuFQePjd+h0L74cLs9D9n3zmRKNRx7Ksh5bpcrmEYDDohMPhvr37GkrmwoVNWyLOV19+jaZpOI4DgKIohEKhR57HG29uo/lYiwAgzhYTiQSKoqAoCo2Njei6/kh5f0gAqqriOE5KcSQS4f9GyqjZ2TqOQ0tLCw0NDfc0xmIDdHV10dvXSzw+DkAwOJ/iomLKy8spKVmUHmzbdgpcW1vLD4FAqql3RSViWSlrX17Bhnd2kJWbO+3F6Ci9ly5y6tP9ZIpievDsGBzH4eTJkzw7U/97/ToqK5ZSvaeB7u5u+oaGsAcHcbvd+Hw+nli5it11ETpbjvPn+bMpsDhX8Wyuq6lJKa1c+jwVu+q5fPkyt2/fRlEUTNPENE0sy0JVVcbHxynfsJE1q2vYVb/z8weCf2xtJRHKRSwrpfqDPQzEYrjdblQ1ydj4KEPDgwwNDzIxeRdNU7Esi2Qyyau1dQSDwcpd9TtfSAteXVXFnbIy1r2ynpGREURRRBQFMjOzyM0JUVRYQknxk+SF8xmPj6FpKolEgng8zob1GwPA9rTmnW1vx16YT8lLy4knEng8HgzTINOXxY0bN+i8GgXHYfPm1ykqKqa75x/mBxdgmib5+QXZQFVaxSuXL0fz+8nw+/F4PMiyjCBAMBikszPK002HeabxAMePf0cgEGBsbBTTNNF1Hbfb7QaK0io+f+XK9CERBDweD7ZtI0kSPp8PUQBtYmK61zAA0HUd0zQRBAHLsgRASAuuWraMC983k5yaSoHnzQugaRp1kc00GwaOplFbW0d/fz8ez2MYhoEgCCiKYgF9afe4LRol69YgsevXWbRkCQDhUJiRO8MsXryYio8+BmBgYIALbecoKizGMAwyMjIYGh5Sbdu+KAHIskxOTk5qubdt3UrP3TgnTp1gd0UFsiwjSRJ5Lhcjd4bp6elmamoKSXJTVFiMIIjYtk12djZHjx7RFUU5Ik1OTr731tvb989V7jgOlmmRqSc53foTNWvWIkkSsuxlfnABpU9JqKqaykQiQUFBAe3tbXrsVuzcN02Hu6Qzp3/+AjgIuGc+jDDz9gEBl+A64JY8pdXV1RmSJN1jqOM4yLJMYWEhbW0XrDNnW/9qOnioARBdgA0YgAao96Vx7dofrQ7W4x2d0fxwKE/yer2i3+/H6/VOX71bMefQoSajo6Pj0rdHjr4PjAAJ4QHnVJw5UB4gA5BXrqpeVlCQ/5pX9r7oklx5oiii6/rYxMTE7zdv9p/q7Lj6CzAGxIHkvwBVPfR0ix9yAAAAAElFTkSuQmCC'
    $h['system-software-update/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QMCAAQJfj7oxwAABUVJREFUOMt1lVlsG9cVhr87M6S4SCIpkbIokeaijbEWp7IVb6lrJLBrI0qLIjVaIA7Q16JAG8APzWMeCvdJRvvY9KULagQ1CqeN7aJSFjRWrTiJEViJFEuiZdkWJYtaSM6MhsNtJg+RBNWIL3CB+3K+8+O/B/8RAM+dfmMYeJennM7BvgnbtnuBBkAVQkwD7wF/uXThXPrbasT240m4u8H7ZSzV0Xdg31664iFCgQbqHAqbZonHaxr3Hq4xObtItWb9/tKFc68/FbwbHmxvfXTie89GTx1JUalZOGsavT0dXB/9AFf7fvJ6Ebds4amT+d/tOb66tzwhhPjRpQvnVrZZ8pPQtmRscfj0UPTEYJyCpmLoKrZV5c7MA8KJXirlEk5Z0BUEu7xJPLKHGlJ0KZs/9qfxKytvwewOeLcNp04faRz+bgpV0ziyv4uV9QLRjn0EW8JIkoJZ1BDFHIZRpLc7QYvPhcddR04vRTMm9b+dn9TfgllpS/AQQPdgHy8c6ibWGmCor4PRD8cJBFtBCJwOBcUh0+gPkkqGGdqfoqHei8vlIhpwcKAvzheHz/xAbQx+H0DZAp8AGOyL0dkeQJIE7/znvwwePoEQYNtgA5KQMNcfMJ5ZRnL5oaJzfKgPRZGJ+CW64nt43JYc+ExdG95WfDwU2VPoiAQxDZ13rr9Pov8YNmDZW2AbapaNojj58Usv8PxAjGBTgFtTDxBCoFgm4ZAfvd6fBF7dBuN01TUE/V5Gp3XklhSbpRpmxca2wQIqNQtDzXOwvxOAllAzx5/rZ39nmOm5BSan0/gaPTyM7QsA7IAlxSk5nAqNtSxl24lulMgWimzoZXSjjGqUMNQ1bNv+v3ltDvhYXNmgtbkRhyJzr/uAB/jptse4PK6qXqwomlGiUV7CpzhYXANPU9s3NtRqlFSbWs1Clnf0YJomXdEQ/xj7hO8caqFj5rYJuLfBb6truTPZddX3uNrM4VgDnfEI3fkC/7q1gOwNUa1ZlMoufvf2RxQrFi8O7GGgJ45hGDhkifSqTVw12PtwegNo32mt5wvL9xfXqK+DzngEgIDfx2snB3DpC+RUg7xWRJObUG0fd9KP0TQNXdf54ObntEfjLGfzhDPp/G6P/1YyzBvT95aJN7t478ZnWJb1jfeSoFouklOL5LQiBc2ksGmyuFGmUCigaRqGYXKoP8b9R1nCy/O9wEcyQCY9PhtOHj3oqfdaFYuE5G2mqq3gdddRqVQYnZgiW3KxaVbYLJbRiyVclkpnSx35QoGCEmZ+cZ34+1euJucnu4E/K7s++NP7X07dURzKQbfb2eB3+vCtrjF64zZT+WYsDKo1i3KlRqlcJVeB9Y0cq2UPqlFD+feV5RfH/jq8zdoJoUx6fDbY3j/46Ksbf8fT9sOyLTuE28fM0iYruo22WcYwK5imiWKXSYQ8hNpiTC9sUH33cuGV638MAhTglefhn+KJGG0B2oH2Mz+7cDEYiXcl97bQGvKzMvcxR48eY2LiY5qSB1hZzbOwuMrrv3l1p/gm/OKX8Aeg9iRYBqJAK9Aa6zl8KBjp+YmQRCTRVHacPHmKsbEx5jeU0rOZuY2fT98Mf8vyePkgXBVnz57tBBLAM0ASSFiW1SOEaBNCeLcnZ2RkxAbIZDJcvHhR/Pry5adtMuba2n6lnD9/fnVLqQdwAl4gBDQB7rt370oLCwsAYmlpiZmZGQKBAFfffJN4PG6nUikTeAjcAj4EJhOQVUZGRnbiYuuKrUZi9+qan58nnU6TzWbJ5XLkcjmmpqa4du2a2BJUD/iBRkD/Gl8GP/9YZg0mAAAAAElFTkSuQmCC'
    $h['text-x-generic/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QYYDQkr4Wx8tgAAAZhJREFUOMu1ld1qGkEYhp9vVo+anCriDSgq/lGStb2bXkQJpD1IYjD2wvpHQQRRPBHaHiwoFAIhB2X360Hczbgb3AmmHww7s7s888477zDwn0rizmg8vAA+HAJT1cuz9+cfd16OxkM9tEbjoca8QnrW1WqF53moKiKCyMOi7H48tpRSrVZ3OBmwDZjNZhlIujqdDqqaeb8X3Gw2KRQefwnDcGf8lPpcsIgwnU5zN6zb7WKMcQMbY1BV2u02AMVi8dkJyYC///iGfzJARJhMJrkA3/cJwzAffPL6lEqlQhAE9Hq9p9VsfbYT42RFEASICMvlMldxq9Vy9zhutVptr2LP85Ic54LTS4w3054wvXQnK758/cybwVtEhPl87hQ3p1T4pwNKpRKbzSaxwhiTqLYtiPtRFLl5vF6vEREWi8XLHRC76vV65nCkfXdWbG/GPo/7/f7zcmxXo9FI1MUK009VdYtbuVx+kaspAUdRdHXz6fr8ENivn7/fZe681GRHwPG2HQGvAAN4gAJ/gXvgD3AL3G3H4fY7/wAc1bAz9NMAcQAAAABJRU5ErkJggg=='
    $h['user-trash-full/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAUISURBVDiNlZVfjF1VFcZ/+5x9zrnn3jv//5Q2I9SZdmwHLDVGoRZTCFDbKhoTbVDiC4kmmj7UxEfffPDNxEQToqCJD1jaPpgCaVRiCIohFhTSzqVlxpbScmeYmTtzO/eee/7ttbcPMy01wUS+x7Wzv/3lW+vbSznnuImjj39DAU/v/cxnn7xxo82Vy/8+cfLE6W9tnv3u8/ft+04YRjRmzxerq60XgJ+cPHH6TT4CyjnHV49GE3F4zwtORu/du/cAh448xm+f+RXNhXP0VSfpZYsYu0akp/nBseNYBxcbs/z5peco7Cso+vFUbIOo94ss6/zozMm81ABx3Pfz0YHpPd9+4jgTExNUKxW+/JWvcf7NO9m5YyezjQsAeL6P1gFZnjM2Ns62rbsJwz18sLDI2Ni4t9y6ciznpbeA3/j/bPx0VCn1lK/26P37vsD01BQ4RxQEeL7PzMwM41u2MDw0wq6ZexDnKPIcEWFwcJhOu82DBx7i0UcPkmeims3k4KlTz2fa98PvDdWPBA8eeJiZXbtJ05Q0TdFaMzU5yeLiIr1ej7haxdcB7dUV0l6KdY56rcbRx59gdGyMVqtFt5dSrXwiTnpLh3UYRt/v7x/3zp59kTNn/vBRffifmJrawX3334+vNZW4ysOPHOLSxbcJKrMDWkSqXzq0ny3jM4hz+ErhUBs3nQMFyrn/qrnN2h//dJbG7AV2zdxNURQ4QAc+eZH26bJIjz319JPPipiPpRYg8vbzyMEjdLsJWZby6l9fptOdc7ms/1A55/ju8frK4cMHRqIwwohDxCHGUuRClgtFYckzIe2V9BJDLzVkKQwPHOKBLz7E6/94jWvX3qXdvkJt8I35Z37Z2qk3x3mtLBiJY5/AE4JAAR5RxSM2GlNanAtRVEizhCxNWVlWjI9M8trf/8bi0qtU+0tqA6usdfImgN6wTa2UJTs8pREnm1Y6nANnHbXqNoyxbBm5F9BcuHiWMIyYPf8WRXGdu3YY+mqjdJOAVnuuCeABiHGLRSH4fnjLP+fAWofvV6nFdxAGdd5rniMI6nx699cZGQnoG7rCp+72GBzYSr0+irUOY+x7txQbY9/Pc4PvRUAHgED3E0dDKCq0169ixWd0eJpAx+ByPF9z1/Y6xlhESnzfJ8/TQsR+aEVRyPtZVoivY58cPC/E82Im7ngAz6tw+erLJMkaK615FhbfAecT6Cpl0aEsN8bM90OyrGessHSL2Ipb7q4neRj0VyvRKEoFKKr4XsRK6xIKHyMGYwQjlr7aGJVoGCvXSZIu4PA9TbdzQ6x1H3xIbFkuCiQKh8iyFYwp8VRJkq6w1GpQGMGYAlTAYP82llpXGahbkt4aYks2vl5FJ1lH7O2KLctr7RsOQGyJWCEv11hqXWBoaCfdTos8u8b2iX0oFRJXxjClobkwz0awHOBIkq62wm2KheV2u+3hHFYMYgxGLHmniRVFaXKUFxKENaQ0eErz7vVzZHmCcw7fDynLjLKU0Dlat4jFspwkWSQ2wzqFsQYxgjGW5dV5TCGUxjI3/xe07uNas4EpBWs3ox3GpFmCsyp7/lQ+yHOsaoAXTxeVx76pV+bn5rZ+cnIaMYKIw4jdfGAz5uKwFrZPfA6xlptbzZicxtv/osjVZeBOpZTSNwOxcL382bO/P/VjERm4fQ/+v7DWv/ROo/j1Zuhy5ZxDKaWAPqAOpB+bdQMxUADrzrniP5iTvZzm6j1CAAAAAElFTkSuQmCC'
    $h['utilities-system-monitor/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QAiACKAIUJpanVAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1gcFDBA7f557oQAAA2tJREFUOMut1F9oHEUcwPHvzM7+MUbiJWoSIo3NHWgv2qcYq0UjCqYR++CTIlVB6pPQStADBVERoSgI1ooFoUa0lvrgU2wK9iFo05akYJtCUptL0+TUxGosTS6X293bGR/WS9ukl4pkn3ZnfvOZ3/zZnwDYf+CrDbnc1Ahr8ORyufSnn+wdFQe/PbBh4sL5kZ07utfC5Y03M/lisdgudn3wvtm5oxspBPML8wSBj+/7NwS01oRBgB8GACilSNTUkkjU8vHuj1DlwPn8HM++e4hsdvp/ZdqSbODDl1pJJGrjicodQRiQzU7zZGsJYdkIYSOVRbpFMnrBAsRVjMHoCEyE1hqjQ74fniG/0LwUsQSXly+Vh1QxnE5JmhvBUhajU6psAgZtNCbSSF0CYwGLFAqFJVguX5Jle0jLQ9gebWl4oqOTdU0CYXtI20M4cZ9le1iug7Q9xib/XLE1K+AYcLk3JWioMwh7PcmmCGW7WI5La9IgbRcsxeTMHD8cH+HU2MwKWC1vGJ/8i9q6BBtTJRqbupj9/TNa1neSvPMYBd+nyplFmpDvfgrRYUCpBMq56cbwqfFpZO4ST2+eQbS9QnbiGO11bRQXB9mUvMwDD31JVd92/s7XoXUEYYko0vSfgYigMnzwnYsIIdn08H5yZ59h6HwD7W3QUu9z/8ZOfhnextaurxHiZYwxGK0xOqL/zCoZt5i3ePCRcOn79FQNozPxvbzj1hBZ/Rx7jkyw++4hntry+TXQq3t3VYaluoUTR7chpERIQd/pJNJSHB7ooeuxfZw8uZ3jUx0cHujBmC/QWkOkMVoDKaSxrw9nowyDY1MIpZCWYiDbiHQc7rsrD8DPvzagHJu3ezdTCv49vCCg5BeBcPXD29PXjHJdlOuhPIW0LM5evB2d/4Zzs/Uo5VAiRGlNoC2kJZGWrHyPXde90iAlUgggHjQ4uY6e/nMM/ZYEFU+GlCgp4xE6/t2rqqpWZmzbDqlUY1yEFgosUrgmg/eGPWC4YhFKpRpRSq2Eq2+uZl/mUebm58jn5wn8gCAM/lNlcxwHKSVSXtkSkcm81lF7W6J/rQr965nuYjY7vkUA3gsvPv94uvWe3rWAe3sPbT3648CRcpH1gHqgBkgA7lWxbgXDX/Z+CbgM/AEUxbJg7zqAVwEurtb2D3/ARSNVlTrEAAAAAElFTkSuQmCC'
    $h['utilities-terminal/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsTAAALEwEAmpwYAAAAB3RJTUUH1gcEDBYEJx6WfwAAA49JREFUOMudlU1oHVUUx3/z7n1feTGBRCwaF6IYdeMXXViKLUWk1VL8WFioVRBLurC6EBSXERERCqLoSupKKQgGBV0piggt0bY0SdOCLUlaYrtJX/Px8mbezL3nuJh5k/eSgLUH3txz7533m/P/z713gtHR0VLfYO0TEb9fvO8REUSUtPWoCF4EUUG8ZOMgIqhkfU1bVEOBsYIvHrH9g9XRoaG7X9u5fVe1Uq2yIZRNQ1VQbbeKqtIMw+qPP/1wcGJ6omGTODn85Lad1bOTp5mcnAICAIKANA8gyMb+K79/+D72PruvMn5q/JCNE9/TU6sxff4Cx7/9miAIQHWtWFVA88JVtUtK2lVEPYcPvcWjD29FnO+13jkAjDGoCO9+MJJLU3RNKm3Jmbco6Nr8px9+gzGGVhThxWOdT8HWWur1JU78froDqjkMQBAyYzvmwfuE6wuLWGuJoggRxfo22BhqtQr3PjCUw6SjIlVB0XwVhOEKjXCRZtgAn2CKgrWGMApTnnM+tcJaFm8s89fJqbzS1EOPCigZMGqwGq4gXtrvFoDmSowxljBsAop1LsmsMJSrJUbfO8rPf4xxae58CpNUeqO5zFKjTqnoKd/Wk6+GdlIq27TiZmfFqhhrWVlaZf7qHAdffJN/rl3m46PvMzt/kajVxLmkA7SOCzRXY6xtVww2SRK8F6wxFEuGz499hLVFRl55my+/OM7u/Y9QqxSBYpf0zk4AFEsGYw3Oe1QV65wjcenTlpcaHHhhhKd27OXU2RPsemYrC/UbdGyFLljnYBQmWGNJsuVrnfMkcYKxFmMLDN15D2+88yoX/j5HANT6Kt3Sg24/2l1r04qjZisDJwlxHGOtIY4cLx14rtvFdb5usCOLOHJYa/HepVZ4cbTiFtZYCqZAsbzm5cWJaxsOn+HH7lqnIL0UTEAQBHgvbSscrVaLoBCAwtWZev7Hnt4yNxtBIUg3j0/3hRURXJIwN3eZse/H0kPoFkJVmZ2do2xLKRglWri+UGmurPLbL7/eNOjx1w1njnlmrszQ39/HYP/tVCtV7tiyBRHfDPY9v+er4eEHX9799J6SMSb/SnjxubT0fFB8O8/n2vcpIp4kiTk3PZVcmZ//LhgY6H3oie3bPitXqjvK5XKp4zje9DOiunkO4JyPwyg6eWb8zyMBMAgMAH2Azd7z/zVas58DloF6AJTS/ZpDuUUwHfDkXxDETBAKw6KtAAAAAElFTkSuQmCC'
    $h['video-display/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAANDSURBVDiNtZXBayRFFIe/qup0Tydms7qBjQgmmw0R9ezFmyvYrM5FEPwHvAieBW+CB0/eBfG2oKIguWWOrpKjLKys62YQk11NgmacbCZV3TP9qjxMz0zPRLwEHzy6q6j66vdePV6pLMv4PywCaDab74vIRyGE+CIwpZTEcfzp1tbWeyrLMprNZvfmG68tLS0tXUhlv+jzzdffDhqNxuUIIISQpGnKm299yfxSmFocpoeEAIow/s9PFV998TZxrImTGKWUt9bG0dSuuYKr63Mo1Cg4lBqFOTtWEGD/QR/nBrR3f2V1dW2MGoNFPKWAdSVKTQDn4EFNHVL0BYAXXnx+SmMFDsO4gqKQWZWhBgOlAoPS0318xnH3FDleQMTz0917rK3NKA6AJxC0phIwJk+UQ9EvOTo+wbo+IQRAEesI74XN5zYwxkyDnXUEH/BBUQjTeazscc9x0ssJQRPFjfG8cREiws/3fmF9fZ08z7HWVmDnCMFD0Ay8ItTyKuI5tQUiCjOXMmtaa0SE6xvXSJIE51xNsXNVKg39oMdpL8UzKEFFCVF0jjlcZjwiJbsP9rm+sYG1ZxRFfwi21g4rUxsGTPKEgcj8O3BkpSkQ8axee5ZGI8G5HK31EJzn+ZBjNCGe/2/SrGJd4r0gUgIK6yzloJwoBsWlOcPf+71zmxsNQyMx5LmQF5OyUUAqgTgBEUEpyF1Or9ebKFYKPvn4JbyXGawiXZhHG03wHndma9jJx/uAQlUiq8srpSw6x51GmqYYff6Wyr4AwwOjKJlSXLdOp0NRFFpr3VdZlpGm6QdlWX4oIhdum0mSfGatfVeNGn2r1VLAHJCmaXrp9ebN9o0br8Sbm5sYYwgECMO69cGz99se29vb8uOdO6+277fbgAMsUGRZFupxN4AFYME598TBweHn392+/c7ewz2zsvK0Xrm6gtGGw6ND/jg4CI8ePpLDg6Od9v22AZaBXiWsB5zVwVOdd+eHnVvLy8u7V5avvLy4uLjx5FOXnzHaRJ1O56+Tbvf3brd79+joz++BorY3AAMAVX/zWq1WVFcOJDPjCMhHIVfugNNqLs+yTM6Ba7muuwF05QrwjBrisFQC4LMsm4r4H+b5lXPbeL0bAAAAAElFTkSuQmCC'
    $h['view-refresh/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABHNCSVQICAgIfAhkiAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAATmSURBVDiNtZVpTBRnGMf/7zszO7uzSzmWW+QQa5GgFkWoaBuPmiatMWnaEIKamKYC1k+2TROTJv3SNDE1adJaFCQ1toCkNGm1sUdiPEqtCgRBWwVCPRAWAXGBved4n35gIRx+8Esn+WeSmWd+85tnnpmXERH+j40/S1FZWYv0LHUb9jdnl77bkgAA7GnGJZXfrlAU9SMwbDVNK00QFIkzP+ds1BJ0QZBoERT4o6O20pi55qV9p1MEp79MC1s76ysezAMzBlb6XnM9wMpffnGpbWVOsuxyquCcQdcNBEIGHjyatG70egIj4wGJMRz2c+ULl6Rz6LzdEmIFMZHVUbtnYB5444Hmk9lpcWV7Xl+tRQwLE/4wYjQVmqpA4gDjDKBpA38wgkud98PX/x7SScCzqTBr2a3+EWNyIph37cSuQXkGWlT1XUmCS3t7e/Ey7euWdjHmDXLOAWEREYOZ6naFSgoynIUvpEpEQMggbF2fay/Kz7D3P3wS82pRFuvqHTZ1IYl5L88uK9XPuVRn/ZlOmgoYzGFXwpYQ31+rreAhjhTPiH/7uda+Hz79pjXY1jNMTlXC0HgITwIm1uenM0XmsCwB2R6eDwbDawPDk8wdF+Ndnp16Q9dNLyA+B4CbNRXe9vqKtis15eWGbm38/Upf+4kfO4LxDo7MJA2Xbo1CkTgsIVhkoTEJqJpDHcrMSK6N1ewNYLzPIpt34cS01VV06YZ5aCqgSzEOBUPjIQgAdoXDsogpQhYAMNtjS4hgosvxZYzD/rOuq48pwk7FLE2eWgguqmpcpcjS2eq3itSkeA1piU5sLkiGqkgwBTGbtQDsSEvPOYvL4szeNwQAoHLFovkuqmpIY8R/syzSjra0R0gQiADC9F4IsulWQABzPpDiqqYxBrgW0QAQwce42P7E5u5x+UYcT6sBAIWgtp/aO0oEkuccj2v4ZIdskzkABsaAsG7i47rWyP2RyfevH9/dHa2LTNvXKUC8VlpQGHbH6PHd/z4sHRx9XEeExHmtABGz22RcuDUCBkJpXhKazt+JDIz6jrYd39Ww0E4WzhRJFcdUh++nybBImvD7q2yybM2cnzNu05aGKZCR6AQD0N0/RpyxVcXvNC9d9NwSnrMssWHSF9x9+97gh75AOJtx3J298awwiDEAa3LiMDgexJCX48iBLfam8z3bzl3p7ympbvpKWNQBYgNcsWQi6YhDVeJ67g5ttikSuWM1wzsRql8EnpZmCIZ05C+JRcS00HnPi1cKM6Xi/HSt487wB57HvrBnzMfGJ4JOycaQ4taQl5OMxDgna/ylK6yZeuMiMGeM3X80hUM1lyY4A9+xablty7osuzdgwiKgMC9NLrBSXYxN988QBNMUmPBH0PjrDb9lGAcvntwbnpUkIjDGpPWVDUas0xbo77q4w9Nx5lHulsqd7iW51aufT8vIz01RMlNjmdNhQ8QQMEwLkwEdXb0ecfXmQz04MXK4+/TBGgBhAGEi0mfA9nX7Grx+z+2y3nOf/QPAEY09fe3ONSkrt5UrWvxacKY6VcUIRkyJCBAR35+jfa3HBq42dQMIRRMkouAMmK3efezNmw37LwOwA1DnRIlGkpxuJSGjICHoHfYGRvu8APToXEeiUB+ACBHRoqWJMSbNgc1EBiBh+jdvRWNEowMwiciay/kPKWlcmnLc32AAAAAASUVORK5CYII='
    $h['x-office-document/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1QsODQUmvoqD9QAAAhtJREFUOMu1lU1rE1EUhp9zJvWjqYWCJoQsxZ3iSm3TxIjaQn+H/6EiVBdqJMaFP8U/4Cao9ENcifixMNJGmjhiilIjJpnrYm4mmUywE6oXZrgf3Pe8973vORf+U5N+p1wp3QVuHwbMGHPv1s21O6HJcqVkDtvKlZLp4yVGo9ZqNRzHwRiDICCC2HNJ0A8mEJ8p2Ww2hBMB9jf7G9c3XkSEk4F6QcsvXo7M/RU4t5BH7bh/RlWxjC1bYUyoA4AfP/0a69JWVzLxgFWVnucBcPF0j6Xz07ze+caH+skIwLvddkBkuOnoxMtXW6GF40c6HE3MMpc0oeA/d9/i/d73xxoD+NKFeTKZDH0rNPfmeLLlsvn+VCBT263hdX7Rdj/aO5V4UjQajcBirU9vaA3pjunR/dEAwDk2C0lQ1Qkuz/hA9e3PA+9aB3i9Lt1OG2P2mD57bqzGibF5LoKxuk2dKUTWHWAqZO8YwBub6yzm8gjC6komOIEIlpmELKmqmDg+XpjPkUql+NJsUn1eHaSCDGXyoAPA9avL8TR2XRcDFAtFEA2yL2CO+hYTUNHAQQdq3CdTfWYZS7jo9H9L15b9tYkuT4Ri4Qoi6rNUsUx9lqo6OAUTMPYDqF90RFBb2UTEBrEOFMZWoQhwOp3+J09TAOx53v2Hjx6sHQZsZ7t+I/LmjQSbAU7YbwZI2rriAAboAG2gBXwH9u24Z9f5Az5kxfNmorimAAAAAElFTkSuQmCC'
    $h['x-office-presentation/22'] = 'iVBORw0KGgoAAAANSUhEUgAAABYAAAAWCAYAAADEtGw7AAAABmJLR0QAAAAAAAD5Q7t/AAAACXBIWXMAAA3XAAAN1wFCKJt4AAAAB3RJTUUH1gELCzcCkI7V2gAAAx9JREFUOMutlG1oW1UYx3/n3iRLuOk6RAZF0kyxXZMmLrt13TrZC8iKIJN+E4lO7Nq5obVlH9Qxpl/W+jI3tBO1L1bQKWxdx6AwGE7cFzerbDDBZqZfkhZtwKxM9CZN702OH9rUpmvayHrgcOCc8/ye/3n4n0cAPBd+9ohlWV2sznhh8OzQGRuAZVldfT2fE4/H7osYuR2xhi6c/wqYBTscjt7Wl/cfWAW1NmAfgMjvvPt+p9z3/EukUilURUEAM+k00rJYU1YGQqCoKkIIhJgNW7x+eeYL3nz9qMhnKExpszFx7hwPXr9OVWUlWBaxWIzJ+no84TBOt5vo2G8g/4tRFPD5AvdIL4D+cesWWyYnWeP1YhoGGcPgAZudsh+u8WM8Tn1nJ1WPVpPL5QriVFUtDnY4HExFIuRUlXQiQQaLK081Mvh7DdLK4Lvaw1YhllQcCtUVBwM80tjIpb172azrsPth1jbEeOjiev6+OYJvVy12u52ajT6klPP1zte4KLi8vJx0Ok1Fdzfnjx9navAyxjWTO7HH0XWdXS1HEEIQjUbmYwKBTUgp0TRtecVOp5ON27ZRNTxMZnqarGWh2my4XC5yUiKlxO8Pzrshr3xZxQCRyGhpjhUQqA2WDvb7a0v+DXlnLHbEkuDR0V9LVhwMPIaiKEW/YMFoaNi+Kp1oIbj3vRNd99svev/X7faOtgMnT35gtne0lZxYrACsME3zGY+n8jNfjZ/vr34HcOmjD08/vRJYWe5wZmZmx1vH3g4lEpN5KHV1W2jvaLuyElhd6gVtr72yR9f1xkMHD+05/XF3s2EYhz/9pCccDAYSyeSfr4ZC+i9er+fFkZGfvin2arFIva2ltfnJnTt3v7PBu+GfoQuDTxiGcbi/b+DrubuypbU5rGnaqerqmvFkMmmfmIi39vcNfAtk52ZBKZQ5hzgy05m1N278vGkB9CxQBqwD1vX3DQzfvfvXG9Ho7cqpqWRFKpV2Ag5AbWpqchVTLADV7XYLTdOEy+VSFUWxA05N03LZbFaappkbGxszPB6PEEJkx8fHs8w20dzCUvwLYKQiUCspn+8AAAAASUVORK5CYII='
    $h['applications-accessories/32'] = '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'
    $h['applications-development/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAACDVJREFUWIWtl2mMXlUZx3/Pufe+28x0ti7TBUoXWgsRZTPa1pCqkVg+FIxg5INQxGBAMSgmiAEx4YOJEE2IH5BEKCQgTUBDYoJEWbqhrJVaaWmpTKFD22lnpu96l3PO44d7ZzoDxRT1JOd9z3vee+7zO8/yP/cKH6PteITlitkYmGi993ap975LJGiLMWMi8pZNk9/ZMk+tu5pjp3tPOZ2LnnuQvnIQvRhWBhYvWnV12DNvTVSqLsRE/ahPcdk4SXOYiUPPdd7f/2TVpSc2rL2Wp/4vAK/cT5TUoj8uufD2dXOXXRNqdhjvRkHbqG+AAiZCpAsJBlGZw64/Xd5OGgeuWHMtz/xPANsfZq6R6InFF/zg4nkrby3b1nOgGYIUKz2oQzXLu09I4hJR7Vze2nZjpzWx9xeVjr37ohvIPhbAjs1Uic2PJCj9cMmFt9fmLL0ulKAL23oB8IhIsVABO2Xcu5jjI7vo7j+HSv8aRvY8kBzZs2nMZ/F9n7vG/1wE/aCt4FQA12+IHhhY9MXvnrPu0VpX/0rjs3eRoBd8G8EhEoAEiDE5AwrqcVlMa/w9qj0V8IfoG7o0nL/q+z2d1vAle7ce4Le/9y980Jb5kNs3saFUm3/V0s/cE6k/hkvexvsWuAnEVFACVAVVxXuHqkdVUYU0aaIIYVRGbQOX7AU3zJKL7gxrPWfdtu1BPv8fAXZvpiQmuP/sNffUvDuGt8dRAiDAuYliLHgF9R7vHV4d6vMwJO0TVLp68zkgiOajEpI2t7F89T1VE0YPbd480+szACZi852BMy7pKXevwMbvoOjU7tQloBmqAnrSsHcp3md4b0k6dSpdfai3iJRAyjjbJG3vJCgJc5deMX9hHFx3SgBVRERuW7DqppqN9xeJVSSYpnjfxtt6Mc7wPp3WE5xtY4wggeBdimLwro5t78b7jPb40wyt3FgVkZ+qnkz+KYDtj7Cm0nNmT7lrCVn8Dt4neB/jfQfv2njXwtk66lp418nnfYx3Cd4l2LRFqVqb+q2aYdNDJPF+vE8Lj7aYNbSmb/tDrJ20G04ORM035iy7rCtLDuJdG1FXdItIiBAURZtnvKoFtVMaYNMWYTkswBKMC8jScVzWKjbRoVPfwpyz1tdOHN62EdzWmQCGS7v6L5AsPojzbYw6RDPEp3nJSZ6AOYADcgjVDNTifYx4UJ+ApmQaY9M63rVxto53LZLmG/Qt+IoY0S/NCMGOTZwflYfOqvZ+mrSzH2+bONfA2Wa+2DaK7zrO1nGuibP5/962cLYBxDjbwrkmNmuSJsex2XGy9Cg2G8e5Dml8CBGo9Jy78IUHOXvKAypy58LzNpr2xPNk6SjGlBApISbK3S8GMKh2cNkxRCIwpTwsaK4FPkF9B+9aeN9EbROvKaqTcu1RdZw4+jhDK6+i/dLuO8B/Mw+B8oXu2Wtl4vAD4FLURIgp5cZNgMvGsekI3k6ACKdWcAVVQPGqSAGWh8pPgbQmtjC0/EqD6mXTckArpdJs4sY/CMJ+TFABFOfq+HQUxbFo5a8g6Ed9C5e8h8sOYbMjuHQUm43lIXEtbBpz6P0WC+dXUTzodBAHLiOIelDVWYCEBfuY952hcm05jeN/BjFTbhcRwNCc2MLYyGNFxuYekJN7n/ahtNspzpFXy1TVeBRPpbYCl02g0ARKYSFCu9LW/qHZi26gMf4s3saAFBACIth0AufahVmZEQSd9okqxlicc4VhBXzBHVDtOY8sHsE5hoGSAegk/LV+9CVngirzFt+KYIrkcnmp+QxvxwuRifGug5vWvesU8zHeJ/k6n+UunzJuqPaspFRdTNYeoZ2wGzAG4ESDnSdGX49tVqdcGWRgwWWYIJqRYs41TpF4p9fEhNRmfZKoNEhYXkCncTCrN/gnFDqwZQcv1Y+8FmG6iZtvUIp66e0/nzDqmbqJt83/yngYDTCrfy1ReR4iEVFlCfXRN+3wEXYBzgDc9yQTWZa93R5/BWuVLDkMqpSrC6h2LSEIZ+E/pgfCaIDu/tXMmr2OIOpDJCII+wnCATrju4OH/8BOIJuUYjs2zqax957/2byzv1aeGPklxpQAQxDNolYayBOoW7BZPVc/3y7qPo+vBFXCcICoPJcVfXPp6p5XCJAFHCCUuy+gNf4qjWbzxd0HaAPpJED21FYenzP4lzvmf+L6clhaTJYMF4eQIBIgUqJcPYNyrYTIpFBFoIIEVcSEwOR5AZMPrGiA+gwjEdXetezb/r328Ai/AVqATj6d6M49pFd+mT7sgfPnLb85jBuvgPqTcmzCwnA0DaCEMdViXJ6CysFNXk0iQEDX4Hoao9v00J4n9n/1Fn5MrgMzHo/swRFeXb3q/avL3bXewUXfEpuN4F0dIxEQIibCmAhkGsTkuSHlAqjwjOTHdxD00z24nqxzhH3bf9J49mW/4fmXGaYQjnAagG59neM793KFyKZn4sZI3/yVN4XGhKSdvbhsFG/H80NHXR57EyKEiKlggm7E1DCmggRVjOkiiGYTRIOMvvOQf/f1+5r7Dviv3/VrdjIpDpz6VJG7bmTZmk9xd6XM5d0D57j+havL1b4VQbl2JmFpABP2FDsOYFIti9NO8XjbJmn9ixNH/2aP7nssa9XHtu7eyy0338ubTEnmRwNMttJ5y+j79lV8dm4/F9dqnFstsywQekxUrpZKtaqRqCwixmMQgtj6NLFZ3LFZYzyO9e1Wm9cOHubpW+/l74A9lZHTeTktAVWgDOTJkHfDzPPIk9ebBTLyLO8Ucx/ZTuvteNq1wTSAoIDw03pWAPiPuMeH2r8BFSWyRUdlGNMAAAAASUVORK5CYII='
    $h['applications-games/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAACARJREFUWIWdl2tsFNcVx//3zszOrG2wWbvYu15eXr8dhypUCQIpjUMeoLYoNBHiQ1toJMQnPpS2xAWJrkqrirS0SKRqqVQFiX6IaAkF1eVhoTZ8SGITY/Gw14tZP8D4sXh3/djZnZ25904/4J3u+hFCj3SkeZw5/9+Zc++dOwTPaMeO/fJFDttHBFKQqE+W5U2KJG02LauaEGJTKp348Y9+2vpV85GnBQSDQVnTaINNpQ2qy3VQ09x1q/yr6NDwEADYlZWVpLqqBoFAALKs4PyFj/XhwcE977136O/PDHD27Fmpf7i/QRZkg6RImyRZ3swZq6n0+a3yigplYCDi2vODdwEAlFKYpomJ6ATC4T6EQj0oKiqC1+tDb1/P9eR0elswGEw9FeDUqVPK1Ez8gKIo3xeC11T6/FZVVZXs969WPSs8UFUVQgh03uhASXExqqtrYRgGCCGQJMlxSinS6TQejY7gbs8dMTAQsSiVejm3zgvG29Np9kUwGGQLAH534rd/rK+r3/PNl1s0t9sNIQQ45+CcgzEGxhhs28blK23Yvn0HJCqBsQV58oBkWQYA6HoSg0ODvDfUk3748KEkK/LnzMpcYCDth35yqBcAZCH4915/7U3Nsiwkk0kIIQAAtm07yTnniMViKCwohK7rC8Rt24Zt2xBCwLIsB0iWFdTXNUjPNTUXAUBiKtEyODiw+dbtW9bx3/9mjJnGtykhxKCUgnMO27ZBCMHk5CR2796N7u5uAEA0OoGamlonZr4vBiSEgGmaSKfTmJ2dha7rcGtuPN+83vXD3e8W7njr7YBLLfgrpYR2p1IpSJLkJNi/fz8uXryILVu2YO/evQjfC6O+rtEBWKz6pYCy1zjnME0Tuq5jdnYWq1etJoxbTZRZ1ifR6ISQJAmEEJw+fRqXLl1yHj537hxu37kFr9frjIenic2/P/+cEAKLWZAlKUKFEJ2DQ4MGpRS6ruPIkSN5Sd1uDWVlpVAUZcHge1aYrMuyjLGxUWEx/g+qKFZXZKBfoZRieHgY09PTeYkCgQCaGpsX7f9SgkKIReNyAUJ9IYMJcZkeOBCMJ5PJOADU19dj06ZNAICioiIUFBRg+1vb0djYlFd9NpHZ0wP9ww+hf/QR+OTkkoLzYWRZxr17YVJaXNopAwAl9GYqpW9zuVxoa2tDOBxGRUUFNm7cCK+3AqWeUqRSqbzk5s2b0E+dAmwbthAwP/sM2q5d4P39IG431FdfBSkpcUCyJssydD0JW4jOffv2WTIAmJb172g0+obfv0qSJAkNDQ2wbRsvvfQili9fjuw0zU1mXL4M2zSfANg2eCwG/YMPHKB0ezuWHT0K6vHktUpRFEQGIhazzHMAQAFAgHVFBiKZ3KkIAK0/a0Vz83pYlgUhRF5veTQK27IgTBO2acK2LNim+eTcsiAeP0ZmbjbltsPlcqG39w5jlFxzAAhXuiKRJwMxa4QQjIw8xLo1a5FKpZwVMmvU788TXuyYx+MLph8hBI9GH6WzSzEFgNbW1ulUSp8UQoAQ4hCPjo1i+fJiGIYB0zRhmiYYY+CcQ926FSKTeVJ1Og0+MwOWSIAnEuDT0xCpFNSWlryZ4XK5EI/HAeCaMyaciqh0I5VKbZdlGUIIxOIxrFmzFowxp/rshwoAsG4d+Nq1SJ85g/lGNA3Ljh2DqKkBOEf2zSqKgt5Qj8FM84Kjmz0wzMx/oo+jnFIK27bx4MEwGuobkclk8nqYa8sOH4ZcVfU/YVmGe9culF6/Dm3HDmcJzo4hVVVxt+cOIcTlvAEHgFC76/79ewYA6LqOBw+G4a/0wzCMRT84AEAKC1F88iSgKFC3boXnyhUse/990IqKBbGUUjDGMDs7M3bw4MHxBS0wkuzm/ch91+uvvQnOOfRkEpqmIZFILCqefStSczPKPv0UtLx8yRgAUFUV4xNjthD2P/PAsgfBYDBpmpmJJ/2fRH19A0zT/NIl10myiPj8GE3TEA6H09xm/1oUYM46ZmZmMDExjpraOhiGsWTCpapdLI4QAlVVcS/cJxlJ65MlASwrc318fMx69GgEK7+20un/VxVeylRVha7ryDAzNH+jmgfAQW8MDQ2Ys8lZZ4/3rNUuFqeqKkZGHnLO+Mfz7+cBmLp5KzI44Fqzei06Oz9HSUkJfD4fPB4PCgsLIUnS/9UKTdPQG+oxIPiVLwUIBoMpxtloyytbMDo+hpN/OIFz5/+G+5F+EAKUl5fD6/VixYoVKCgoQO7SnSucJ0ApZFnG4PAgWbeutms+gDz/ghC8I5Mx1mx9YxuSySRisUmMT4yhu7sL8UQcNTW1CFRVo9Lnh8fjAWMMhmE4Ph/A7XYjkYhDCN6xc+dOFYAJwNlc5AIQAK744/j5K1cvfevt7+4sLC0thaqqUBTZFkJkUmmdhEIhGuoLpQghLkqoUldbL2pr61w+rxdlZWUwTROZTAbpdBqZTAZutxt37t62Hkcn2wEUzQFk5lzk/ppRACoANfiLnx8uKND2AYQKIYamphLdY2PjfX29oUhHxxcxAC4ArkAgsPKFb3x9fXWg+oXi4uXPuQvcUkN9kxSoCigVFV5omobp6WmcPvMX49rV9i1tbVcH5gAMAGkA9mI/p0oWJCs0dy3r8pzTOScAbAB2S8vLqxqaGjf4fN5XFEV5XpYVzpilTE1NH/31r479aU40k9uCp/0dZ0XkHHEpx7MAIscZAF5VVWW/8853KjhPx44f/3NsDnKB/Rewhy2Xv1Zg4AAAAABJRU5ErkJggg=='
    $h['applications-graphics/32'] = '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'
    $h['applications-multimedia/32'] = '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'
    $h['applications-system/32'] = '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'
    $h['camera-video/32'] = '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'
    $h['computer/32'] = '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'
    $h['dialog-information/32'] = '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'
    $h['dialog-warning/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAABSZJREFUWIXll1toVEcYgL+Zc87u2Yu7MYmrWRuTJuvdiMuqiJd4yYKXgMQKVkSjFR80kFIVJfWCWlvpg4h98sXGWGof8iKNICYSo6JgkCBEJRG8ImYThNrNxmaTeM7pQ5IlJkabi0/9YZhhZv7///4z/8zPgf+7KCNRLgdlJijXwRyuDTlcxV9hbzv8nQmxMjg+XDtiOEplkG9PSfkztGmTgmFQd+FCVzwa3fYN/PHZAcpBaReicW5xcbb64IEQqko8Lc26d/58cxS+/BY6hmJvyEfQBoUpwWCmW1FErKaGWHU13uRk4QkEUtxQNFR7QwIoB4eiKD9PWbVKbb10CZmaCqmpxCormRYO26QQx85B0mcD+AeK0xYvHqu1tNDx+DH6gQM4jh0j3tCA3tGBLyfHLuD7zwJwAcYqun44sHy51nr5MsqsWWj5+djCYdS5c4ldvUr24sU2qarflUL6qAN0wqH0vDy7+fAhXZEI+v79CNmt7igpofPVK5SmJvyhkJBwYlQBSiHd7vUWZ86bp8WqqtCWLkVbuBAhBEIItGAQ2+rVxG7cICMY1KTDsekc5IwagIQTmStXis47dzBiMfR9+xCi+wb39s79+zFiMczGRjLmzTMlnBoVgLMwyzF+/Cb/lClq2/Xr2AoKUKdPxzAMWltbiUajmKaJkpGBY8sW3tbW4g8EVNXrXVEKK0YMoMKp7Px8K15Tg2VZOHbvBiASiRAMBgkGg0QiEYQQOIuLsRSFrnv3yJo/HxVOW5947D4KUAa57qysvNSUFOVtbS32rVuRfj9CCFwuV2Kfy+VCCIFMScFVVET7/fukJidLm883rQy+HhaABUII8cvUNWt4W1WFcLvRd+5MnHl/AOjOB+eOHchx44jX1ZEdCqkSTpaDbcgA5+GrpNmzc9ymKdvr67Hv2oVMSko4cjgcKIqCoijoup64EdLpxLV3Lx1PnuCVUrgmTfK9hV1DAjgKqlSUk1PCYdl25QrS70cvLEw4SWS+04nT6XxvXgiBc8MGtKlTaa+rIysnR1Ok/OF38PxngAzY4VuwYKL99WvR8fQpjj17kLqeiL6393g8eDyeAWBSVfEcOkRXczOOaBRvVpZuDPJEDwD4DVyKrv+UlZurxSorUWfMQC8oGOBcCDHgC/Rdc4TD2BctIl5fT+bkyTahaXvOw8RPApiwd2Ju7hjZ2EhXSwvOkhKQcoADgIqKCioqKgYcQW9LOnIEIxZDbWpiXCCABT9+FKAUxtm83pKMUEiLVVejLVqEtmTJB50LIdi2bRuFPbnRd7232efMwbVuHR2PHjHR77dJXS8sg5mDAihweFJenmrevYvR1oazpGTQ6IQQaJqG7ClI/dd655IOHsSyLMSLF6QFAib9nugEQClk2Xy+orTsbK3t1i3sa9ei5eQMGr0QgvLyci5evDiocyEEtsxMPNu30/nsGRO8XlVzu8NlkNvrV+0T/fHMZcusrtu3MeNx9PXrobUVq8cYQrw3TrRub1h9+v573Bs3Ej1zBvP5c/zp6dbLhoaTwPy+ANKCfF92thq7dg2A6JYt/fNlxGK8eUNSerryHEJHQT8K8V4A5ztojty8OeaLzZul1DSwLCzDANPEMozusWFgmWZ33288YK3/nGlixuM0v3xpWfDX0Z4i1VupXEWwIgRnJfhGPfQ+YsLr+7DzNFwCuvqWyiRg7DSYoIBu9smPkYqEd4AwIN4ITUAL0A4Da7UC6ICdEfy2fUBMoAvo7GnWKNoemfwLcAuinuFNL7QAAAAASUVORK5CYII='
    $h['document-new/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAAA6dJREFUWIXFl0tPW0cUgL8zc20Mxi4QTCAlm6pS2WTRDRWL7rrptn+ABbv+iG677IruKvUP9B9UaqUuKqGGRkFqQyLikhIIuDWElx/cmdPFtZGx78O4VD3SaGY013O+85rxwP8s8l9sqsoYJ4UF8m4GF4wDYMMGbVtnqrkvQjsRYH19/bNcLvetiJSMMRhj8N7jvScMQ5xzsX13PF54y/Q7x0wWT5kYbxAEV3jvcc625udqX3/80cvvkMZzKVEDCPoBrLXfrK2tlUQitjAMCYKgY5n2Wao3x/oG0d8Q3QHdA60hNKI1KY798OPF50iuivgJ1dZjEeoDAGEYTokI1WoVEcE5R7FYpN1u04Xq76Nxm7zdIh9sE5gdcsE+VmqoRBEw0mbxweUYFB6hwJm5VG38PADQtUpErlvvPAnAyhGBPSSwB+TsPtacI/YDkHudL+rMVbZA8kvgz8HXOJ98MQDgvY9VmAYCEASnWPMWI3Ws1BC7BLKEmMXoW15jc2fA3w/B7oGpIM37qQDDeqLrYpEmRpog4yAziHkI9sPOxoKYlyDlHHpVRmQCb0uxAHFhiHN/L0BSaKJCu5m812LlagDAOZeqPDEPpIBqAaWA+kvE1KNKcN2dX6P+L9DTENwZqpcEbrAK4gCS5jetnUGZRpnFU8f6V5HdcthZP8Zd/QG4V+AOwNc4ab0xaQCbm5uxAHHNcx/lAV7fxflFnC+C2wb3pNO2OTxqgra20XYV0Wcyz0WiBwCWl5ev6z87FAU87+G0Ef1Yiyiz4KN5kCtT3X3M0vutp9B+SrG5BTEnoXMOVY2sumVJKhWcPgImUD+NkRMgArAyxYud3/n0E/cTxeaWSJQdqR7ol2FyAmZxTKMc4zlC9BwkjzcL/PLr98jkxZPePYeugizlN0svQKmgWommCsoEl42BlBsOoNfCrPJMElW9DmkmQP+t15Xbng1pt2ciQBiGsUqzgOIA+mVoD8QpzjoHRgVIPIgANjY2MGYwcYYFNMZk5sbA7mEYXsdqZWUl9WJKUpzkoThJDUH/1ZzmifgzIVtSQzCM0qy1LJjYKkgqw1HAusd6kozkgbuUW90FWTKK50YC6K2MLBBVTQXrBygbY05VtVwulxGJ3gVBEPzrvADI5/NnwDxwDLT6AUpAZW9v78vV1dUvRDoviruT5u7u7lfAAmCBA8D3+nAMmAPuAVOdub0r5UTGXgB14E/gHOJfx2NAodPf1evZAVdEbm/R8z/9H3wxyNYpdILJAAAAAElFTkSuQmCC'
    $h['drive-harddisk/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAABDpJREFUWIXtls1vE0cYxn+zs44N9tpqClSy6yhtqEEJt0jpAYQiIkKolEQVSQ+IFioo/Rt6y60HcuqtZ849c8s/QC9wK1yKFCEUJGPZu+v98Mz0kp2uv4BK3MorvZqPHb3PM887887CR/u/m5g0ubu7e9YY83uhUFiVUjr/NagxxvaVUipN0z/CMPzh0aNH8ehad1IArfVvt27durK5uYnjODbgpDbz0XHO5cOHD787ODj4E3jwTgJ37twp+b7/9fr6Op1OhyAIEEIghHgr0LT5SqXC9evXOTg4uAfsAyaPNyZvr9f7dm1tbVZKSRzHFItFAIQQuK475I7jWHJCCKSUdg6gVCoRxzG1Wo2lpaXWzs7OlVG8Sfm9u7Gxge/7pGlKmqYWMAtsjEFrjdYaYwxSSlzXtW3mcRyTJAlBEHD16lWMMT+/lcCNGze+PHPmzJVGo0EQBEPAGaBSCqUUWmurSrbr0ZRkivT7fVqtFpVKZXtra+uzqQSEEPd2dnZEGIZW9jxo5saYIcmBIUXynhFL05S1tbWZQqHw40QCq6urrhDi9vLyMr7v47ouxpgxcADHcZBSWoJ5wGw8BOI4hGHIysoKwP29vT1njMDs7Ow3ly5dqhcKBaIownEcu6ssaAac3/XoeRi9qkIIisUiaZrieR4XLlz44smTJ+tjBIQQP127do1ut2sDZCSyfOZ3/TbwvM3MzNh+v9/n8uXLSCnvDxHY2tqqnzp1aqPZbBIEAcYYgiDAcRzK5bI9iHnAUXUmyV4ul5FS4vs+AHEcs7CwQLVa3dzd3W1YAq7r3t7e3nbDMBwqOEEQEMcxJ0+e5MSJE7iua9XJwPNySykpFotUKhUqlQr9ft8qmn1XSnHx4kVXa33XEhBC3FxeXiYMQ+r1Op7n2V1FUUS73abX66GUsgCe51GtVq3XajVKpRIAvV6PdrtNHMc2jud5zM3NoZRiZWUF13W/h39L8Vee59Hr9Xj58iVaa3vQMstuQRRFY3nOq5C1o2+I7/sEQYDWmtOnT6O1PpsnUEySZKzajbb5PE97oPJrR79lKXv16pXt28doMBjw7NmzsQCTisukufddC1Cv1y1Zq3PGCODx48c8ffqU58+fc3h4yNHRkX0Z4zgeqoZZ4Ha7TbPZpNPp0Gw2efPmDXNzc3Q6Hebn5207imUJ5OWSUk7M8zT5J32blg7AVtSpChSLxbFDOI3ItAI0bX4Uy56BjJUxhsXFRZRSuK5LkiRWcqUUQgg7fh8yo3NCCAaDAYC2BIwxf7948WL+3LlzY+V1UuWb5I1GA601i4uLJEnC+fPniaKIVqtFEAQsLCzQ7Xap1WrZVf8LKLkAYRj+sr+//8BxnM/fqfsHMKXU4dHR0a/ATPZXXAI+BT4BqsAMUPjAuAkggQjoAq+B1/nfcgGUj710vPhD2uDYI8A/JvTRPhr/AJVggQ2kfLs+AAAAAElFTkSuQmCC'
    $h['edit-clear/32'] = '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'
    $h['edit-undo/32'] = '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'
    $h['emblem-favorite/32'] = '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'
    $h['emblem-readonly/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAAAz5JREFUWIXllz9v20YUwH93VNiIkhK7Rhw0bRLAAIUOQRDU8GYULQq0aIfu2Q10MNBv0aFDlgKe/OcLZGu/gocghrI0gw0ZjhcPEmEqoiW10JG8Di4Jiv8kOerUBxCn491773fvvTue4P8uItnZ29v72DCM37TWPwZB0FikI8MwroQQvwdB8PPW1pabAdjZ2alblnW8sbFx37btimmai/TPeDym3W77R0dHndFo9Pn29vYAoBJNqNVqL9bX1+/Ztl1xXRel1DWhEBNtTJ7qA2itc/taa0zTxLbtitb6XqvVegH8BCCjyWEYPm82m2bkXAiR+0gpkVLOPaaUwnVdms2mGYbh88hvHIEgCBqmaeL7/oRierV5Ky8SIQRa67j1fR/TNEnWVyVPKe14ljQkwx85zLOdlrkBQh1ycXGB43QZDAb4SvHR7dtY1Sqrq/f55MEDpJBps4UyFSD5W2vN27d/4jhdAKpVi1rNYjxWuD0Xt+fS67k8efIUKeVE+BcC0Ou5OE4X85bJs2dfsLS0FOtdXXm03rTodDt82uuxsrIyUwQysSqqfiEE7/vvEULw2cOHLC8vx1UvpeTOnbs8fvQYIQSe1y+0caMIRP0olI16AyllRq9evy7uUIexXln45waI2mivZ4xVjIyNaZIBSIMkwz8cDgHoe/1MBKL3AMPhkH6/P1EjkD0pcwGKcvf69au4qs/P33HOu0LwbreD43T57tvvyxY/H0Caftq3IIJdGECZ4/RYBDILQOGRlQeQZ7Ds3bQtCFN2QZGjWb4Js8Lm7oKbpiAa/6AU5K2uLAVFEGndmQGKYBqNRmasLMfJ+WUQpQdRUr7+6pvSLZr3hGE4YW+mgyjPeVFa8lZedjHJi8TsN4f/SGIAwzCufN/HMIzC222ynwxzsl+mJ6XE932klIMMQBiGL9vttrIsqxBi3iftvFqtcnp6qkaj0R/AZFVvbm4+2t/f7xwfH/tKKb1oUUrpk5MTf3d311lbW9sAViFRhIeHh55S6gfP836p1+tfAtWivN1EpJR/XV5evjo4OPj17OzMA/6Gyf+GAlgC7gIWYKbGP1R8IARGgAMM0gBJkFtcR2fRAMG/bSz/AIC76LHBP73QAAAAAElFTkSuQmCC'
    $h['folder/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAQVSURBVFiF7Zc9bxxFGMd/M7t3e6/2OZEwCQVWlMIfAAkFIVNulYIaiQJaOj5AJD5ASoREhWihQ0inQBfJigKK0kXCxsQoFsb3unfel5mdGYp7yTp3jhNyUij4S492dnb3eX7zPDOzuyIMQ16n5GuN/l8A8AFu3LjhK6V+Nsa8d9EDQojcWvv5w4cPv1wZQJqmW5VK5Z2bN2/6SZLgnAPAWgswP5+2/Tt37tze3t7+/tGjR8crAVBKZdVq1R0dHdHpdHDOLTUAIQSbm5v5wcHBR8DtlQBordMsy8SlSxsYY7DWnglczIQQgmq1Wj88PPxie3v71qx/mZxz2lr78d7e3o/PBQCyLMu8TqdLp9OZA8yOsyDFQFtbW/VGo0Gz2UQIgRACACnlvB1FEffu3bsFPB/g8uXLab/f9zY2WmitFwCWlWKmOI4B5hBFi+MYY0ztvOBzgN3dXXXt2jXZ6/XmGQCWgsyyUdRsxMXgUsoZQOVCAABjjG0212SaZtw/tNzdPxvkvDo/qxnM5JkWzl25ztsf6OI9nie+Xf/9m0/OADjndLfb9bvdLo87DT798F2uv7VRcDY9Pi/6EshpzzzOk86Yr767//7svJgB3WjUq1pr1B+SZrXM/t9jojifjGzpaM8jEQtNATQqPirTCEFndnm+FRtjdL8/oNvtEmeWerWENZMb5NTBs4Y7z9xTsxOz1pFkhjTLwYn5BlYsQVapBLRaLTIjqAUlrFN4cjWvi3GaU2/6jIY51ronCwB5nqsoGtHvD9DmDaqBj3MOT56b5xeTg1Gq0bkl8CVxqq0x+dECgDEmK5dLVJsbrNXKOEAKsbz4LyjjHKNUk1uH5wmCssdpkikhxMkCgLU2G43GHA8U6/VL6Ny+0ugzbYkzA07gT/2UPcnoVOWCp5OwmIHU9328IKBJmUzZC4NM5pjDusk+YezEVG6XrUicg8EotblziwDW2mQ8HtMZ+FRaZaJEk+npSwjIjUUbh84tuZluyy+ZlUQZhuPEE9JbWoJUCIEMGpRKPqNEEyWaVBmUti8dbJniLOc00T7nlCCO41N6UYVKDR6fxAxjvdTRv5EAhrFCGVP69epeL3z8DIC1NgaB9WtkuSWKNUpfPA9eVFIKToYJUsg43N2dOz4zB5IkIUoMV68EVAOPoLy6b1YpBGmqkFIMi/3FEiQAmhLrVY96aRVVfyrnHP0kQVg7WABot9tiZ2fHRLFicOr482SI7L7iDrhEx8dDmyTDB7vtdi0Mw3gOAHhRFP30y6H4TK3j/7b/yh+7Z+TAAlidHhw/+OHr4jUx+zVrt9vNYG3tzVrQ2nQ4KYVcyRLIjTEqS2u5EHk+OukBf4Vh2FsAmEJIIGCSmXwVAFMFQAqoMAzPLC3x/8/p6wb4B7wypZfLCDcrAAAAAElFTkSuQmCC'
    $h['folder-open/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAAAAlwSFlzAAAN1wAADdcBQiibeAAAABl0RVh0U29mdHdhcmUAd3d3Lmlua3NjYXBlLm9yZ5vuPBoAAAQdSURBVFiFzZfNixxFGIef6un52pnZ3cnmA+LBRfJHiIccvOSUoyAK3t2LAU85LREJBFRySATvQv6AEEWjJ1HJRTAHDSawuOaTndnp+dj+qnrr9ZD0MJuZ3WyyK+sLL910dfXvqV+9RVUbVeUwIzhU9f8DQAhw4cKFMM/zH0XkrRd1MMY47/3Hly5d+vIgAIyqcv78+VO1Wu33s2fPziVJQlEX3nsAJutEVbl582a2tbX1+uXLl5/sFyAEyPM8q9fr+vDhQzqdDqo6MwGMMZw4ccKtra29D3xxIADW2jTLMnPkSBsRwXu/TXjSCWMM9Xq9sb6+/sm5c+dWi+ezQlWt9/6DK1eufLMrAJBlWVbqdLp0Op0xQHEtRCaFlpeXG81mk1arhTEGYwwAQRCM7weDAbdu3VoFdgdYWlpKe71eqd1exFo7BTBrKoqI4xhgDDGZcRwjInM7iY8BVldX85WVlWBzc3PsADATpHBjMooRT4oHQVAA1F4IACAivtWaD9I0w3u/qwuTELPEiyyXyzjnqnsCUFXb7XbDbrc7BTDpxiwHdgLI8xwR2RuAiNhms1EvauD53K0OnnehKMRnAJU9A/R6EYUDuVO+Wz9K5oIdR71TFEBQQxpnFt788Fp/sr0UmBs/X333vW0AqprValUWFxcREfqJ4k3Ipytv71l4Jx5gHkCBTpTw+de/nikaxwDOuXwwGBJFEapKLzE06wsYE3D772i/EABUywGN0FAqmcdTACKSVSrlsQOJgYYtk+QO8fs/M6hCJYTuIAE161MA3vtsOBwVa5coLlMpn2QQO6zbH4CqkuaeWrnERi/BitydAhCRNAxDFhYWEBEeZQH1uSqDxJI72Yc4pFYQrzgpsxFtWa+6NgXgvU9GoxHOOUSEB/02rx1vMEocmfWvLJ5YwT+bQiuebj9OFe7PAkiNMbTbbZxz9B/PcapeYZg6cnk5AO8hF4912/tZUbr92KvXf6YARCSO4y2staTW00+a1GsV+nG+pyL0Hpz3iChuxvthYOhv5QxHab2qlb9mORDDUwd+uw/HluaJM0+SbR+FV0W8ogriFa+K98oLEcsBD570CQJz55ev3tmcBZAkSUKvF3H7yXGW35hncxCTO4+VYmSeVz3FiwvY2Oil3vtr25wZvyCSANwdHaVULlMJFWdz1HtCICxBtfRq4gDOWaJoqKNHf3w/BWCMMadPn5Z7UYM1W6LWDOn1RwSBmf21lwxVJYrSLO13bvx5/WLPmItzqhqPAYDSYDD44d7oyEdawgyjhGGUHIg4gILPogc/3fn2s6tAebLNTBwsWq2jJ0+GJjymaBCYwB6EuBOReCuquXSUAiPgsaqOi9BMbrPGmACo8tQZdxAAz6IKpECuqtuWlXmZff6/iEP/Nzx0gH8BEAAaGj6CEdwAAAAASUVORK5CYII='
    $h['go-home/32'] = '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'
    $h['input-gaming/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAABXVJREFUWIW9l19oHMcdxz+zu/dXWlmxer5rbFWJGjWOrUJKwYYW2toOrktiFRkdFJqXOBi5iVsIeemLwXkLKhgKJTlLD30oebGw3Tw10EIfSrFDwaqTOFYcqY4xsmrHke60u7e7tzszfZBv0enkROfi/GDYne/sfH/fnfnOzK7gIeL48ePDWuvfaq1/DnQDrhDiXSHEm5VK5aNOuESnyY8dO/bLjCX++MIzW1K7nthGLpvHq9f1B/ML4r3rXhQpXpqamnrnkQgYHx8fSiE/+vWPH0/36SX0zfchWEFmejCe/CGLYZbKxS8aShjDZ86c+XQznEYnArTWr/1s0Ej3RneRH/+FbLRCV0qQDquEV96lT37O/n6V1lq/tlnOjgQAI7sGthHMXUQIgWGAZQiEWB1K/z/vs7v/MYCRzRJanWQ3UYW0ZVKvV7FSJoGAhlA0pCJWmih0yBga4BuPRIDEuOWu1L6tzBxB5COVRgiQShNGktjM0XA9gM82y9npFPz56kIVUXiKekPihXFS/IZE9H6Lj+8ECCHOPyoBb/99wQqWzW0YO76H21C4QYzXkIjSLpay/fzzTsoXQkw+EgGTk5PzgRS/eecTA+O7IwS5bbgReJkiwXee5+x8ioZkvFKpfLZZzo48ACCEONvQYtIa+gldpe/jui6e50E2S6SuMTU19adO+DqdgiS01i11pdRD8Ty0gPUJv04B5Uwm0wZqrbEsi6NHj9qdkLWdBUeOHHldCPE68M2NOhQKBU6cOIFSiiiK8DwP13WRUlIqlahUKlSr1Y26fqi1fvn8+fP/eqCAcrmc1lqHExMT9Pf3t7xd8xoEAZ7nEUURvu/j+z5SSmzbJpVKYRgGW7duRWvdUq5du8bp06c/PXfu3NNAYqCWVaC1PrJ37162b9/OwsICWmuEEAghyGazpNNpHMehWq1i2zZ9fX2YpkkURdy7d4+5uTkKhQK5XA7XdYmiKOEYGhpicHBwaHR09LkLFy78tZmzxQNKqeMjIyOsrKwkptJak8/nSafTADiOg5SSu3fvMjs7y8zMDDMzM8zPzxOGIUtLS5imSU9PT9JHKYXv+xw6dAjDMF5dmzMRMDo6+kyxWPzRwMAAnuclQ2dZFqZpJvU4jtFao5RKsOa9UoogCJIpy+fzSaJ6vc7OnTvZsmXL4XK5/GSbAMMwxsfGxkS9Xk+SrF/rAL29vW1YMzKZDMPDwxu2KaWI45gDBw4YSqlXmrgAKJfLOSHE7cnJyd5arUaj0UCIVX8KIbBtG9M0Wwgdx0nMaJomXV1d9PT0tIh2HKdlRCzLQmvNyZMnq8Dj09PTvgWgtf7FwYMHe4UQhGGIeu8Ud/79N7KWQeHZ53B++kaLDwBs26a7u7tFVDORUgrP8wjDsKUtiiJs22bPnj29ly5dehGYMu43vrx//34cx1l17eKHDPTleaLQxfLsRW7duoXrutRqNer1OlEUIaVsSRjHMWEY4jgOS0tLhGHYNo1aa3zfZ9++fQC/B7BOnTplzM7O7i0Wi9y+fRutNbXn/8A/zr7FzbkFBn/wAoeKxcSAcRzj+37bWz/o2rxv1qMoYseOHWQymdzhw4fz1tWrV21rNSjeT1QqlXh6+EybkTYy5Waw9fUgCJqbVybZiFzX5fLlyy2K1y+zr8I2gxuGQbFYbI6GMh6kcm3njfBOnv2yo9tYCwohNk3USdL19aaA69evd1vT09MrY2Nj/71x40Zp9+7dbTtbs2itE+evxZVSSCnbsLX4+vbFxUUajcbilStXQgvQcRz/amJi4ndCiKf4GkJKeXN5efkNwFl7HJvAY6z+7WZ4iO/FrwjF6jEcAzVgGYgf9HNq8n98rn1JyPsiEkP8Dyb1tXHTkufnAAAAAElFTkSuQmCC'
    $h['internet-group-chat/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAAAsZJREFUWIXtlsFr01Acx7/vvWKwWVdmi8KoTBmI9T7wNnAMj4LHHnYXxmCXbnONCGPLDmOHIcSDeJA58D/YoLCBJ68KO4kg4sFCbdKQVG3ynoc1JUuTLOn0tH3hkfDy3vt+8n6/30uAS110kTSDFUWZc133Jef86jBmjDGbUvpkbW3tzTDzoSiKaVmWGFbtdlvUajXTv2YmDUC32x3JZrOwbXvgmRBioAX7x8bG4DjOiH8eTb8Pg0piLoQAIYMRPzdAmHEc1D8FOI+xp4EcUBRlTgihOY6TDZuwsrISu6AkSZidnUW5XB4IRSIAIcSL5eXlrCzLsUZRsiwL29vbKJfLp8wTAziOk5NlOTTTA6CnDLz70dFR2LadOBSpytBvHgUQHJM6B84yTgsQ7B8KIM4syogQ0q99r/59zykAnggg7m3jsrxYLKLZbKJQKIBzDgBotVpgjNnwfYMiAdKYhgEcHh4609PTGQBYXV09eW1KO4ZhVAG4iQDO2u44gP39/Q+c86mZmZkr4+PjjYWFhfsA9F7rK/IkDJYQ5zz0PqrUNE17VK/XX6mq2rFt+/ri4uIUAKvn2Q9BYoCoFoTxZJpmZnNz8/nx8fFDwzB+SpL0rlKpTPR2nXkQwRD0gbws9ocgTiGZzgB0d3d3PwG4XalUbhQKhbsAvuKkAkQYgMQYs3Rdl/P5fH9hwzCQz+dDQYJ9rVYLmUzG7pn86l3dvb29LwA+e8aeggBC1/WnW1tbquu6WQBQVRW5XA5HR0fOwcHBmWVLKe00Go1nANoA4s/zEBEA1wDcBDC5s7PzQwgh6vX676WlpfeSJN0BMBnTJgDcAlBEwv/NsEEEgDQ/P/+4VCq95Zx3TNN8rWlaTdd1N2S8XxyAA+APAludBgDVarVEKf1GCGkSQh5sbGx8TLLYMAqNKaX0HmOstL6+/v1/GV/qUp7+AvGMoWAgfcX2AAAAAElFTkSuQmCC'
    $h['internet-web-browser/32'] = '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'
    $h['mail-forward/32'] = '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'
    $h['media-playback-start/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAAA7tJREFUWIXtlk9oXEUcx7+/mffeJpjdTbpZs2Z3m83WHDTBQ9hirMaeAm0S4yU16aEQiiAFiwcRW6kkoodqNLkVpC32FJEcLFoQqWCKKApeWihCqMpmS5Ju9m3cNMn7tzPjYTeKEDbbmMaD+cKc5r35fd53fvOdB+xpT/+x+BbzzQAaAHjlsesAkaN9PR8ZumYuLZkWAAeA2E2AUDLZeqG9veOl5uhjrcv5P2bX19cFABuA2hWAA48nT09NfcZbWhJPLC7On4g0N2FhfnFOCCFRcuThAwwOHkNDqJ4GBgZ0w9C7pBLHAv669Pz8wgqAIgD3oQIMDQ3DdR0oJdHe0cGPHDnqX8rl+kP76p9TSsya5rKLbfZH1QCeV/pIKSU4Z+juPsxTqYOxTCYz3BxrfjS3lLtj2zbKIHJHAAKBQCgWj/4DYENSCvgDfvT19fP98fhTOTN7ItLUZOXzy3d9Ph8cx7H/NUAymQwFg/7TQ8PHURRFMCIQsb8HCFIKxKIx6n9hwABUN0G8WBcM/lpbU7ve2NgoTNOs2B9UabKnp6eNmJy9evULWLYFooqPgzOO+6urGP/gvDeXznx/31p7m0mWdl13aWZmZlNHWKUFo9FoiZIYOOfgjINzDsZKDiilIKWAV/RgOzZWVguQqojR0Xf00bGxw8G6uu8C9XWvJRKJ+MjISM0DA4TDYQCAUhKWbcF2LNi2Bcd14HkOhChCSAkoBUYEjWvw+WrAGcfC/IK0LAucWDocDmNtbW3TKNcqAcRiMdz+5RaIGDSugbGNHiAQqLSBClDlUNQ1A5nMHCYmx13HcT999tAzE37/voV8Pm9OT09vejIqAkSjURi6ASL6awsYYyDGwIiw0UKccxQKBUxOTnh35zI/JxL7z7a1PflbMBjM9vb2VkzLLR3QdR0EgBEDMQJjDKzcC5xzWOsWrl370rt+/etsuDF85tSpV38QQuS6urpWKq1dvQOGDgVAKgmSBAkJxhikkLh186a8/MlFu76+4cOzZ85N1dbW5iORiElEVQdRVQ4opSBEsfSCpiN77x4uXvrYVQqfv3zylfHOzs4sgCwRPfDlVBEAAAzDgFISmqZDCoUrVy576fTvtw+mnn5zcHDoDoAcEVVl97YAdF0H5xp++vFG8duZb8x4vOXc++cnbgAolItXbff2AAwd7743Zvsf8V944/W3LoVCoVVs0+5tAbS2to4d6nr+q1QqlQNgElFhJwpvqGK4K6UOoJSWhXLxHf0f3FJKKV0p5dvVonv63+lPeip8lRfpXtkAAAAASUVORK5CYII='
    $h['network-server/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAAAwZJREFUWIXtl89LJEcUxz/V0z39Y6MscQiGnZlLDuoiC3rI7h+R2xyDPUQRvEzwkIOCnj0EBiHg0YtnMf/A5uBBlj2MCIJ7CooGDx4kMk1PTbf9clknYXWma1xzSr6Xoqu+fN/3Fe9VV8F/HcqUuLi4+LPW+icTrm3bP25vb//yeFufYGFhYW5lZaV9e3sreYjjWBqNRrter39vop27A3Nzc69933/bbDafua6L1nog33Vdbm5uWF1djeM4/m5nZ+e3QXwr16FS79bW1p75vp8bHEBrzejoKOvr675S6m0e385VBCqVCldXV2RZZkIniiLK5bIR18gAwP7+vikVgFqt9rQGAOOsLi4ujDVza+DfxlA7MExmT25gZmYGz/OMuEoZn2/mBg4PD41F4f8i/Bubm5vvms3mi37rNkCj0XiZJMkr4Bul1POP8wXAjqKoR35MEU5PT3/barXeLy0t/WpZVioiqW3bfzqO87vjOPu2iKiDg4Oi53lZEARaKaWTJFFa62Kapu7W1tad0NDBAaamptTR0dH4/Py87bpuUiwWu57nkWXZF9fX14GtlJJardYRkSxJkoKIOJZl2Uopy7IsNTIyAoCI9ETb7TZnZ2d9g7quy8TEBAAnJyeitb7a2NhQIlIQERtIi8XidaFQiGyA3d3dD8CHh8TCMPwB4PT0lPPzcyqVCqVSCd/3GRsbu8fvdDqkadr7Pj4+fu95Xm1vb++Ph/SNu+Dy8pLZ2VlardaDgftheXn5zaB1YwPj4+O0Wi3K5TIiQhzHfYsyCAJjg8YGqtUq1Wq19z05OYlSiiAIcF0Xx3GMgz7KwB1EBKVUryjb7TZRFJFlWW9eKUWpVDLSMz6IRAQRodPpoJS6N2qtsSzL6Nb02QaAgeM/W/bJDNyh2+1iWdbAcRgMbUBr3dvyfuNTGrh3AXiEga+GcvQJvg7DMPcx0g9hGArwEujbo3ltWACo1+ufk4TDgAdQ3t3pS+AFMMqALPqgC9wCF8CD/wETA3wM/pzhC7YLRMAN0Lcv/wJr8q3E3GomUQAAAABJRU5ErkJggg=='
    $h['network-workgroup/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABmJLR0QA/wD/AP+gvaeTAAAACXBIWXMAAAsSAAALEgHS3X78AAAAB3RJTUUH1gUdEQMHyo1ahwAAAD50RVh0Q29tbWVudABDcmVhdGVkIHdpdGggVGhlIEdJTVAKCihjKSAyMDAzIEpha3ViICdqaW1tYWMnIFN0ZWluZXInM+9YAAAEGUlEQVRYw+2XT0hjRxzHPy/7TCXGrLVWGopsFYqrULRqqmW1SF23hy5evOwelODJU0FxD93CGhfp7smyglQPJUHBm56UHly7slS6aFSQYhdj0SB2D7YoxCTmz5vpwSS8xESNHgplv5ffm5nfzO87M7/5zjx4i/8YymU7dnZ21gJPgNYLuM8B346Pj68CUt+gXoH893fvft3a0nL7XMf5+eetMzOzEvgqte0qBO60tNzm4OAAp9OZ0amhoYFbtxqZmZm9k679KgQwGo04nU4ePvyO5eU1AGy2TxPftbVVPH36hKampoxj6Al8Yrfb1zM5ulyuz4BlfZ2maQC8fLECykk6vVxY5YvmGkDSP/qcd86ZhKoPPjg4iNVqTRpc0zTW1tYAllwu15fAi3hnIQTEskpBEo0KDAbw+/38fRhg25/LTUBKeTYBu92+PjY2hqqe8EntUF1dzdDQEMAvLpfr1Mn5aTWQVL7+wT9J5XMJACiKwsLCQkbH5ubmU3WZBv7hZ2/2BAACgQDl5eVIKdE0LWG9Xi/BYDBtEnZ0dDAxMQFAOBzm8PCQUCiU8NkFenp64tohU7UhiYAQgq2trSTWUkqEEIn91mNxcRGbzUZvby8Ao6Oj2Gx1ZKMNqj642WzO2MFgMKRWTU1OTrZPT0+Tn2+moOBdPB4P3d3dWWnDhbcgfip0aB8ZGUHTNHw+HyaTiZ6enqy1QdXP8KwtSLMC7O/vE4lEADg+Pr6UNiStQH19fdL5VxSFQCCA0Wg8FVzTtF8dDkdjan222pAgoKoq8/Pz7O3tUVpaSmFhYWIbpJSUlJQkBSorK22sr69nbm6OZ8+GP4pl+U622pC0Aru7u1RWVuJ2u2ltbcVqtSKlZHNzM21SFhUVUVBQAOC9rDao+oqysjKWlpaoqqoiHA7j9XqRUpKbm5vVBaXXhnRoa2tLnwMVFRVUVlYipURRlCSbDnl55nO1IRM2NjZOEzg+PsZkMhEMBk9ZPfr7H30MMD09lSgPDDz2pNMGPQ4PDwgEAhwdHaEoBoApFTCkEkhndcElwL179xFCsLa2isfj2ezvf8T29g6p2hBfvVevfiM/34LZnMf16wVYLBb6+vraVeBafPBwOIzBYEhr46irs7Gy4kYIQXFxMYWF72Ew/ElNTS3b2zuntCF+w5aX30QIgclkSiR8fAsShzwUCqEoSlobh9t98iZ5/foPvF4vb978hRACt3uZnBwVh8Nx4YSNRCKzKpCTDYGBgceWBw/6PlxfX/8R+Bz4HbgfywEVeF8/qbPiA/sAN+x2uxRCyGg0KiORSForhJB2u10CNwDzVZ70qe+Ba/6gb7irq+ub85z9Qd8wYAH8QCD1jX/ZHxMTkAfkxsrxxIzGAhhj32qs7AMOgNDb/7r/Bf4FmDt3phXJT/cAAAAASUVORK5CYII='
    $h['package-x-generic/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAAA+JJREFUWIXtll+I1FUUxz/n3vv7/WZmZ/+OphuWlliQZn8f2igxyCSIRMgeFNrUDVlUCIoeit4KeujN1CxZN5HAkiCo6CUq0NRU1KUgoqhlFcvd1f0z7Tgzv9+9PfyG2dl1Vpsa8KH9wuHec+/9nfu9557fORdmMYv/O+Rak70vpJcaP3gzDPNrnLg8DjvlS4cCgupGBS1yxFl56bn3xo7XRGDflqYlfpA6qJS+c/mja1LNbe1EUYggGD8A5aNMAtEBykyK6ATKC1A6ILTO/fB1j/Sf+ugvG3HRin2lc1f20HUJ7O9qvk0S/ollKzpb5y26Q40MnHVnD38mTgDncFEeowSjwdOC0YKnwUzrJ5ItZB57w104vteFg6fVz+dGc0XLto3vjvdU7qcrlQNdyQUkk8fvXd3dtviB1Xr8Qh+nv/lYCoUr2CjE2ggloERQCrQSlBK0AjWtLy5P4fJPclPHi5L/4xStidAbHsuvevpBM/DpyWLfVR54v6thXjKVPLls5ab29iUd2o39ihc0UIwmnWSdBWtBGUR7sahYKLWiDYguG042z6eQG6evdy2iNL9dGJtw1m7q3JM9WCbQszE9N2hMHWtbsHShOHJDA33pR555jea5t5IbOTd5X6JANIiKBQ1K4g1FynMSBygAQUOGyMGXO9bjbCGXDPxENpcPcazv3JM9JHs3N7UZY4cB/CB1Pizmv7v9vifX3bN6G9HIL+AszllwLrbqXKyX+v9kzM/cRXbkIl998PJFXHgmsvYJALFsVcZEbwOgZM2VYn5F0Jh5avmqrUSjv2OLE9hiDhdeKYsNp+nF3HXH8n+epXHOIu5euaFFtB62Si8WOOoUO6f8BQe2zzn8+ObdD6czC6+ZH/4Lvt2/PTd0/seNnbsqYgBgX3fTQ2LtUaV1UUR5ojTORjWYdjPOiMS2HC5voygAeH5PVqYQcCAfdje3ABRtdKlj7asMHOupbrFG3Hz/Or7/fAee0m0AnvjFZ3cNZgFMmSU4do9eBujdkiaRSpNMpetCIEg2ArChZL8S5qrVJSht8JMNdSGgjTfj3IwEtPHwE/XxgDZ+7QSM9ggS9fGA+fceuJEEPI+gTjFg/PIV+EDhWgQCoBXiimf8FLhackEViEKpctG9BRgDLgFRNQLNQMYpb3C4/8zczMKO0nBFknGVCceVdVd1TdwO9fdhxRsC5pf2jEokphDQJd374vTEW9idrwthS43nrQqHGfnkxMQ7QALwqHiHTM/5rUCm1AbEd1YPFAAFZIlPfh4oViMAkARaSpvPGKQ1IiS+j1FgHCYft9erevWqijNXqlncaPwNorOPpsGntkIAAAAASUVORK5CYII='
    $h['preferences-desktop/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAAAwVJREFUWIXtlj9IG1Ecx7/vvFyS652lUXRR0BC0rl1cBKFToTRgQaFKB0ucHcsNgQq61MlVBUvBRLRTBemoEKuCWzcHEXRoCQ6axDSXu/c66L3cXe4S/8QWil84uHzfe7/v537v8QjwoAf9YxHrZWlpif3t8PHxcSLajeHhYZTL5XsP1nUdGxsbAAAHwNra2r2Hu0XsPzRNGwQw19fX9+Y+wi4uLqSjo6Mt0zSfzs7O/gRcHTg9Pf3e0tISLRaLz2VZzjUa4Pz8/BmAH1Z4FcD8/HxZ07TtUqn0IRQKtTYawDCMHGPsvd0T3ZMopV8LhcKLnp4e5PN55HKVRqiqCkVR6gZ5rZNlGQcHB6ogCF9qAgQCgW9nZ2fY3NxEb28v+vv7EQwGUSqVsLe3h/39/boAfuskScLMzEzWPpd4FVhYWGDxeByZTAYnJyfc7+zsRDQavVxIKksJIaCUAgAYYzg8PMTx8TEf7+jowMDAANbX1zExMeHIrOqAJUopurq60N3dXRXoFmOMjxNCEIvFEIvFwBjj437yBbCKEUKQzWah67rD94KSJAnt7e0OKDvcrQAAoK2tjcO4w72K20MZY/y5EUAkEoFhGPzKtLczHo8DuNwmxhgopaCUwjAMmKbpmGt1wU++AJIkQRRFCIKA0dHKxZhKpREKhQAA09PTAC67kEwmOdTU1BSHmZyc9A2vCWAV9vMJIchsb1fNbWpqws7uLvdVVUWhULgbQCqVdviCIIAQAllRHZ4lu68oCsLhMETRO6ouwNDQEN6+S3Av/fkT78B1ACy/ubn5dgCEEIRdBQkhWFlZwetXLytg6TTGxsawvLzs8FdXVzEyMuK7ndfaAllVHZ7luw+n9bVu/073gLvVdgA/4Dr+IwD8VHoByG7jY1LjrbcDeB1OL9+lVgAmgN9+AEHr4ohEIr5VEonEjXyAX2YyAKkWgMEY21pcXBz0rXRL6bq+A0AHULQ8v9PxGMATAGEAgQZkW3+18wB+XUHUBLDGRABCjTnXFb16zAbU+s/0B1AzLDRcrV1kAAAAAElFTkSuQmCC'
    $h['preferences-system/32'] = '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'
    $h['preferences-system-session/32'] = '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'
    $h['system-installer/32'] = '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'
    $h['system-software-update/32'] = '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'
    $h['text-x-generic/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAAAp9JREFUWIXll01qGzEUx38zUtyW4GIoTdsD+CtOIAFjyDV6gXSRXe7QbZddeRnwCXqQLLy1sQ0BF9JdC00DsTsadRFrqpE1X2676oNhJM34vb9+72kkw/9ugTswHA7fSilHQF0IQRiGxHGMUiq5oihK7nY7bwy4i6Lo3Wg0+mTHk1uKguDq4uKivmkTRRFSSrTWqffsfsl2/fLy8grIF6CUagDc3NwQBAFKKfb391mv10YgQfAbnN329Y2Qg4MD1ut1w322JUBrnQQxzty2754VvMi2BMRxnApqB1osFsnzMkGFELRardTkSgkwFFwhzWbz3xNQSqUc2hR2IdBut5N+aQK+4EEQ0Gq1diJgxksJMAR8RTifz1FKlcYuhKDT6ST9SgIAxuMxp6eniQCD07cqisRUEmCKcDAYpNb/bDarTKDb7VYXYBzHcZwK0G63M78PRWKArQLOFWCbCWQIZAVzx4QQHB4eJv3KKXBnagrKt0KyRNlWisBm5/LadDpNOSnaB4QQ9Hq9agLcZWhf3W631D7hM6317jWQZVmp8AWHCgSydsTpdJpahkXbshCCo6OjLSG5AuwauL6+pt/vJ303Bb7LFuMLWIqAsbOzM1arVeLUELCD5OGXUnJ8fFxdgFFucBvnZQjY7/8xAXdWk8kkc7Py/WYnAqYGfEgNgTAMS1HQWhdSyE2Ba4ZAVv6llJycnFQ6GWWmwD6WGbNrIIuCeywvolDpU2ybceqKLFN4eQLqYRh+11o/bzQej/BKKfb29io7NmYLrNVqd8Br4BuwcgXUgZe3t7cfzs/P3wPPdoqYLeRhuVx+BN4AAvgCxDa/GvAKeAE0gCebF/+GPfA42XvgK/AZ+AGeP6ebwE83gqof9P0WAz95xL4Cknz+AgFJhCITkvvJAAAAAElFTkSuQmCC'
    $h['user-trash-full/32'] = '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'
    $h['utilities-system-monitor/32'] = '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'
    $h['utilities-terminal/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAABYdJREFUWIXllu+PXUUZxz8zc3Yvi7tLA9mCSKMUKm1JyIrtWqAYNdESasTEV2BifGGICYl/gCERFQIiP14Z4IW8QAgJP1xrxBRCAkQo2EKXbi1slbLbKpTt7ra7vXfvvTNnZh5fnHPPPXfv3caUGl/43Mw9c54z53m+8/3OM3Pg/90UwBNP/3aLRv8mSrxGRM77T14UEUIIxBiL1n0fibHtE6GpFJNpmt5x1533vA2gnnzy8c2637x17ejY4NqRi1WSJOd8liKCiOCc458fHZMXXvhDrVFrbLv33gffS5TRj41es2VweGhYzRydxnt/zgG0LEkSRi5aq3Z8c+fgrj+NPwbcmHj81ksu/qyaOTrNG2/8hf3vHECidL2slEJrjdYaY0zRL7cz+Y3RXLFhPbJBWLfu86rRaG4FSIhUkiTBWsvE/gNMTL6JSfpA2iCk9S9tTxmilMYiQutXepkYAz+49XYuv3w9Rmucs5UMQG4hBJRSKKX56d0/RgCRmAXKNWwFzTSNefxYaAylcSIdMR6+63dobbDW4r0vpO5acan3zM8uFUlEOpNICUxxjTGDIlniKBGE7JqD8D5gjME5S3omACAk57VmqRCyYJIrIMXMpORX+axVBgKVK6bacSRiTM5AmrYBhBDaCw3waWDu+CnMYIW02sxYiK0Z54zktHZSnz3LZi8472g0a9QbVZrNOqerSwWA1JcAlMtOG4MQMRXhis2bMGj+/v4EoenyZO2azmZYlgRCTGnUq1SXF2naeh4U+j6TVZExBmctqXN4n3YDMMZkDHyyyBeuhh1bb2H95zbz2lsvMjM1RbA+29GQNisx4n3KyaU5qrXFUkUolGoL21oD1lpcmuJ96A1ARFBJ5NDBvcSY8uWN13Prt3/EgU372PPXlzj58SziM7pD9JyunqRWX0KUMDDUT5FzRUeRMWCdwzlX5Ey898U2abQhTT0Ls0vE46c49t4xXh7czdVfGuXa0W3c9r072PXyM7z90mvU6zUWqwvEEDvXsKKneR9RShUSdAKIEecsSmuiREQHlIqgFMp4RAVEZWXmxXK6fgLrLH0VnYkM2dhemVXxGABrLdbaTgAx5gwYjU8DC7OLDF96IWM3bOfrY99i7UWX8Pq7r/DoIw8x/bfDxDR0JejKu8LvfWwDcCsBSMS5FKMNMQbSYNny1ev54U238+7RCR55+gEm39yLr3uMBlMxXclX034lGOssrsxAmuYSWIs2Btu0HJv5F5/MHuf+J37J7l1/pDFfK50DrdirUL6SlHxs9FkAZy3NXhJY5zBaI4A2mld2v0hjroYEQWvdk9ays+uR6rgU50j2odKuvLwKskVojCGGSL1qqVdtV5SxW7Zz1YaNq071ww8/YM/4qz2ZiUFK/Xbl5AxEUudQWhd7fgt3i0KAjV/cxJ3f/3mP8Jk9+PtfsWf81U61cjTlI9uvZCAW+4AmRqFZ96C6aT18+DC/fva+VQFMTR3CLuc1XgIOEEsfOeXzp9gHrLMkSR9aaxaOn+6Z4PmHxnme8VUBnMm0NoX2XQCixLw0NL/42d0kSXLGT62zsRA8c3MnugGEEOxyrVbR2rC8XKNer51VgrJ95yejTC78mZmnLmVxcbHwr1mzpjiQlFIWQAfv9+2feEe+MraNgYGBT50cYN+J57ChXtwPDQ1x2WXrMMZwwfAFzM3PiUQmgWF183dvHl0zPPT6zh07z7/yyg2qUqkQQiDESAwh67daDMQQCbHTH/Pxnfetfnu8tZb5+Tk5Mn2kOXVo6raDB9/fq4D+7V+77hsjIyP3a62vAuk/JzT0NJX6NJ3+4B9HHjh0cGoPcLJVJwPAhcBQ3u9j1WPmrE2ACASgAZwC5stJFNBfav8NSwEP2BzI/97+DW/pAZYYDwhcAAAAAElFTkSuQmCC'
    $h['video-display/32'] = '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'
    $h['view-refresh/32'] = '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'
    $h['x-office-document/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAAAz1JREFUWIXll0FPG0cUx38zuzgmllM7TQhRFFVVghGRkIBYqJz6HfoFyIEb36HXHnPiGIlP0I/QWy6oQkKqBAdXTghxD03BwnaK1zs7OeBZz65n2TVKT32StTPjnfd+83/PM2P4v5tID+zt7f3k+/4+UPU8DyklURShlIo/YRjGT7t90xjQC8Pw1f7+/q92PH+KSIg3Ozs71XGbMAzxfR+tdeI9u1+wXd3d3X0D3AyglKoBtNtthBAopahUKgRBYAARYiKc3Xb1DcjCwgJBENTS300BaK3jIMZZuu16ZgXPsymAKIoSQe1ArVYr/r5IUM/zaDQaicUVAjAqpEGWlpb+ewWUUgmHtgp5Cniex/Lycmawwgq4ggshaDQat1LAjBcCMAq4ivDo6KhQINs2Njbi9kwAAIeHh6yvr0/UkB4d+YQfGn9Tr97l7Ymm2687YQCe6nYCygUgXQCmCDc3N+NJxlHlzr98t9CgXnnB0uLnKYejwTk6CuO+rWRhADMxiqKpHA+CMp/67/kcvOPsn3JychQyPD+l9+73RA0ZH+kChpwUuFYRRSV+O6rhyZBgdB8hJ4C9sz8Qns/w4iNajUCSmwIngL0bpgEe3JUI4QElRHnifNjvct79QP3xM3S1zqNv5qGXBCikwPjkcprWms6f7RjKtuCqiyg9oPvpAi3nOWu1eL4oZgdI/wzTeexedjMOIIHSZa4GXaTnc9lv83zx+0QB3roGLAkY9C9v3ny8EqMwREeThZjcFwbIPhHhx5dPM4O7NqKZi9CugYODA5rNZtxvNpvO1LhgswLmAtgp2NraYjgcxk5PTk4SNeJ6Jpz7Pqurq7MDGHKlVGJlKysruQrk7XyFAIylV3V8fJx5WLnm3EoBUwMuSY0CUspCKmitc1W4MQVpMwpk5d/3fdbW1ma6GWWmwL6WGbNrIEuF9LU8T4WZtmLb0sd0eryopQGqUspLrfW9Wu36Cq+UYm5ubmbHxmzAUqnUAxaBC2CYBqgCDzudzi/b29s/A/O3ipgNcnV6evoaeAx4wF9AZOtXAh4B3wI14M74xa9hV1wvdgCcAx+APjj+nI4Dl8dAs1/03RYBI65lHwJxPr8AVhTGqEDsvuoAAAAASUVORK5CYII='
    $h['x-office-presentation/32'] = 'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAABHNCSVQICAgIfAhkiAAABP1JREFUWIW9Vl1MFFcYPd+9M7MgUkBARbHLj1QLNtYF1hBDojUh0QeSrhlrakNfTG1iDQ+Ntk1t4ou21gd9NTEhMTbVEFuxjU1r0hC1Ji0ImoA/aBVocTUiBRbY+b23L866wgK7tXiSyczc+8055zvfTHYJT7Ft+7a3GeGEbdvzMcdQVXVMSDSc+ubU90psUeHHP9nz2fylS5fOtT4GBgbmHzr85XEAzww4jovu7m6Ew+E5NzA0NATHcQEAzwy47o6z5858523MJRSFw3HlDgCg+I2vvj4gg1U1YIxB0zQoigJFUUBE4JyDMRY7vHUAIKLY4cGr8/bjzydONuHTvZ8TEJeAB7/fD8557H7iyRPcaGlB5PZtsOFhCAAiOxsLVq1CeX095uXkxGqJCO3t7QlFAaC6ujpmKpbGZAPp6emwLAvCddF68CByu7qwobwcCxYvhly0CK5hwDEM/H3xIi41NUHZtAkb9u4FMQYiQnV19XOik43MaoA9Jbp85Ahqx8awvLYW0nHgRKNwnoq7hoEcImwuLMQf587hSkYGahsbASCWwOTuPXPx6SY0wDkHESFy4QJKGxrg9PfHhC0VuJhbgagpYBsGLNOEWBRAz4+/oraxEUSEYDA4bfdJJeAZmBgcxODDh8hIS4P9+DGc8XEMbS4DW0Jo+bMOphnFPAUQTx4hs6sdkUgEWVlZU96B+OtgMJj8CDI2bsTPx44hUFeHhWVlQCSCgbdy4eQMY93YffRbpRjruo67HZ0IBopARGCMxRJI1L1Xk1QCtfv24Zfxcfx0/jzyAahv5CHcVgDDjSDSexbtv9Uj++Et1C7XEPxwD7KyskBEaGtre47PG0vKL2Fefj7qjx7FvZ070d3SgpHbnRg9+QCSAT65GHXLBrFiZwNeX70aeXl5MeJ4sURjSMqAV5SZmYk3167FqspKGIYBy7IAAKqqIj09HT6fb4rATJ/g5OsZE+js7HxuPVkBD1VVVQnrkh5BIBBIuatk1mZNwCuKT2CmTqcTraysTPhs0iOYTJBqp8msJTTgzamjo+OFOk0klghTDMQTv0in02HWBAAgOzt7RpL/E1MMHDp88KWJA5P+EaUK/Z0tcsVrK3Hnbo99+ttm7b9wsNlLEiMUCq3zftsZI1XX9ZqXZiC0PVSoaOzyssJX8dGu3SguKgWYuBR6L1SQKlfKI9B1vUZLU668usyP3t778PuL0NfXC7+/CP1/9cE23arm5uaryfLx2UueYevWLe/n5Ob8UFFegZ47PbAdRx8Z+eeWcHF8whgPrVkdwPhE5IPSsuJbN7pudifDmVQCuq5zptCh4qLij/PzF6Lt6u8TVtQp7+vre1BSUkIAIIQo0dLUm8HqIMLhMO733jvQfPrMFwBkygZ0XecANAAaYyxP1Vj3mjVVPtu2cO1a5yMCf5eIhlzXZUTEAIAxJh3HWcIUOlkZqHpFCoFr1ztHCbzGdd1hIrKGh4etaDRqtba2WgBEIgOk63qabds+ItLUdHWldN0mApVIAEQUBtFuhZQxIYSPMeaTUvqklBpjzBRCmGDIEq57GCRzpAQYcEcIdxdj2j3btk3OuWmapjE6OhptbW11phsBrV+/nhcUFGSrqjrPcRxPRDqOIxVFUaSUHAAXQsQ4pJSCcy5s2+aapjHDMEzGmMk5j6iqOmIYhl1RUeHs379fzDiCFDD5+RnnnQj/AgAr4F2TsJKrAAAAAElFTkSuQmCC'
    $h
}
#endregion

#region 08-icons.ps1
# ---------------------------------------------------------------------------
# Ícones da interface (Tango, estilo dos anos 2000). Os PNG ficam em base64
# em 07-icons-data.ps1; aqui viram imagens do WPF, com cache.
# ---------------------------------------------------------------------------

function Get-FriasIcon([string]$Name, [int]$Size = 16) {
    if (-not $global:FriasIconCache) { $global:FriasIconCache = @{} }
    $key = "$Name/$Size"
    if ($global:FriasIconCache.ContainsKey($key)) { return $global:FriasIconCache[$key] }
    if (-not $global:FriasIconB64) { $global:FriasIconB64 = Get-FriasIconData }
    $b64 = $global:FriasIconB64[$key]
    if (-not $b64) { return $null }
    $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
    $bmp.BeginInit()
    $bmp.StreamSource = New-Object IO.MemoryStream(, [Convert]::FromBase64String($b64))
    $bmp.CacheOption = 'OnLoad'
    $bmp.EndInit(); $bmp.Freeze()
    $global:FriasIconCache[$key] = $bmp
    return $bmp
}

# Image pronto para pôr na tela (nítido: tamanho nativo do PNG)
function New-FriasIconImage([string]$Name, [int]$Size = 16) {
    $img = New-Object System.Windows.Controls.Image
    $img.Source = Get-FriasIcon $Name $Size
    $img.Width = $Size; $img.Height = $Size
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'NearestNeighbor')
    return $img
}

# Título com ícone na frente (para seções montadas por código)
function New-FriasIconHeading([string]$Text, [string]$Icon, [int]$Size = 22, [string]$Color = '#215DC6', [double]$FontSize = 14) {
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Orientation = 'Horizontal'
    if ($Icon) { $i = New-FriasIconImage $Icon $Size; $i.Margin = '0,0,8,0'; $i.VerticalAlignment = 'Center'; [void]$sp.Children.Add($i) }
    $t = New-FriasText $Text $Color $FontSize 'Bold'
    $t.FontFamily = 'Trebuchet MS'; $t.VerticalAlignment = 'Center'; $t.TextWrapping = 'NoWrap'
    [void]$sp.Children.Add($t)
    return $sp
}

# Ícones dos títulos fixos do XAML (H1 de cada tela e H2 das seções).
# A chave é o texto em português; em inglês compara com a tradução.
function Get-FriasHeadingIcons {
    [ordered]@{
        'Apps' = 'package-x-generic'; 'Ajustes' = 'preferences-system'; 'Apps de fábrica' = 'user-trash-full'
        'Inicialização' = 'preferences-system-session'; 'Sistema' = 'computer'; 'Pra dev' = 'utilities-terminal'
        'Diagnóstico' = 'utilities-system-monitor'; 'Antes e depois' = 'x-office-presentation'; 'Desfazer' = 'edit-undo'
        'Log' = 'text-x-generic'; 'Configurações' = 'preferences-desktop'
        'Esse PC agora' = 'computer'; 'Compartilhar o setup' = 'network-workgroup'; 'Kits prontos' = 'package-x-generic'
        'Com o que você programa?' = 'applications-development'; 'Limpeza' = 'edit-clear'
        'Pastas que o antivírus ignora' = 'folder'; 'Discos do Docker e do WSL' = 'drive-harddisk'
        'Windows Update' = 'system-software-update'; 'DNS' = 'network-server'; 'Reparos' = 'applications-system'
        'Recursos do Windows' = 'system-installer'; 'Atalhos do Windows' = 'folder'; 'Os de sempre' = 'user-trash-full'
        'Outros apps da Store nesse PC' = 'package-x-generic'; 'Nunca remover' = 'emblem-readonly'; 'Detalhes' = 'text-x-generic'
        'Instalar apps com' = 'package-x-generic'; 'Onde ficam os arquivos' = 'folder-open'
    }
}

function Add-FriasHeadingIcons($Root) {
    $map = @{}
    foreach ($k in (Get-FriasHeadingIcons).GetEnumerator()) { $map[(T $k.Key)] = $k.Value }
    $h1 = $global:FriasUi.Win.FindResource('H1'); $h2 = $global:FriasUi.Win.FindResource('H2')
    $stack = New-Object System.Collections.Stack
    $stack.Push($Root)
    while ($stack.Count) {
        $o = $stack.Pop()
        if ($o -is [System.Windows.Controls.TextBlock] -and ($o.Style -eq $h1 -or $o.Style -eq $h2) -and $map.ContainsKey($o.Text) -and -not $o.Name) {
            $size = if ($o.Style -eq $h1) { 32 } else { 22 }
            $img = New-FriasIconImage $map[$o.Text] $size
            $img.Margin = $(if ($size -eq 32) { '0,0,10,-6' } else { '0,0,7,-4' })
            $c = New-Object System.Windows.Documents.InlineUIContainer($img)
            $c.BaselineAlignment = 'Bottom'
            $o.Inlines.InsertBefore($o.Inlines.FirstInline, $c)
            continue
        }
        if ($o -is [System.Windows.DependencyObject]) {
            foreach ($ch in [System.Windows.LogicalTreeHelper]::GetChildren($o)) { if ($ch -is [System.Windows.DependencyObject]) { $stack.Push($ch) } }
        }
    }
}
#endregion

#region 10-core.ps1
# ---------------------------------------------------------------------------
# Núcleo: log, dry-run, journal de desfazer e helpers que gravam o estado
# anterior antes de mudar qualquer coisa.
# Todas as funções seguem o padrão Verbo-Frias* para serem injetadas no
# runspace de trabalho da GUI.
# ---------------------------------------------------------------------------

function Initialize-FriasState {
    foreach ($d in 'undo', 'backup', 'logs', 'reports', 'files') {
        $p = Join-Path $global:FriasCtx.StateDir $d
        if (-not (Test-Path $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
    }
    if (-not $global:FriasCtx.LogFile) {
        $global:FriasCtx.LogFile = Join-Path $global:FriasCtx.StateDir ("logs\frias-{0:yyyyMMdd-HHmmss}.log" -f (Get-Date))
    }
}

function Write-FriasLog {
    param([string]$Message, [ValidateSet('info', 'ok', 'warn', 'error', 'dry', 'step')][string]$Level = 'info')
    $prefix = @{ info = '   '; ok = ' OK'; warn = ' !!'; error = 'ERR'; dry = 'DRY'; step = '==>' }[$Level]
    $Message = Convert-FriasText $Message
    $line = '{0:HH:mm:ss} {1} {2}' -f (Get-Date), $prefix, $Message
    $sync = $global:FriasCtx.Sync
    if ($sync) { $sync.Log.Enqueue($line) }
    else {
        $color = @{ info = 'Gray'; ok = 'Green'; warn = 'Yellow'; error = 'Red'; dry = 'Cyan'; step = 'White' }[$Level]
        Write-Host $line -ForegroundColor $color
    }
    if ($global:FriasCtx.LogFile) {
        try { Add-Content -LiteralPath $global:FriasCtx.LogFile -Value $line -Encoding UTF8 } catch { }
    }
}

function Test-FriasDryRun { [bool]$global:FriasCtx.DryRun }

function Set-FriasProgress {
    param([int]$Done, [int]$Total, [string]$Text)
    $sync = $global:FriasCtx.Sync
    if ($sync) { $sync.ProgressDone = $Done; $sync.ProgressTotal = $Total; $sync.ProgressText = $Text }
}

# Andamento para a tela de instalação: etapas e apps (lidos pela GUI)
function Set-FriasRunStep([string]$Id, [string]$Status) { $s = $global:FriasCtx.Sync; if ($s -and $s.Steps) { $s.Steps[$Id] = $Status } }
function Set-FriasRunItem([string]$Id, [string]$Status) { $s = $global:FriasCtx.Sync; if ($s -and $s.Items) { $s.Items[$Id] = $Status } }
function Set-FriasNeedsRestart([string]$Why) { $s = $global:FriasCtx.Sync; if ($s) { $s.NeedsRestart = $true; if ($Why) { $s.RestartWhy = @(@($s.RestartWhy) + $Why | Where-Object { $_ } | Select-Object -Unique) } } }

function Test-FriasCancel {
    $sync = $global:FriasCtx.Sync
    return ($sync -and $sync.Cancel)
}

# ---------------------------------------------------------------- journal --

function Get-FriasJournalPath([string]$Id) {
    Join-Path $global:FriasCtx.StateDir ("undo\{0}.json" -f ($Id -replace '[^\w\.-]', '_'))
}

function Start-FriasJournal {
    param([string]$Id, [string]$Title)
    $global:FriasCtx.JournalId = $Id
    $existing = @()
    $path = Get-FriasJournalPath $Id
    if (Test-Path $path) {
        try { $existing = @((Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json).Entries) } catch { $existing = @() }
    }
    $global:FriasCtx.Journal = @{
        Id = $Id; Title = $Title; Entries = [System.Collections.ArrayList]@($existing)
        Keys = @{}  # entradas que já têm o valor ORIGINAL gravado
    }
    foreach ($e in $existing) { $global:FriasCtx.Journal.Keys[(Get-FriasJournalKey $e)] = $true }
}

function Get-FriasJournalKey($e) {
    switch ($e.Type) {
        'Reg'      { "Reg|$($e.Path)|$($e.Name)" }
        'Service'  { "Service|$($e.Name)" }
        'Task'     { "Task|$($e.TaskPath)$($e.TaskName)" }
        'File'     { "File|$($e.Path)" }
        'Defender' { "Defender|$($e.Kind)|$($e.Value)" }
        default    { "$($e.Type)|$($e.Description)" }
    }
}

function Add-FriasJournalEntry {
    param([hashtable]$Entry)
    $j = $global:FriasCtx.Journal
    if (-not $j -or (Test-FriasDryRun)) { return }
    $key = Get-FriasJournalKey ([pscustomobject]$Entry)
    if ($j.Keys.ContainsKey($key)) { return }   # mantém o valor original da 1a aplicação
    $j.Keys[$key] = $true
    [void]$j.Entries.Add([pscustomobject]$Entry)
}

function Stop-FriasJournal {
    $j = $global:FriasCtx.Journal
    $global:FriasCtx.Journal = $null
    $global:FriasCtx.JournalId = $null
    if (-not $j -or (Test-FriasDryRun) -or $j.Entries.Count -eq 0) { return }
    $obj = [ordered]@{
        Id = $j.Id; Title = $j.Title; Applied = (Get-Date).ToString('s')
        Computer = $env:COMPUTERNAME; Entries = @($j.Entries)
    }
    $obj | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Get-FriasJournalPath $j.Id) -Encoding UTF8
}

function Get-FriasJournals {
    $dir = Join-Path $global:FriasCtx.StateDir 'undo'
    if (-not (Test-Path $dir)) { return @() }
    Get-ChildItem $dir -Filter *.json | ForEach-Object {
        try {
            $o = Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            [pscustomobject]@{ Id = $o.Id; Title = $o.Title; Applied = $o.Applied; Count = @($o.Entries).Count; Path = $_.FullName }
        } catch { }
    } | Sort-Object Applied -Descending
}

function Undo-FriasJournal {
    param([string]$Id)
    $path = Get-FriasJournalPath $Id
    if (-not (Test-Path $path)) { Write-FriasLog "Nada para desfazer em '$Id'." warn; return }
    $o = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json
    Write-FriasLog "Desfazendo: $($o.Title) ($Id)" step
    $entries = @($o.Entries); [array]::Reverse($entries)
    $failed = 0
    foreach ($e in $entries) {
        try { Restore-FriasEntry $e }
        catch { $failed++; Write-FriasLog "Falha ao restaurar $(Get-FriasJournalKey $e): $($_.Exception.Message)" error }
    }
    if (-not (Test-FriasDryRun)) {
        if ($failed -eq 0) { Remove-Item $path -Force }
        else { Write-FriasLog "Journal mantido em $path ($failed falhas)." warn }
    }
}

function Restore-FriasEntry {
    param($e)
    $dry = Test-FriasDryRun
    switch ($e.Type) {
        'Reg' {
            if ($e.Existed) {
                $val = ConvertFrom-FriasJsonValue $e.Value $e.Kind
                if ($dry) { Write-FriasLog "restauraria $($e.Path)\$($e.Name) = $(Format-FriasValue $val)" dry; return }
                if (-not (Test-Path $e.Path)) { New-Item -Path $e.Path -Force | Out-Null }
                New-ItemProperty -Path $e.Path -Name $e.Name -Value $val -PropertyType $e.Kind -Force | Out-Null
                Write-FriasLog "restaurado $($e.Path)\$($e.Name)" ok
            } else {
                if ($dry) { Write-FriasLog "removeria $($e.Path)\$($e.Name)" dry; return }
                if (Test-Path $e.Path) { Remove-ItemProperty -Path $e.Path -Name $e.Name -ErrorAction SilentlyContinue }
                Write-FriasLog "removido $($e.Path)\$($e.Name) (não existia antes)" ok
            }
        }
        'Service' {
            $mode = @{ 2 = 'auto'; 3 = 'demand'; 4 = 'disabled' }[[int]$e.Start]
            if ([int]$e.Start -eq 2 -and $e.Delayed) { $mode = 'delayed-auto' }
            if (-not $mode) { $mode = 'demand' }
            if ($dry) { Write-FriasLog "restauraria serviço $($e.Name) para $mode" dry; return }
            & sc.exe config $e.Name start= $mode | Out-Null
            if ($e.WasRunning) { Start-Service -Name $e.Name -ErrorAction SilentlyContinue }
            Write-FriasLog "serviço $($e.Name) -> $mode" ok
        }
        'Task' {
            if ($dry) { Write-FriasLog "reativaria tarefa $($e.TaskPath)$($e.TaskName)" dry; return }
            if ($e.WasEnabled) { Enable-ScheduledTask -TaskPath $e.TaskPath -TaskName $e.TaskName | Out-Null }
            Write-FriasLog "tarefa $($e.TaskName) restaurada" ok
        }
        'File' {
            if ($dry) { Write-FriasLog "restauraria arquivo $($e.Path)" dry; return }
            if ($e.Existed -and $e.Backup -and (Test-Path $e.Backup)) { Copy-Item $e.Backup $e.Path -Force }
            elseif (-not $e.Existed -and (Test-Path $e.Path)) { Remove-Item $e.Path -Force }
            Write-FriasLog "arquivo $($e.Path) restaurado" ok
        }
        'Defender' {
            if ($dry) { Write-FriasLog "removeria exclusão do Defender $($e.Kind): $($e.Value)" dry; return }
            if ($e.Kind -eq 'Path') { Remove-MpPreference -ExclusionPath $e.Value }
            else { Remove-MpPreference -ExclusionProcess $e.Value }
            Write-FriasLog "exclusão do Defender removida: $($e.Value)" ok
        }
        'Command' {
            if ($dry) { Write-FriasLog "executaria: $($e.Undo)" dry; return }
            & ([scriptblock]::Create($e.Undo))
            Write-FriasLog "desfeito: $($e.Description)" ok
        }
        default { Write-FriasLog "Tipo de entrada desconhecido: $($e.Type)" warn }
    }
}

# ---------------------------------------------------------------- valores --

function Format-FriasValue($v) {
    if ($v -is [byte[]]) { return ($v | ForEach-Object { '{0:X2}' -f $_ }) -join ' ' }
    if ($v -is [array] -and @($v).Count -gt 1 -and -not @($v | Where-Object { -not ($_ -is [byte] -or $_ -is [int]) -or [int]$_ -lt 0 -or [int]$_ -gt 255 }).Count) {
        return (@($v) | ForEach-Object { '{0:X2}' -f [int]$_ }) -join ' '   # binário lido do registro vem como lista de números
    }
    if ($v -is [array]) { return '[' + (@($v) -join ' | ') + ']' }
    if ($null -eq $v) { return '(nulo)' }
    return "$v"
}

function ConvertTo-FriasJsonValue($v, [string]$Kind) {
    if ($Kind -eq 'Binary') { return @([byte[]]$v | ForEach-Object { [int]$_ }) }
    if ($Kind -eq 'MultiString') { return @($v) }
    return $v
}

function ConvertFrom-FriasJsonValue($v, [string]$Kind) {
    switch ($Kind) {
        'Binary'      { return [byte[]]@($v | ForEach-Object { [byte]$_ }) }
        'DWord'       { return (ConvertTo-FriasDword $v) }
        'QWord'       { return [int64]$v }
        'MultiString' { return [string[]]@($v) }
        default       { return [string]$v }
    }
}

function ConvertTo-FriasDword($v) {
    $n = [int64]$v
    if ($n -gt [int32]::MaxValue) { return [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$n), 0) }
    return [int32]$n
}

function Get-FriasRegKind([string]$Path, [string]$Name) {
    try {
        $key = Get-Item -LiteralPath $Path -ErrorAction Stop
        return $key.GetValueKind($Name).ToString()
    } catch { return $null }
}

# --------------------------------------------------------------- registro --

function Get-FriasReg([string]$Path, [string]$Name) {
    try { return (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name } catch { return $null }
}

function Test-FriasRegEquals([string]$Path, [string]$Name, $Value) {
    $cur = Get-FriasReg $Path $Name
    if ($null -eq $cur) { return $false }
    if ($Value -is [byte[]]) { return ((Format-FriasValue ([byte[]]$cur)) -eq (Format-FriasValue ([byte[]]$Value))) }
    if ($Value -is [array]) { return ((@($cur) -join "`n") -eq (@($Value) -join "`n")) }   # MultiString
    if ($cur -is [ValueType] -and $cur -isnot [bool]) {
        # DWord pode voltar como Int32 (-1) ou UInt32 (4294967295): compara a visão sem sinal
        try {
            $a = [int64]$cur; $b = [int64]$Value
            if ($a -lt 0) { $a += 4294967296 }; if ($b -lt 0) { $b += 4294967296 }
            return ($a -eq $b)
        } catch { return $false }
    }
    return ("$cur" -eq "$Value")
}

function Set-FriasReg {
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    if ($Path -like 'HKLM:*' -and -not $global:FriasCtx.IsAdmin) {
        Write-FriasLog "precisa de admin: $Path\$Name" warn
        if (-not (Test-FriasDryRun)) { throw "Sem permissão de admin para $Path" }
        return
    }
    if ($Type -eq 'DWord') { $Value = ConvertTo-FriasDword $Value }
    if ($Type -eq 'Binary') { $Value = [byte[]]$Value }
    if ($Type -eq 'MultiString') { $Value = [string[]]@($Value) }
    $existed = $false; $old = $null; $oldKind = $null
    if (Test-Path -LiteralPath $Path) {
        $old = Get-FriasReg $Path $Name
        if ($null -ne $old) { $existed = $true; $oldKind = Get-FriasRegKind $Path $Name }
    }
    if ($existed -and (Test-FriasRegEquals $Path $Name $Value)) {
        Write-FriasLog "já está ok: $Path\$Name" info
        return
    }
    if (Test-FriasDryRun) {
        Write-FriasLog ("{0}\{1}: {2} -> {3}" -f $Path, $Name, $(if ($existed) { Format-FriasValue $old } else { (T '(não existe)') }), (Format-FriasValue $Value)) dry
        return
    }
    Add-FriasJournalEntry @{ Type = 'Reg'; Path = $Path; Name = $Name; Existed = $existed; Kind = $(if ($oldKind) { $oldKind } else { $Type }); Value = $(if ($existed) { ConvertTo-FriasJsonValue $old $oldKind } else { $null }) }
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
    Write-FriasLog "$Path\$Name = $(Format-FriasValue $Value)" ok
}

function Remove-FriasReg {
    param([string]$Path, [string]$Name)
    $old = Get-FriasReg $Path $Name
    if ($null -eq $old) { return }
    $kind = Get-FriasRegKind $Path $Name
    if (Test-FriasDryRun) { Write-FriasLog "removeria $Path\$Name (hoje: $(Format-FriasValue $old))" dry; return }
    Add-FriasJournalEntry @{ Type = 'Reg'; Path = $Path; Name = $Name; Existed = $true; Kind = $kind; Value = (ConvertTo-FriasJsonValue $old $kind) }
    Remove-ItemProperty -LiteralPath $Path -Name $Name
    Write-FriasLog "removido $Path\$Name" ok
}

# --------------------------------------------------------------- serviços --

function Set-FriasService {
    param([string]$Name, [ValidateSet('Disabled', 'Manual', 'Automatic')][string]$StartupType, [switch]$Stop)
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if (-not $svc) { Write-FriasLog "serviço $Name não existe nesta máquina" info; return }
    $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$Name"
    $start = Get-FriasReg $regPath 'Start'
    $target = @{ Automatic = 2; Manual = 3; Disabled = 4 }[$StartupType]
    if ([int]$start -eq $target -and -not ($Stop -and $svc.Status -eq 'Running')) { Write-FriasLog "já está ok: serviço $Name ($StartupType)" info; return }
    if (-not $global:FriasCtx.IsAdmin) { Write-FriasLog "precisa de admin: serviço $Name" warn; if (-not (Test-FriasDryRun)) { throw 'Sem admin' }; return }
    if (Test-FriasDryRun) { Write-FriasLog "serviço $Name : início $start -> $StartupType$(if ($Stop) { ' e parar' })" dry; return }
    Add-FriasJournalEntry @{ Type = 'Service'; Name = $Name; Start = [int]$start; Delayed = [bool](Get-FriasReg $regPath 'DelayedAutostart'); WasRunning = ($svc.Status -eq 'Running') }
    $mode = @{ Automatic = 'auto'; Manual = 'demand'; Disabled = 'disabled' }[$StartupType]
    $out = & sc.exe config $Name start= $mode 2>&1
    if ($LASTEXITCODE -ne 0) { throw "sc.exe config $Name falhou: $out" }
    if ($Stop -and $svc.Status -eq 'Running') { Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue }
    Write-FriasLog "serviço $Name -> $StartupType" ok
}

function Disable-FriasTask {
    param([string]$TaskPath, [string]$TaskName)
    $t = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $t) { Write-FriasLog "tarefa $TaskPath$TaskName não existe" info; return }
    if ($t.State -eq 'Disabled') { Write-FriasLog "já está ok: tarefa $TaskName desativada" info; return }
    if (Test-FriasDryRun) { Write-FriasLog "desativaria tarefa $TaskPath$TaskName" dry; return }
    Add-FriasJournalEntry @{ Type = 'Task'; TaskPath = $TaskPath; TaskName = $TaskName; WasEnabled = $true }
    Disable-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName | Out-Null
    Write-FriasLog "tarefa $TaskName desativada" ok
}

# ---------------------------------------------------------------- arquivos --

function Set-FriasFileContent {
    param([string]$Path, [string]$Content)
    $existed = Test-Path -LiteralPath $Path
    if ($existed -and ((Get-Content -LiteralPath $Path -Raw) -replace "`r`n", "`n").Trim() -eq ($Content -replace "`r`n", "`n").Trim()) {
        Write-FriasLog "já está ok: $Path" info; return
    }
    if (Test-FriasDryRun) {
        Write-FriasLog "escreveria $Path$(if ($existed) { ' (com backup do atual)' }):" dry
        foreach ($l in ($Content -split "`r?`n")) { Write-FriasLog "    $l" dry }
        return
    }
    $backup = $null
    if ($existed) {
        $backup = Join-Path $global:FriasCtx.StateDir ("files\{0}-{1:yyyyMMddHHmmss}.bak" -f (Split-Path $Path -Leaf), (Get-Date))
        Copy-Item -LiteralPath $Path $backup -Force
    }
    Add-FriasJournalEntry @{ Type = 'File'; Path = $Path; Existed = $existed; Backup = $backup }
    # sem BOM: o WSL lê .wslconfig como texto simples
    [IO.File]::WriteAllText($Path, ($Content -replace "`r?`n", "`r`n"), (New-Object Text.UTF8Encoding $false))
    Write-FriasLog "gravado $Path" ok
}

function Add-FriasDefenderExclusion {
    param([string]$Value, [ValidateSet('Path', 'Process')][string]$Kind = 'Path')
    if (-not (Get-Command Get-MpPreference -ErrorAction SilentlyContinue)) { Write-FriasLog 'Defender não disponível' warn; return }
    $pref = $null
    try { $pref = Get-MpPreference } catch { }
    $cur = if ($Kind -eq 'Path') { @($pref.ExclusionPath) } else { @($pref.ExclusionProcess) }
    # sem admin o Defender devolve "N/A: Must be an administrator..." no lugar da lista
    if ($cur -contains $Value) { Write-FriasLog "já está ok: exclusão $Value" info; return }
    if (Test-FriasDryRun) { Write-FriasLog "adicionaria exclusão do Defender ($Kind): $Value" dry; return }
    if (-not $global:FriasCtx.IsAdmin) { throw 'Exclusões do Defender precisam de admin' }
    Add-FriasJournalEntry @{ Type = 'Defender'; Kind = $Kind; Value = $Value }
    if ($Kind -eq 'Path') { Add-MpPreference -ExclusionPath $Value } else { Add-MpPreference -ExclusionProcess $Value }
    Write-FriasLog "exclusão do Defender ($Kind): $Value" ok
}

# Executa uma ação arbitrária respeitando o dry-run. $UndoCommand (texto) vira
# uma entrada do journal quando a ação tem como ser revertida.
function Invoke-FriasAction {
    param([string]$Description, [scriptblock]$Action, [string]$UndoCommand)
    if (Test-FriasDryRun) { Write-FriasLog "faria: $Description" dry; return }
    if ($UndoCommand) { Add-FriasJournalEntry @{ Type = 'Command'; Description = $Description; Undo = $UndoCommand } }
    & $Action
    Write-FriasLog $Description ok
}

function Invoke-FriasExternal {
    # roda um executável e devolve a saída como texto, sem lançar exceção
    param([string]$File, [string[]]$Arguments)
    # no PS 5.1, stderr de executável vira ErrorRecord; com 'Stop' isso derrubaria a execução
    $ErrorActionPreference = 'Continue'
    $out = & $File @Arguments 2>&1 | ForEach-Object { "$_" } | Out-String
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $out.Trim() }
}

# ------------------------------------------------- proteção antes de aplicar --

function New-FriasRestorePoint {
    if (Test-FriasDryRun) { Write-FriasLog 'criaria ponto de restauração "Frias.dev PC Setup"' dry; return $true }
    if (-not $global:FriasCtx.IsAdmin) { Write-FriasLog 'Ponto de restauração precisa de admin.' warn; return $false }
    Write-FriasLog 'Criando ponto de restauração (pode levar 1-2 min)...' step
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    $oldFreq = Get-FriasReg $key 'SystemRestorePointCreationFrequency'
    try {
        try { Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop } catch { Write-FriasLog "Não deu para ativar a Restauração do Sistema: $($_.Exception.Message)" warn }
        # o Windows bloqueia mais de um ponto a cada 24h; liberamos só durante a criação
        New-ItemProperty -Path $key -Name 'SystemRestorePointCreationFrequency' -Value 0 -PropertyType DWord -Force | Out-Null
        Checkpoint-Computer -Description 'Frias.dev PC Setup' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Write-FriasLog 'Ponto de restauração criado.' ok
        return $true
    } catch {
        Write-FriasLog "Falha ao criar ponto de restauração: $($_.Exception.Message)" error
        return $false
    } finally {
        if ($null -eq $oldFreq) { Remove-ItemProperty -Path $key -Name 'SystemRestorePointCreationFrequency' -ErrorAction SilentlyContinue }
        else { New-ItemProperty -Path $key -Name 'SystemRestorePointCreationFrequency' -Value $oldFreq -PropertyType DWord -Force | Out-Null }
    }
}

function Backup-FriasRegistry {
    param([string[]]$Keys)
    $Keys = @($Keys | Where-Object { $_ } | Sort-Object -Unique)
    if ($Keys.Count -eq 0) { return }
    $dir = Join-Path $global:FriasCtx.StateDir ("backup\{0:yyyyMMdd-HHmmss}" -f (Get-Date))
    if (Test-FriasDryRun) { Write-FriasLog "exportaria $($Keys.Count) chaves do registro para $dir" dry; return }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $i = 0
    foreach ($k in $Keys) {
        $i++
        $regKey = $k -replace '^HKCU:\\', 'HKCU\' -replace '^HKLM:\\', 'HKLM\'
        $file = Join-Path $dir ('{0:D2}-{1}.reg' -f $i, (($regKey -replace '[\\/:*?"<>| ]', '_')))
        if ($file.Length -gt 200) { $file = Join-Path $dir ('{0:D2}.reg' -f $i) }
        $r = Invoke-FriasExternal 'reg.exe' @('export', $regKey, $file, '/y')
        if ($r.ExitCode -ne 0) { Write-FriasLog "chave não exportada (pode não existir): $regKey" info }
    }
    Write-FriasLog "Backup do registro em $dir" ok
}
#endregion

#region 20-apps.ps1
# ---------------------------------------------------------------------------
# Catálogo de apps com dois gerenciadores: winget e Chocolatey.
# A chave de cada app é o ID do winget (é o que vai no JSON do perfil).
# IDs conferidos com `winget show --id <ID> -e` e `choco search <id> --exact`.
#
# A tabela fica em 21-app-data.ps1 e o parser em 22-apps-more.ps1.
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------- ícones --

function Get-FriasIconPath([string]$Id) {
    Join-Path $global:FriasCtx.StateDir ("icons\{0}.png" -f ($Id -replace '[^\w\.-]', '_'))
}

# Baixa os ícones que faltam no cache. Roda num runspace próprio (não trava a GUI).
# Quem não tem ícone (ou falhou) ganha um arquivo .none e vira avatar com a inicial.
function Save-FriasAppIcons {
    param($Done)   # hashtable sincronizada: Id -> caminho do png
    $dir = Join-Path $global:FriasCtx.StateDir 'icons'
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $wc = New-Object Net.WebClient
    $wc.Headers['User-Agent'] = 'FriasSetup'
    foreach ($app in Get-FriasAppCatalog) {
        $png = Get-FriasIconPath $app.Id
        $none = "$png.none"
        if (Test-Path $png) { $Done[$app.Id] = $png; continue }
        if (-not $app.IconUrl -or ((Test-Path $none) -and ((Get-Item $none).LastWriteTime -gt (Get-Date).AddDays(-7)))) { continue }
        try {
            $bytes = $wc.DownloadData($app.IconUrl)
            if ($bytes.Length -lt 100) { throw 'ícone vazio' }
            [IO.File]::WriteAllBytes($png, $bytes)
            $Done[$app.Id] = $png
        } catch { Set-Content -LiteralPath $none -Value "$($_.Exception.Message)" -ErrorAction SilentlyContinue }
    }
}

# ---------------------------------------------------------------- winget --

function Test-FriasWinget {
    if (Get-Command winget.exe -ErrorAction SilentlyContinue) { return $true }
    Write-FriasLog 'winget não encontrado; tentando registrar o App Installer...' warn
    try {
        Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop
        Start-Sleep -Seconds 3
    } catch { }
    if (Get-Command winget.exe -ErrorAction SilentlyContinue) { return $true }
    Write-FriasLog 'Sem winget. Instale o "App Installer" pela Microsoft Store ou use o Chocolatey.' warn
    return $false
}

# IDs instalados segundo o winget (via `winget export`, que é rápido e sai em JSON)
function Get-FriasInstalledApps {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { return @() }
    $ErrorActionPreference = 'Continue'
    # o export falha de vez em quando se outro winget (Store, Windows Update) estiver rodando: tenta de novo
    for ($try = 1; $try -le 3; $try++) {
        $tmp = Join-Path $env:TEMP ("frias-winget-{0}.json" -f [guid]::NewGuid().ToString('N'))
        try {
            $null = & winget.exe export -o $tmp --accept-source-agreements --disable-interactivity 2>&1
            if (Test-Path $tmp) {
                $j = Get-Content $tmp -Raw -Encoding UTF8 | ConvertFrom-Json
                $ids = @($j.Sources | ForEach-Object { $_.Packages } | ForEach-Object { $_.PackageIdentifier })
                if ($ids.Count) { return $ids }
            }
        } catch { }
        finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Seconds (2 * $try)
    }
    return @()
}

# ------------------------------------------------------------ Chocolatey --

function Get-FriasChocoExe {
    $c = Get-Command choco.exe -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $root = if ($env:ChocolateyInstall) { $env:ChocolateyInstall } else { Join-Path $env:ProgramData 'chocolatey' }
    $p = Join-Path $root 'bin\choco.exe'
    if (Test-Path $p) { return $p }
    return $null
}

function Install-FriasChocolatey {
    if (Get-FriasChocoExe) { Write-FriasLog 'Chocolatey já está instalado.' info; return $true }
    if (Test-FriasDryRun) { Write-FriasLog 'instalaria o Chocolatey (script oficial de community.chocolatey.org)' dry; return $true }
    if (-not $global:FriasCtx.IsAdmin) { Write-FriasLog 'Instalar o Chocolatey precisa de admin.' error; return $false }
    Write-FriasLog 'Instalando o Chocolatey...' step
    # roda num processo separado para não mexer na política de execução desta sessão
    $cmd = "Set-ExecutionPolicy Bypass -Scope Process -Force; [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; iex ((New-Object Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1'))"
    $r = Invoke-FriasExternal 'powershell.exe' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $cmd)
    $bin = Join-Path $env:ProgramData 'chocolatey\bin'
    if ($env:Path -notlike "*$bin*") { $env:Path += ";$bin" }
    if (Get-FriasChocoExe) { Write-FriasLog 'Chocolatey instalado.' ok; return $true }
    Write-FriasLog "Falha ao instalar o Chocolatey: $(($r.Output -split "`n" | Select-Object -Last 3) -join ' ')" error
    return $false
}

function Get-FriasChocoInstalled {
    $exe = Get-FriasChocoExe
    if (-not $exe) { return @() }
    $ErrorActionPreference = 'Continue'
    $ver = "$(& $exe --version 2>$null)"
    # choco 2.x: "list" é só local; no 1.x precisa de --local-only
    $listArgs = if ($ver -match '^[01]\.') { @('list', '--local-only', '-r') } else { @('list', '-r') }
    $out = & $exe @listArgs 2>$null
    @($out | Where-Object { $_ -match '^[^|]+\|' } | ForEach-Object { ($_ -split '\|')[0].ToLower() })
}

# -------------------------------------------------------- instalação geral --

# Manager: winget | choco | auto (winget primeiro, Chocolatey se o winget não tiver/falhar)
function Install-FriasApps {
    param([string[]]$Ids, [ValidateSet('winget', 'choco', 'auto')][string]$Manager = 'auto')
    $Ids = @($Ids | Where-Object { $_ })
    if ($Ids.Count -eq 0) { return }
    $catalog = @{}; foreach ($a in Get-FriasAppCatalog) { $catalog[$a.Id] = $a }
    foreach ($id in $Ids) { Set-FriasRunItem $id 'queue' }
    Write-FriasLog "Instalando $($Ids.Count) app(s) via $(@{ winget = 'winget'; choco = 'Chocolatey'; auto = 'winget + Chocolatey' }[$Manager])" step

    $hasWinget = [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
    $needChoco = $Manager -eq 'choco' -or ($Manager -eq 'auto' -and -not $hasWinget)
    if (Test-FriasDryRun) {
        foreach ($id in $Ids) {
            Set-FriasRunItem $id 'sim'
            $choco = $catalog[$id].Choco
            if ($Manager -eq 'choco' -and $choco) { Write-FriasLog "choco install $choco -y" dry }
            elseif ($Manager -eq 'choco') { Write-FriasLog "sem pacote no Chocolatey, usaria o winget: $id" dry }
            else { Write-FriasLog ("winget install --id $id -e" + $(if ($Manager -eq 'auto' -and $choco) { '   ' + ((T '(se falhar: choco install {0})') -f $choco) })) dry }
        }
        if ($needChoco -and -not (Get-FriasChocoExe)) { Write-FriasLog 'instalaria o Chocolatey antes' dry }
        return
    }
    if (-not $hasWinget -and $Manager -ne 'choco') { $hasWinget = Test-FriasWinget }
    if ($needChoco -and -not (Get-FriasChocoExe)) { [void](Install-FriasChocolatey) }
    $chocoExe = Get-FriasChocoExe

    $wingetInstalled = if ($hasWinget) { @(Get-FriasInstalledApps) } else { @() }
    $chocoInstalled = if ($chocoExe) { @(Get-FriasChocoInstalled) } else { @() }

    $viaWinget = {
        param($id)
        $r = Invoke-FriasExternal 'winget.exe' @('install', '--id', $id, '-e', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
        # -1978335189 = já instalado / sem atualização
        if ($r.ExitCode -eq 0 -or $r.ExitCode -eq -1978335189) { return $true }
        Write-FriasLog ("winget falhou: {0} (código {1}) {2}" -f $id, $r.ExitCode, (($r.Output -split "`n" | Select-Object -Last 2) -join ' ')) warn
        return $false
    }
    $viaChoco = {
        param($pkg)
        $r = Invoke-FriasExternal $chocoExe @('install', $pkg, '-y', '--no-progress', '-r')
        # 1641/3010 = instalou e pede reinício
        if ($r.ExitCode -in 0, 1641, 3010) { return $true }
        Write-FriasLog ("choco falhou: {0} (código {1}) {2}" -f $pkg, $r.ExitCode, (($r.Output -split "`n" | Select-Object -Last 2) -join ' ')) warn
        return $false
    }

    foreach ($id in $Ids) {
        if (Test-FriasCancel) { Write-FriasLog 'Cancelado.' warn; return }
        $app = $catalog[$id]
        $choco = if ($app) { $app.Choco } else { $null }
        $name = if ($app) { $app.Name } else { $id }
        if ($wingetInstalled -contains $id -or ($choco -and $chocoInstalled -contains $choco.ToLower())) { Write-FriasLog "já instalado: $name" info; Set-FriasRunItem $id 'skip'; continue }
        Write-FriasLog "instalando $name ..." info
        Set-FriasRunItem $id 'installing'
        $ok = $false
        switch ($Manager) {
            'winget' { if ($hasWinget) { $ok = & $viaWinget $id } }
            'choco' {
                if ($chocoExe -and $choco) { $ok = & $viaChoco $choco }
                elseif ($hasWinget) { Write-FriasLog "$name não tem pacote no Chocolatey; usando o winget" info; $ok = & $viaWinget $id }
            }
            'auto' {
                if ($hasWinget) { $ok = & $viaWinget $id }
                if (-not $ok -and $choco) {
                    if (-not $chocoExe -and (Install-FriasChocolatey)) { $chocoExe = Get-FriasChocoExe }
                    if ($chocoExe) { Write-FriasLog "tentando pelo Chocolatey: $choco" info; $ok = & $viaChoco $choco }
                }
            }
        }
        if ($ok -and $id -eq 'Microsoft.PowerToys') {
            # o instalador abre a tela de boas-vindas sozinho; fecha só ela (o PowerToys continua rodando)
            Start-Sleep -Seconds 6
            Get-Process -Name 'PowerToys.Settings', 'PowerToys.OOBE' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        }
        if ($ok) { Write-FriasLog "instalado: $name" ok; Set-FriasRunItem $id 'ok' } else { Write-FriasLog "não instalado: $name" error; Set-FriasRunItem $id 'fail' }
    }
}

function Update-FriasAllApps {
    param([ValidateSet('winget', 'choco', 'auto')][string]$Manager = 'auto')
    if (Test-FriasDryRun) {
        if ($Manager -ne 'choco') { Write-FriasLog 'winget upgrade --all' dry }
        if ($Manager -ne 'winget' -and (Get-FriasChocoExe)) { Write-FriasLog 'choco upgrade all -y' dry }
        return
    }
    if ($Manager -ne 'choco' -and (Test-FriasWinget)) {
        Write-FriasLog 'Atualizando tudo pelo winget (winget upgrade --all)...' step
        $r = Invoke-FriasExternal 'winget.exe' @('upgrade', '--all', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
        Write-FriasLog ("winget upgrade terminou (código {0})" -f $r.ExitCode) $(if ($r.ExitCode -eq 0) { 'ok' } else { 'warn' })
    }
    $choco = Get-FriasChocoExe
    if ($Manager -ne 'winget' -and $choco) {
        Write-FriasLog 'Atualizando tudo pelo Chocolatey (choco upgrade all)...' step
        $r = Invoke-FriasExternal $choco @('upgrade', 'all', '-y', '--no-progress', '-r')
        Write-FriasLog ("choco upgrade terminou (código {0})" -f $r.ExitCode) $(if ($r.ExitCode -in 0, 1641, 3010) { 'ok' } else { 'warn' })
    }
}
#endregion

#region 21-app-data.ps1
# Catálogo de apps. Base: catálogo do WinUtil (Chris Titus Tech, licença MIT) + extras do Frias.dev.
# Colunas: winget | nome | categoria | foss | choco | ícone | descrição pt-BR | descrição en
function Get-FriasAppTable {
@'
Brave.Brave | Brave | browsers | 1 | brave | brave.com | Navegador focado em privacidade, com bloqueio de anúncios embutido. | Privacy-focused browser with a built-in ad blocker.
Hibbiki.Chromium | Chromium | browsers | 1 | chromium | chromium.org | Base open source do Chrome, sem os serviços do Google. | The open-source base of Chrome, without Google services.
Mozilla.Firefox | Firefox | browsers | 1 | Firefox | firefox.com | Navegador livre da Mozilla, com foco em privacidade e extensões. | Mozilla's free browser, focused on privacy and extensions.
Mozilla.Firefox.ESR | Firefox ESR | browsers | 1 | FirefoxESR | firefox.com | Versão de suporte estendido do Firefox, com menos mudanças. Boa para empresas. | Extended Support Release of Firefox, with fewer changes. Good for businesses.
Ablaze.Floorp | Floorp | browsers | 1 | floorp | floorp.app | Navegador baseado no Firefox, cheio de opções de personalização. | Firefox-based browser packed with customization options.
Google.Chrome | Google Chrome | browsers | 0 | GoogleChrome | google.com/chrome | Navegador do Google, rápido e com sincronização da conta. | Google's browser, fast and synced with your account.
ImputNet.Helium | Helium | browsers | 1 | helium | helium.computer | Navegador leve baseado no Chromium, sem rastreamento e com bloqueador de anúncios. | Lightweight Chromium-based browser with no tracking and a built-in ad blocker.
LibreWolf.LibreWolf | LibreWolf | browsers | 1 | librewolf | librewolf.net | Firefox ajustado para privacidade, sem telemetria e com bloqueador de anúncios. | Privacy-tuned Firefox with no telemetry and an ad blocker included.
Microsoft.Edge | Microsoft Edge | browsers | 0 | microsoft-edge | microsoft.com/edge | Navegador da Microsoft que já vem no Windows, baseado no Chromium. | Microsoft's Chromium-based browser that ships with Windows.
MullvadVPN.MullvadBrowser | Mullvad Browser | browsers | 1 |  | mullvad.net | Navegador anti-rastreamento feito pela Mullvad com o Tor Project, sem a rede Tor. | Anti-tracking browser by Mullvad and the Tor Project, without the Tor network.
Opera.Opera | Opera | browsers | 0 | Opera | opera.com | Navegador com VPN gratuita, bloqueador de anúncios e mensageiros na barra lateral. | Browser with a free VPN, ad blocker and messengers in the sidebar.
Opera.OperaGX | Opera GX | browsers | 0 | opera-gx | operagx.gg | Versão gamer do Opera, com limite de RAM e CPU e integração com Twitch e Discord. | Gaming version of Opera with RAM/CPU limiters and Twitch and Discord integration.
TorProject.TorBrowser | Tor Browser | browsers | 1 | tor-browser | torproject.org | Navega pela rede Tor para esconder sua localização e evitar rastreamento. | Browses through the Tor network to hide your location and avoid tracking.
eloston.ungoogled-chromium | Ungoogled Chromium | browsers | 1 | ungoogled-chromium |  | Chromium sem nenhuma dependência dos serviços do Google. | Chromium with all dependencies on Google services removed.
Vivaldi.Vivaldi | Vivaldi | browsers | 0 | Vivaldi | vivaldi.com | Navegador muito personalizável, com abas empilhadas, e-mail e agenda embutidos. | Highly customizable browser with tab stacks and built-in mail and calendar.
Waterfox.Waterfox | Waterfox | browsers | 1 | waterfox | waterfox.net | Navegador baseado no Firefox, focado em privacidade e desempenho. | Firefox-based browser focused on privacy and performance.
Zen-Team.Zen-Browser | Zen Browser | browsers | 1 |  | zen-browser.app | Navegador baseado no Firefox com abas verticais e visual moderno. | Firefox-based browser with vertical tabs and a modern look.
Betterbird.Betterbird | Betterbird | communication | 1 | betterbird | betterbird.eu | Versão melhorada do Thunderbird, com correções e recursos extras. | An improved Thunderbird build with extra fixes and features.
ChatterinoTeam.Chatterino | Chatterino | communication | 1 | chatterino | chatterino.com | Cliente de chat da Twitch leve e cheio de recursos. | Lightweight, feature-rich Twitch chat client.
Discord.Discord | Discord | communication | 0 | discord | discord.com | Chat de voz, vídeo e texto para comunidades e amigos. | Voice, video and text chat for communities and friends.
SpikeHD.Dorion | Dorion | communication | 1 | dorion |  | Cliente alternativo e leve do Discord, com suporte a temas e plugins. | Lightweight alternative Discord client with themes and plugins.
Element.Element | Element | communication | 1 | element-desktop | element.io | Mensageiro seguro e descentralizado baseado no protocolo Matrix. | Secure, decentralized messenger built on the Matrix protocol.
Microsoft.Teams | Microsoft Teams | communication | 0 | microsoft-teams-new-bootstrapper | teams.microsoft.com | Chat, reuniões e colaboração da Microsoft para trabalho e escola. | Microsoft's chat, meetings and collaboration for work and school.
Proton.ProtonMail | Proton Mail | communication | 1 | protonmail | proton.me | App de e-mail criptografado da Proton para o desktop. | Proton's encrypted email app for the desktop.
Tox.qTox | qTox | communication | 1 | qtox |  | Mensageiro P2P criptografado, sem servidores centrais. | Encrypted peer-to-peer messenger with no central servers.
OpenWhisperSystems.Signal | Signal | communication | 1 | signal | signal.org/download | Mensageiro com criptografia de ponta a ponta. Precisa do app no celular. | End-to-end encrypted messenger. Requires the phone app.
SlackTechnologies.Slack | Slack | communication | 0 | slack | slack.com | Chat em canais para equipes e empresas. | Channel-based chat for teams and companies.
TeamSpeakSystems.TeamSpeakClient | TeamSpeak 3 | communication | 0 | teamspeak | teamspeak.com | Chat de voz com baixa latência, muito usado em jogos. | Low-latency voice chat, popular for gaming.
TeamSpeakSystems.TeamSpeakClient.Beta.6 | TeamSpeak 6 | communication | 0 |  | teamspeak.com | Nova geração do TeamSpeak, com visual novo, vídeo e compartilhamento de tela. | Next-gen TeamSpeak with a new look, video and screen sharing.
Telegram.TelegramDesktop | Telegram | communication | 1 | telegram | telegram.org | Mensageiro rápido na nuvem, com grupos e canais grandes. | Fast cloud messenger with large groups and channels.
Mozilla.Thunderbird | Thunderbird | communication | 1 | thunderbird | thunderbird.net | Cliente de e-mail, agenda e contatos da Mozilla. | Mozilla's email, calendar and contacts client.
Vencord.Vesktop | Vesktop | communication | 1 |  | vesktop.dev | Cliente do Discord com Vencord embutido, mais leve e com compartilhamento de tela melhor. | Discord client with Vencord built in, lighter and with better screen sharing.
Rakuten.Viber | Viber | communication | 0 | viber | viber.com | Mensagens e chamadas gratuitas com criptografia. | Free encrypted messages and calls.
9NKSQGP7F2NH | WhatsApp | communication | 0 |  | whatsapp.com | WhatsApp no PC, com conversas, chamadas de voz e vídeo. | WhatsApp on your PC, with chats and voice and video calls.
Zoom.Zoom | Zoom | communication | 0 | zoom | zoom.us | Videochamadas e reuniões online. | Video calls and online meetings.
Microsoft.DotNet.SDK.10 | .NET SDK 10 | development | 1 | dotnet-sdk | dotnet.microsoft.com | Kit para criar e compilar apps .NET 10 (C#, F#), a versão LTS atual. | Kit to build and compile .NET 10 apps (C#, F#), the current LTS.
EclipseAdoptium.Temurin.21.JDK | Eclipse Temurin 21 | development | 1 | temurin21 | adoptium.net | JDK 21 gratuito e open source da Eclipse, para Java e Kotlin. | Free, open-source JDK 21 from Eclipse, for Java and Kotlin.
DenoLand.Deno | Deno | development | 1 | deno | deno.com | Runtime de JavaScript e TypeScript com segurança e ferramentas embutidas. | JavaScript and TypeScript runtime with built-in security and tooling.
PHP.PHP.8.4 | PHP 8.4 | development | 1 | php | php.net | Linguagem PHP para rodar e testar projetos web localmente. | The PHP language to run and test web projects locally.
LLVM.LLVM | LLVM (Clang) | development | 1 | llvm | llvm.org | Compilador Clang e ferramentas para C e C++. | Clang compiler and tools for C and C++.
MSYS2.MSYS2 | MSYS2 | development | 1 | msys2 | msys2.org | Ambiente com GCC, make e pacotes Unix para compilar C e C++ no Windows. | Environment with GCC, make and Unix packages to build C and C++ on Windows.
Microsoft.DotNet.SDK.9 | .NET SDK 9 | development | 1 | dotnet-9.0-sdk | dotnet.microsoft.com | Kit para criar e compilar apps .NET 9 (C#, F#). | Kit to build and compile .NET 9 apps (C#, F#).
Amazon.Corretto.21.JDK | Amazon Corretto 21 | development | 1 | corretto21jdk | aws.amazon.com | JDK gratuito da Amazon para Java 21 (LTS). | Amazon's free JDK for Java 21 (LTS).
Amazon.Corretto.25.JDK | Amazon Corretto 25 | development | 1 | corretto25jdk | aws.amazon.com | JDK gratuito da Amazon para Java 25 (LTS). | Amazon's free JDK for Java 25 (LTS).
Amazon.Corretto.8.JDK | Amazon Corretto 8 | development | 1 | corretto8jdk | aws.amazon.com | JDK gratuito da Amazon para Java 8 (LTS), para sistemas legados. | Amazon's free JDK for Java 8 (LTS), for legacy systems.
Google.AndroidStudio | Android Studio | development | 0 | AndroidStudio | developer.android.com | IDE oficial para criar apps Android, com emulador. | Official IDE for building Android apps, with an emulator.
ArduinoSA.IDE.stable | Arduino IDE | development | 1 | arduino | arduino.cc | Programe e grave código em placas Arduino e compatíveis. | Write and upload code to Arduino and compatible boards.
Bruno.Bruno | Bruno | development | 1 | bruno | usebruno.com | Cliente de APIs open source que salva as coleções em arquivos locais. | Open-source API client that stores collections as local files.
Oven-sh.Bun | Bun | development | 1 | bun | bun.sh | Runtime JavaScript rápido com gerenciador de pacotes e bundler. | Fast JavaScript runtime with a package manager and bundler.
OpenAI.ChatGPT | ChatGPT | development | 0 |  | chatgpt.com | App oficial do ChatGPT para Windows. | Official ChatGPT app for Windows.
Anthropic.Claude | Claude | development | 0 | claude | claude.ai | App do Claude, o assistente de IA da Anthropic. | App for Claude, Anthropic's AI assistant.
Anthropic.ClaudeCode | Claude Code | development | 0 | claude-code | code.claude.com | Agente de programação da Anthropic que roda no terminal. | Anthropic's coding agent that runs in your terminal.
Kitware.CMake | CMake | development | 1 | cmake | cmake.org | Gera builds multiplataforma para projetos C e C++. | Cross-platform build generator for C and C++ projects.
OpenAI.Codex | Codex CLI | development | 1 | codex | developers.openai.com | Agente de programação da OpenAI que roda no terminal. | OpenAI's coding agent that runs in your terminal.
Anysphere.Cursor | Cursor | development | 0 | cursoride | cursor.com | Editor de código baseado no VS Code com IA integrada. | VS Code-based code editor with built-in AI.
DBeaver.DBeaver.Community | DBeaver | development | 1 | dbeaver | dbeaver.io | Cliente de banco de dados universal (MySQL, PostgreSQL, SQL Server e mais). | Universal database client (MySQL, PostgreSQL, SQL Server and more).
Docker.DockerDesktop | Docker Desktop | development | 0 | docker-desktop | docker.com | Rode containers no Windows com interface gráfica. | Run containers on Windows with a graphical interface.
Schniz.fnm | Fast Node Manager | development | 1 | fnm |  | Instala e alterna versões do Node.js rapidinho. | Installs and switches Node.js versions quickly.
junegunn.fzf | fzf | development | 1 | fzf |  | Busca difusa no terminal para arquivos, histórico e mais. | Fuzzy finder for the terminal: files, history and more.
Git.Git | Git | development | 1 | git | git-scm.com | Controle de versão para código, com Git Bash. | Version control for code, with Git Bash.
GitExtensionsTeam.GitExtensions | Git Extensions | development | 1 | gitextensions | gitextensions.github.io | Interface gráfica completa para usar o Git. | Full-featured graphical interface for Git.
GitHub.cli | GitHub CLI | development | 1 | gh | url:https://github.githubassets.com/favicons/favicon-dark.png | Use o GitHub pelo terminal: PRs, issues e repositórios. | Use GitHub from the terminal: PRs, issues and repos.
GitHub.GitHubDesktop | GitHub Desktop | development | 1 | github-desktop | desktop.github.com | App simples para usar Git e GitHub sem linha de comando. | Simple app to use Git and GitHub without the command line.
GoLang.Go | Go | development | 1 | golang | go.dev | Linguagem do Google, simples e rápida, ótima para back-end. | Google's simple, fast language, great for back ends.
GodotEngine.GodotEngine | Godot Engine | development | 1 | godot | godotengine.org | Motor de jogos 2D e 3D livre e leve. | Free, lightweight 2D and 3D game engine.
HeidiSQL.HeidiSQL | HeidiSQL | development | 1 | HeidiSQL | heidisql.com | Cliente leve para MySQL, MariaDB, PostgreSQL e SQL Server. | Lightweight client for MySQL, MariaDB, PostgreSQL and SQL Server.
Hugo.Hugo.Extended | Hugo | development | 1 | hugo-extended | gohugo.io | Gerador de sites estáticos muito rápido. | Very fast static site generator.
Insomnia.Insomnia | Insomnia | development | 1 | insomnia-rest-api-client | insomnia.rest | Cliente para testar APIs REST, GraphQL e gRPC. | Client for testing REST, GraphQL and gRPC APIs.
JetBrains.Toolbox | JetBrains Toolbox | development | 0 | jetbrainstoolbox | jetbrains.com | Instala e atualiza as IDEs da JetBrains (IntelliJ, PyCharm, etc.). | Installs and updates JetBrains IDEs (IntelliJ, PyCharm, etc.).
JesseDuffield.lazygit | lazygit | development | 1 | lazygit |  | Interface de terminal simples para comandos Git. | Simple terminal UI for Git commands.
ElementLabs.LMStudio | LM Studio | development | 0 | lmstudio | lmstudio.ai | Baixe e rode modelos de IA localmente, com interface amigável. | Download and run AI models locally with a friendly interface.
rjpcomputing.luaforwindows | Lua for Windows | development | 1 | Lua |  | Ambiente Lua para Windows com bibliotecas e exemplos. | Lua environment for Windows with libraries and examples.
MongoDB.Compass.Full | MongoDB Compass | development | 0 | mongodb-compass | mongodb.com | Interface gráfica oficial para explorar e consultar bancos MongoDB. | Official GUI to explore and query MongoDB databases.
Oracle.MySQLWorkbench | MySQL Workbench | development | 1 | mysql.workbench | mysql.com | Ferramenta oficial para modelar e administrar bancos MySQL. | Official tool to design and manage MySQL databases.
Neovim.Neovim | Neovim | development | 1 | neovim | neovim.io | Editor de texto modal no terminal, evolução do Vim. | Modal terminal text editor, the evolution of Vim.
OpenJS.NodeJS | Node.js (Current) | development | 1 | nodejs | nodejs.org | Versão mais recente do Node.js, com os recursos novos. | Latest Node.js release with the newest features.
OpenJS.NodeJS.LTS | Node.js LTS | development | 1 | nodejs-lts | nodejs.org | JavaScript fora do navegador, versão de suporte longo (recomendada). | JavaScript outside the browser, long-term support version (recommended).
Notepad++.Notepad++ | Notepad++ | development | 1 | notepadplusplus | notepad-plus-plus.org | Editor de texto e código leve, com abas e realce de sintaxe. | Lightweight text and code editor with tabs and syntax highlighting.
JanDeDobbeleer.OhMyPosh | Oh My Posh | development | 1 | oh-my-posh | ohmyposh.dev | Deixa o prompt do terminal bonito e informativo. | Makes your terminal prompt pretty and informative.
Ollama.Ollama | Ollama | development | 1 | Ollama | ollama.com | Rode modelos de IA como Llama e Gemma no seu PC. | Run AI models like Llama and Gemma on your PC.
Anomaly.OpenCode | OpenCode | development | 1 | opencode |  | Agente de programação com IA open source para o terminal. | Open-source AI coding agent for the terminal.
PostgreSQL.pgAdmin | pgAdmin 4 | development | 1 | pgadmin4 | pgadmin.org | Ferramenta oficial para administrar bancos PostgreSQL. | Official tool to manage PostgreSQL databases.
pnpm.pnpm | pnpm | development | 1 | pnpm | pnpm.io | Gerenciador de pacotes Node.js rápido e econômico em disco. | Fast, disk-efficient Node.js package manager.
Postman.Postman | Postman | development | 0 | postman | postman.com | Plataforma para testar e documentar APIs. | Platform for testing and documenting APIs.
Python.Python.3.14 | Python 3 | development | 1 | python | python.org | Linguagem versátil para automação, dados, IA e web. | Versatile language for automation, data, AI and web.
BurntSushi.ripgrep.MSVC | ripgrep | development | 1 | ripgrep |  | Busca texto em arquivos de forma muito rápida no terminal. | Searches text in files very quickly from the terminal.
RubyInstallerTeam.Ruby.4.0 | Ruby | development | 1 | ruby | rubyinstaller.org | Linguagem Ruby para Windows, com o RubyInstaller. | The Ruby language for Windows, via RubyInstaller.
Rustlang.Rustup | Rust (rustup) | development | 1 | rustup.install | rust-lang.org | Instalador oficial do Rust, gerencia versões e ferramentas. | Official Rust installer; manages toolchains and tools.
Starship.Starship | Starship | development | 1 | starship | starship.rs | Prompt de terminal rápido e personalizável para qualquer shell. | Fast, customizable terminal prompt for any shell.
SublimeHQ.SublimeText.4 | Sublime Text | development | 0 | sublimetext4 | sublimetext.com | Editor de código rápido e elegante. | Fast, elegant code editor.
Unity.UnityHub | Unity Hub | development | 0 | unity-hub | unity.com | Instala o motor Unity e gerencia seus projetos de jogos. | Installs the Unity engine and manages your game projects.
astral-sh.uv | uv | development | 1 | uv | astral.sh | Gerenciador de pacotes e projetos Python extremamente rápido. | Extremely fast Python package and project manager.
Hashicorp.Vagrant | Vagrant | development | 0 | vagrant | developer.hashicorp.com | Cria e gerencia ambientes de máquinas virtuais por código. | Builds and manages virtual machine environments from code.
Microsoft.VisualStudio.2022.Community | Visual Studio 2022 | development | 0 | visualstudio2022community |  | IDE completa da Microsoft para C#, C++ e .NET (Community). | Microsoft's full IDE for C#, C++ and .NET (Community).
Microsoft.VisualStudio.Community | Visual Studio 2026 | development | 0 | visualstudio2026community |  | Nova versão da IDE da Microsoft para C#, C++ e .NET (Community). | New version of Microsoft's IDE for C#, C++ and .NET (Community).
Microsoft.VisualStudioCode | VS Code | development | 1 | vscode | code.visualstudio.com | Editor de código da Microsoft, leve e com milhares de extensões. | Microsoft's lightweight code editor with thousands of extensions.
VSCodium.VSCodium | VSCodium | development | 1 | vscodium | vscodium.com | VS Code sem telemetria e sem a marca da Microsoft. | VS Code without telemetry or Microsoft branding.
Yarn.Yarn | Yarn | development | 1 | yarn | yarnpkg.com | Gerenciador de pacotes para projetos JavaScript. | Package manager for JavaScript projects.
ZedIndustries.Zed | Zed | development | 1 | zed | zed.dev | Editor de código muito rápido, com colaboração e IA. | Very fast code editor with collaboration and AI.
Adobe.Acrobat.Reader.64-bit | Adobe Acrobat Reader | documents | 0 | adobereader | adobe.com | Leitor de PDF da Adobe, com assinatura e comentários. | Adobe's PDF reader, with signing and comments.
Anki.Anki | Anki | documents | 1 | anki | apps.ankiweb.net | Flashcards com repetição espaçada para estudar e memorizar. | Spaced-repetition flashcards for studying and memorizing.
Foxit.FoxitReader | Foxit PDF Reader | documents | 0 | FoxitReader | foxit.com | Leitor de PDF leve e rápido. | Lightweight, fast PDF reader.
Joplin.Joplin | Joplin | documents | 1 | joplin | joplinapp.org | Anotações e listas em Markdown com sincronização e criptografia. | Markdown notes and to-dos with sync and encryption.
TheDocumentFoundation.LibreOffice | LibreOffice | documents | 1 | libreoffice-fresh | libreoffice.org | Pacote de escritório livre: textos, planilhas e apresentações. | Free office suite: documents, spreadsheets and presentations.
Microsoft.Office | Microsoft 365 (Office) | documents | 0 | Office365Business | microsoft365.com | Word, Excel, PowerPoint e Outlook. Precisa de assinatura ou licença. | Word, Excel, PowerPoint and Outlook. Requires a subscription or license.
Cyanfish.NAPS2 | NAPS2 | documents | 1 | naps2 | naps2.com | Digitaliza documentos do scanner direto para PDF. | Scans documents straight to PDF.
Notion.Notion | Notion | documents | 0 | notion | notion.so | Notas, documentos, tarefas e wikis num lugar só. | Notes, docs, tasks and wikis in one place.
Obsidian.Obsidian | Obsidian | documents | 0 | obsidian | obsidian.md | Notas em Markdown conectadas, guardadas no seu PC. | Linked Markdown notes stored on your PC.
KDE.Okular | Okular | documents | 1 | okular | okular.kde.org | Visualizador de documentos (PDF, ePub e mais) do KDE. | KDE's document viewer (PDF, ePub and more).
ONLYOFFICE.DesktopEditors | ONLYOFFICE | documents | 1 | onlyoffice | onlyoffice.com | Pacote de escritório com ótima compatibilidade com arquivos do Office. | Office suite with great Microsoft Office file compatibility.
geeksoftwareGmbH.PDF24Creator | PDF24 Creator | documents | 0 | pdf24 | tools.pdf24.org | Cria, junta, comprime e converte PDFs de graça. | Create, merge, compress and convert PDFs for free.
PDFgear.PDFgear | PDFgear | documents | 0 | pdfgear | pdfgear.com | Editor de PDF gratuito com assistente de IA. | Free PDF editor with an AI assistant.
PDFsam.PDFsam | PDFsam Basic | documents | 1 | pdfsam | pdfsam.org | Divide, junta e reorganiza páginas de PDFs. | Split, merge and rearrange PDF pages.
TrackerSoftware.PDF-XChangeEditor | PDF-XChange Editor | documents | 0 | PDFXchangeEditor | pdf-xchange.com | Visualizador e editor de PDF com anotações e OCR. | PDF viewer and editor with annotations and OCR.
pbek.QOwnNotes | QOwnNotes | documents | 1 | qownnotes | qownnotes.org | Notas em Markdown em arquivos locais, com integração ao Nextcloud. | Markdown notes in local files with Nextcloud integration.
Automattic.Simplenote | Simplenote | documents | 1 | simplenote | simplenote.com | Notas simples sincronizadas entre dispositivos. | Simple notes synced across devices.
SumatraPDF.SumatraPDF | SumatraPDF | documents | 1 | sumatrapdf | sumatrapdfreader.org | Leitor de PDF, ePub e quadrinhos minimalista e muito leve. | Minimal, very light reader for PDF, ePub and comics.
Kingsoft.WPSOffice | WPS Office | documents | 0 | wps-office-free | wps.com | Pacote de escritório gratuito compatível com arquivos do Office. | Free office suite compatible with Microsoft Office files.
Xournal++.Xournal++ | Xournal++ | documents | 1 | xournalplusplus | xournalpp.github.io | Anotações à mão e em PDFs, ótimo com caneta. | Handwritten notes and PDF annotation, great with a pen.
DigitalScholar.Zotero | Zotero | documents | 1 | zotero | zotero.org | Organiza referências e gera citações para trabalhos acadêmicos. | Organizes references and generates citations for academic work.
Amazon.Games | Amazon Games | games | 0 | amazongames | amazongames.com | Launcher para jogar os jogos do Prime Gaming e da Amazon. | Launcher for Prime Gaming and Amazon games.
Blizzard.BattleNet | Battle.net | games | 0 |  | battle.net | Launcher da Blizzard para Diablo, Overwatch, WoW e Call of Duty. | Blizzard's launcher for Diablo, Overwatch, WoW and Call of Duty.
Cemu.Cemu | Cemu | games | 1 | cemu | cemu.info | Emulador de Wii U. | Wii U emulator.
Overwolf.CurseForge | CurseForge | games | 0 |  | overwolf.com | Instala e gerencia mods de Minecraft, WoW e outros jogos. | Installs and manages mods for Minecraft, WoW and other games.
ElectronicArts.EADesktop | EA app | games | 0 | ea-app | ea.com | Launcher da Electronic Arts para FC, Battlefield, The Sims e outros. | Electronic Arts' launcher for FC, Battlefield, The Sims and more.
ES-DE.EmulationStation-DE | EmulationStation DE | games | 1 |  | es-de.org | Interface para organizar e abrir jogos de vários emuladores. | Front end to organize and launch games across emulators.
EpicGames.EpicGamesLauncher | Epic Games Launcher | games | 0 | epicgameslauncher | epicgames.com | Loja da Epic com Fortnite e jogos grátis toda semana. | Epic's store with Fortnite and free games every week.
Nvidia.GeForceNow | GeForce NOW | games | 0 | nvidia-geforce-now | nvidia.com | Jogue na nuvem da NVIDIA os jogos que você já tem. | Play the games you own on NVIDIA's cloud.
GOG.Galaxy | GOG Galaxy | games | 0 | goggalaxy | gog.com | Launcher da GOG que junta jogos de várias lojas. | GOG's launcher that brings games from many stores together.
HeroicGamesLauncher.HeroicGamesLauncher | Heroic Games Launcher | games | 1 | heroic-games-launcher | heroicgameslauncher.com | Launcher alternativo e livre para Epic, GOG e Amazon. | Free alternative launcher for Epic, GOG and Amazon.
ItchIo.Itch | itch.io | games | 1 | itch | itch.io | App da itch.io para baixar e jogar jogos indie. | itch.io app to download and play indie games.
RiotGames.LeagueOfLegends.BR | League of Legends (BR) | games | 0 |  | leagueoflegends.com | MOBA da Riot Games, instalado para o servidor do Brasil. | Riot Games' MOBA, installed for the Brazil server.
Mojang.MinecraftLauncher | Minecraft Launcher | games | 0 | minecraft-launcher | minecraft.net | Launcher oficial do Minecraft Java e Bedrock. | Official launcher for Minecraft Java and Bedrock.
Modrinth.ModrinthApp | Modrinth App | games | 1 | modrinth-app | modrinth.com | Launcher de Minecraft com instalação fácil de mods e modpacks. | Minecraft launcher with easy mod and modpack installs.
Playnite.Playnite | Playnite | games | 1 | playnite | playnite.link | Biblioteca única para jogos de todas as lojas e emuladores. | One library for games from every store and emulator.
PrismLauncher.PrismLauncher | Prism Launcher | games | 1 | prismlauncher | prismlauncher.org | Launcher de Minecraft para gerenciar várias instâncias e mods. | Minecraft launcher to manage multiple instances and mods.
Roblox.Roblox | Roblox | games | 0 |  | roblox.com | Plataforma para jogar e criar jogos com a comunidade. | Platform to play and create games with the community.
RockstarGames.Launcher | Rockstar Games Launcher | games | 0 | rockstar-launcher | rockstargames.com | Launcher da Rockstar para GTA V, Red Dead Redemption 2 e outros. | Rockstar's launcher for GTA V, Red Dead Redemption 2 and more.
Valve.Steam | Steam | games | 0 | steam-client | store.steampowered.com | A maior loja de jogos para PC. | The largest PC game store.
Ubisoft.Connect | Ubisoft Connect | games | 0 | ubisoft-connect | ubisoftconnect.com | Launcher da Ubisoft para Assassin's Creed, Rainbow Six e outros. | Ubisoft's launcher for Assassin's Creed, Rainbow Six and more.
RiotGames.Valorant.BR | VALORANT (BR) | games | 0 |  | playvalorant.com | FPS tático da Riot Games, instalado para o servidor do Brasil. | Riot Games' tactical FPS, installed for the Brazil server.
VirtualDesktop.Streamer | Virtual Desktop Streamer | games | 0 |  | vrdesktop.net | Transmite o PC para óculos VR como o Meta Quest pelo Wi-Fi. | Streams your PC to VR headsets like Meta Quest over Wi-Fi.
Microsoft.DotNet.DesktopRuntime.10 | .NET Desktop Runtime 10 | microsoft | 1 | dotnet-10.0-runtime | dotnet.microsoft.com | Necessário para rodar apps de desktop feitos em .NET 10. | Required to run desktop apps built on .NET 10.
Microsoft.DotNet.DesktopRuntime.6 | .NET Desktop Runtime 6 | microsoft | 1 | dotnet-6.0-runtime | dotnet.microsoft.com | Necessário para rodar apps de desktop feitos em .NET 6. | Required to run desktop apps built on .NET 6.
Microsoft.DotNet.DesktopRuntime.8 | .NET Desktop Runtime 8 | microsoft | 1 | dotnet-8.0-runtime | dotnet.microsoft.com | Necessário para rodar apps de desktop feitos em .NET 8. | Required to run desktop apps built on .NET 8.
Microsoft.DotNet.DesktopRuntime.9 | .NET Desktop Runtime 9 | microsoft | 1 | dotnet-9.0-runtime | dotnet.microsoft.com | Necessário para rodar apps de desktop feitos em .NET 9. | Required to run desktop apps built on .NET 9.
Microsoft.Sysinternals.Autoruns | Autoruns | microsoft | 0 | AutoRuns |  | Mostra tudo que inicia com o Windows e deixa desativar. | Shows everything that starts with Windows and lets you disable it.
CodingWondersSoftware.DISMTools.Stable | DISMTools | microsoft | 1 | dismtools |  | Interface gráfica para o DISM: edita e repara imagens do Windows. | GUI for DISM: edit and repair Windows images.
Nlitesoft.NTLite | NTLite | microsoft | 0 | ntlite-free | ntlite.com | Personaliza e enxuga imagens de instalação do Windows. | Customizes and slims down Windows install images.
Microsoft.NuGet | NuGet | microsoft | 1 | NuGet.CommandLine | nuget.org | Gerenciador de pacotes do .NET pela linha de comando. | Command-line package manager for .NET.
Microsoft.OneDrive | OneDrive | microsoft | 0 | onedrive |  | Armazenamento na nuvem da Microsoft, integrado ao Windows. | Microsoft's cloud storage, integrated with Windows.
Microsoft.PowerShell | PowerShell 7 | microsoft | 1 | powershell-core | url:https://github.com/PowerShell.png?size=128 | Versão moderna e multiplataforma do PowerShell. | Modern, cross-platform version of PowerShell.
Microsoft.PowerToys | PowerToys | microsoft | 1 | powertoys |  | Utilitários da Microsoft: FancyZones, PowerToys Run, seletor de cor e mais. | Microsoft utilities: FancyZones, PowerToys Run, color picker and more.
Microsoft.Sysinternals.ProcessExplorer | Process Explorer | microsoft | 0 | procexp |  | Gerenciador de tarefas avançado da Sysinternals. | Advanced task manager from Sysinternals.
Microsoft.Sysinternals.ProcessMonitor | Process Monitor | microsoft | 0 | procmon |  | Monitora em tempo real arquivos, registro e processos. | Real-time monitor for files, registry and processes.
Microsoft.Sysinternals.PsTools | PsTools | microsoft | 0 | pstools |  | Ferramentas de linha de comando para administrar PCs locais e remotos. | Command-line tools to manage local and remote PCs.
Microsoft.Sysinternals.RDCMan | RDCMan | microsoft | 0 | rdcman |  | Gerencia várias conexões de área de trabalho remota. | Manages many remote desktop connections.
Microsoft.Sysinternals.TCPView | TCPView | microsoft | 0 | TcpView |  | Lista em tempo real as conexões de rede de cada programa. | Lists every program's network connections in real time.
Microsoft.VCRedist.2005.x86 | Visual C++ 2005 (32 bits) | microsoft | 0 | vcredist2005 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2005.x64 | Visual C++ 2005 (64 bits) | microsoft | 0 | vcredist2005 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2008.x86 | Visual C++ 2008 (32 bits) | microsoft | 0 | vcredist2008 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2008.x64 | Visual C++ 2008 (64 bits) | microsoft | 0 | vcredist2008 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2010.x86 | Visual C++ 2010 (32 bits) | microsoft | 0 | vcredist2010 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2010.x64 | Visual C++ 2010 (64 bits) | microsoft | 0 | vcredist2010 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2012.x86 | Visual C++ 2012 (32 bits) | microsoft | 0 | vcredist2012 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2012.x64 | Visual C++ 2012 (64 bits) | microsoft | 0 | vcredist2012 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2013.x86 | Visual C++ 2013 (32 bits) | microsoft | 0 | vcredist2013 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2013.x64 | Visual C++ 2013 (64 bits) | microsoft | 0 | vcredist2013 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.DirectX | DirectX (runtime antigo) | microsoft | 0 | directx | microsoft.com | Arquivos do DirectX 9/10 (d3dx9, xinput1_3) que jogos antigos procuram. | DirectX 9/10 files (d3dx9, xinput1_3) that older games look for.
Microsoft.XNARedist | XNA Framework 4.0 | microsoft | 0 | xna | microsoft.com | Necessário para jogos indie feitos em XNA (Terraria, Stardew antigo e outros). | Needed by indie games built on XNA (Terraria, older Stardew and others).
CreativeTechnology.OpenAL | OpenAL | microsoft | 0 | openal | openal.org | Biblioteca de áudio 3D que alguns jogos exigem para ter som. | 3D audio library some games need to play sound.
Nvidia.PhysX | NVIDIA PhysX | games | 0 | physx.legacy | nvidia.com | Física da NVIDIA que alguns jogos antigos exigem para abrir. | NVIDIA physics that some older games need to start.
Microsoft.VCRedist.2015+.x86 | Visual C++ 2015-2022 (32 bits) | microsoft | 0 | vcredist2015 |  | Bibliotecas do Visual C++ que muitos programas e jogos 32 bits exigem. | Visual C++ libraries that many 32-bit programs and games need.
Microsoft.VCRedist.2015+.x64 | Visual C++ 2015-2022 (64 bits) | microsoft | 0 | vcredist2015 |  | Bibliotecas do Visual C++ que muitos programas e jogos 64 bits exigem. | Visual C++ libraries that many 64-bit programs and games need.
Microsoft.WindowsTerminal | Windows Terminal | microsoft | 1 | microsoft-windows-terminal | url:https://raw.githubusercontent.com/microsoft/terminal/main/res/terminal/images/Square44x44Logo.targetsize-96.png | Terminal moderno com abas para PowerShell, CMD e WSL. | Modern tabbed terminal for PowerShell, CMD and WSL.
AIMP.AIMP | AIMP | multimedia | 0 | aimp | aimp.ru | Player de música leve com equalizador e suporte a muitos formatos. | Lightweight music player with an equalizer and wide format support.
Audacity.Audacity | Audacity | multimedia | 1 | audacity | audacityteam.org | Grava e edita áudio de forma simples. | Records and edits audio, simply.
calibre.calibre | Calibre | multimedia | 1 | calibre | calibre-ebook.com | Organiza, converte e lê e-books. | Organizes, converts and reads e-books.
Deezer.Deezer | Deezer | multimedia | 0 | deezer | deezer.com | Streaming de música, podcasts e playlists. | Streaming for music, podcasts and playlists.
File-New-Project.EarTrumpet | EarTrumpet | multimedia | 1 | eartrumpet |  | Controle de volume por app direto na bandeja do Windows. | Per-app volume control right in the Windows tray.
Gyan.FFmpeg | FFmpeg | multimedia | 1 | ffmpeg | ffmpeg.org | Ferramenta de linha de comando para converter e editar áudio e vídeo. | Command-line tool to convert and edit audio and video.
AdrienAllard.FileConverter | File Converter | multimedia | 1 | file-converter | file-converter.io | Converte áudio, vídeo e imagens pelo botão direito do mouse. | Converts audio, video and images from the right-click menu.
PeterPawlowski.foobar2000 | foobar2000 | multimedia | 0 | foobar2000 | foobar2000.org | Player de áudio leve e muito personalizável. | Lightweight, highly customizable audio player.
HandBrake.HandBrake | HandBrake | multimedia | 1 | handbrake | handbrake.fr | Converte e comprime vídeos para outros formatos. | Converts and compresses videos to other formats.
DuongDieuPhap.ImageGlass | ImageGlass | multimedia | 1 | imageglass | imageglass.org | Visualizador de imagens leve e moderno. | Lightweight, modern image viewer.
IrfanSkiljan.IrfanView | IrfanView | multimedia | 0 | IrfanView | irfanview.com | Visualizador de imagens rápido, com conversão em lote. | Fast image viewer with batch conversion.
Apple.iTunes | iTunes | multimedia | 0 | iTunes | apple.com | Player e loja da Apple, útil para sincronizar iPhone e iPad. | Apple's player and store, useful to sync iPhone and iPad.
CodecGuide.K-LiteCodecPack.Standard | K-Lite Codec Pack | multimedia | 0 | k-litecodecpack-standard |  | Pacote de codecs para abrir praticamente qualquer vídeo ou áudio. | Codec pack to play almost any video or audio.
clsid2.mpc-hc | MPC-HC | multimedia | 1 | mpc-hc-clsid2 | mpc-hc.org | Player de vídeo clássico, leve e rápido. | Classic, lightweight and fast video player.
mpc-qt.mpc-qt | mpc-qt | multimedia | 1 | mpc-qt | mpc-qt.github.io | Player de vídeo com visual do MPC-HC e motor do mpv. | Video player with an MPC-HC look and an mpv engine.
shinchiro.mpv | mpv | multimedia | 1 |  | mpv.io | Player de vídeo minimalista e potente, controlado pelo teclado. | Minimal, powerful keyboard-driven video player.
nomacs.nomacs | nomacs | multimedia | 1 | nomacs | nomacs.org | Visualizador de imagens rápido com edições básicas. | Fast image viewer with basic editing.
Spotify.Spotify | Spotify | multimedia | 0 | spotify | spotify.com | Streaming de música e podcasts. | Music and podcast streaming.
Stremio.Stremio | Stremio | multimedia | 0 | stremio | stremio.com | Central de filmes e séries com complementos para várias fontes. | Hub for movies and shows with add-ons for many sources.
VideoLAN.VLC | VLC | multimedia | 1 | vlc | videolan.org | Player que abre praticamente qualquer vídeo ou áudio. | Plays almost any video or audio file.
yt-dlp.yt-dlp | yt-dlp | multimedia | 1 | yt-dlp |  | Baixa vídeos e áudios de sites pela linha de comando. | Downloads video and audio from websites via command line.
Adobe.CreativeCloud | Adobe Creative Cloud | creative | 0 |  | adobe.com | Central da Adobe para instalar Photoshop, Premiere, Illustrator e outros (assinatura). | Adobe's hub to install Photoshop, Premiere, Illustrator and more (subscription).
BlenderFoundation.Blender | Blender | creative | 1 | blender | blender.org | Suíte 3D completa: modelagem, animação, render e edição de vídeo. | Full 3D suite: modeling, animation, rendering and video editing.
Canva.Canva | Canva | creative | 0 |  | canva.com | Design fácil para posts, apresentações e vídeos, com milhares de modelos. | Easy design for posts, presentations and videos, with thousands of templates.
ByteDance.CapCut | CapCut | creative | 0 |  | capcut.com | Editor de vídeo fácil, com efeitos, legendas automáticas e modelos. | Easy video editor with effects, auto captions and templates.
Elgato.StreamDeck | Elgato Stream Deck | creative | 0 | streamdeck | elgato.com | Software para configurar os botões e atalhos do Stream Deck. | Software to set up Stream Deck keys and shortcuts.
Figma.Figma | Figma | creative | 0 | figma | figma.com | Design de interfaces e protótipos colaborativos. | Collaborative interface design and prototyping.
GIMP.GIMP.3 | GIMP | creative | 1 | gimp | www.gimp.org/ | Editor de imagens livre e avançado, alternativa ao Photoshop. | Free, advanced image editor and Photoshop alternative.
Inkscape.Inkscape | Inkscape | creative | 1 | InkScape |  | Editor de ilustrações vetoriais (SVG), alternativa ao Illustrator. | Vector illustration (SVG) editor, an Illustrator alternative.
KDE.Kdenlive | Kdenlive | creative | 1 | kdenlive | kdenlive.org | Editor de vídeo livre com várias trilhas e efeitos. | Free multi-track video editor with effects.
KDE.Krita | Krita | creative | 1 | krita | krita.org | Programa de pintura digital e ilustração. | Digital painting and illustration program.
OBSProject.OBSStudio | OBS Studio | creative | 1 | obs-studio | obsproject.com | Gravação de tela e transmissão ao vivo, padrão dos streamers. | Screen recording and live streaming, the streamer standard.
dotPDN.PaintDotNet | Paint.NET | creative | 0 | paint.net | getpaint.net | Editor de imagens simples e rápido, com camadas e efeitos. | Simple, fast image editor with layers and effects.
ShareX.ShareX | ShareX | creative | 1 | sharex | getsharex.com | Capturas e gravações de tela com edição e upload automático. | Screenshots and screen recordings with editing and auto upload.
Streamlabs.Streamlabs | Streamlabs Desktop | creative | 1 | streamlabs-obs | streamlabs.com | App de live baseado no OBS, com alertas, temas e widgets prontos. | OBS-based streaming app with ready-made alerts, themes and widgets.
Famatech.AdvancedIPScanner | Advanced IP Scanner | protools | 0 | advanced-ip-scanner | advanced-ip-scanner.com | Encontra os dispositivos da sua rede local. | Finds the devices on your local network.
angryziber.AngryIPScanner | Angry IP Scanner | protools | 1 | angryip | angryip.org | Scanner de IPs e portas rápido e multiplataforma. | Fast, cross-platform IP and port scanner.
Maxon.CinebenchR23 | Cinebench R23 | protools | 0 |  | maxon.net | Benchmark que mede o desempenho do processador. | Benchmark that measures CPU performance.
CPUID.CPU-Z | CPU-Z | protools | 0 | cpu-z | cpuid.com | Mostra detalhes do processador, placa-mãe e memória. | Shows details about your CPU, motherboard and memory.
Wagnardsoft.DisplayDriverUninstaller | Display Driver Uninstaller | protools | 1 | ddu | wagnardsoft.com | Remove por completo drivers de vídeo NVIDIA, AMD e Intel. | Completely removes NVIDIA, AMD and Intel display drivers.
Rem0o.FanControl | FanControl | protools | 0 | fancontrol | getfancontrol.com | Controla as ventoinhas do PC com curvas personalizadas. | Controls your PC fans with custom curves.
TechPowerUp.GPU-Z | GPU-Z | protools | 0 | gpu-z | techpowerup.com | Mostra detalhes e sensores da placa de vídeo. | Shows graphics card details and sensors.
gerardog.gsudo | gsudo | protools | 1 | gsudo |  | Comando sudo para Windows: roda como administrador no terminal. | sudo for Windows: run as admin from the terminal.
REALiX.HWiNFO | HWiNFO | protools | 0 | hwinfo | hwinfo.com | Informações e sensores detalhados de todo o hardware. | Detailed info and sensors for all your hardware.
CPUID.HWMonitor | HWMonitor | protools | 0 | hwmonitor | cpuid.com | Monitora temperaturas, voltagens e ventoinhas. | Monitors temperatures, voltages and fans.
WerWolv.ImHex | ImHex | protools | 1 | imhex |  | Editor hexadecimal avançado para engenharia reversa. | Advanced hex editor for reverse engineering.
Guru3D.Afterburner | MSI Afterburner | protools | 0 | msiafterburner | msi.com | Overclock e monitoramento da placa de vídeo, com overlay nos jogos. | GPU overclocking and monitoring with an in-game overlay.
Insecure.Nmap | Nmap | protools | 1 | nmap | nmap.org | Scanner de rede e de portas para auditoria de segurança. | Network and port scanner for security auditing.
PuTTY.PuTTY | PuTTY | protools | 1 | putty |  | Cliente SSH e Telnet clássico. | Classic SSH and Telnet client.
Rufus.Rufus | Rufus | protools | 1 | rufus | rufus.ie | Cria pendrives bootáveis a partir de ISOs. | Creates bootable USB drives from ISOs.
Piriform.Speccy | Speccy | protools | 0 | speccy | ccleaner.com | Resumo do hardware e das temperaturas do PC. | Summary of your PC's hardware and temperatures.
WinsiderSS.SystemInformer | System Informer | protools | 1 | systeminformer | systeminformer.com | Monitor de processos e recursos avançado e livre. | Advanced, free process and resource monitor.
Ventoy.Ventoy | Ventoy | protools | 1 | ventoy | ventoy.net | Pendrive bootável com várias ISOs, é só copiar os arquivos. | Bootable USB with many ISOs; just copy the files over.
WinSCP.WinSCP | WinSCP | protools | 1 | winscp | winscp.net | Transfere arquivos por SFTP, FTP e SCP. | Transfers files over SFTP, FTP and SCP.
WiresharkFoundation.Wireshark | Wireshark | protools | 1 | wireshark | wireshark.org | Captura e analisa o tráfego de rede. | Captures and analyzes network traffic.
Jellyfin.JellyfinMediaPlayer | Jellyfin Media Player | selfhosted | 1 | jellyfin-media-player | jellyfin.org | Player para assistir à sua biblioteca do servidor Jellyfin. | Player to watch your library from a Jellyfin server.
Jellyfin.Server | Jellyfin Server | selfhosted | 1 | jellyfin | jellyfin.org | Servidor de mídia livre para filmes, séries e músicas. | Free media server for movies, shows and music.
XBMCFoundation.Kodi | Kodi | selfhosted | 1 | kodi | kodi.tv | Central de mídia para TV e PC, com muitos complementos. | Media center for TV and PC with many add-ons.
LocalSend.LocalSend | LocalSend | selfhosted | 1 | localsend.install | localsend.org | Envia arquivos entre aparelhos na mesma rede, sem internet. | Sends files between devices on the same network, no internet needed.
MoonlightGameStreamingProject.Moonlight | Moonlight | selfhosted | 1 | moonlight-qt | moonlight-stream.org | Cliente para jogar por streaming a partir do seu PC com Sunshine. | Client to stream games from your PC running Sunshine.
Netbird.Netbird | NetBird | selfhosted | 1 | netbird | netbird.io | Rede privada mesh open source baseada em WireGuard. | Open-source mesh private network based on WireGuard.
Nextcloud.NextcloudDesktop | Nextcloud Desktop | selfhosted | 1 | nextcloud-client | nextcloud.com | Sincroniza arquivos com o seu servidor Nextcloud. | Syncs files with your Nextcloud server.
Plex.Plex | Plex | selfhosted | 0 | plex | plex.tv | App para assistir às mídias do seu servidor Plex. | App to watch media from your Plex server.
Plex.PlexMediaServer | Plex Media Server | selfhosted | 0 | plexmediaserver | plex.tv | Servidor que organiza e transmite seus filmes, séries e músicas. | Server that organizes and streams your movies, shows and music.
LizardByte.Sunshine | Sunshine | selfhosted | 1 | sunshine | app.lizardbyte.dev | Servidor de streaming de jogos do seu PC para o Moonlight. | Game streaming host from your PC to Moonlight.
Syncthing.Syncthing | Syncthing | selfhosted | 1 | syncthing | syncthing.net | Sincroniza pastas entre aparelhos direto, sem nuvem. | Syncs folders directly between devices, no cloud.
GermanCoding.SyncTrayzor | SyncTrayzor | selfhosted | 1 | synctrayzor |  | Ícone na bandeja e interface para o Syncthing no Windows. | Tray icon and interface for Syncthing on Windows.
7zip.7zip | 7-Zip | utilities | 1 | 7zip | url:https://www.7-zip.org/7ziplogo.png | Compacta e extrai arquivos ZIP, RAR, 7z e muitos outros. | Compresses and extracts ZIP, RAR, 7z and many more.
amir1376.ABDownloadManager | AB Download Manager | utilities | 1 | ab-download-manager | abdownloadmanager.com | Gerenciador de downloads livre que acelera e organiza baixas. | Free download manager that speeds up and organizes downloads.
AnyDesk.AnyDesk | AnyDesk | utilities | 0 | anydesk | anydesk.com | Acesso remoto rápido a outros computadores. | Fast remote access to other computers.
AutoHotkey.AutoHotkey | AutoHotkey | utilities | 1 | autohotkey | autohotkey.com | Cria atalhos e automações de teclado e mouse com scripts. | Creates keyboard and mouse shortcuts and automations with scripts.
Blur009.BlurAutoClicker | BlurAutoClicker | utilities | 1 |  |  | Auto clicker simples com intervalo configurável. | Simple auto clicker with an adjustable interval.
Klocman.BulkCrapUninstaller | Bulk Crap Uninstaller | utilities | 1 | bulk-crap-uninstaller |  | Desinstala vários programas de uma vez e limpa as sobras. | Uninstalls many programs at once and cleans leftovers.
Corsair.iCUE.5 | Corsair iCUE | utilities | 0 | icue | corsair.com | Configura RGB, ventoinhas e periféricos da Corsair. | Sets up RGB, fans and Corsair peripherals.
CrystalDewWorld.CrystalDiskInfo | CrystalDiskInfo | utilities | 1 | crystaldiskinfo | crystalmark.info | Mostra a saúde e a temperatura de HDs e SSDs. | Shows the health and temperature of HDDs and SSDs.
CrystalDewWorld.CrystalDiskMark | CrystalDiskMark | utilities | 1 | crystaldiskmark | crystalmark.info | Mede a velocidade de leitura e gravação dos discos. | Measures disk read and write speed.
Deskflow.Deskflow | Deskflow | utilities | 1 | deskflow |  | Usa um só teclado e mouse em vários computadores. | Shares one keyboard and mouse across several computers.
Dropbox.Dropbox | Dropbox | utilities | 0 | dropbox | dropbox.com | Armazenamento e sincronização de arquivos na nuvem. | Cloud file storage and sync.
voidtools.Everything | Everything | utilities | 0 | Everything | voidtools.com | Encontra qualquer arquivo do PC na hora, pelo nome. | Finds any file on your PC instantly by name.
flux.flux | f.lux | utilities | 0 | f.lux | justgetflux.com | Ajusta a cor da tela conforme a hora do dia para cansar menos a vista. | Adjusts screen color by time of day to ease eye strain.
FilesCommunity.Files | Files | utilities | 1 | files | files.community | Gerenciador de arquivos moderno com abas, alternativa ao Explorer. | Modern tabbed file manager, an Explorer alternative.
Flow-Launcher.Flow-Launcher | Flow Launcher | utilities | 1 | flow-launcher | flowlauncher.com | Busca rápida de apps e arquivos pelo teclado, com plugins. | Quick keyboard launcher for apps and files, with plugins.
SoftDeluxe.FreeDownloadManager | Free Download Manager | utilities | 0 | FreeDownloadManager | freedownloadmanager.org | Gerenciador de downloads gratuito que acelera e retoma downloads. | Free download manager that speeds up and resumes downloads.
glzr-io.glazewm | GlazeWM | utilities | 1 | glazewm |  | Gerenciador de janelas lado a lado (tiling) para Windows. | Tiling window manager for Windows.
Google.GoogleDrive | Google Drive | utilities | 0 | googledrive | google.com | Sincroniza arquivos com o Google Drive. | Syncs files with Google Drive.
MHNexus.HxD | HxD | utilities | 0 | HxD |  | Editor hexadecimal rápido para arquivos, discos e memória. | Fast hex editor for files, disks and memory.
Tonec.InternetDownloadManager | Internet Download Manager | utilities | 0 | internet-download-manager |  | Gerenciador de downloads pago e popular (IDM). | Popular paid download manager (IDM).
sylikc.JPEGView | JPEGView | utilities | 1 | jpegview |  | Visualizador de imagens minimalista e muito rápido. | Minimal, very fast image viewer.
rocksdanister.LivelyWallpaper | Lively Wallpaper | utilities | 1 | lively |  | Papéis de parede animados e interativos na área de trabalho. | Animated and interactive desktop wallpapers.
Logitech.GHUB | Logitech G HUB | utilities | 0 | lghub | logitechg.com | Configura mouses, teclados e headsets gamer da Logitech. | Sets up Logitech gaming mice, keyboards and headsets.
MiniTool.PartitionWizard.Free | MiniTool Partition Wizard | utilities | 0 | partitionwizard | partitionwizard.com | Cria, redimensiona e gerencia partições de disco. | Creates, resizes and manages disk partitions.
rcmaehl.MSEdgeRedirect | MSEdgeRedirect | utilities | 1 | msedgeredirect |  | Abre no seu navegador padrão os links que o Windows força no Edge. | Opens links Windows forces into Edge in your default browser.
M2Team.NanaZip | NanaZip | utilities | 1 | nanazip | nanazip.org | Versão moderna do 7-Zip integrada ao menu do Windows 11. | Modern 7-Zip fork integrated with the Windows 11 menu.
Nilesoft.Shell | Nilesoft Shell | utilities | 1 | nilesoft-shell | nilesoft.org | Personaliza o menu do botão direito do Windows. | Customizes the Windows right-click menu.
TechPowerUp.NVCleanstall | NVCleanstall | utilities | 0 |  | techpowerup.com | Instala o driver NVIDIA só com os componentes que você quer. | Installs the NVIDIA driver with only the parts you want.
XP8CLZL93F5Z4P | NVIDIA App | utilities | 0 | nvidia-app | nvidia.com | App da NVIDIA para drivers, ajustes de jogos e gravação. | NVIDIA's app for drivers, game settings and recording.
xM4ddy.OFGB | OFGB | utilities | 1 | ofgb |  | Desativa os anúncios espalhados pelo Windows 11. | Turns off the ads scattered around Windows 11.
OPAutoClicker.OPAutoClicker | OP Auto Clicker | utilities | 0 | autoclicker |  | Auto clicker com cliques em posição fixa ou no cursor. | Auto clicker for a fixed spot or the cursor.
OpenRGB.OpenRGB | OpenRGB | utilities | 1 | openrgb | openrgb.org | Controla o RGB de várias marcas num app só, sem bloatware. | Controls RGB from many brands in one app, without bloat.
Parsec.Parsec | Parsec | utilities | 0 | parsec | parsec.app | Acesso remoto e jogo em streaming com baixa latência. | Low-latency remote access and game streaming.
Giorgiotani.Peazip | PeaZip | utilities | 1 | peazip | peazip.github.io | Compactador de arquivos livre com suporte a muitos formatos. | Free file archiver supporting many formats.
Fleex255.PolicyPlus | Policy Plus | utilities | 1 |  |  | Editor de Política de Grupo que funciona até no Windows Home. | Group Policy editor that even works on Windows Home.
BitSum.ProcessLasso | Process Lasso | utilities | 0 | plasso | bitsum.com | Ajusta prioridades de processos para o PC não travar. | Tunes process priorities to keep the PC responsive.
Proton.ProtonDrive | Proton Drive | utilities | 1 | protondrive | proton.me | Armazenamento na nuvem criptografado da Proton. | Proton's encrypted cloud storage.
qBittorrent.qBittorrent | qBittorrent | utilities | 1 | qbittorrent | qbittorrent.org | Cliente BitTorrent livre e sem anúncios. | Free, ad-free BitTorrent client.
RazerInc.RazerInstaller.Synapse4 | Razer Synapse | utilities | 0 | razer-synapse-4 | razer.com | Configura periféricos e iluminação da Razer. | Sets up Razer peripherals and lighting.
RevoUninstaller.RevoUninstaller | Revo Uninstaller | utilities | 0 | revo-uninstaller | www.revouninstaller.com | Desinstala programas e remove as sobras no registro e em pastas. | Uninstalls programs and removes leftover files and registry keys.
WhirlwindFX.SignalRgb | SignalRGB | utilities | 0 |  | signalrgb.com | Sincroniza o RGB de vários periféricos e marcas. | Syncs RGB across many peripherals and brands.
GlennDelahoy.SnappyDriverInstallerOrigin | Snappy Driver Installer Origin | utilities | 1 | sdio | glenn.delahoy.com | Encontra e instala drivers, até offline. | Finds and installs drivers, even offline.
StartIsBack.StartAllBack | StartAllBack | utilities | 0 | StartAllBack | startallback.com | Traz de volta o menu Iniciar e a barra de tarefas clássicos. | Brings back the classic Start menu and taskbar.
SteelSeries.GG | SteelSeries GG | utilities | 0 | steelseries-engine | steelseries.com | Configura periféricos SteelSeries e o áudio Sonar. | Sets up SteelSeries peripherals and Sonar audio.
TeamViewer.TeamViewer | TeamViewer | utilities | 0 | teamviewer | teamviewer.com | Acesso e suporte remoto a outros computadores. | Remote access and support for other computers.
GlavSoft.TightVNC | TightVNC | utilities | 1 | tightvnc | tightvnc.com | Servidor e visualizador VNC para controle remoto. | VNC server and viewer for remote control.
Ghisler.TotalCommander | Total Commander | utilities | 0 | TotalCommander |  | Gerenciador de arquivos clássico com dois painéis. | Classic dual-pane file manager.
CharlesMilette.TranslucentTB | TranslucentTB | utilities | 1 | translucenttb | translucenttb.github.io | Deixa a barra de tarefas transparente ou com desfoque. | Makes the taskbar transparent or blurred.
JAMSoftware.TreeSize.Free | TreeSize Free | utilities | 0 | treesizefree | jam-software.com | Mostra quais pastas ocupam mais espaço no disco. | Shows which folders take up the most disk space.
Devolutions.UniGetUI | UniGetUI | utilities | 1 | wingetui | devolutions.net | Interface gráfica para winget, Chocolatey, Scoop e outros. | Graphical interface for winget, Chocolatey, Scoop and more.
Oracle.VirtualBox | VirtualBox | utilities | 1 | virtualbox | virtualbox.org | Cria máquinas virtuais para rodar outros sistemas. | Creates virtual machines to run other systems.
WinDirStat.WinDirStat | WinDirStat | utilities | 1 | windirstat | windirstat.net | Mapa visual do uso do disco para achar arquivos grandes. | Visual map of disk usage to find big files.
RARLab.WinRAR | WinRAR | utilities | 0 | winrar | win-rar.com | Compactador clássico de arquivos RAR e ZIP. | Classic RAR and ZIP archiver.
WiseCleaner.WiseProgramUninstaller | Wise Program Uninstaller | utilities | 0 |  | wisecleaner.com | Desinstalador gratuito com remoção forçada e limpeza de sobras. | Free uninstaller with forced removal and leftover cleanup.
AntibodySoftware.WizTree | WizTree | utilities | 0 | wiztree | wiztreefree.com | Analisa o espaço em disco de forma muito rápida. | Analyzes disk space very quickly.
AgileBits.1Password | 1Password | security | 0 | 1password | 1password.com/downloads | Gerenciador de senhas pago, completo e fácil de usar. | Paid, full-featured and easy-to-use password manager.
Bitwarden.Bitwarden | Bitwarden | security | 1 | bitwarden | bitwarden.com | Gerenciador de senhas open source com plano gratuito. | Open-source password manager with a free plan.
Cloudflare.Warp | Cloudflare WARP | security | 0 | warp | one.one.one.one | Conexão mais privada com o DNS 1.1.1.1 e a rede da Cloudflare. | More private connection with 1.1.1.1 DNS and Cloudflare's network.
ente-io.auth-desktop | Ente Auth | security | 1 | ente-auth | ente.io | Códigos de verificação em duas etapas com backup criptografado. | Two-factor codes with encrypted backup.
KeePassXCTeam.KeePassXC | KeePassXC | security | 1 | keepassxc | keepassxc.org | Gerenciador de senhas offline, com cofre num arquivo local. | Offline password manager with a local vault file.
Malwarebytes.Malwarebytes | Malwarebytes | security | 0 | malwarebytes | malwarebytes.com | Encontra e remove malware, adware e outras ameaças. | Finds and removes malware, adware and other threats.
MullvadVPN.MullvadVPN | Mullvad VPN | security | 1 | mullvad-app | mullvad.net | VPN paga focada em privacidade, sem e-mail nem cadastro. | Paid privacy-focused VPN with no email or sign-up.
OpenVPNTechnologies.OpenVPNConnect | OpenVPN Connect | security | 0 | openvpn-connect | openvpn.net | Cliente oficial para conectar em VPNs OpenVPN. | Official client to connect to OpenVPN VPNs.
Proton.ProtonAuthenticator | Proton Authenticator | security | 1 | protonauth | proton.me | Códigos de verificação em duas etapas com sincronização criptografada. | Two-factor codes with encrypted sync.
Proton.ProtonPass | Proton Pass | security | 1 | protonpass | proton.me | Gerenciador de senhas da Proton com aliases de e-mail. | Proton's password manager with email aliases.
Proton.ProtonVPN | Proton VPN | security | 1 | protonvpn | protonvpn.com | VPN da Proton com plano gratuito e sem limite de dados. | Proton's VPN with a free plan and no data cap.
Henry++.simplewall | simplewall | security | 1 | simplewall |  | Firewall simples que controla quais apps acessam a internet. | Simple firewall that controls which apps reach the internet.
Tailscale.Tailscale | Tailscale | security | 0 | tailscale | tailscale.com | Rede privada (VPN mesh) entre seus aparelhos, fácil de configurar. | Easy private mesh VPN between your devices.
WireGuard.WireGuard | WireGuard | security | 1 | wireguard | wireguard.com | Cliente da VPN WireGuard, moderna e rápida. | Client for WireGuard, a modern and fast VPN.
'@
}
#endregion

#region 22-apps-more.ps1
# ---------------------------------------------------------------------------
# Catálogo (formato novo, 8 colunas), categorias, kits, atualizações
# disponíveis, atualizar e desinstalar app por app.
# ---------------------------------------------------------------------------

function Get-FriasAppCatalog {
    $en = $global:FriasCtx.Lang -eq 'en'
    foreach ($line in ((Get-FriasAppTable) -split "`r?`n")) {
        if (-not $line.Trim() -or $line.TrimStart().StartsWith('#')) { continue }
        $c = @($line -split '\|' | ForEach-Object { $_.Trim() })
        if ($c.Count -lt 8) { continue }
        $icon = $c[5]
        $iconUrl = if (-not $icon) { $null }
        elseif ($icon -like 'url:*') { $icon.Substring(4) }
        else { 'https://www.google.com/s2/favicons?sz=64&domain_url=' + [uri]::EscapeDataString("https://$icon") }
        [pscustomobject]@{
            Id = $c[0]; Name = $c[1]; Category = $c[2]; Foss = ($c[3] -eq '1')
            Choco = $(if ($c[4]) { $c[4] } else { $null })
            IconUrl = $iconUrl
            Desc = $(if ($en -and $c[7]) { $c[7] } else { $c[6] })
            Profiles = @()
        }
    }
}

function Get-FriasAppCategories {
    $c = [ordered]@{
        browsers      = 'Navegadores'
        communication = 'Comunicação'
        development   = 'Desenvolvimento'
        documents     = 'Documentos e PDF'
        games         = 'Jogos'
        creative      = 'Criação'
        multimedia    = 'Multimídia'
        utilities     = 'Utilitários'
        security      = 'Segurança e privacidade'
        protools      = 'Ferramentas pro'
        microsoft     = 'Ferramentas Microsoft'
        selfhosted    = 'Self-hosted e streaming'
    }
    $out = [ordered]@{}; foreach ($k in $c.Keys) { $out[$k] = T $c[$k] }
    $out
}

# Kits: um clique marca um conjunto de apps (só os que existem no catálogo)
function Get-FriasAppKits {
    $kits = @(
        @{ Id = 'basico'; Name = 'Básico'; Ids = @('Google.Chrome', '7zip.7zip', 'VideoLAN.VLC', 'Microsoft.PowerToys', 'voidtools.Everything', 'SumatraPDF.SumatraPDF') }
        @{ Id = 'estudante'; Name = 'Estudante'; Ids = @('Google.Chrome', 'TheDocumentFoundation.LibreOffice', 'Obsidian.Obsidian', 'DigitalScholar.Zotero', 'SumatraPDF.SumatraPDF', 'Notion.Notion', 'Zoom.Zoom', '7zip.7zip') }
        @{ Id = 'escritorio'; Name = 'Escritório'; Ids = @('Google.Chrome', 'ONLYOFFICE.DesktopEditors', 'geeksoftwareGmbH.PDF24Creator', 'Zoom.Zoom', 'Microsoft.Teams', 'Mozilla.Thunderbird', '7zip.7zip') }
        @{ Id = 'gamer'; Name = 'Gamer'; Ids = @('Valve.Steam', 'EpicGames.EpicGamesLauncher', 'GOG.Galaxy', 'Discord.Discord', 'Guru3D.Afterburner', 'REALiX.HWiNFO', 'Playnite.Playnite') }
        @{ Id = 'runtimes'; Name = 'Pra jogo abrir'; Ids = @(Get-FriasRuntimeIds) }
        @{ Id = 'streamer'; Name = 'Streamer'; Ids = @('OBSProject.OBSStudio', 'Discord.Discord', 'ShareX.ShareX', 'Audacity.Audacity', 'HandBrake.HandBrake', 'VideoLAN.VLC', 'File-New-Project.EarTrumpet') }
        @{ Id = 'devweb'; Name = 'Dev web'; Ids = @('Git.Git', 'GitHub.cli', 'Microsoft.VisualStudioCode', 'OpenJS.NodeJS.LTS', 'pnpm.pnpm', 'Microsoft.WindowsTerminal', 'Microsoft.PowerShell', 'Docker.DockerDesktop', 'Bruno.Bruno') }
        @{ Id = 'privacidade'; Name = 'Privacidade'; Ids = @('Brave.Brave', 'Bitwarden.Bitwarden', 'Proton.ProtonVPN', 'OpenWhisperSystems.Signal', 'KeePassXCTeam.KeePassXC', 'Proton.ProtonMail') }
    )
    $known = @{}; foreach ($a in Get-FriasAppCatalog) { $known[$a.Id.ToLower()] = $a.Id }
    foreach ($k in $kits) {
        [pscustomobject]@{ Id = $k.Id; Name = (T $k.Name); Ids = @($k.Ids | ForEach-Object { $known[$_.ToLower()] } | Where-Object { $_ }) }
    }
}

# --------------------------------------------------- atualizações disponíveis --

# IDs com atualização (winget upgrade + choco outdated). A tabela do winget é
# lida pelas posições das colunas do cabeçalho, que não dependem do idioma.
function Get-FriasUpgradable {
    $ErrorActionPreference = 'Continue'
    $ids = New-Object System.Collections.Generic.List[string]
    if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
        $oldEnc = [Console]::OutputEncoding
        try {
            [Console]::OutputEncoding = [Text.Encoding]::UTF8
            $lines = @(& winget.exe upgrade --include-unknown --accept-source-agreements --disable-interactivity 2>$null | ForEach-Object { "$_" })
        } catch { $lines = @() } finally { try { [Console]::OutputEncoding = $oldEnc } catch { } }
        $sep = -1
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^-{10,}') { $sep = $i; break } }
        if ($sep -gt 0) {
            $head = $lines[$sep - 1]
            $cols = @([regex]::Matches($head, '\S+') | ForEach-Object { $_.Index })
            if ($cols.Count -ge 3) {
                for ($i = $sep + 1; $i -lt $lines.Count; $i++) {
                    $l = $lines[$i]
                    if (-not $l.Trim() -or $l.Length -lt $cols[2]) { break }
                    $id = $l.Substring($cols[1], $cols[2] - $cols[1]).Trim()
                    if ($id -and $id -notmatch '\s') { $ids.Add($id.TrimEnd([char]0x2026)) }
                }
            }
        }
    }
    $choco = Get-FriasChocoExe
    if ($choco) {
        foreach ($l in @(& $choco outdated -r 2>$null)) { if ($l -match '^([^|]+)\|') { $ids.Add("choco:$($Matches[1].ToLower())") } }
    }
    return @($ids)
}

# ------------------------------------------------ atualizar e desinstalar --

function Update-FriasApps {
    param([string[]]$Ids)
    $Ids = @($Ids | Where-Object { $_ }); if (-not $Ids) { return }
    $catalog = @{}; foreach ($a in Get-FriasAppCatalog) { $catalog[$a.Id] = $a }
    Write-FriasLog ((T 'Atualizando {0} app(s)') -f $Ids.Count) step
    $chocoInst = @(Get-FriasChocoInstalled); $chocoExe = Get-FriasChocoExe
    foreach ($id in $Ids) {
        if (Test-FriasCancel) { return }
        $a = $catalog[$id]; $name = if ($a) { $a.Name } else { $id }
        $viaChoco = $a -and $a.Choco -and $chocoExe -and ($chocoInst -contains $a.Choco.ToLower())
        if (Test-FriasDryRun) { Write-FriasLog $(if ($viaChoco) { "choco upgrade $($a.Choco) -y" } else { "winget upgrade --id $id -e" }) dry; continue }
        $r = if ($viaChoco) { Invoke-FriasExternal $chocoExe @('upgrade', $a.Choco, '-y', '--no-progress', '-r') }
        else { Invoke-FriasExternal 'winget.exe' @('upgrade', '--id', $id, '-e', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity') }
        # -1978335189: já está na última versão
        if ($r.ExitCode -in 0, 1641, 3010, -1978335189) { Write-FriasLog ((T 'atualizado: {0}') -f $name) ok }
        else { Write-FriasLog ((T 'não atualizou: {0} (código {1})') -f $name, $r.ExitCode) error }
    }
}

function Uninstall-FriasApps {
    param([string[]]$Ids)
    $Ids = @($Ids | Where-Object { $_ }); if (-not $Ids) { return }
    $catalog = @{}; foreach ($a in Get-FriasAppCatalog) { $catalog[$a.Id] = $a }
    Write-FriasLog ((T 'Desinstalando {0} app(s)') -f $Ids.Count) step
    $wingetInst = @(Get-FriasInstalledApps); $chocoInst = @(Get-FriasChocoInstalled); $chocoExe = Get-FriasChocoExe
    foreach ($id in $Ids) {
        if (Test-FriasCancel) { return }
        $a = $catalog[$id]; $name = if ($a) { $a.Name } else { $id }
        $viaChoco = $a -and $a.Choco -and $chocoExe -and ($chocoInst -contains $a.Choco.ToLower()) -and ($wingetInst -notcontains $id)
        if (-not $viaChoco -and $wingetInst -notcontains $id) { Write-FriasLog ((T 'não está instalado: {0}') -f $name) info; continue }
        if (Test-FriasDryRun) { Write-FriasLog $(if ($viaChoco) { "choco uninstall $($a.Choco) -y" } else { "winget uninstall --id $id -e" }) dry; continue }
        $r = if ($viaChoco) { Invoke-FriasExternal $chocoExe @('uninstall', $a.Choco, '-y', '--no-progress', '-r') }
        else { Invoke-FriasExternal 'winget.exe' @('uninstall', '--id', $id, '-e', '--silent', '--accept-source-agreements', '--disable-interactivity') }
        if ($r.ExitCode -in 0, 1605, 1614, 1641, 3010) { Write-FriasLog ((T 'desinstalado: {0}') -f $name) ok }
        else { Write-FriasLog ((T 'não desinstalou: {0} (código {1})') -f $name, $r.ExitCode) error }
    }
}
#endregion

#region 30-tweaks.ps1
# ---------------------------------------------------------------------------
# Tweaks em 3 níveis: Seguro, Avançado, Agressivo.
# Cada tweak declara as mudanças de registro em Reg (aplicadas e testadas de
# forma genérica) e, se precisar, um Apply extra. Tudo passa pelos helpers do
# núcleo, então todo tweak tem dry-run e desfazer pelo journal.
# ---------------------------------------------------------------------------

function Get-FriasTweaks {
    $R = { param($Path, $Name, $Value, $Type = 'DWord') [pscustomobject]@{ Path = $Path; Name = $Name; Value = $Value; Type = $Type } }
    $CDM = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
    $ADV = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'

    $list = @(
        # ============================== SEGURO ==============================
        [pscustomobject]@{
            Id = 'ui.performance'; Level = 'Seguro'; Admin = $false; Restart = 'Sair e entrar de novo'
            Profiles = @('dev', 'gamer', 'criador')
            Name = 'Interface leve (efeitos visuais)'
            Desc = 'Efeitos visuais em "personalizado" com só o essencial: mantém fontes suavizadas e miniaturas, desliga animações, sombras e transparência. Menus abrem mais rápido (MenuShowDelay 100).'
            Reg = @(
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' 'VisualFXSetting' 3
                & $R 'HKCU:\Control Panel\Desktop' 'UserPreferencesMask' ([byte[]](0x90, 0x12, 0x03, 0x80, 0x10, 0x00, 0x00, 0x00)) 'Binary'
                & $R 'HKCU:\Control Panel\Desktop' 'FontSmoothing' '2' 'String'
                & $R 'HKCU:\Control Panel\Desktop' 'MenuShowDelay' '100' 'String'
                & $R 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' '0' 'String'
                & $R $ADV 'TaskbarAnimations' 0
                & $R $ADV 'ListviewShadow' 0
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 0
            )
        }
        [pscustomobject]@{
            Id = 'gaming.gamedvr-off'; Level = 'Seguro'; Admin = $false; Restart = $null
            Profiles = @('dev', 'gamer')
            Name = 'Desligar Game DVR / captura em segundo plano'
            Desc = 'Desliga a gravação em segundo plano da Xbox Game Bar, que come GPU e disco. A Game Bar continua abrindo com Win+G.'
            Reg = @(
                & $R 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0
            )
        }
        [pscustomobject]@{
            Id = 'privacy.suggestions-off'; Level = 'Seguro'; Admin = $false; Restart = $null
            Profiles = @('dev', 'gamer', 'criador')
            Name = 'Sem sugestões, dicas e apps patrocinados'
            Desc = 'ContentDeliveryManager: para de instalar apps patrocinados sozinho e de mostrar sugestões no Iniciar, Configurações e tela de bloqueio.'
            Reg = @(
                foreach ($n in 'ContentDeliveryAllowed', 'OemPreInstalledAppsEnabled', 'PreInstalledAppsEnabled', 'PreInstalledAppsEverEnabled',
                    'SilentInstalledAppsEnabled', 'SoftLandingEnabled', 'SystemPaneSuggestionsEnabled', 'RotatingLockScreenOverlayEnabled',
                    'SubscribedContent-310093Enabled', 'SubscribedContent-338387Enabled', 'SubscribedContent-338388Enabled',
                    'SubscribedContent-338389Enabled', 'SubscribedContent-338393Enabled', 'SubscribedContent-353694Enabled',
                    'SubscribedContent-353696Enabled', 'SubscribedContent-353698Enabled') { & $R $CDM $n 0 }
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' 'ScoobeSystemSettingEnabled' 0
                & $R $ADV 'Start_IrisRecommendations' 0
            )
        }
        [pscustomobject]@{
            Id = 'search.bing-off'; Level = 'Seguro'; Admin = $false; Restart = 'Reiniciar o Explorer'
            Profiles = @('dev', 'gamer', 'criador')
            Name = 'Tirar o Bing da busca do Iniciar'
            Desc = 'A busca do Iniciar fica só local: mais rápida e sem mandar o que você digita para a web.'
            Reg = @(
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'BingSearchEnabled' 0
                & $R 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' 1
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings' 'IsDynamicSearchBoxEnabled' 0
            )
        }
        [pscustomobject]@{
            Id = 'privacy.adid-off'; Level = 'Seguro'; Admin = $false; Restart = $null
            Profiles = @('dev', 'gamer', 'criador')
            Name = 'Desligar ID de anúncios e rastreio de apps'
            Desc = 'ID de publicidade, rastreio de inicialização de apps e sugestões de "experiências personalizadas" desligados.'
            Reg = @(
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 0
                & $R $ADV 'Start_TrackProgs' 0
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled' 0
                & $R 'HKCU:\Software\Microsoft\Siuf\Rules' 'NumberOfSIUFInPeriod' 0
            )
        }
        [pscustomobject]@{
            Id = 'explorer.dev'; Level = 'Seguro'; Admin = $false; Restart = 'Reiniciar o Explorer'
            Profiles = @('dev')
            Name = 'Explorer para dev'
            Desc = 'Mostra extensões de arquivo e arquivos ocultos, abre em "Este Computador" e mostra o caminho completo na barra de título.'
            Reg = @(
                & $R $ADV 'HideFileExt' 0
                & $R $ADV 'Hidden' 1
                & $R $ADV 'LaunchTo' 1
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\CabinetState' 'FullPath' 1
            )
        }
        [pscustomobject]@{
            Id = 'taskbar.clean'; Level = 'Seguro'; Admin = $false; Restart = 'Reiniciar o Explorer'
            Profiles = @('dev', 'gamer', 'criador')
            Name = 'Barra de tarefas limpa + "Finalizar tarefa"'
            Desc = 'Esconde o botão de Copilot e Visão de Tarefas, deixa a busca só como ícone e liga "Finalizar tarefa" no clique direito dos apps da barra.'
            Reg = @(
                & $R $ADV 'ShowCopilotButton' 0
                & $R $ADV 'ShowTaskViewButton' 0
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'SearchboxTaskbarMode' 1
                & $R "$ADV\TaskbarDeveloperSettings" 'TaskbarEndTask' 1
            )
        }
        [pscustomobject]@{
            Id = 'input.mouse-accel-off'; Level = 'Seguro'; Admin = $false; Restart = 'Sair e entrar de novo'
            Profiles = @('gamer')
            Name = 'Desligar aceleração do mouse'
            Desc = 'Desliga "Aumentar precisão do ponteiro": o movimento fica 1:1, o que é bom para jogos.'
            Reg = @(
                & $R 'HKCU:\Control Panel\Mouse' 'MouseSpeed' '0' 'String'
                & $R 'HKCU:\Control Panel\Mouse' 'MouseThreshold1' '0' 'String'
                & $R 'HKCU:\Control Panel\Mouse' 'MouseThreshold2' '0' 'String'
            )
        }
        [pscustomobject]@{
            Id = 'storage.sense-on'; Level = 'Seguro'; Admin = $false; Restart = $null
            Profiles = @('dev', 'criador')
            Name = 'Ligar o Sensor de Armazenamento'
            Desc = 'O Windows limpa temporários e a lixeira sozinho (arquivos com mais de 30 dias).'
            Reg = @(
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy' '01' 1
                & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy' '2048' 7
            )
        }

        # ============================= AVANÇADO =============================
        [pscustomobject]@{
            Id = 'services.telemetry-off'; Level = 'Avançado'; Admin = $true; Restart = $null
            Profiles = @('dev', 'gamer', 'criador')
            Name = 'Desligar serviços de telemetria'
            Desc = 'DiagTrack (Experiência do Usuário Conectado e Telemetria), dmwappushservice e MapsBroker (mapas offline) desativados.'
            Reg = @()
            Apply = {
                Set-FriasService 'DiagTrack' Disabled -Stop
                Set-FriasService 'dmwappushservice' Disabled -Stop
                Set-FriasService 'MapsBroker' Disabled -Stop
            }
            Test = { (@('DiagTrack', 'dmwappushservice', 'MapsBroker') | Where-Object { (Get-Service $_ -ErrorAction SilentlyContinue) -and (Get-FriasReg "HKLM:\SYSTEM\CurrentControlSet\Services\$_" 'Start') -ne 4 }).Count -eq 0 }
        }
        [pscustomobject]@{
            Id = 'privacy.telemetry-policy'; Level = 'Avançado'; Admin = $true; Restart = $null
            Profiles = @('dev', 'gamer', 'criador')
            Name = 'Telemetria no mínimo + tarefas de coleta desligadas'
            Desc = 'Política AllowTelemetry no mínimo permitido pela edição e desativa as tarefas agendadas do Programa de Aperfeiçoamento (CEIP) e do Compatibility Appraiser.'
            Reg = @(
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 0
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'DoNotShowFeedbackNotifications' 1
            )
            Apply = {
                Disable-FriasTask '\Microsoft\Windows\Application Experience\' 'Microsoft Compatibility Appraiser'
                Disable-FriasTask '\Microsoft\Windows\Application Experience\' 'ProgramDataUpdater'
                Disable-FriasTask '\Microsoft\Windows\Customer Experience Improvement Program\' 'Consolidator'
                Disable-FriasTask '\Microsoft\Windows\Customer Experience Improvement Program\' 'UsbCeip'
                Disable-FriasTask '\Microsoft\Windows\Feedback\Siuf\' 'DmClient'
                Disable-FriasTask '\Microsoft\Windows\Feedback\Siuf\' 'DmClientOnScenarioDownload'
            }
        }
        [pscustomobject]@{
            Id = 'gpu.hags-on'; Level = 'Avançado'; Admin = $true; Restart = 'Reiniciar o PC'
            Profiles = @('gamer', 'criador')
            Name = 'Ligar o agendamento de GPU acelerado por hardware (HAGS)'
            Desc = 'Reduz a latência em GPUs NVIDIA série 10+ e AMD RX 5000+. Precisa reiniciar.'
            Reg = @( & $R 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2 )
        }
        [pscustomobject]@{
            Id = 'gaming.gamedvr-policy'; Level = 'Avançado'; Admin = $true; Restart = $null
            Profiles = @('gamer')
            Name = 'Game DVR desligado por política'
            Desc = 'Mesma coisa do tweak seguro, mas por política da máquina, para o Windows não religar sozinho.'
            Reg = @( & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0 )
        }
        [pscustomobject]@{
            Id = 'memory.pagefile-auto'; Level = 'Avançado'; Admin = $true; Restart = 'Reiniciar o PC'
            Profiles = @('dev', 'gamer', 'criador')
            Name = 'Arquivo de paginação automático'
            Desc = 'Volta o pagefile para "gerenciado pelo sistema". Tamanho fixo pequeno causa travamentos com Docker/WSL e jogos pesados.'
            Reg = @()
            Apply = {
                $cs = Get-CimInstance Win32_ComputerSystem
                if ($cs.AutomaticManagedPagefile) { Write-FriasLog 'já está ok: pagefile automático' info; return }
                Invoke-FriasAction 'pagefile -> automático' {
                    Set-CimInstance -InputObject (Get-CimInstance Win32_ComputerSystem) -Property @{ AutomaticManagedPagefile = $true }
                } -UndoCommand 'Set-CimInstance -InputObject (Get-CimInstance Win32_ComputerSystem) -Property @{ AutomaticManagedPagefile = $false }'
            }
            Test = { (Get-CimInstance Win32_ComputerSystem).AutomaticManagedPagefile }
        }
        [pscustomobject]@{
            Id = 'power.high-performance'; Level = 'Avançado'; Admin = $true; Restart = $null
            Profiles = @('gamer', 'criador')
            Name = 'Plano de energia Alto Desempenho'
            Desc = 'Ativa o plano Alto Desempenho (desktops). Em notebook gasta mais bateria.'
            Reg = @()
            Apply = {
                $hp = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
                $cur = ([regex]::Match((Invoke-FriasExternal 'powercfg.exe' @('/getactivescheme')).Output, '[0-9a-fA-F-]{36}')).Value
                if ($cur -eq $hp) { Write-FriasLog 'já está ok: Alto Desempenho' info; return }
                Invoke-FriasAction 'plano de energia -> Alto Desempenho' {
                    # algumas OEMs escondem o plano: recria só se não existir
                    if ((Invoke-FriasExternal 'powercfg.exe' @('/list')).Output -notmatch $hp) { $null = Invoke-FriasExternal 'powercfg.exe' @('/duplicatescheme', $hp, $hp) }
                    $r = Invoke-FriasExternal 'powercfg.exe' @('/setactive', $hp)
                    if ($r.ExitCode -ne 0) { throw "powercfg /setactive falhou: $($r.Output)" }
                }.GetNewClosure() -UndoCommand "powercfg /setactive $cur"
            }
            Test = { (powercfg /getactivescheme) -match '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' }
        }
        [pscustomobject]@{
            Id = 'power.hibernate-off'; Level = 'Avançado'; Admin = $true; Restart = $null
            Profiles = @('dev', 'gamer')
            Name = 'Desligar hibernação (libera hiberfil.sys)'
            Desc = 'Apaga o hiberfil.sys (vários GB no C:) e desliga a Inicialização Rápida, que às vezes segura drivers e WSL. Em notebook pense duas vezes.'
            Reg = @()
            Apply = {
                if ((Get-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled') -eq 0) { Write-FriasLog 'já está ok: hibernação desligada' info; return }
                Invoke-FriasAction 'powercfg /hibernate off' { powercfg /hibernate off | Out-Null } -UndoCommand 'powercfg /hibernate on'
            }
            Test = { (Get-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled') -eq 0 }
        }
        [pscustomobject]@{
            Id = 'gaming.multimedia'; Level = 'Avançado'; Admin = $true; Restart = 'Reiniciar o PC'
            Profiles = @('gamer')
            Name = 'Prioridade para jogos (MMCSS)'
            Desc = 'SystemResponsiveness 10 e prioridade alta de GPU/CPU para a tarefa "Games" do agendador multimídia.'
            Reg = @(
                & $R 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' 'SystemResponsiveness' 10
                & $R 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games' 'GPU Priority' 8
                & $R 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games' 'Priority' 6
                & $R 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games' 'Scheduling Category' 'High' 'String'
            )
        }
        [pscustomobject]@{
            Id = 'edge.background-off'; Level = 'Avançado'; Admin = $true; Restart = $null
            Profiles = @('dev', 'gamer', 'criador')
            Name = 'Edge sem rodar em segundo plano'
            Desc = 'Desliga o Startup Boost e o modo em segundo plano do Edge, que ficam ocupando RAM mesmo sem você usar o Edge.'
            Reg = @(
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'StartupBoostEnabled' 0
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'BackgroundModeEnabled' 0
            )
        }
        [pscustomobject]@{
            Id = 'widgets.off'; Level = 'Avançado'; Admin = $true; Restart = 'Reiniciar o Explorer'
            Profiles = @('dev', 'gamer', 'criador')
            Name = 'Desligar Widgets (notícias)'
            Desc = 'Remove o painel de Widgets/notícias da barra de tarefas pela política da máquina.'
            Reg = @( & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' 0 )
        }
        [pscustomobject]@{
            Id = 'ui.classic-context-menu'; Level = 'Avançado'; Admin = $false; Restart = 'Reiniciar o Explorer'
            Profiles = @('dev')
            Name = 'Menu de contexto clássico (sem "Mostrar mais opções")'
            Desc = 'O clique direito volta a mostrar o menu completo direto.'
            Reg = @()
            Apply = {
                $base = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}'
                if (Test-Path "$base\InprocServer32") { Write-FriasLog 'já está ok: menu clássico' info; return }
                # desfazer = apagar a chave inteira (só um valor vazio não volta o menu novo)
                Invoke-FriasAction 'menu de contexto clássico ligado' {
                    New-Item -Path "$base\InprocServer32" -Force | Out-Null
                    Set-Item -Path "$base\InprocServer32" -Value ''
                } -UndoCommand "Remove-Item -LiteralPath '$base' -Recurse -Force"
            }
            Test = { Test-Path 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32' }
        }

        # ============================ AGRESSIVO =============================
        [pscustomobject]@{
            Id = 'ai.copilot-recall-off'; Level = 'Agressivo'; Admin = $true; Restart = 'Reiniciar o PC'
            Profiles = @()
            Name = 'Desligar Copilot e Recall por política'
            Desc = 'Desativa o Windows Copilot e a captura de tela do Recall para todos os usuários.'
            Reg = @(
                & $R 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'AllowRecallEnablement' 0
            )
        }
        [pscustomobject]@{
            Id = 'services.sysmain-off'; Level = 'Agressivo'; Admin = $true; Restart = $null
            Profiles = @()
            Name = 'Desligar SysMain (Superfetch)'
            Desc = 'Em SSD/NVMe o ganho do SysMain é pequeno e ele usa RAM e disco. Pode deixar a primeira abertura de alguns apps um pouco mais lenta.'
            Reg = @()
            Apply = { Set-FriasService 'SysMain' Disabled -Stop }
            Test = { (Get-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Services\SysMain' 'Start') -eq 4 }
        }
        [pscustomobject]@{
            Id = 'services.search-index-off'; Level = 'Agressivo'; Admin = $true; Restart = $null
            Profiles = @()
            Name = 'Desligar indexação da busca (WSearch)'
            Desc = 'Para de indexar arquivos (menos disco/CPU em pastas cheias de node_modules). A busca do Iniciar e do Outlook fica bem mais lenta.'
            Reg = @()
            Apply = { Set-FriasService 'WSearch' Disabled -Stop }
            Test = { (Get-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Services\WSearch' 'Start') -eq 4 }
        }
        [pscustomobject]@{
            Id = 'apps.background-off'; Level = 'Agressivo'; Admin = $true; Restart = $null
            Profiles = @()
            Name = 'Bloquear apps da Store em segundo plano'
            Desc = 'Apps da Store não rodam em segundo plano. Economiza RAM, mas notificações de apps como Teams/WhatsApp (versão Store) podem atrasar.'
            Reg = @( & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy' 'LetAppsRunInBackground' 2 )
        }
        [pscustomobject]@{
            Id = 'onedrive.off'; Level = 'Agressivo'; Admin = $true; Restart = 'Reiniciar o PC'
            Profiles = @()
            Name = 'Desligar o OneDrive (sem desinstalar)'
            Desc = 'Política que impede o OneDrive de sincronizar e de iniciar com o Windows. Os arquivos já baixados continuam na pasta.'
            Reg = @( & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' 'DisableFileSyncNGSC' 1 )
        }
        [pscustomobject]@{
            Id = 'services.xbox-off'; Level = 'Agressivo'; Admin = $true; Restart = $null
            Profiles = @()
            Name = 'Desligar serviços do Xbox'
            Desc = 'Desativa autenticação e salvamento na nuvem do Xbox. NÃO use se joga pelo Game Pass/app Xbox.'
            Reg = @()
            Apply = { foreach ($s in 'XblAuthManager', 'XblGameSave', 'XboxNetApiSvc', 'XboxGipSvc') { Set-FriasService $s Manual -Stop } }
            Test = { (@('XblAuthManager', 'XblGameSave', 'XboxNetApiSvc') | Where-Object { (Get-Service $_ -ErrorAction SilentlyContinue).Status -eq 'Running' }).Count -eq 0 }
        }
        [pscustomobject]@{
            Id = 'update.defer-features'; Level = 'Agressivo'; Admin = $true; Restart = $null
            Profiles = @(); Hidden = $true   # aparece na tela Sistema > Atualizações
            Name = 'Atualizações: só segurança'
            Desc = 'Correções de segurança chegam com 4 dias de atraso (tempo de a Microsoft corrigir uma atualização quebrada) e versões novas do Windows (24H2, 25H2...) esperam 1 ano.'
            Reg = @(
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferFeatureUpdates' 1
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferFeatureUpdatesPeriodInDays' 365
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferQualityUpdates' 1
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferQualityUpdatesPeriodInDays' 4
            )
        }
        [pscustomobject]@{
            Id = 'update.pause'; Level = 'Avançado'; Admin = $true; Restart = $null
            Profiles = @(); Hidden = $true
            Name = 'Atualizações: pausar 5 semanas'
            Desc = 'Pausa todas as atualizações por 35 dias (o máximo que o Windows permite). Depois disso ele volta a atualizar sozinho.'
            Reg = @()
            Apply = {
                $k = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
                $now = (Get-Date).ToUniversalTime()
                $s = $now.ToString('yyyy-MM-ddTHH:mm:ssZ'); $e = $now.AddDays(35).ToString('yyyy-MM-ddTHH:mm:ssZ')
                Set-FriasReg $k 'PauseUpdatesStartTime' $s 'String'
                Set-FriasReg $k 'PauseUpdatesExpiryTime' $e 'String'
                Set-FriasReg $k 'PauseFeatureUpdatesStartTime' $s 'String'
                Set-FriasReg $k 'PauseFeatureUpdatesEndTime' $e 'String'
                Set-FriasReg $k 'PauseQualityUpdatesStartTime' $s 'String'
                Set-FriasReg $k 'PauseQualityUpdatesEndTime' $e 'String'
            }
            Test = {
                $x = Get-FriasReg 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'PauseUpdatesExpiryTime'
                $d = [datetime]::MinValue
                $x -and [datetime]::TryParse("$x", [ref]$d) -and $d -gt (Get-Date)
            }
        }

        # ===================== DESEMPENHO REAL (novos) =====================
        [pscustomobject]@{
            Id = 'gaming.gamemode-on'; Level = 'Seguro'; Admin = $false; Restart = $null
            Profiles = @('gamer')
            Name = 'Ligar o Modo de Jogo'
            Desc = 'Com um jogo aberto, o Windows segura o Windows Update e dá prioridade de CPU/GPU para o jogo.'
            Reg = @(
                & $R 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1
                & $R 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 1
            )
        }
        [pscustomobject]@{
            Id = 'browser.memory-saver'; Level = 'Avançado'; Admin = $true; Restart = 'Reabrir o Chrome'
            Profiles = @('dev', 'criador')
            Name = 'Economia de memória do Chrome sempre ligada'
            Desc = 'Abas paradas liberam RAM (com 20+ abas, são GBs). Por ser política, o Chrome passa a mostrar "Gerenciado pela sua organização".'
            Reg = @( & $R 'HKLM:\SOFTWARE\Policies\Google\Chrome' 'HighEfficiencyModeEnabled' 1 )
        }
        [pscustomobject]@{
            Id = 'defender.scan-cpu'; Level = 'Avançado'; Admin = $true; Restart = $null
            Profiles = @('dev', 'gamer', 'criador')
            Name = 'Varredura do Defender mais leve'
            Desc = 'A varredura agendada usa no máximo 25% da CPU (o padrão é 50%) e roda com prioridade baixa. A proteção em tempo real não muda.'
            Reg = @()
            Apply = {
                $p = Get-MpPreference
                if ($p.ScanAvgCPULoadFactor -le 25 -and $p.EnableLowCpuPriority) { Write-FriasLog 'já está ok: varredura leve' info; return }
                $undo = "Set-MpPreference -ScanAvgCPULoadFactor $([int]$p.ScanAvgCPULoadFactor) -EnableLowCpuPriority `$$([bool]$p.EnableLowCpuPriority)"
                Invoke-FriasAction 'Defender: varredura com até 25% de CPU e prioridade baixa' {
                    Set-MpPreference -ScanAvgCPULoadFactor 25 -EnableLowCpuPriority $true
                } -UndoCommand $undo
            }
            Test = { $p = Get-MpPreference; ($p.ScanAvgCPULoadFactor -le 25) -and [bool]$p.EnableLowCpuPriority }
        }
        [pscustomobject]@{
            Id = 'memory.pagefile-move'; Level = 'Avançado'; Admin = $true; Restart = 'Reiniciar o PC'
            Profiles = @()
            Name = 'Pagefile no SSD secundário'
            Desc = 'Deixa só 4-8 GB de pagefile no C: (o bastante para dumps de erro) e põe o resto no SSD secundário com mais espaço (até o tamanho da RAM, no máximo 32 GB). Libera dezenas de GB no disco do sistema.'
            Reg = @()
            Apply = {
                $t = Get-FriasPagefileTarget
                if (-not $t) { Write-FriasLog 'Nenhum SSD secundário com espaço de sobra: o pagefile fica onde está.' warn; return }
                Write-FriasLog "SSD escolhido: $($t.Drive) ($($t.Label), $($t.FreeGB) GB livres)" info
                $maxMB = Get-FriasPagefileMaxMB
                Set-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' 'PagingFiles' @("$env:SystemDrive\pagefile.sys 4096 8192", "$($t.Drive)\pagefile.sys 4096 $maxMB") 'MultiString'
            }
            Test = { [bool](@(Get-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' 'PagingFiles') -match "^(?!$([regex]::Escape($env:SystemDrive)))[A-Z]:\\pagefile\.sys") }
        }
        [pscustomobject]@{
            Id = 'apps.adobe-manual'; Level = 'Avançado'; Admin = $true; Restart = $null
            Profiles = @('dev', 'gamer')
            Name = 'Adobe Creative Cloud só quando você abrir'
            Desc = 'Tira o Creative Cloud e seus ajudantes da inicialização e deixa os serviços de atualização da Adobe em manual. Photoshop e cia. continuam abrindo normal (e chamam o CC quando precisam).'
            Reg = @()
            Apply = {
                $found = $false
                foreach ($s in 'AdobeUpdateService', 'AGSService', 'AGMService') {
                    if (Get-Service $s -ErrorAction SilentlyContinue) { $found = $true; Set-FriasService $s Manual -Stop }
                }
                foreach ($it in @(Get-FriasStartupItems | Where-Object { $_.Enabled -and $_.Name -match 'Adobe|CCXProcess|Creative Cloud' })) {
                    $found = $true
                    if ($it.ApprovedKey -like 'HKLM:*' -and -not $global:FriasCtx.IsAdmin -and -not (Test-FriasDryRun)) { Write-FriasLog "precisa de admin: $($it.Name)" warn; continue }
                    Set-FriasReg -Path $it.ApprovedKey -Name $it.Name -Value (Get-FriasStartupBytes $false) -Type Binary
                }
                if (-not $found) { Write-FriasLog 'Adobe não encontrado nesta máquina.' info }
            }
            Test = {
                $all = @(Get-FriasStartupItems | Where-Object { $_.Name -match 'Adobe|CCXProcess|Creative Cloud' })
                $hasSvc = [bool](Get-Service 'AdobeUpdateService' -ErrorAction SilentlyContinue)
                if (-not $hasSvc -and $all.Count -eq 0) { return $false }
                $autoSvc = @('AdobeUpdateService', 'AGSService', 'AGMService' | Where-Object { (Get-FriasReg "HKLM:\SYSTEM\CurrentControlSet\Services\$_" 'Start') -eq 2 })
                $autoSvc.Count -eq 0 -and @($all | Where-Object Enabled).Count -eq 0
            }
        }
        [pscustomobject]@{
            Id = 'search.skip-node-modules'; Level = 'Seguro'; Admin = $false; Restart = $null
            Profiles = @('dev')
            Name = 'Busca do Windows sem node_modules'
            Desc = 'Marca as pastas node_modules dos projetos no seu perfil como "não indexar". A busca para de ler milhares de arquivos de dependência a cada npm install.'
            Reg = @()
            Apply = {
                $dirs = @(Get-FriasNodeModulesDirs | Where-Object { -not ((Get-Item -LiteralPath $_ -Force).Attributes -band [IO.FileAttributes]::NotContentIndexed) })
                if ($dirs.Count -eq 0) { Write-FriasLog 'Nenhuma pasta node_modules nova para marcar.' info; return }
                $list = ($dirs | ForEach-Object { "'" + ($_ -replace "'", "''") + "'" }) -join ','
                $undo = "foreach (`$p in @($list)) { if (Test-Path -LiteralPath `$p) { `$i = Get-Item -LiteralPath `$p -Force; `$i.Attributes = `$i.Attributes -band (-bnot [IO.FileAttributes]::NotContentIndexed) } }"
                $global:FriasTmpDirs = $dirs
                Invoke-FriasAction "$($dirs.Count) pasta(s) node_modules fora da indexação" {
                    foreach ($d in $global:FriasTmpDirs) { $i = Get-Item -LiteralPath $d -Force; $i.Attributes = $i.Attributes -bor [IO.FileAttributes]::NotContentIndexed }
                } -UndoCommand $undo
            }
            Test = { $d = @(Get-FriasNodeModulesDirs); $d.Count -gt 0 -and @($d | Where-Object { -not ((Get-Item -LiteralPath $_ -Force).Attributes -band [IO.FileAttributes]::NotContentIndexed) }).Count -eq 0 }
        }
    )
    $list = @($list) + @(Get-FriasTweaksExtra)
    $impact = Get-FriasTweakImpact
    foreach ($t in $list) {
        if (-not $t.PSObject.Properties['Impact']) {
            $i = $impact[$t.Id]
            if (-not $i) { $i = @('baixo', $null) }
            $t | Add-Member -NotePropertyName Impact -NotePropertyValue $i[0] -Force
            $t | Add-Member -NotePropertyName ImpactNote -NotePropertyValue $i[1] -Force
        }
        # textos no idioma escolhido (Level e Id continuam fixos: são chaves)
        $t.Name = T $t.Name
        $t.Desc = T $t.Desc
        if ($t.ImpactNote) { $t.ImpactNote = T $t.ImpactNote }
        if ($t.Restart) { $t.Restart = T $t.Restart }
    }
    $list
}

# Impacto esperado no desempenho, sem exagero. "conforto" = não é desempenho,
# é usabilidade ou privacidade. A nota explica quando a evidência é fraca.
function Get-FriasTweakImpact {
    @{
        'ui.performance'            = @('médio', 'A interface responde mais rápido; não muda FPS nem tempo de build.')
        'gaming.gamedvr-off'        = @('médio', 'A gravação em segundo plano custa GPU e disco em jogos.')
        'privacy.suggestions-off'   = @('baixo', 'Mais privacidade e menos apps instalados sozinhos.')
        'search.bing-off'           = @('baixo', 'Busca do Iniciar mais rápida, sem web.')
        'privacy.adid-off'          = @('conforto', 'Privacidade.')
        'explorer.dev'              = @('conforto', $null)
        'taskbar.clean'             = @('conforto', $null)
        'input.mouse-accel-off'     = @('conforto', 'Precisão de mira, não velocidade.')
        'storage.sense-on'          = @('baixo', 'Mantém o disco limpo com o tempo.')
        'services.telemetry-off'    = @('baixo', 'Pouca CPU/RAM de verdade; vale mais pela privacidade.')
        'privacy.telemetry-policy'  = @('baixo', 'Privacidade; ganho de desempenho pequeno.')
        'gpu.hags-on'               = @('médio', 'Menos latência em GPUs recentes. Em alguns jogos dá stutter: por isso tem desfazer.')
        'gaming.gamedvr-policy'     = @('baixo', 'Só garante que o Game DVR não volte sozinho.')
        'memory.pagefile-auto'      = @('médio', 'Evita travamentos e "memória insuficiente" com WSL/Docker e jogos.')
        'power.high-performance'    = @('baixo', 'Em desktop Ryzen/Intel recente, o Equilibrado já sobe o clock na hora. Ganho pequeno, mais consumo.')
        'power.hibernate-off'       = @('médio', 'Libera vários GB no C: (hiberfil.sys).')
        'gaming.multimedia'         = @('baixo', 'Evidência fraca: em testes com jogos atuais a diferença fica dentro da margem de erro.')
        'edge.background-off'       = @('médio', 'O Edge para de ocupar RAM quando está fechado.')
        'widgets.off'               = @('baixo', 'Tira um processo de fundo (Widgets).')
        'ui.classic-context-menu'   = @('conforto', $null)
        'ai.copilot-recall-off'     = @('baixo', 'O Recall usa disco e CPU quando ativo; o Copilot quase nada.')
        'services.sysmain-off'      = @('baixo', 'Evidência fraca: em SSD o ganho é pequeno e alguns apps abrem mais devagar.')
        'services.search-index-off' = @('médio', 'Menos disco/CPU com muitos arquivos, mas a busca fica lenta. Prefira "Busca do Windows sem node_modules".')
        'apps.background-off'       = @('médio', 'Menos RAM; notificações de apps da Store podem atrasar.')
        'onedrive.off'              = @('médio', 'Sem sincronização constante em disco e rede.')
        'services.xbox-off'         = @('baixo', 'Esses serviços quase sempre ficam parados de qualquer jeito.')
        'update.defer-features'     = @('conforto', 'Estabilidade: evita pegar versão nova do Windows no lançamento.')
        'gaming.gamemode-on'        = @('médio', 'Segura o Windows Update e prioriza o jogo enquanto ele está aberto.')
        'browser.memory-saver'      = @('alto', 'Com muitas abas, devolve GBs de RAM.')
        'defender.scan-cpu'         = @('médio', 'Varreduras agendadas deixam de travar o PC.')
        'memory.pagefile-move'      = @('médio', 'Libera espaço no disco do sistema; o desempenho fica igual.')
        'apps.adobe-manual'         = @('alto', 'O Creative Cloud em segundo plano pode ocupar um núcleo de CPU direto.')
        'search.skip-node-modules'  = @('baixo', 'Só ajuda se os projetos estão dentro do seu perfil (a busca não indexa outros discos por padrão).')
    }
}

function Get-FriasPagefileMaxMB {
    [int][math]::Min(32768, [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1MB))
}

function Get-FriasPagefileTarget {
    # SSD secundário (não USB) com mais espaço livre e folga para o pagefile máximo + 16 GB
    $need = [math]::Ceiling((Get-FriasPagefileMaxMB) / 1024) + 16
    $best = $null
    foreach ($v in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.DeviceID -ne $env:SystemDrive })) {
        try {
            $disk = Get-Partition -DriveLetter $v.DeviceID.TrimEnd(':') -ErrorAction Stop | Get-Disk -ErrorAction Stop
            $pd = Get-PhysicalDisk | Where-Object { "$($_.DeviceId)" -eq "$($disk.Number)" } | Select-Object -First 1
            if (-not $pd -or "$($pd.MediaType)" -ne 'SSD' -or "$($pd.BusType)" -eq 'USB') { continue }
        } catch { continue }
        $free = [math]::Round($v.FreeSpace / 1GB)
        if ($free -lt $need) { continue }
        if (-not $best -or $free -gt $best.FreeGB) { $best = [pscustomobject]@{ Drive = $v.DeviceID; Label = $v.VolumeName; FreeGB = $free } }
    }
    return $best
}

function Get-FriasNodeModulesDirs {
    # projetos dentro do perfil (é o que a busca do Windows indexa por padrão)
    $roots = foreach ($r in 'source', 'dev', 'projects', 'code', 'repos', 'Documents\GitHub', 'Desktop') {
        $p = Join-Path $env:USERPROFILE $r; if (Test-Path $p) { $p }
    }
    foreach ($r in $roots) {
        Get-ChildItem -LiteralPath $r -Directory -Recurse -Depth 4 -Filter node_modules -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch '\\node_modules\\.*node_modules$' } | ForEach-Object FullName
    }
}

function Get-FriasTweakKeys($Tweak) {
    # pastas do registro para o backup .reg antes de aplicar
    @($Tweak.Reg | ForEach-Object { $_.Path })
}

function Test-FriasTweak($Tweak) {
    try {
        if ($Tweak.Test) { return [bool](& $Tweak.Test) }
        if (@($Tweak.Reg).Count -eq 0) { return $false }
        foreach ($r in $Tweak.Reg) {
            $name = if ($r.Name -eq '(default)') { '(default)' } else { $r.Name }
            if (-not (Test-FriasRegEquals $r.Path $name $r.Value)) { return $false }
        }
        return $true
    } catch { return $false }
}

function Invoke-FriasTweak($Tweak) {
    Write-FriasLog "$($Tweak.Name)  [$(T $Tweak.Level)]" step
    if ($Tweak.Admin -and -not $global:FriasCtx.IsAdmin -and -not (Test-FriasDryRun)) {
        Write-FriasLog 'pulado: precisa rodar como admin' warn; return
    }
    Start-FriasJournal -Id $Tweak.Id -Title $Tweak.Name
    try {
        foreach ($r in $Tweak.Reg) { Set-FriasReg -Path $r.Path -Name $r.Name -Value $r.Value -Type $r.Type }
        if ($Tweak.Apply) { & $Tweak.Apply }
    } catch {
        Write-FriasLog "erro em $($Tweak.Id): $($_.Exception.Message)" error
    } finally {
        Stop-FriasJournal
    }
    if ($Tweak.Restart) { Write-FriasLog "efeito completo depois de: $($Tweak.Restart)" info }
}
#endregion

#region 31-tweaks-extra.ps1
# ---------------------------------------------------------------------------
# Tweaks da fase 2: o que o WinUtil tem e ainda faltava aqui, com desfazer,
# nível e impacto. Os de risco alto e ganho pequeno (desligar BitLocker,
# desligar IPv6, serviços em manual em massa, remover o Edge) ficam no nível
# Agressivo com Risk = $true: nunca vêm marcados e mostram o aviso "risco".
# ---------------------------------------------------------------------------

# Serviços que vêm em Automático e podem ficar em Manual: o Windows liga
# cada um quando algo precisa dele.
$global:FriasManualServices = @(
    'DiagTrack', 'MapsBroker', 'TrkWks', 'PcaSvc', 'DusmSvc', 'iphlpsvc', 'UsoSvc', 'BITS',
    'CDPSvc', 'DPS', 'edgeupdate', 'gupdate', 'AdobeARMservice'
)

# Volume do disco do sistema no WMI do BitLocker (também cobre a "criptografia
# de dispositivo" do Windows Home). Precisa de admin; sem admin devolve $null.
function Get-FriasSystemVolumeEncryption {
    try {
        Get-CimInstance -Namespace 'root/cimv2/Security/MicrosoftVolumeEncryption' -ClassName Win32_EncryptableVolume `
            -Filter "DriveLetter='$env:SystemDrive'" -ErrorAction Stop
    } catch { $null }
}

function Get-FriasEdgeSetup {
    $dir = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application"
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    Resolve-Path -Path (Join-Path $dir '*\Installer\setup.exe') -ErrorAction SilentlyContinue | Select-Object -Last 1 -ExpandProperty Path
}

function Get-FriasTweaksExtra {
    $R = { param($Path, $Name, $Value, $Type = 'DWord') [pscustomobject]@{ Path = $Path; Name = $Name; Value = $Value; Type = $Type } }
    $ADV = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    $tw = {
        param($Id, $Level, $Admin, $Restart, $Profiles, $Name, $Desc, $Impact, $Note, $Reg, $Apply, $Test, $Risk = $false)
        [pscustomobject]@{ Id = $Id; Level = $Level; Admin = $Admin; Restart = $Restart; Profiles = @($Profiles); Name = $Name; Desc = $Desc
            Impact = $Impact; ImpactNote = $Note; Reg = @($Reg); Apply = $Apply; Test = $Test; Risk = [bool]$Risk }
    }
    @(
        # ------------------------------ Seguro ------------------------------
        & $tw 'privacy.activity-history-off' 'Seguro' $true $null @('dev', 'gamer', 'criador') 'Desligar o histórico de atividades' `
            'O Windows para de registrar e enviar os apps e arquivos que você abre (Linha do Tempo).' 'conforto' 'Privacidade.' @(
            & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableActivityFeed' 0
            & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'PublishUserActivities' 0
            & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'UploadUserActivities' 0) $null $null

        & $tw 'privacy.consumer-features-off' 'Seguro' $true $null @() 'Sem apps e jogos promovidos no Iniciar' `
            'Política que impede o Windows de instalar sozinho jogos e apps de parceiros (Candy Crush e afins) em contas novas.' 'baixo' 'Totalmente respeitada nas edições Enterprise/Education; no Home/Pro ajuda junto com "Sem sugestões".' @(
            & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsConsumerFeatures' 1) $null $null

        & $tw 'privacy.scoobe-off' 'Seguro' $true $null @() 'Sem a tela "Vamos terminar de configurar"' `
            'Para o Windows de mostrar, depois das atualizações, aquela tela que empurra conta Microsoft, OneDrive e Microsoft 365.' 'conforto' $null @(
            & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' 'ScoobeSystemSettingEnabled' 0) $null $null

        & $tw 'net.delivery-optimization-p2p-off' 'Seguro' $true $null @() 'Windows Update sem compartilhar sua internet' `
            'Desliga o envio de pedaços de atualização para outros PCs pela internet (Otimização de Entrega). Os downloads vêm direto da Microsoft.' 'médio' 'Libera upload da sua conexão, bom para jogos online e chamadas.' @(
            & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0) $null $null

        & $tw 'devices.no-oem-apps' 'Seguro' $true $null @() 'Não baixar apps de fabricantes ao conectar dispositivos' `
            'Ao plugar mouse, teclado ou headset (Razer, Logitech...), o Windows não baixa mais o app do fabricante sozinho. Os drivers continuam vindo.' 'baixo' 'Evita programas pesados instalados sem você pedir.' @(
            & $R 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata' 'PreventDeviceMetadataFromNetwork' 1) $null $null

        & $tw 'explorer.no-folder-discovery' 'Seguro' $false 'Reiniciar o Explorer' @('dev', 'criador') 'Explorer sem "descobrir" o tipo de cada pasta' `
            'O Explorer para de analisar o conteúdo das pastas para escolher um modelo (Imagens, Músicas...). Pastas com milhares de arquivos, como Downloads, abrem muito mais rápido.' 'médio' 'Ganho visível em pastas grandes.' @(
            & $R 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell' 'FolderType' 'NotSpecified' 'String') $null $null

        & $tw 'explorer.no-home-gallery' 'Seguro' $false 'Reiniciar o Explorer' @() 'Tirar "Início" e "Galeria" do Explorer' `
            'Remove os atalhos Início e Galeria do painel lateral do Explorer. Seus arquivos não mudam.' 'conforto' $null @(
            & $R 'HKCU:\Software\Classes\CLSID\{f874310e-b6b7-47dc-bc84-b9e6b38f5903}' 'System.IsPinnedToNameSpaceTree' 0
            & $R 'HKCU:\Software\Classes\CLSID\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}' 'System.IsPinnedToNameSpaceTree' 0) $null $null

        & $tw 'fs.long-paths' 'Seguro' $true $null @('dev') 'Permitir caminhos longos (mais de 260 caracteres)' `
            'Evita erros de "caminho muito longo" com node_modules, repositórios git e projetos aninhados.' 'conforto' 'Para dev, praticamente obrigatório.' @(
            & $R 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled' 1) $null $null

        & $tw 'ui.dark-mode' 'Seguro' $false $null @() 'Modo escuro no Windows e nos apps' `
            'Liga o tema escuro do sistema e dos apps.' 'conforto' $null @(
            & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme' 0
            & $R 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'SystemUsesLightTheme' 0) $null $null

        & $tw 'sys.bsod-details' 'Seguro' $true $null @('dev') 'Tela azul com detalhes do erro' `
            'A tela azul passa a mostrar o código e os parâmetros do erro em vez da carinha triste. Ajuda a descobrir qual driver causou.' 'conforto' $null @(
            & $R 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl' 'DisplayParameters' 1
            & $R 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl' 'DisableEmoticon' 1) $null $null

        & $tw 'sys.verbose-status' 'Seguro' $true $null @() 'Mostrar o que o Windows faz ao ligar e desligar' `
            'Em vez de "Aguarde", aparece qual etapa está rodando. Útil quando o PC demora para desligar.' 'conforto' $null @(
            & $R 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'VerboseStatus' 1) $null $null

        & $tw 'input.numlock-on' 'Seguro' $false 'Sair e entrar de novo' @() 'Num Lock ligado ao entrar' `
            'O teclado numérico já vem ligado quando você entra na sua conta.' 'conforto' $null @(
            & $R 'HKCU:\Control Panel\Keyboard' 'InitialKeyboardIndicators' '2' 'String') $null $null

        & $tw 'input.sticky-keys-off' 'Seguro' $false $null @('gamer') 'Sem o aviso das Teclas de Aderência' `
            'Apertar Shift 5 vezes (comum em jogos) não abre mais a janela das Teclas de Aderência.' 'conforto' $null @(
            & $R 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags' '506' 'String') $null $null

        & $tw 'ui.scrollbars-always' 'Seguro' $false $null @() 'Barras de rolagem sempre visíveis' `
            'As barras de rolagem não somem mais quando o mouse sai de cima.' 'conforto' $null @(
            & $R 'HKCU:\Control Panel\Accessibility' 'DynamicScrollbars' 0) $null $null

        & $tw 'taskbar.align-left' 'Seguro' $false $null @() 'Barra de tarefas alinhada à esquerda' `
            'Botão Iniciar e ícones à esquerda, como no Windows 10.' 'conforto' $null @(
            & $R $ADV 'TaskbarAl' 0) $null $null

        & $tw 'start.recent-off' 'Seguro' $false $null @() 'Iniciar sem arquivos recentes' `
            'O Iniciar e o Explorer param de mostrar os arquivos abertos recentemente.' 'conforto' 'Privacidade.' @(
            & $R $ADV 'Start_TrackDocs' 0) $null $null

        & $tw 'settings.home-off' 'Seguro' $true $null @() 'Configurações abrem direto em Sistema' `
            'Esconde a página "Início" das Configurações, que mostra propaganda de serviços da Microsoft.' 'conforto' $null @(
            & $R 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' 'SettingsPageVisibility' 'hide:home' 'String') $null $null

        # ----------------------------- Avançado -----------------------------
        & $tw 'privacy.location-off' 'Avançado' $true $null @() 'Desligar a localização' `
            'Nenhum app acessa sua localização e os mapas offline param de se atualizar. Clima e "Localizar meu dispositivo" deixam de saber onde você está.' 'conforto' 'Privacidade.' @(
            & $R 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location' 'Value' 'Deny' 'String'
            & $R 'HKLM:\SYSTEM\Maps' 'AutoUpdateEnabled' 0) $null $null

        & $tw 'sys.wpbt-off' 'Avançado' $true 'Reiniciar o PC' @() 'Bloquear programas embutidos na BIOS (WPBT)' `
            'Algumas placas-mãe e notebooks (ASUS Armoury Crate, Lenovo...) reinstalam um app a cada boot direto do firmware. Isso impede.' 'baixo' 'Também fecha uma porta usada por malware de firmware.' @(
            & $R 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' 'DisableWpbtExecution' 1) $null $null

        & $tw 'storage.reserved-off' 'Avançado' $true $null @() 'Desligar o armazenamento reservado' `
            'Libera os ~7 GB que o Windows guarda para atualizações. Se o disco estiver muito cheio, uma atualização pode falhar.' 'médio' 'Espaço no disco do sistema.' @() {
            $s = Get-WindowsReservedStorageState
            if ("$($s.ReservedStorageState)" -eq 'Disabled') { Write-FriasLog (T 'já está ok: armazenamento reservado desligado') info; return }
            Invoke-FriasAction (T 'armazenamento reservado desligado') { Set-WindowsReservedStorageState -State Disabled } -UndoCommand 'Set-WindowsReservedStorageState -State Enabled'
        } { try { "$((Get-WindowsReservedStorageState -ErrorAction Stop).ReservedStorageState)" -eq 'Disabled' } catch { $false } }

        & $tw 'edge.debloat' 'Avançado' $true 'Reabrir o Edge' @() 'Edge sem propaganda e distrações' `
            'Tira a barra lateral (Copilot/Ferramentas), Rewards, assistente de compras, recomendações e o envio de dados de navegação. Por ser política, o Edge mostra "Gerenciado pela sua organização".' 'baixo' $null @(
            foreach ($n in 'HubsSidebarEnabled', 'ShowRecommendationsEnabled', 'EdgeShoppingAssistantEnabled', 'PersonalizationReportingEnabled', 'ShowMicrosoftRewards', 'EdgeCollectionsEnabled', 'SpotlightExperiencesAndRecommendationsEnabled') {
                & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' $n 0
            }
            & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'DiagnosticData' 0) $null $null

        & $tw 'brave.debloat' 'Avançado' $true 'Reabrir o Brave' @() 'Brave sem cripto, VPN e IA' `
            'Desliga Brave Rewards, Wallet, VPN e o assistente de IA (Leo). O bloqueio de anúncios continua igual.' 'conforto' $null @(
            & $R 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveRewardsDisabled' 1
            & $R 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveWalletDisabled' 1
            & $R 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveVPNDisabled' 1
            & $R 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveAIChatEnabled' 0) $null $null

        & $tw 'net.ipv4-preferred' 'Avançado' $true 'Reiniciar o PC' @() 'Preferir IPv4 ao IPv6' `
            'Continua usando IPv6, mas tenta IPv4 primeiro. Resolve sites e jogos lentos para conectar quando o IPv6 da operadora está mal configurado.' 'baixo' 'Só faz diferença se você tem esse problema.' @(
            & $R 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' 'DisabledComponents' 32) $null $null

        & $tw 'gpu.mpo-off' 'Avançado' $true 'Reiniciar o PC' @() 'Desligar o Multiplane Overlay (MPO)' `
            'Corrige tela piscando, cintilação ou tela preta com mais de um monitor em algumas placas NVIDIA. Use só se tiver esse problema.' 'baixo' 'Pode custar um pouco de desempenho em vídeos e janelas.' @(
            & $R 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' 'OverlayTestMode' 5) $null $null

        & $tw 'time.utc' 'Avançado' $true 'Reiniciar o PC' @() 'Relógio do PC em UTC (dual boot com Linux)' `
            'Para quem tem Windows e Linux no mesmo PC: o relógio para de ficar errado ao trocar de sistema.' 'conforto' 'Não use se não tiver Linux instalado.' @(
            & $R 'HKLM:\SYSTEM\CurrentControlSet\Control\TimeZoneInformation' 'RealTimeIsUniversal' 1) $null $null

        & $tw 'boot.f8-menu' 'Avançado' $true $null @() 'Menu de recuperação no F8' `
            'Volta o menu clássico do F8 ao ligar o PC (Modo de Segurança, Última configuração boa). O boot fica 1-2 segundos mais lento.' 'conforto' $null @() {
            $cur = (Invoke-FriasExternal 'bcdedit.exe' @('/enum', '{current}')).Output
            if ($cur -match 'bootmenupolicy\s+Legacy') { Write-FriasLog (T 'já está ok: menu F8 ligado') info; return }
            Invoke-FriasAction (T 'menu de recuperação no F8 ligado') { $null = Invoke-FriasExternal 'bcdedit.exe' @('/set', '{current}', 'bootmenupolicy', 'legacy') } -UndoCommand "bcdedit /set '{current}' bootmenupolicy standard"
        } { (Invoke-FriasExternal 'bcdedit.exe' @('/enum', '{current}')).Output -match 'bootmenupolicy\s+Legacy' }

        & $tw 'power.ultimate' 'Avançado' $true $null @('gamer') 'Plano de energia Desempenho Máximo' `
            'Cria e ativa o plano escondido "Desempenho Máximo": a CPU não economiza energia em nada. Para desktop, nunca para notebook.' 'baixo' 'Em CPUs recentes o ganho é pequeno; o consumo parado aumenta.' @() {
            $cur = ([regex]::Match((Invoke-FriasExternal 'powercfg.exe' @('/getactivescheme')).Output, '[0-9a-fA-F-]{36}')).Value
            $list = (Invoke-FriasExternal 'powercfg.exe' @('/list')).Output
            $ult = [regex]::Match($list, '([0-9a-fA-F-]{36})\s+\((Desempenho M[aá]ximo|Ultimate Performance)\)').Groups[1].Value
            if ($ult -and $ult -eq $cur) { Write-FriasLog (T 'já está ok: Desempenho Máximo') info; return }
            $global:FriasTmpUlt = $ult
            Invoke-FriasAction (T 'plano de energia -> Desempenho Máximo') {
                $g = $global:FriasTmpUlt
                if (-not $g) {
                    $o = (Invoke-FriasExternal 'powercfg.exe' @('/duplicatescheme', 'e9a42b02-d5df-448d-aa00-03f14749eb61')).Output
                    $g = ([regex]::Match($o, '[0-9a-fA-F-]{36}')).Value
                }
                if (-not $g) { throw (T 'Este Windows não oferece o plano Desempenho Máximo.') }
                $null = Invoke-FriasExternal 'powercfg.exe' @('/setactive', $g)
            } -UndoCommand "powercfg /setactive $cur"
        } { (Invoke-FriasExternal 'powercfg.exe' @('/getactivescheme')).Output -match 'Desempenho M[aá]ximo|Ultimate Performance' }

        # ----------------------------- Agressivo ----------------------------
        & $tw 'drivers.no-windows-update' 'Agressivo' $true $null @() 'Windows Update sem drivers' `
            'O Windows Update para de instalar drivers (por exemplo, trocar seu driver de vídeo por um mais antigo). Você passa a atualizar drivers pelo site do fabricante.' 'conforto' 'Estabilidade para quem gerencia os próprios drivers.' @(
            & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'ExcludeWUDriversInQualityUpdate' 1) $null $null

        & $tw 'net.teredo-off' 'Agressivo' $true 'Reiniciar o PC' @() 'Desligar o Teredo' `
            'Desliga o túnel IPv6 antigo (Teredo). Reduz tráfego de fundo, mas o chat em grupo do Xbox e alguns jogos P2P podem reclamar de NAT.' 'baixo' $null @(
            & $R 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\TCPIP\v6Transition' 'Teredo_State' 'Disabled' 'String') $null $null

        & $tw 'sys.svchost-split' 'Agressivo' $true 'Reiniciar o PC' @() 'Agrupar os processos svchost' `
            'Junta os serviços do Windows em menos processos svchost. A lista do Gerenciador de Tarefas fica bem menor.' 'baixo' 'Evidência fraca: economia de RAM mínima; se um serviço travar, leva outros junto.' @() {
            $kb = [int64][math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1KB)
            Set-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Control' 'SvcHostSplitThresholdInKB' $kb 'DWord'
        } { [int64](Get-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Control' 'SvcHostSplitThresholdInKB') -ge [int64][math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1KB) }

        & $tw 'onedrive.uninstall' 'Agressivo' $false $null @() 'Desinstalar o OneDrive' `
            'Remove o app do OneDrive. Arquivos que estavam só na nuvem deixam de aparecer no PC; os que já estavam baixados continuam na pasta. Desfazer reinstala pelo winget.' 'médio' 'Menos um app sincronizando em segundo plano.' @() {
            $exe = @("$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe", "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe", "${env:ProgramFiles(x86)}\Microsoft OneDrive\OneDrive.exe") | Where-Object { Test-Path $_ }
            if (-not $exe) { Write-FriasLog (T 'já está ok: OneDrive não está instalado') info; return }
            Invoke-FriasAction (T 'OneDrive desinstalado') {
                Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                $r = Invoke-FriasExternal 'winget.exe' @('uninstall', '--id', 'Microsoft.OneDrive', '-e', '--silent', '--accept-source-agreements', '--disable-interactivity')
                if ($r.ExitCode -ne 0) { throw "winget uninstall: $($r.ExitCode)" }
            } -UndoCommand "winget install --id Microsoft.OneDrive -e --silent --accept-package-agreements --accept-source-agreements --disable-interactivity"
        } { -not (@("$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe", "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe", "${env:ProgramFiles(x86)}\Microsoft OneDrive\OneDrive.exe") | Where-Object { Test-Path $_ }) }

        # ------------------- Agressivo com risco (nunca vêm marcados) -------------------
        & $tw 'sec.bitlocker-off' 'Agressivo' $true $null @() 'Desligar o BitLocker (descriptografar o disco)' `
            'Descriptografa o disco do Windows e impede que a criptografia de dispositivo ligue sozinha de novo. A descriptografia roda em segundo plano e pode levar um tempo.' 'baixo' 'Risco: se o PC for roubado, os arquivos ficam legíveis. Ganho de desempenho pequeno (alguns % em SSD). Desfazer abre a tela para religar, e o Windows gera uma chave de recuperação nova.' @(
            & $R 'HKLM:\SYSTEM\CurrentControlSet\Control\BitLocker' 'PreventDeviceEncryption' 1) {
            if (-not $global:FriasCtx.IsAdmin) { Write-FriasLog (T 'faria: desligar o BitLocker do disco do sistema (o estado só dá para ver como admin)') dry; return }
            $vol = Get-FriasSystemVolumeEncryption
            if (-not $vol) { Write-FriasLog (T 'já está ok: o disco do sistema não usa BitLocker') info; return }
            $st = Invoke-CimMethod -InputObject $vol -MethodName GetConversionStatus -ErrorAction SilentlyContinue
            if ($vol.ProtectionStatus -eq 0 -and $st -and $st.ConversionStatus -in 0, 3) { Write-FriasLog (T 'já está ok: o disco do sistema não está criptografado') info; return }
            Invoke-FriasAction ((T 'BitLocker desligado em {0} (a descriptografia continua em segundo plano)') -f $env:SystemDrive) {
                $r = Invoke-CimMethod -InputObject $vol -MethodName Decrypt -ErrorAction Stop
                if ($r.ReturnValue -ne 0) { throw "Decrypt: $($r.ReturnValue)" }
            } -UndoCommand "Start-Process 'ms-settings:deviceencryption'; Start-Process 'control.exe' '/name Microsoft.BitLockerDriveEncryption'"
        } {
            $vol = Get-FriasSystemVolumeEncryption
            if (-not $vol) { return $false }
            [int]$vol.ProtectionStatus -eq 0
        } $true

        & $tw 'net.ipv6-off' 'Agressivo' $true 'Reiniciar o PC' @() 'Desligar o IPv6' `
            'Desliga o IPv6 em todos os adaptadores (DisabledComponents = 0xFF). Se marcado, substitui o "Preferir IPv4 ao IPv6".' 'baixo' 'Risco: a Microsoft não recomenda; alguns recursos do Windows, VPNs e jogos usam IPv6. Na maioria dos casos "Preferir IPv4 ao IPv6" (nível Avançado) resolve.' @(
            & $R 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' 'DisabledComponents' 255) $null $null $true

        & $tw 'services.manual-bulk' 'Agressivo' $true 'Reiniciar o PC' @() 'Serviços em manual (em massa)' `
            'Coloca em Manual serviços que vêm em Automático e raramente são necessários desde o boot (telemetria, mapas, rastreamento de links, assistente de compatibilidade, uso de dados, IP Helper, Windows Update Orchestrator, BITS, dispositivos conectados, diagnóstico e atualizadores do Edge, Google e Adobe). O Windows liga cada um quando precisar.' 'baixo' 'Risco: algum serviço pode demorar para ligar na primeira vez que for usado. Ganho pequeno no boot. Desfazer volta cada serviço ao que era.' @() {
            foreach ($s in $global:FriasManualServices) {
                $start = Get-FriasReg "HKLM:\SYSTEM\CurrentControlSet\Services\$s" 'Start'
                if ($null -ne $start -and [int]$start -eq 2) { Set-FriasService -Name $s -StartupType Manual }
            }
        } {
            -not ($global:FriasManualServices | Where-Object { $v = Get-FriasReg "HKLM:\SYSTEM\CurrentControlSet\Services\$_" 'Start'; $null -ne $v -and [int]$v -eq 2 })
        } $true

        & $tw 'edge.remove' 'Agressivo' $true $null @() 'Remover o Microsoft Edge' `
            'Desinstala o navegador Edge pelo desinstalador oficial dele. Seu perfil (favoritos, senhas) fica guardado, e o WebView2, que outros apps usam, não é tocado.' 'baixo' 'Risco: links de alguns lugares do Windows (widgets, ajuda, pesquisa) param de abrir até você escolher outro navegador; atualizações grandes do Windows podem trazer o Edge de volta. Tenha outro navegador instalado. Desfazer reinstala pelo winget.' @() {
            $setup = Get-FriasEdgeSetup
            if (-not $setup) { Write-FriasLog (T 'já está ok: o Edge não está instalado') info; return }
            Invoke-FriasAction (T 'Microsoft Edge removido') {
                Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                # O desinstalador só libera a remoção "de sistema" se achar o Edge antigo; um arquivo vazio basta (método do WinUtil)
                $dummy = "$env:SystemRoot\SystemApps\Microsoft.MicrosoftEdge_8wekyb3d8bbwe\MicrosoftEdge.exe"
                $created = -not (Test-Path -LiteralPath $dummy)
                if ($created) { New-Item -Path $dummy -ItemType File -Force | Out-Null }
                try {
                    $p = Start-Process -FilePath $setup -ArgumentList '--uninstall --system-level --force-uninstall' -Wait -PassThru -WindowStyle Hidden
                    if (Get-FriasEdgeSetup) { throw "o desinstalador do Edge terminou com código $($p.ExitCode) e o Edge continua instalado" }
                } finally {
                    if ($created) { Remove-Item -LiteralPath $dummy -Force -ErrorAction SilentlyContinue }
                }
            } -UndoCommand "winget install --id Microsoft.Edge -e --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity"
        } { -not (Get-FriasEdgeSetup) } $true
    )
}
#endregion

#region 40-bloat-startup.ps1
# ---------------------------------------------------------------------------
# Bloatware (Appx) com lista "nunca remover", e apps de inicialização
# (desligados pela chave StartupApproved, do mesmo jeito que o Gerenciador de
# Tarefas faz, então dá para religar).
# ---------------------------------------------------------------------------

function Get-FriasBloatCatalog {
    # Recommended = marcado por padrão nos perfis
    $b = { param($Pattern, $Name, $Recommended = $true) [pscustomobject]@{ Pattern = $Pattern; Name = $Name; Recommended = $Recommended } }
    @(
        & $b 'Microsoft.BingNews'                    'Notícias (Bing News)'
        & $b 'Microsoft.BingWeather'                 'Clima (Bing Weather)'
        & $b 'Microsoft.BingSearch'                  'Bing Search'
        & $b 'Microsoft.GetHelp'                     'Obter Ajuda'
        & $b 'Microsoft.Getstarted'                  'Dicas'
        & $b 'Microsoft.MicrosoftSolitaireCollection' 'Solitaire Collection'
        & $b 'Microsoft.MicrosoftOfficeHub'          'Microsoft 365 (Office Hub)'
        & $b 'Microsoft.People'                      'Pessoas'
        & $b 'Microsoft.PowerAutomateDesktop'        'Power Automate'
        & $b 'Microsoft.Todos'                       'Microsoft To Do'
        & $b 'Microsoft.WindowsFeedbackHub'          'Hub de Feedback'
        & $b 'Microsoft.WindowsMaps'                 'Mapas'
        & $b 'Microsoft.ZuneVideo'                   'Filmes e TV'
        & $b 'Clipchamp.Clipchamp'                   'Clipchamp'
        & $b 'Microsoft.549981C3F5F10'               'Cortana'
        & $b 'Microsoft.MixedReality.Portal'         'Portal de Realidade Misturada'
        & $b 'Microsoft.SkypeApp'                    'Skype'
        & $b 'Microsoft.OutlookForWindows'           'Outlook (novo)' $false
        & $b 'Microsoft.Windows.DevHome'             'Dev Home'
        & $b 'MicrosoftCorporationII.QuickAssist'    'Assistência Rápida' $false
        & $b 'Microsoft.WindowsSoundRecorder'        'Gravador de Som' $false
        & $b 'Microsoft.WindowsAlarms'               'Relógio/Alarmes' $false
        & $b 'Microsoft.ZuneMusic'                   'Media Player' $false
        & $b 'Microsoft.YourPhone'                   'Link to Phone' $false
        & $b 'Microsoft.MicrosoftStickyNotes'        'Sticky Notes' $false
        & $b 'Microsoft.GamingApp'                   'App Xbox' $false
        & $b 'Microsoft.XboxGamingOverlay'           'Xbox Game Bar' $false
        & $b 'Microsoft.Copilot'                     'Copilot (app)' $false
        & $b 'king.com.*'                            'Jogos King (Candy Crush...)'
        & $b '*Disney*'                              'Disney+'
        & $b 'SpotifyAB.SpotifyMusic'                'Spotify (Store)' $false
        & $b '*TikTok*'                              'TikTok'
        & $b 'Facebook.*'                            'Facebook/Instagram'
        & $b 'AmazonVideo.PrimeVideo'                'Prime Video'
    )
}

# Nunca remover: coisas que quebram o Windows, a Store, o winget ou jogos,
# e o que o usuário pediu para manter (Teams).
function Get-FriasNeverRemoveDefault {
    @(
        'MSTeams', 'MicrosoftTeams', 'Microsoft.Teams*',
        'Microsoft.WindowsStore', 'Microsoft.StorePurchaseApp', 'Microsoft.DesktopAppInstaller',
        'Microsoft.WindowsTerminal', 'Microsoft.WindowsCalculator', 'Microsoft.WindowsNotepad',
        'Microsoft.Windows.Photos', 'Microsoft.ScreenSketch', 'Microsoft.Paint', 'Microsoft.SecHealthUI',
        'Microsoft.VCLibs*', 'Microsoft.UI.Xaml*', 'Microsoft.NET.Native*', 'Microsoft.WindowsAppRuntime*',
        'Microsoft.Xbox.TCUI', 'Microsoft.XboxIdentityProvider', 'Microsoft.XboxSpeechToTextOverlay',
        'Microsoft.HEIFImageExtension', 'Microsoft.HEVCVideoExtension', 'Microsoft.VP9VideoExtensions',
        'Microsoft.WebMediaExtensions', 'Microsoft.WebpImageExtension', 'Microsoft.RawImageExtension', 'Microsoft.AV1VideoExtension',
        'Microsoft.AAD.BrokerPlugin', 'Microsoft.AccountsControl', 'Microsoft.Windows.ShellExperienceHost',
        'Microsoft.Windows.StartMenuExperienceHost', 'MicrosoftWindows.Client.*', 'Microsoft.WindowsCamera',
        'NVIDIACorp.NVIDIAControlPanel', 'RealtekSemiconductorCorp.*', 'AdvancedMicroDevicesInc*',
        # infraestrutura que aparece como "app" mas não é bloat
        'Microsoft.Winget.Source', 'MicrosoftCorporationII.WindowsSubsystemForLinux', 'MicrosoftCorporationII.WinAppRuntime*',
        'Microsoft.LanguageExperiencePack*', 'Microsoft.*VideoExtension*', 'Microsoft.*ImageExtension*', 'Microsoft.*AudioExtension*',
        'Microsoft.ApplicationCompatibilityEnhancements', 'Microsoft.WidgetsPlatformRuntime', 'Microsoft.StartExperiencesApp',
        'MicrosoftWindows.CrossDevice', 'Microsoft.Windows.DevHomeAzureExtension', 'Microsoft.OneDriveSync', 'Microsoft.MicrosoftEdge*',
        'Microsoft.GamingServices', 'Microsoft.Services.Store.Engagement', 'Microsoft.DirectXRuntime', 'Microsoft.Office.ActionsServer'
    )
}

function Test-FriasNeverRemove([string]$PackageName, [string[]]$NeverRemove) {
    foreach ($p in $NeverRemove) { if ($PackageName -like $p) { return $true } }
    return $false
}

function Get-FriasInstalledAppx {
    try {
        Get-AppxPackage -ErrorAction Stop |
            Where-Object { -not $_.IsFramework -and $_.SignatureKind -ne 'System' } |
            Select-Object Name, PackageFullName, Version, SignatureKind
    } catch { @() }
}

function Remove-FriasBloat {
    param([string[]]$Patterns, [string[]]$NeverRemove, [switch]$Deprovision)
    $Patterns = @($Patterns | Where-Object { $_ })
    if ($Patterns.Count -eq 0) { return }
    if (-not $NeverRemove) { $NeverRemove = Get-FriasNeverRemoveDefault }
    Write-FriasLog "Removendo bloatware ($($Patterns.Count) item(s))" step
    $installed = @(Get-FriasInstalledAppx)
    $removedLog = Join-Path $global:FriasCtx.StateDir 'undo\_appx-removidos.txt'
    foreach ($pat in $Patterns) {
        if (Test-FriasCancel) { return }
        $hits = @($installed | Where-Object { $_.Name -like $pat })
        if ($hits.Count -eq 0) { Write-FriasLog "não instalado: $pat" info; continue }
        foreach ($pkg in $hits) {
            if (Test-FriasNeverRemove $pkg.Name $NeverRemove) { Write-FriasLog "protegido (nunca remover): $($pkg.Name)" warn; continue }
            if (Test-FriasDryRun) { Write-FriasLog "removeria $($pkg.Name) $($pkg.Version)$(if ($Deprovision) { ' + provisionamento' })" dry; continue }
            try {
                Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
                Add-Content -LiteralPath $removedLog -Value ("{0:s}`t{1}`t{2}" -f (Get-Date), $pkg.Name, $pkg.PackageFullName) -Encoding UTF8
                Write-FriasLog "removido $($pkg.Name)" ok
            } catch { Write-FriasLog "falha ao remover $($pkg.Name): $($_.Exception.Message)" error }
        }
        if ($Deprovision -and $global:FriasCtx.IsAdmin -and -not (Test-FriasDryRun)) {
            Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -like $pat -and -not (Test-FriasNeverRemove $_.DisplayName $NeverRemove) } | ForEach-Object {
                try { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction Stop | Out-Null; Write-FriasLog "desprovisionado $($_.DisplayName)" ok }
                catch { Write-FriasLog "falha ao desprovisionar $($_.DisplayName): $($_.Exception.Message)" warn }
            }
        }
    }
    if (-not (Test-FriasDryRun)) { Write-FriasLog 'Apps removidos não têm "desfazer" automático: reinstale pela Microsoft Store se precisar (lista em undo\_appx-removidos.txt).' info }
}

# ------------------------------------------------------------ inicialização --

function Get-FriasStartupItems {
    $sources = @(
        @{ Run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Scope = 'Usuário' }
        @{ Run = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Scope = 'Máquina' }
        @{ Run = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32'; Scope = 'Máquina (32 bits)' }
    )
    foreach ($s in $sources) {
        if (-not (Test-Path $s.Run)) { continue }
        $props = (Get-Item $s.Run).Property
        foreach ($name in $props) {
            $cmd = Get-FriasReg $s.Run $name
            $state = Get-FriasReg $s.Approved $name
            $enabled = ($null -eq $state) -or (([byte[]]$state)[0] % 2 -eq 0)
            [pscustomobject]@{ Name = $name; Command = "$cmd"; Scope = $s.Scope; Enabled = $enabled; ApprovedKey = $s.Approved }
        }
    }
    $folders = @(
        @{ Path = [Environment]::GetFolderPath('Startup'); Approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; Scope = 'Pasta Inicializar (usuário)' }
        @{ Path = [Environment]::GetFolderPath('CommonStartup'); Approved = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; Scope = 'Pasta Inicializar (todos)' }
    )
    foreach ($f in $folders) {
        if (-not $f.Path -or -not (Test-Path $f.Path)) { continue }
        Get-ChildItem $f.Path -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object {
            $state = Get-FriasReg $f.Approved $_.Name
            $enabled = ($null -eq $state) -or (([byte[]]$state)[0] % 2 -eq 0)
            [pscustomobject]@{ Name = $_.Name; Command = $_.FullName; Scope = $f.Scope; Enabled = $enabled; ApprovedKey = $f.Approved }
        }
    }
}

# RAM que cada app de inicialização está usando agora (pelo .exe do comando).
# Chave "Escopo|Nome", valor em MB. Atalhos da pasta Inicializar ficam de fora.
function Get-FriasStartupRam($Items) {
    $out = @{}
    $procs = @{}
    foreach ($g in (Get-Process -ErrorAction SilentlyContinue | Group-Object Name)) { $procs[$g.Name.ToLower()] = ($g.Group | Measure-Object WorkingSet64 -Sum).Sum }
    foreach ($it in @($Items)) {
        $cmd = "$($it.Command)"
        $exe = if ($cmd -match '"([^"]+?\.exe)"') { $matches[1] } elseif ($cmd -match '([^\s"]+?\.exe)') { $matches[1] } else { $null }
        if (-not $exe) { continue }
        $n = [IO.Path]::GetFileNameWithoutExtension($exe).ToLower()
        if ($procs.ContainsKey($n)) { $out["$($it.Scope)|$($it.Name)"] = [math]::Round($procs[$n] / 1MB) }
    }
    return $out
}

function Get-FriasStartupBytes([bool]$Enable) {
    # Formato StartupApproved: 12 bytes; byte 0 = 02 (ligado) / 03 (desligado), bytes 4-11 = FILETIME
    $bytes = New-Object byte[] 12
    $bytes[0] = $(if ($Enable) { 2 } else { 3 })
    if (-not $Enable) { [BitConverter]::GetBytes((Get-Date).ToFileTime()).CopyTo($bytes, 4) }
    return , $bytes
}

function Set-FriasStartupItem {
    param($Item, [bool]$Enable)
    $bytes = Get-FriasStartupBytes $Enable
    Start-FriasJournal -Id ("startup.{0}" -f $Item.Name) -Title "Inicialização: $($Item.Name)"
    try { Set-FriasReg -Path $Item.ApprovedKey -Name $Item.Name -Value $bytes -Type Binary }
    catch { Write-FriasLog "falha em $($Item.Name): $($_.Exception.Message)" error }
    finally { Stop-FriasJournal }
}

function Disable-FriasStartupApps {
    param([string[]]$Names)
    $Names = @($Names | Where-Object { $_ })
    if ($Names.Count -eq 0) { return }
    Write-FriasLog "Apps de inicialização: desligando $($Names.Count)" step
    $items = @(Get-FriasStartupItems)
    foreach ($n in $Names) {
        if (Test-FriasStartupProtected $n) { Write-FriasLog "protegido, não desligo: $n" warn; continue }
        # o mesmo app pode estar no Run do usuário e no da máquina
        $hits = @($items | Where-Object { $_.Name -eq $n })
        if ($hits.Count -eq 0) { Write-FriasLog "não encontrado na inicialização: $n" info; continue }
        foreach ($it in $hits) {
            if (-not $it.Enabled) { Write-FriasLog "já está desligado: $n ($($it.Scope))" info; continue }
            if ($it.ApprovedKey -like 'HKLM:*' -and -not $global:FriasCtx.IsAdmin -and -not (Test-FriasDryRun)) { Write-FriasLog "precisa de admin: $n ($($it.Scope))" warn; continue }
            Set-FriasStartupItem $it $false
        }
    }
}

function Test-FriasStartupProtected([string]$Name) {
    # bandeja do Defender e afins: nunca desligar
    foreach ($p in 'SecurityHealth', 'Windows Defender*', 'WindowsDefender*') { if ($Name -like $p) { return $true } }
    return $false
}
#endregion

#region 50-dev.ps1
# ---------------------------------------------------------------------------
# Perfil de dev: .wslconfig, exclusões do Defender, disco do Docker e limpeza
# de caches (npm, go, pnpm, Docker, temporários, shaders da GPU).
# ---------------------------------------------------------------------------

function Get-FriasTotalRamGB {
    [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
}

function Get-FriasWslConfigDefault {
    $ram = Get-FriasTotalRamGB
    $mem = [math]::Max(2, [math]::Min(16, [math]::Floor($ram / 4)))
    $cpu = [math]::Max(2, [math]::Floor([Environment]::ProcessorCount / 3))
    [ordered]@{
        enabled = $true; memoryGB = [int]$mem; processors = [int]$cpu; swapGB = 4
        autoMemoryReclaim = 'dropCache'; sparseVhd = $true; vmIdleTimeoutSec = 60; shutdownWsl = $false
    }
}

# Lê um .ini simples em [ordered]@{ secao = [ordered]@{ chave = valor } }, preservando comentários
function Read-FriasIni([string]$Path) {
    $ini = [ordered]@{}
    $sec = ''
    $ini[$sec] = [ordered]@{}
    if (-not (Test-Path $Path)) { return $ini }
    $n = 0
    foreach ($line in Get-Content -LiteralPath $Path) {
        $t = $line.Trim()
        if ($t -match '^\[(.+)\]$') { $sec = $Matches[1].Trim(); if (-not $ini.Contains($sec)) { $ini[$sec] = [ordered]@{} }; continue }
        if ($t -match '^([^#;=][^=]*?)\s*=\s*(.*)$') { $ini[$sec][$Matches[1].Trim()] = $Matches[2].Trim() }
        elseif ($t) { $n++; $ini[$sec]["#comment$n"] = $t }
    }
    return $ini
}

function ConvertTo-FriasIniText($ini) {
    $sb = New-Object Text.StringBuilder
    foreach ($sec in $ini.Keys) {
        $vals = $ini[$sec]
        if ($vals.Count -eq 0) { continue }
        if ($sec) { [void]$sb.AppendLine("[$sec]") }
        foreach ($k in $vals.Keys) {
            if ($k -like '#comment*') { [void]$sb.AppendLine($vals[$k]) } else { [void]$sb.AppendLine("$k=$($vals[$k])") }
        }
        [void]$sb.AppendLine()
    }
    $sb.ToString().TrimEnd() + "`r`n"
}

function Set-FriasWslConfig {
    param($Settings)
    if (-not $Settings -or -not $Settings.enabled) { return }
    Write-FriasLog '.wslconfig (teto de RAM do WSL/Docker)' step
    $path = Join-Path $env:USERPROFILE '.wslconfig'
    $ini = Read-FriasIni $path
    foreach ($s in 'wsl2', 'experimental') { if (-not $ini.Contains($s)) { $ini[$s] = [ordered]@{} } }
    $ini['wsl2']['memory'] = "$([int]$Settings.memoryGB)GB"
    if ($Settings.processors) { $ini['wsl2']['processors'] = [int]$Settings.processors }
    if ($null -ne $Settings.swapGB) { $ini['wsl2']['swap'] = "$([int]$Settings.swapGB)GB" }
    if ($Settings.vmIdleTimeoutSec) { $ini['wsl2']['vmIdleTimeout'] = [int]$Settings.vmIdleTimeoutSec * 1000 }
    if ($Settings.autoMemoryReclaim) { $ini['experimental']['autoMemoryReclaim'] = $Settings.autoMemoryReclaim }
    $ini['experimental']['sparseVhd'] = $(if ($Settings.sparseVhd) { 'true' } else { 'false' })

    Start-FriasJournal -Id 'dev.wslconfig' -Title '.wslconfig'
    try { Set-FriasFileContent -Path $path -Content (ConvertTo-FriasIniText $ini) } finally { Stop-FriasJournal }

    if ($Settings.shutdownWsl) {
        Invoke-FriasAction 'wsl --shutdown (para valer a nova config)' { & wsl.exe --shutdown | Out-Null }
    } else {
        Write-FriasLog 'A config vale no próximo start do WSL (ou rode "wsl --shutdown").' info
    }
}

# ------------------------------------------------------------- linguagens --
# Cada linguagem traz os apps dela, as limpezas de cache dela e as pastas de
# cache que valem tirar da varredura do antivírus. O perfil "Programação" só
# marca o básico (Git, editor, terminal); o resto vem do que a pessoa escolher.

function Get-FriasDevStacks {
    $u = $env:USERPROFILE; $l = $env:LOCALAPPDATA; $a = $env:APPDATA
    @(
        [pscustomobject]@{ Id = 'js'; Name = 'JavaScript / TypeScript'; Cmds = @('node', 'deno', 'bun')
            Apps = @('OpenJS.NodeJS.LTS', 'pnpm.pnpm'); Folders = @((Join-Path $l 'npm-cache'), (Join-Path $a 'npm'), (Join-Path $l 'pnpm'), (Join-Path $l 'Yarn')) }
        [pscustomobject]@{ Id = 'python'; Name = 'Python'; Cmds = @('python', 'py', 'uv')
            Apps = @('Python.Python.3.14', 'astral-sh.uv'); Folders = @((Join-Path $l 'pip'), (Join-Path $l 'uv')) }
        [pscustomobject]@{ Id = 'go'; Name = 'Go'; Cmds = @('go')
            Apps = @('GoLang.Go'); Folders = @((Join-Path $l 'go-build'), (Join-Path $u 'go')) }
        [pscustomobject]@{ Id = 'rust'; Name = 'Rust'; Cmds = @('cargo', 'rustup')
            Apps = @('Rustlang.Rustup'); Folders = @((Join-Path $u '.cargo'), (Join-Path $u '.rustup')) }
        [pscustomobject]@{ Id = 'java'; Name = 'Java / Kotlin'; Cmds = @('java')
            Apps = @('EclipseAdoptium.Temurin.21.JDK', 'JetBrains.Toolbox'); Folders = @((Join-Path $u '.gradle'), (Join-Path $u '.m2')) }
        [pscustomobject]@{ Id = 'dotnet'; Name = 'C# / .NET'; Cmds = @('dotnet')
            Apps = @('Microsoft.DotNet.SDK.10'); Folders = @((Join-Path $u '.nuget')) }
        [pscustomobject]@{ Id = 'cpp'; Name = 'C / C++'; Cmds = @('clang', 'gcc', 'cl')
            Apps = @('LLVM.LLVM', 'Kitware.CMake'); Folders = @() }
        [pscustomobject]@{ Id = 'php'; Name = 'PHP'; Cmds = @('php')
            Apps = @('PHP.PHP.8.4'); Folders = @((Join-Path $l 'Composer')) }
        [pscustomobject]@{ Id = 'ruby'; Name = 'Ruby'; Cmds = @('ruby')
            Apps = @('RubyInstallerTeam.Ruby.4.0'); Folders = @() }
        [pscustomobject]@{ Id = 'android'; Name = 'Android'; Cmds = @('adb')
            Apps = @('Google.AndroidStudio'); Folders = @((Join-Path $u '.gradle'), (Join-Path $u '.android')) }
        [pscustomobject]@{ Id = 'games'; Name = 'Jogos (Unity, Godot)'; Cmds = @()
            Apps = @('Unity.UnityHub', 'GodotEngine.GodotEngine'); Folders = @() }
        [pscustomobject]@{ Id = 'containers'; Name = 'Docker e WSL'; Cmds = @('docker')
            Apps = @('Docker.DockerDesktop'); Folders = @((Join-Path $l 'Docker\wsl')) }
    ) | ForEach-Object { $_.Name = T $_.Name; $_ }
}

# Linguagens que já parecem instaladas (pelo comando no PATH)
function Get-FriasDevDetected {
    @(foreach ($s in Get-FriasDevStacks) {
            foreach ($c in $s.Cmds) { if (Get-Command "$c.exe" -ErrorAction SilentlyContinue) { $s.Id; break } }
        })
}
function Get-FriasDefenderSuggestions {
    param([string[]]$Stacks)
    $s = New-Object System.Collections.Generic.List[string]
    $paths = @((Join-Path $env:USERPROFILE 'source\repos'), (Join-Path $env:USERPROFILE 'dev'), (Join-Path $env:USERPROFILE 'projects'))
    foreach ($st in (Get-FriasDevStacks | Where-Object { $Stacks -contains $_.Id })) { $paths += $st.Folders }
    foreach ($p in $paths) {
        if (Test-Path $p) { $s.Add($p) }
    }
    # discos inteiros (ex.: A:\ "workspace") ficam de fora de propósito:
    # o usuário adiciona pela GUI se quiser, sabendo o que está excluindo
    return @($s | Select-Object -Unique)
}

function Add-FriasDefenderExclusions {
    param([string[]]$Paths)
    $Paths = @($Paths | Where-Object { $_ })
    if ($Paths.Count -eq 0) { return }
    Write-FriasLog "Exclusões do Defender ($($Paths.Count) pasta(s))" step
    Start-FriasJournal -Id 'dev.defender' -Title 'Exclusões do Defender'
    try {
        foreach ($p in $Paths) {
            if (-not (Test-Path $p)) { Write-FriasLog "pasta não existe, pulando: $p" warn; continue }
            Add-FriasDefenderExclusion -Value $p -Kind Path
        }
    } catch { Write-FriasLog "erro nas exclusões: $($_.Exception.Message)" error }
    finally { Stop-FriasJournal }
}

# ------------------------------------------------------------ disco Docker --

function Get-FriasDockerDisks {
    $roots = @()
    $settings = Join-Path $env:APPDATA 'Docker\settings-store.json'
    if (Test-Path $settings) {
        try {
            $j = Get-Content $settings -Raw | ConvertFrom-Json
            if ($j.CustomWslDistroDir) { $roots += $j.CustomWslDistroDir }
        } catch { }
    }
    $roots += (Join-Path $env:LOCALAPPDATA 'Docker\wsl')
    $files = foreach ($r in ($roots | Select-Object -Unique)) {
        if (Test-Path $r) { Get-ChildItem $r -Recurse -Filter *.vhdx -ErrorAction SilentlyContinue }
    }
    # discos das distros WSL também
    $lxss = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    if (Test-Path $lxss) {
        $files += Get-ChildItem $lxss | ForEach-Object {
            $bp = (Get-ItemProperty $_.PSPath).BasePath
            if ($bp) { $bp = $bp -replace '^\\\\\?\\', ''; Get-ChildItem $bp -Filter *.vhdx -ErrorAction SilentlyContinue }
        }
    }
    $files | Where-Object { $_ } | Sort-Object FullName -Unique | ForEach-Object {
        [pscustomobject]@{ Path = $_.FullName; SizeGB = [math]::Round($_.Length / 1GB, 2) }
    }
}

function Compress-FriasVhdx {
    param([string[]]$Paths)
    $Paths = @($Paths | Where-Object { $_ -and (Test-Path $_) })
    if ($Paths.Count -eq 0) { Write-FriasLog 'Nenhum .vhdx para compactar.' info; return }
    Write-FriasLog "Compactando $($Paths.Count) disco(s) virtual(is) do WSL/Docker" step
    if (Test-FriasDryRun) { foreach ($p in $Paths) { Write-FriasLog "compactaria $p ($([math]::Round((Get-Item $p).Length/1GB,2)) GB)" dry }; return }
    if (-not $global:FriasCtx.IsAdmin) { Write-FriasLog 'Compactar precisa de admin.' warn; return }
    Get-Process 'Docker Desktop' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    & wsl.exe --shutdown | Out-Null
    Start-Sleep -Seconds 5
    foreach ($p in $Paths) {
        $before = (Get-Item $p).Length
        $script = Join-Path $env:TEMP 'frias-diskpart.txt'
        @("select vdisk file=`"$p`"", 'attach vdisk readonly', 'compact vdisk', 'detach vdisk') | Set-Content $script -Encoding ASCII
        $r = Invoke-FriasExternal 'diskpart.exe' @('/s', $script)
        Remove-Item $script -Force -ErrorAction SilentlyContinue
        $after = (Get-Item $p).Length
        if ($r.ExitCode -eq 0) { Write-FriasLog ("{0}: {1:N1} GB -> {2:N1} GB" -f (Split-Path $p -Leaf), ($before / 1GB), ($after / 1GB)) ok }
        else { Write-FriasLog "diskpart falhou em $p : $($r.Output)" error }
    }
}

# ---------------------------------------------------------------- limpeza --

function Get-FriasFolderSize([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return 0 }
    $sum = 0
    try {
        Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $sum += $_.Length }
    } catch { }
    return $sum
}

function Clear-FriasFolder([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop } catch { }  # arquivos em uso ficam
    }
}

function Get-FriasCleanupCatalog {
    $ErrorActionPreference = 'Continue'
    $l = $env:LOCALAPPDATA; $u = $env:USERPROFILE
    $go = (Get-Command go.exe -ErrorAction SilentlyContinue)
    $goCache = if ($go) { (& go.exe env GOCACHE 2>$null) } else { Join-Path $l 'go-build' }
    $goMod = if ($go) { (& go.exe env GOMODCACHE 2>$null) } else { Join-Path $u 'go\pkg\mod' }
    # Stack = linguagem (Get-FriasDevStacks). Sem Stack = vale para qualquer PC.
    @(
        [pscustomobject]@{ Id = 'temp'; Name = 'Temporários (usuário e Windows)'; Admin = $false; Profiles = @('dev', 'gamer', 'criador'); Stack = @()
            Paths = @($env:TEMP, (Join-Path $env:SystemRoot 'Temp')); Cmd = $null }
        [pscustomobject]@{ Id = 'gpu-shaders'; Name = 'Cache de shaders (NVIDIA/AMD/DirectX)'; Admin = $false; Profiles = @('gamer'); Stack = @()
            Paths = @((Join-Path $l 'NVIDIA\DXCache'), (Join-Path $l 'NVIDIA\GLCache'), (Join-Path $l 'D3DSCache'), (Join-Path $l 'AMD\DxCache'), (Join-Path $l 'AMD\DxcCache')); Cmd = $null }
        [pscustomobject]@{ Id = 'recycle'; Name = 'Esvaziar a Lixeira'; Admin = $false; Profiles = @(); Stack = @()
            Paths = @(); Cmd = { Clear-RecycleBin -Force -ErrorAction SilentlyContinue } }
        [pscustomobject]@{ Id = 'wu-cache'; Name = 'Downloads do Windows Update'; Admin = $true; Profiles = @(); Stack = @()
            Paths = @((Join-Path $env:SystemRoot 'SoftwareDistribution\Download')); Cmd = {
                Stop-Service wuauserv -Force -ErrorAction SilentlyContinue
                Clear-FriasFolder (Join-Path $env:SystemRoot 'SoftwareDistribution\Download')
                Start-Service wuauserv -ErrorAction SilentlyContinue
            } }
        [pscustomobject]@{ Id = 'delivery-cache'; Name = 'Cache da Otimização de Entrega (Windows Update)'; Admin = $true; Profiles = @(); Stack = @()
            Paths = @(); Cmd = { if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) { Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue } } }
        [pscustomobject]@{ Id = 'winsxs'; Name = 'Componentes antigos do Windows (WinSxS, demora alguns minutos)'; Admin = $true; Profiles = @(); Stack = @()
            Paths = @(); Cmd = {
                $r = Invoke-FriasExternal 'dism.exe' @('/Online', '/Cleanup-Image', '/StartComponentCleanup', '/NoRestart')
                Write-FriasLog ((T 'DISM terminou (código {0})') -f $r.ExitCode) $(if ($r.ExitCode -eq 0) { 'ok' } else { 'warn' })
            } }
        [pscustomobject]@{ Id = 'npm'; Name = 'Cache do npm'; Admin = $false; Profiles = @(); Stack = @('js')
            Paths = @((Join-Path $l 'npm-cache')); Cmd = { if (Get-Command npm -ErrorAction SilentlyContinue) { & npm cache clean --force 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'pnpm'; Name = 'Store do pnpm (só pacotes sem uso)'; Admin = $false; Profiles = @(); Stack = @('js')
            Paths = @(); Cmd = { if (Get-Command pnpm -ErrorAction SilentlyContinue) { & pnpm store prune 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'yarn'; Name = 'Cache do Yarn'; Admin = $false; Profiles = @(); Stack = @('js')
            Paths = @((Join-Path $l 'Yarn\Cache')); Cmd = { if (Get-Command yarn -ErrorAction SilentlyContinue) { & yarn cache clean 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'pip'; Name = 'Cache do pip'; Admin = $false; Profiles = @(); Stack = @('python')
            Paths = @((Join-Path $l 'pip\Cache')); Cmd = $null }
        [pscustomobject]@{ Id = 'uv'; Name = 'Cache do uv'; Admin = $false; Profiles = @(); Stack = @('python')
            Paths = @((Join-Path $l 'uv\cache')); Cmd = { if (Get-Command uv -ErrorAction SilentlyContinue) { & uv cache clean 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'go-build'; Name = 'Cache de build do Go'; Admin = $false; Profiles = @(); Stack = @('go')
            Paths = @($goCache); Cmd = { if (Get-Command go -ErrorAction SilentlyContinue) { & go clean -cache 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'go-mod'; Name = 'Cache de módulos do Go (baixa de novo depois)'; Admin = $false; Profiles = @(); Stack = @('go')
            Paths = @($goMod); Cmd = { if (Get-Command go -ErrorAction SilentlyContinue) { & go clean -modcache 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'cargo'; Name = 'Downloads do Cargo (baixa de novo depois)'; Admin = $false; Profiles = @(); Stack = @('rust')
            Paths = @((Join-Path $u '.cargo\registry\cache')); Cmd = $null }
        [pscustomobject]@{ Id = 'gradle'; Name = 'Cache do Gradle (baixa de novo depois)'; Admin = $false; Profiles = @(); Stack = @('java', 'android')
            Paths = @((Join-Path $u '.gradle\caches')); Cmd = $null }
        [pscustomobject]@{ Id = 'nuget'; Name = 'Pacotes do NuGet (baixa de novo depois)'; Admin = $false; Profiles = @(); Stack = @('dotnet')
            Paths = @((Join-Path $u '.nuget\packages')); Cmd = { if (Get-Command dotnet -ErrorAction SilentlyContinue) { & dotnet nuget locals all --clear 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'composer'; Name = 'Cache do Composer'; Admin = $false; Profiles = @(); Stack = @('php')
            Paths = @((Join-Path $l 'Composer\cache')); Cmd = { if (Get-Command composer -ErrorAction SilentlyContinue) { & composer clear-cache 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'docker'; Name = 'Docker: imagens sem uso e cache de build'; Admin = $false; Profiles = @(); Stack = @('containers')
            Paths = @(); Cmd = {
                if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Write-FriasLog 'docker não encontrado' info; return }
                $null = & docker info 2>&1
                if ($LASTEXITCODE -ne 0) { Write-FriasLog 'Docker não está rodando: abra o Docker Desktop para limpar.' warn; return }
                & docker image prune -a -f 2>&1 | Select-Object -Last 1 | ForEach-Object { Write-FriasLog "docker image prune: $_" info }
                & docker builder prune -a -f 2>&1 | Select-Object -Last 1 | ForEach-Object { Write-FriasLog "docker builder prune: $_" info }
            } }
    ) | ForEach-Object { $_.Name = T $_.Name; $_ }
}
function Measure-FriasCleanup {
    param([string[]]$Ids)
    $total = 0
    foreach ($c in (Get-FriasCleanupCatalog | Where-Object { $Ids -contains $_.Id })) {
        $size = 0; foreach ($p in $c.Paths) { $size += Get-FriasFolderSize $p }
        $total += $size
        [pscustomobject]@{ Id = $c.Id; Name = $c.Name; SizeGB = [math]::Round($size / 1GB, 2) }
    }
}

function Invoke-FriasCleanup {
    param([string[]]$Ids)
    $Ids = @($Ids | Where-Object { $_ })
    if ($Ids.Count -eq 0) { return }
    Write-FriasLog "Limpeza ($($Ids.Count) item(s)) - não tem desfazer, é só cache/temporário" step
    $ErrorActionPreference = 'Continue'   # npm/go/docker escrevem em stderr mesmo dando certo
    foreach ($c in (Get-FriasCleanupCatalog | Where-Object { $Ids -contains $_.Id })) {
        if (Test-FriasCancel) { return }
        $before = 0; foreach ($p in $c.Paths) { $before += Get-FriasFolderSize $p }
        if (Test-FriasDryRun) {
            Write-FriasLog ("{0}: liberaria ~{1:N2} GB{2}" -f $c.Name, ($before / 1GB), $(if (-not $c.Paths) { ' (medido pelo próprio comando)' })) dry
            continue
        }
        if ($c.Admin -and -not $global:FriasCtx.IsAdmin) { Write-FriasLog "$($c.Name): precisa de admin" warn; continue }
        try {
            if ($c.Cmd) { & $c.Cmd }
            foreach ($p in $c.Paths) { Clear-FriasFolder $p }
            $after = 0; foreach ($p in $c.Paths) { $after += Get-FriasFolderSize $p }
            Write-FriasLog ("{0}: {1:N2} GB liberados" -f $c.Name, (($before - $after) / 1GB)) ok
        } catch { Write-FriasLog "$($c.Name): $($_.Exception.Message)" error }
    }
}
#endregion

#region 54-hw.ps1
# ---------------------------------------------------------------------------
# Hardware de quem joga: placa de vídeo e driver certo, monitores (Hz e em
# qual saída estão ligados), pacote de runtimes e ativação do Windows.
# Tudo só leitura. Quem aplica é o fluxo normal (Apps, Ajustes...).
# ---------------------------------------------------------------------------

# IDs do pacote "pra jogo abrir": tudo que jogo antigo e mod costumam pedir
function Get-FriasRuntimeIds {
    @(foreach ($y in '2005', '2008', '2010', '2012', '2013', '2015+') { "Microsoft.VCRedist.$y.x86"; "Microsoft.VCRedist.$y.x64" }) +
    @('Microsoft.DirectX', 'Microsoft.XNARedist', 'CreativeTechnology.OpenAL', 'Microsoft.DotNet.DesktopRuntime.8', 'Microsoft.DotNet.DesktopRuntime.10')
}

# O que falta do pacote (olhando registro e arquivos, sem chamar o winget)
function Get-FriasRuntimesMissing {
    $miss = @()
    foreach ($arch in 'x64', 'x86') {
        $k = if ($arch -eq 'x64') { 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64' } else { 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x86' }
        if ([int](Get-FriasReg $k 'Installed') -ne 1) { $miss += "Visual C++ 2015-2022 ($arch)" }
    }
    if (-not (Test-Path (Join-Path $env:SystemRoot 'System32\d3dx9_43.dll'))) { $miss += 'DirectX 9' }
    if (-not (Test-Path 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\XNA\Framework\v4.0')) { $miss += 'XNA 4.0' }
    if (-not (Test-Path (Join-Path $env:SystemRoot 'System32\OpenAL32.dll'))) { $miss += 'OpenAL' }
    return $miss
}

function Test-FriasLaptop {
    if (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) { return $true }
    $ch = @((Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue).ChassisTypes)
    return [bool]@($ch | Where-Object { $_ -in 8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32 }).Count
}

function Get-FriasGpuInfo {
    @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch 'Remote|Virtual|Hyper-V|Parsec|Citrix|DisplayLink|Meta Virtual|Mirage|Indirect|VMware|VirtualBox|QXL' } | ForEach-Object {
            $n = "$($_.Name)"
            $vendor = if ($n -match 'NVIDIA') { 'nvidia' } elseif ($n -match 'AMD|Radeon') { 'amd' } elseif ($n -match 'Intel') { 'intel' } elseif ($n -match 'Basic Display|Básico') { 'none' } else { 'other' }
            $integrated = ($vendor -eq 'intel' -and $n -notmatch 'Arc') -or ($vendor -eq 'amd' -and $n -match 'Radeon\(TM\) Graphics|Radeon Graphics|Vega \d+ Graphics|Radeon \d{3}M')
            [pscustomobject]@{
                Name = $n; Vendor = $vendor; Integrated = [bool]$integrated
                DriverVersion = "$($_.DriverVersion)"; DriverDate = $_.DriverDate
                VramGB = $(if ($_.AdapterRAM -gt 0) { [math]::Round($_.AdapterRAM / 1GB) } else { $null })
            }
        })
}

# A placa principal: a dedicada, se tiver; senão a integrada
function Get-FriasMainGpu {
    $g = @(Get-FriasGpuInfo)
    $d = $g | Where-Object { -not $_.Integrated -and $_.Vendor -in 'nvidia', 'amd', 'intel' } | Select-Object -First 1
    if ($d) { return $d }
    return ($g | Select-Object -First 1)
}

# Onde baixar o driver de cada fabricante. NVIDIA tem app no catálogo (Microsoft Store).
function Get-FriasGpuDriverTarget($Gpu) {
    switch ($Gpu.Vendor) {
        'nvidia' { @{ AppId = 'XP8CLZL93F5Z4P'; AppName = 'NVIDIA App'; Url = 'https://www.nvidia.com/pt-br/software/nvidia-app/' } }
        'amd' { @{ AppId = $null; AppName = 'AMD Software: Adrenalin'; Url = 'https://www.amd.com/pt/support/download/drivers.html' } }
        'intel' { @{ AppId = $null; AppName = 'Intel Driver & Support Assistant'; Url = 'https://www.intel.com.br/content/www/br/pt/support/detect.html' } }
        default { $null }
    }
}

# Monitores ligados: adaptador, resolução, Hz atual e o máximo na mesma resolução
function Get-FriasDisplays {
    if (-not ('FriasDisplay' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class FriasDisplay {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public int dmFields, dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
        public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DISPLAY_DEVICE {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevices(string dev, uint i, ref DISPLAY_DEVICE dd, uint flags);
    public static List<object[]> Scan() {
        var list = new List<object[]>();
        for (uint i = 0; i < 16; i++) {
            var dd = new DISPLAY_DEVICE(); dd.cb = Marshal.SizeOf(dd);
            if (!EnumDisplayDevices(null, i, ref dd, 0)) break;
            if ((dd.StateFlags & 1) == 0) continue;   // não está na área de trabalho
            var cur = new DEVMODE(); cur.dmSize = (short)Marshal.SizeOf(cur);
            if (!EnumDisplaySettings(dd.DeviceName, -1, ref cur)) continue;
            int max = cur.dmDisplayFrequency;
            var m = new DEVMODE(); m.dmSize = (short)Marshal.SizeOf(m);
            for (int j = 0; EnumDisplaySettings(dd.DeviceName, j, ref m); j++) {
                if (m.dmPelsWidth == cur.dmPelsWidth && m.dmPelsHeight == cur.dmPelsHeight && m.dmDisplayFrequency > max) max = m.dmDisplayFrequency;
            }
            var mon = new DISPLAY_DEVICE(); mon.cb = Marshal.SizeOf(mon);
            string monName = EnumDisplayDevices(dd.DeviceName, 0, ref mon, 0) ? mon.DeviceString : "";
            list.Add(new object[] { dd.DeviceName, dd.DeviceString, monName, cur.dmPelsWidth, cur.dmPelsHeight, cur.dmDisplayFrequency, max });
        }
        return list;
    }
}
'@
    }
    @([FriasDisplay]::Scan() | ForEach-Object {
            [pscustomobject]@{ Device = $_[0]; Adapter = $_[1]; Monitor = $_[2]; Width = $_[3]; Height = $_[4]; Hz = $_[5]; MaxHz = $_[6] }
        })
}

function Get-FriasWindowsActivated {
    try {
        $p = Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -ErrorAction Stop
        return [bool](@($p | Where-Object LicenseStatus -eq 1).Count)
    } catch { return $null }
}

# WSL/Docker em uso neste PC (tem distro instalada ou o Docker Desktop)
function Test-FriasWslInUse {
    [bool](Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -ErrorAction SilentlyContinue) -or
    (Test-Path (Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'))
}
#endregion

#region 55-diag.ps1
# ---------------------------------------------------------------------------
# Diagnóstico (só leitura) e medição pós-reinício.
# Cada checagem devolve status ok / warn / bad / info, o valor encontrado,
# uma explicação e, quando dá, uma correção:
#   FixKind 'tweak' = marca o tweak (aplica pelo fluxo normal, com dry-run e desfazer)
#   FixKind 'nav'   = abre uma tela da ferramenta
#   FixKind 'open'  = abre um app/página do Windows
# ---------------------------------------------------------------------------

function New-FriasCheck {
    param([string]$Id, [string]$Area, [string]$Title, [string]$Status, [string]$Value, [string]$Detail,
        [string]$FixKind, [string]$FixArg, [string]$FixLabel)
    [pscustomobject]@{ Id = $Id; Area = (T $Area); Title = (Convert-FriasText $Title); Status = $Status; Value = (Convert-FriasText $Value); Detail = (Convert-FriasText $Detail)
        FixKind = $FixKind; FixArg = $FixArg; FixLabel = (T $FixLabel) }
}

function Get-FriasCpuLoad {
    # uso médio de CPU (%) em ~3 s, sem contador localizado
    $vals = for ($i = 0; $i -lt 3; $i++) {
        (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'").PercentProcessorTime
        if ($i -lt 2) { Start-Sleep -Milliseconds 1000 }
    }
    [math]::Round((($vals | Measure-Object -Average).Average), 1)
}

function Get-FriasBootInfo {
    # evento 100 do Diagnostics-Performance: tempo do último boot (precisa de admin)
    try {
        $e = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 1 -ErrorAction Stop
        $d = @{}; foreach ($n in ([xml]$e.ToXml()).Event.EventData.Data) { $d[$n.Name] = $n.'#text' }
        [pscustomobject]@{
            When        = $e.TimeCreated
            BootSec     = [math]::Round([double]$d['BootTime'] / 1000, 1)
            MainPathSec = [math]::Round([double]$d['MainPathBootTime'] / 1000, 1)
            PostBootSec = [math]::Round([double]$d['BootPostBootTime'] / 1000, 1)
        }
    } catch { $null }
}

function Get-FriasBackgroundCpu {
    # tempo de CPU / tempo de vida de cada app (por nome): quem gasta CPU direto, mesmo parado
    $skip = 'Idle', 'System', 'Registry', 'Memory Compression', 'Secure System', 'smss', 'csrss', 'wininit', 'services', 'lsass'
    $now = Get-Date
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID -and $skip -notcontains $_.Name } | Group-Object Name | ForEach-Object {
        $cpu = 0; $age = 0
        foreach ($p in $_.Group) {
            try { $cpu += [double]$p.CPU; $a = ($now - $p.StartTime).TotalSeconds; if ($a -gt $age) { $age = $a } } catch { }
        }
        if ($age -ge 600 -and $cpu -gt 0) {
            [pscustomobject]@{ Name = $_.Name; Pct = [math]::Round(100 * $cpu / $age, 1); CpuSec = [math]::Round($cpu); AgeMin = [math]::Round($age / 60) }
        }
    } | Sort-Object Pct -Descending
}

function Get-FriasDiagnostics {
    $checks = New-Object System.Collections.Generic.List[object]
    $add = { param($c) [void]$checks.Add($c) }
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem

    # ---- memória
    $mods = @(Get-CimInstance Win32_PhysicalMemory)
    if ($mods) {
        $rated = ($mods | Measure-Object Speed -Maximum).Maximum
        $cfg = ($mods | Measure-Object ConfiguredClockSpeed -Minimum).Minimum
        $type = switch ([int]$mods[0].SMBIOSMemoryType) { 26 { 'DDR4' } 34 { 'DDR5' } default { 'RAM' } }
        $val = (T $(if ($mods.Count -gt 1) { '{0} a {1} MT/s ({2} pentes)' } else { '{0} a {1} MT/s ({2} pente)' })) -f $type, $cfg, $mods.Count
        if (-not $cfg -or -not $rated) {
            & $add (New-FriasCheck 'ram.expo' 'Memória' 'Perfil EXPO/XMP da RAM' 'info' 'velocidade não informada' 'O Windows não informou a velocidade da RAM (comum em máquina virtual).')
        } elseif ($cfg -lt $rated) {
            & $add (New-FriasCheck 'ram.expo' 'Memória' 'Perfil EXPO/XMP da RAM' 'bad' $val "Os pentes aguentam $rated MT/s mas estão rodando a $cfg. Ligue o EXPO (AMD) ou XMP (Intel) na BIOS: é o maior ganho de desempenho grátis que existe, principalmente em Ryzen.")
        } elseif (($type -eq 'DDR4' -and $cfg -le 2666) -or ($type -eq 'DDR5' -and $cfg -le 4800)) {
            & $add (New-FriasCheck 'ram.expo' 'Memória' 'Perfil EXPO/XMP da RAM' 'warn' $val "Essa é a velocidade padrão (JEDEC). Se o pente for vendido como mais rápido (veja a etiqueta: $($mods[0].PartNumber.Trim())), ligue o EXPO/XMP na BIOS.")
        } else {
            & $add (New-FriasCheck 'ram.expo' 'Memória' 'Perfil EXPO/XMP da RAM' 'ok' $val 'A RAM está na velocidade nominal.')
        }
    }
    $totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB)
    $usedPct = [math]::Round(100 * (1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize))
    & $add (New-FriasCheck 'ram.use' 'Memória' 'RAM em uso agora' $(if ($usedPct -ge 85) { 'warn' } else { 'ok' }) "$usedPct% de $totalGB GB" $(if ($usedPct -ge 85) { 'Pouca RAM livre: o Windows começa a comprimir e paginar. Veja o que está aberto e o teto do WSL.' } else { 'Folga boa.' }))

    # ---- WSL
    $vm = (Get-Process vmmem* -ErrorAction SilentlyContinue | Measure-Object WorkingSet64 -Sum).Sum
    $wslcfg = Join-Path $env:USERPROFILE '.wslconfig'
    $hasCap = (Test-Path $wslcfg) -and ((Get-Content $wslcfg -Raw) -match '(?m)^\s*memory\s*=')
    if (Test-Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss') {
        $v = (T '{0:N1} GB agora') -f ($vm / 1GB)
        if ($hasCap) { & $add (New-FriasCheck 'wsl.cap' 'Memória' 'Teto de RAM do WSL/Docker' 'ok' $v 'O .wslconfig limita a VM.') }
        else { & $add (New-FriasCheck 'wsl.cap' 'Memória' 'Teto de RAM do WSL/Docker' 'warn' $v "Sem teto, a VM do WSL pode pegar até 50% da RAM ($([math]::Round($totalGB/2)) GB) e demora para devolver." 'nav' 'navDev' 'Configurar') }
    }

    # ---- pagefile
    $pf = @(Get-CimInstance Win32_PageFileUsage)
    $sysPf = $pf | Where-Object { $_.Name -like "$env:SystemDrive*" } | Select-Object -First 1
    if ($sysPf) {
        $v = (T "{0:N0} GB no {1} (pico de uso: {2:N1} GB)") -f ($sysPf.AllocatedBaseSize / 1024), $env:SystemDrive, ($sysPf.PeakUsage / 1024)
        $target = Get-FriasPagefileTarget
        if ($sysPf.AllocatedBaseSize -ge 16384 -and $target) {
            & $add (New-FriasCheck 'pagefile.size' 'Disco' 'Pagefile no disco do sistema' 'warn' $v "Dá para deixar só 4-8 GB no $env:SystemDrive e pôr o resto no $($target.Drive) ($($target.FreeGB) GB livres)." 'tweak' 'memory.pagefile-move' 'Marcar o ajuste')
        } else { & $add (New-FriasCheck 'pagefile.size' 'Disco' 'Pagefile' 'ok' $v 'Tamanho razoável para o disco do sistema.') }
    }

    # ---- discos
    foreach ($d in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3')) {
        if (-not $d.Size) { continue }
        $pct = [math]::Round(100 * $d.FreeSpace / $d.Size)
        $v = (T '{0:N0} GB livres de {1:N0} GB ({2}%)') -f ($d.FreeSpace / 1GB), ($d.Size / 1GB), $pct
        $st = if ($pct -lt 10) { 'bad' } elseif ($pct -lt 20) { 'warn' } else { 'ok' }
        $isSys = $d.DeviceID -eq $env:SystemDrive
        & $add (New-FriasCheck "disk.free.$($d.DeviceID)" 'Disco' "Espaço livre em $($d.DeviceID) $($d.VolumeName)" $st $v $(if ($st -ne 'ok') { 'SSD muito cheio fica mais lento para gravar e o Windows não consegue atualizar direito.' } else { 'Folga boa.' }) $(if ($st -ne 'ok' -and $isSys) { 'nav' }) $(if ($st -ne 'ok' -and $isSys) { 'navDev' }) $(if ($st -ne 'ok' -and $isSys) { 'Limpar' }))
    }
    foreach ($pd in @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { "$($_.BusType)" -ne 'USB' })) {
        $rc = $null; try { $rc = $pd | Get-StorageReliabilityCounter -ErrorAction Stop } catch { }
        $wear = if ($rc -and $null -ne $rc.Wear) { [int]$rc.Wear } else { $null }
        $v = "$($pd.MediaType) $($pd.BusType) · $($pd.HealthStatus)$(if ($null -ne $wear) { " · desgaste $wear%" })$(if ($rc -and $rc.Temperature) { " · $($rc.Temperature) °C" })"
        $st = if ("$($pd.HealthStatus)" -ne 'Healthy' -or ($null -ne $wear -and $wear -ge 90)) { 'bad' } elseif ($null -ne $wear -and $wear -ge 70) { 'warn' } else { 'ok' }
        & $add (New-FriasCheck "disk.health.$($pd.DeviceId)" 'Disco' "Saúde: $($pd.FriendlyName)" $st $v $(if ($st -eq 'ok') { 'Sem sinal de problema.' } else { 'Faça backup e planeje trocar este disco.' }))
    }
    $trim = "$(fsutil behavior query DisableDeleteNotify 2>$null | Select-Object -First 1)"
    if ($trim -match '=\s*0') { & $add (New-FriasCheck 'disk.trim' 'Disco' 'TRIM dos SSDs' 'ok' 'ligado' 'O SSD é avisado do que foi apagado e mantém a velocidade.') }
    elseif ($trim -match '=\s*1') { & $add (New-FriasCheck 'disk.trim' 'Disco' 'TRIM dos SSDs' 'bad' 'desligado' 'Sem TRIM o SSD fica mais lento com o tempo. Rode como admin: fsutil behavior set DisableDeleteNotify 0') }
    $tmp = Get-FriasFolderSize $env:TEMP
    if ($tmp -gt 2GB) { & $add (New-FriasCheck 'disk.temp' 'Disco' 'Pasta de temporários' 'warn' ('{0:N1} GB' -f ($tmp / 1GB)) 'Arquivos temporários acumulados. A Limpeza, em Pra dev, resolve.' 'nav' 'navDev' 'Limpar') }

    # ---- CPU / energia / GPU
    $scheme = "$(powercfg /getactivescheme 2>$null)"
    $schemeName = if ($scheme -match '\((.+)\)') { $Matches[1] } else { $scheme }
    if ($scheme -match 'Economia|Power saver') { & $add (New-FriasCheck 'power.plan' 'CPU' 'Plano de energia' 'bad' $schemeName 'Economia de energia segura o clock da CPU.' 'tweak' 'power.high-performance' 'Marcar o ajuste') }
    else { & $add (New-FriasCheck 'power.plan' 'CPU' 'Plano de energia' 'ok' $schemeName 'Em desktop, Equilibrado ou Alto desempenho já sobem o clock na hora.') }

    $bg = @(Get-FriasBackgroundCpu | Where-Object { $_.Pct -ge 3 } | Select-Object -First 5)
    if ($bg) {
        $txt = ($bg | ForEach-Object { (T '{0} ~{1}% de um núcleo') -f $_.Name, $_.Pct }) -join ' · '
        & $add (New-FriasCheck 'cpu.background' 'CPU' 'Apps gastando CPU direto' 'warn' "$($bg.Count) app(s)" "Média desde que abriram: $txt. Se você não estava usando esses apps, eles estão rodando à toa em segundo plano." 'open' 'taskmgr.exe' 'Gerenciador de Tarefas')
    } else { & $add (New-FriasCheck 'cpu.background' 'CPU' 'Apps gastando CPU direto' 'ok' 'nenhum acima de 3%' 'Nada rodando pesado em segundo plano.') }

    $adobeSvc = Get-CimInstance Win32_Service -Filter "Name='AdobeUpdateService'" -ErrorAction SilentlyContinue
    $adobeSt = @(Get-FriasStartupItems | Where-Object { $_.Enabled -and $_.Name -match 'Adobe|CCXProcess|Creative Cloud' })
    if (($adobeSvc -and $adobeSvc.StartMode -eq 'Auto') -or $adobeSt.Count) {
        & $add (New-FriasCheck 'apps.adobe' 'CPU' 'Adobe Creative Cloud em segundo plano' 'warn' (((T '{0} item(ns) na inicialização') -f $adobeSt.Count) + $(if ($adobeSvc -and $adobeSvc.StartMode -eq 'Auto') { T ' + serviço automático' })) 'O Creative Cloud e seus ajudantes costumam gastar CPU e RAM o tempo todo, mesmo sem nenhum app da Adobe aberto.' 'tweak' 'apps.adobe-manual' 'Marcar o ajuste')
    }

    $hags = Get-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode'
    $gpus = @(Get-FriasGpuInfo | Where-Object Vendor -ne 'none')
    if (-not $gpus -and @(Get-FriasGpuInfo | Where-Object Vendor -eq 'none').Count) {
        & $add (New-FriasCheck 'gpu.nodriver' 'GPU' 'Placa de vídeo sem driver' 'bad' 'Adaptador Básico da Microsoft' 'O Windows está usando o driver genérico: sem aceleração, jogo nenhum roda direito. Instale o driver do fabricante.' 'nav' 'navApps' 'Ver o driver certo')
    }
    foreach ($g in ($gpus | Where-Object { $_.Vendor -in 'nvidia', 'amd', 'intel' })) {   # driver da caixa do Windows não conta
        $age = if ($g.DriverDate) { [int]((Get-Date) - $g.DriverDate).TotalDays } else { $null }
        $tgt = Get-FriasGpuDriverTarget $g
        $v = $(if ($null -ne $age) { (T 'driver {0}, de {1} dias atrás') -f $g.DriverVersion, $age } else { "driver $($g.DriverVersion)" })
        if ($null -ne $age -and $age -gt 180) {
            if ($tgt -and $tgt.AppId) { & $add (New-FriasCheck "gpu.driver" 'GPU' "Driver: $($g.Name)" 'warn' $v ((T 'Driver com mais de 6 meses: versões novas costumam corrigir desempenho em jogos recentes. O {0} mantém atualizado sozinho.') -f $tgt.AppName) 'app' $tgt.AppId ((T 'Marcar o {0}') -f $tgt.AppName)) }
            else { & $add (New-FriasCheck "gpu.driver" 'GPU' "Driver: $($g.Name)" 'warn' $v 'Driver com mais de 6 meses: versões novas costumam corrigir desempenho em jogos recentes.' $(if ($tgt) { 'open' }) $(if ($tgt) { $tgt.Url }) $(if ($tgt) { 'Baixar driver' })) }
        }
        else { & $add (New-FriasCheck "gpu.driver" 'GPU' "Driver: $($g.Name)" 'ok' $v 'Driver recente.') }
    }

    # ---- monitores: Hz e em qual saída estão ligados
    $disp = @(); try { $disp = @(Get-FriasDisplays) } catch { }
    $slow = @($disp | Where-Object { $_.MaxHz -ge ($_.Hz + 10) })
    foreach ($d in $slow) {
        $mon = if ($d.Monitor -and $d.Monitor -notmatch 'Generic|Genérico') { $d.Monitor } else { T 'O monitor' }
        & $add (New-FriasCheck "display.hz.$($d.Device)" 'Tela' 'Monitor abaixo da taxa máxima' 'bad' ((T '{0} Hz (aguenta {1} Hz)') -f $d.Hz, $d.MaxHz) ((T '{0} aguenta {1} Hz em {2}x{3}, mas está em {4}. É só trocar em Configurações › Tela › Tela avançada; o jogo fica bem mais fluido.') -f $mon, $d.MaxHz, $d.Width, $d.Height, $d.Hz) 'open' 'ms-settings:display-advanced' 'Abrir configuração')
    }
    if ($disp -and -not $slow) {
        & $add (New-FriasCheck 'display.hz' 'Tela' 'Taxa de atualização do monitor' 'ok' (($disp | ForEach-Object { "$($_.Hz) Hz" }) -join ' · ') 'No máximo que o monitor aguenta.')
    }
    $dedicated = $gpus | Where-Object { -not $_.Integrated -and $_.Vendor -in 'nvidia', 'amd' } | Select-Object -First 1
    if ($dedicated -and $disp -and -not (Test-FriasLaptop)) {
        $onBoard = @($disp | Where-Object { $a = $_.Adapter; @($gpus | Where-Object { $_.Integrated -and $_.Name -eq $a }).Count })
        if ($onBoard) {
            & $add (New-FriasCheck 'display.igpu' 'Tela' 'Monitor ligado na placa-mãe' 'bad' $onBoard[0].Adapter ((T 'Tem monitor ligado na saída de vídeo da placa-mãe ({0}) em vez da {1}. Assim o jogo roda no vídeo integrado, bem mais fraco. Passe o cabo para as saídas da placa de vídeo, mais embaixo na traseira do gabinete.') -f $onBoard[0].Adapter, $dedicated.Name))
        } else {
            & $add (New-FriasCheck 'display.igpu' 'Tela' 'Monitor na placa de vídeo' 'ok' $dedicated.Name 'O monitor está ligado na placa de vídeo, como deve ser.')
        }
    }

    # ---- pacote de runtimes
    $miss = @(Get-FriasRuntimesMissing)
    if ($miss) { & $add (New-FriasCheck 'runtimes' 'Sistema' 'Bibliotecas que jogos pedem' 'warn' ((T 'faltam {0}') -f $miss.Count) ((T 'Faltando: {0}. Sem elas, alguns jogos não abrem e reclamam de DLL (MSVCP140.dll, d3dx9_43.dll...).') -f ($miss -join ', ')) 'kit' 'runtimes' 'Marcar o pacote') }
    else { & $add (New-FriasCheck 'runtimes' 'Sistema' 'Bibliotecas que jogos pedem' 'ok' 'instaladas' 'Visual C++, DirectX 9, XNA e OpenAL estão aí.') }

    # ---- ativação
    $act = Get-FriasWindowsActivated
    if ($act -eq $false) { & $add (New-FriasCheck 'sys.activation' 'Sistema' 'Windows não ativado' 'warn' 'sem ativação' 'Sem ativação aparece a marca d''água e não dá para personalizar o Windows.' 'open' 'ms-settings:activation' 'Abrir ativação') }
    elseif ($act) { & $add (New-FriasCheck 'sys.activation' 'Sistema' 'Ativação do Windows' 'ok' 'ativado' 'Tudo certo.') }
    if ($gpus | Where-Object { $_.Vendor -in 'nvidia', 'amd' }) {
        if ([int]$hags -eq 2) { & $add (New-FriasCheck 'gpu.hags' 'GPU' 'Agendamento de GPU por hardware (HAGS)' 'ok' 'ligado' 'Menos latência em GPUs recentes.') }
        else { & $add (New-FriasCheck 'gpu.hags' 'GPU' 'Agendamento de GPU por hardware (HAGS)' 'warn' 'desligado' 'Em GPUs NVIDIA 10+ e AMD RX 5000+ costuma reduzir a latência.' 'tweak' 'gpu.hags-on' 'Marcar o ajuste') }
    }
    $gm = Get-FriasReg 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled'
    if ($null -ne $gm -and [int]$gm -eq 0) { & $add (New-FriasCheck 'gpu.gamemode' 'GPU' 'Modo de Jogo' 'warn' 'desligado' 'Com ele, o Windows segura atualizações e prioriza o jogo aberto.' 'tweak' 'gaming.gamemode-on' 'Marcar o ajuste') }
    else { & $add (New-FriasCheck 'gpu.gamemode' 'GPU' 'Modo de Jogo' 'ok' 'ligado' 'O Windows prioriza o jogo aberto.') }

    # ---- segurança x desempenho
    try {
        $dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop
        if (@($dg.SecurityServicesRunning) -contains 2) {
            & $add (New-FriasCheck 'sec.hvci' 'Segurança' 'Integridade de Memória (HVCI)' 'info' 'ligada' 'Protege contra drivers maliciosos e custa de 5 a 10% em alguns jogos. A ferramenta não desliga isso sozinha: se quiser, a decisão é sua, em Segurança do Windows.' 'open' 'windowsdefender://coreisolation' 'Abrir configuração')
        } else { & $add (New-FriasCheck 'sec.hvci' 'Segurança' 'Integridade de Memória (HVCI)' 'ok' 'desligada' 'Sem custo de desempenho em jogos.') }
    } catch { }
    try {
        $mp = Get-MpPreference -ErrorAction Stop
        if ($mp.ScanAvgCPULoadFactor -gt 25) { & $add (New-FriasCheck 'sec.defender-cpu' 'Segurança' 'CPU da varredura do Defender' 'info' "até $($mp.ScanAvgCPULoadFactor)%" "A varredura agendada pode usar até $($mp.ScanAvgCPULoadFactor)% da CPU (o padrão é 50%). Dá para limitar a 25% sem perder proteção." 'tweak' 'defender.scan-cpu' 'Marcar o ajuste') }
        else { & $add (New-FriasCheck 'sec.defender-cpu' 'Segurança' 'CPU da varredura do Defender' 'ok' "até $($mp.ScanAvgCPULoadFactor)%" 'Varredura limitada.') }
    } catch { }

    # ---- navegador
    $chrome = (Test-Path "$env:ProgramFiles\Google\Chrome\Application\chrome.exe") -or (Test-Path "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe") -or (Test-Path "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe")
    if ($chrome) {
        $mem = (Get-Process chrome -ErrorAction SilentlyContinue | Measure-Object WorkingSet64 -Sum).Sum
        $pol = Get-FriasReg 'HKLM:\SOFTWARE\Policies\Google\Chrome' 'HighEfficiencyModeEnabled'
        $v = (T '{0:N1} GB agora') -f ($mem / 1GB)
        if ([int]$pol -eq 1) { & $add (New-FriasCheck 'browser.chrome' 'Navegador' 'Economia de memória do Chrome' 'ok' $v 'Ligada por política.') }
        else { & $add (New-FriasCheck 'browser.chrome' 'Navegador' 'Economia de memória do Chrome' $(if ($mem -gt 3GB) { 'warn' } else { 'info' }) $v 'Abas paradas podem devolver RAM. Você também pode ligar em chrome://settings/performance sem usar política.' 'tweak' 'browser.memory-saver' 'Marcar o ajuste') }
    }

    # ---- inicialização / sistema
    $st = @(Get-FriasStartupItems | Where-Object Enabled)
    & $add (New-FriasCheck 'startup.count' 'Sistema' 'Apps na inicialização' $(if ($st.Count -gt 8) { 'warn' } else { 'ok' }) "$($st.Count) ligados" $(if ($st.Count -gt 8) { 'Cada app na inicialização atrasa o boot e fica ocupando RAM.' } else { 'Quantidade razoável.' }) 'nav' 'navStartup' 'Revisar')
    $up = (Get-Date) - $os.LastBootUpTime
    if ($up.TotalDays -ge 7) { & $add (New-FriasCheck 'sys.uptime' 'Sistema' 'Tempo ligado sem reiniciar' 'info' ((T '{0:N0} dias') -f $up.TotalDays) 'Com a Inicialização Rápida, "desligar" não reinicia o kernel. Reiniciar de vez em quando libera memória presa.') }
    $pending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
    if ($pending) { & $add (New-FriasCheck 'sys.reboot' 'Sistema' 'Atualização esperando reinício' 'warn' 'pendente' 'Enquanto não reinicia, o Windows Update fica trabalhando em segundo plano.') }
    $boot = Get-FriasBootInfo
    if ($boot) {
        & $add (New-FriasCheck 'sys.boot' 'Sistema' 'Tempo do último boot' $(if ($boot.BootSec -gt 60) { 'warn' } else { 'ok' }) ((T "{0:N0} s até a área de trabalho + {1:N0} s até assentar") -f $boot.MainPathSec, $boot.PostBootSec) "Medido pelo Windows em $($boot.When.ToString('dd/MM HH:mm')). O segundo número cresce com cada app na inicialização.")
    }
    return $checks
}

# ------------------------------------------------------ medição pós-reinício --

function Get-FriasPostTaskName { 'FriasSetup-MedicaoPosReinicio' }

function Register-FriasPostRebootMeasure {
    param($Before)
    $script = $global:FriasCtx.ScriptPath
    if (Test-FriasDryRun) { Write-FriasLog 'agendaria a medição 3 min depois do próximo login' dry; return }
    if (-not $script -or -not (Test-Path $script)) { Write-FriasLog 'Sem o arquivo do script (veio por irm | iex?): não dá para agendar a medição.' warn; return }
    if (-not $global:FriasCtx.IsAdmin) { Write-FriasLog 'Agendar a medição precisa de admin.' warn; return }
    Initialize-FriasState
    $bin = Join-Path $global:FriasCtx.StateDir 'bin'
    New-Item -ItemType Directory -Path $bin -Force | Out-Null
    $copy = Join-Path $bin 'frias-setup.ps1'
    if ($script -ne $copy) { Copy-Item -LiteralPath $script $copy -Force }
    if (-not $Before) { $Before = Get-FriasSnapshot }
    $Before | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $global:FriasCtx.StateDir 'reports\pre-reinicio.json') -Encoding UTF8

    $user = "$env:USERDOMAIN\$env:USERNAME"
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$copy`" -PostReboot"
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $trigger.Delay = 'PT3M'
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    Register-ScheduledTask -TaskName (Get-FriasPostTaskName) -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'Frias.dev PC Setup: mede o PC 3 min depois do login e compara com antes. Roda uma vez e se apaga.' -Force | Out-Null
    Write-FriasLog 'Medição agendada: 3 minutos depois do próximo login (roda uma vez e se apaga).' ok
}

function Get-FriasPostRebootPending { [bool](Get-ScheduledTask -TaskName (Get-FriasPostTaskName) -ErrorAction SilentlyContinue) }

function Invoke-FriasPostReboot {
    Initialize-FriasState
    $dir = Join-Path $global:FriasCtx.StateDir 'reports'
    $preFile = Join-Path $dir 'pre-reinicio.json'
    try {
        $after = Get-FriasSnapshot
        $before = if (Test-Path $preFile) { Get-Content $preFile -Raw -Encoding UTF8 | ConvertFrom-Json } else { Get-FriasBaseline }
        if ($before) {
            $text = Format-FriasCompare $before $after 'Antes x depois do reinício'
            Set-Content (Join-Path $dir 'pos-reinicio.md') $text -Encoding UTF8
            [ordered]@{ Before = $before; After = $after } | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $dir 'pos-reinicio.json') -Encoding UTF8
            Set-Content (Join-Path $dir ("pos-reinicio-{0:yyyyMMdd-HHmm}.md" -f (Get-Date))) $text -Encoding UTF8
            Write-FriasLog 'Medição pós-reinício salva.' ok
        }
    } finally {
        Unregister-ScheduledTask -TaskName (Get-FriasPostTaskName) -Confirm:$false -ErrorAction SilentlyContinue
    }
}

function Get-FriasPostRebootReport {
    $f = Join-Path $global:FriasCtx.StateDir 'reports\pos-reinicio.md'
    if (Test-Path $f) { Get-Content $f -Raw -Encoding UTF8 } else { $null }
}
#endregion

#region 57-focus.ps1
# ---------------------------------------------------------------------------
# Modo Foco: libera CPU/RAM para jogar ou renderizar, só enquanto estiver
# ligado. Ao desligar, tudo volta como estava (estado em StateDir\focus.json).
# Não entra no journal de desfazer: é temporário por definição.
# ---------------------------------------------------------------------------

function Get-FriasFocusCatalog {
    @(
        [pscustomobject]@{ Id = 'wsl'; Name = 'Desligar WSL e Docker'; Desc = 'Fecha o Docker Desktop e a VM do WSL (devolve a RAM dela). Containers param.'; Default = $true }
        [pscustomobject]@{ Id = 'bgapps'; Name = 'Fechar apps de fundo'; Desc = 'Adobe Creative Cloud, OneDrive, Google Drive, Dropbox. Reabrem ao desligar o foco.'; Default = $true }
        [pscustomobject]@{ Id = 'power'; Name = 'Plano de energia no máximo'; Desc = 'Usa Desempenho Máximo/Alto desempenho durante o foco e volta ao plano atual depois.'; Default = $true }
    )
}

function Get-FriasFocusBgApps {
    # Relaunch = executável que deve ser reaberto ao sair (os outros são filhos dele)
    @(
        @{ Match = 'Creative Cloud|CCXProcess|CCLibrary|CoreSync|AdobeIPCBroker|Adobe Desktop Service|AdobeNotificationClient|AdobeCollabSync'; Relaunch = 'Creative Cloud' }
        @{ Match = '^OneDrive$'; Relaunch = 'OneDrive' }
        @{ Match = '^GoogleDriveFS$'; Relaunch = 'GoogleDriveFS' }
        @{ Match = '^Dropbox$'; Relaunch = 'Dropbox' }
    )
}

function Get-FriasFocusPath { Join-Path $global:FriasCtx.StateDir 'focus.json' }

function Get-FriasFocusState {
    $p = Get-FriasFocusPath
    if (Test-Path $p) { try { return (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { } }
    return $null
}

function Start-FriasFocus {
    param([string[]]$Options = @('wsl', 'bgapps', 'power'))
    Initialize-FriasState
    if (Get-FriasFocusState) { Write-FriasLog 'O Modo Foco já está ligado.' info; return }
    $dry = Test-FriasDryRun
    Write-FriasLog "Ligando o Modo Foco$(if ($dry) { ' [simulação]' })" step
    $state = [ordered]@{ Started = (Get-Date).ToString('s'); Options = $Options; Relaunch = @(); PowerScheme = $null; FreedMB = 0 }
    $before = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory

    if ($Options -contains 'bgapps') {
        foreach ($app in Get-FriasFocusBgApps) {
            $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $app.Match })
            if (-not $procs) { continue }
            $main = $procs | Where-Object { $_.Name -eq $app.Relaunch -and $_.Path } | Select-Object -First 1
            $mb = [math]::Round((($procs | Measure-Object WorkingSet64 -Sum).Sum) / 1MB)
            if ($dry) { Write-FriasLog "fecharia $($procs.Count) processo(s) de $($app.Relaunch) (~$mb MB)" dry; continue }
            if ($main) { $state.Relaunch += $main.Path }
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            Write-FriasLog "fechado: $($app.Relaunch) ($($procs.Count) processos, ~$mb MB)" ok
        }
    }
    if ($Options -contains 'wsl') {
        $dd = Get-Process 'Docker Desktop' -ErrorAction SilentlyContinue | Where-Object Path | Select-Object -First 1
        $vm = Get-Process vmmem* -ErrorAction SilentlyContinue
        if ($dry) {
            if ($dd) { Write-FriasLog 'fecharia o Docker Desktop' dry }
            if ($vm) { Write-FriasLog ("desligaria a VM do WSL (~{0:N1} GB)" -f (($vm | Measure-Object WorkingSet64 -Sum).Sum / 1GB)) dry }
        } else {
            if ($dd) {
                $state.Relaunch += $dd.Path
                $ErrorActionPreference = 'Continue'
                if (Get-Command docker -ErrorAction SilentlyContinue) { $null = & docker desktop stop 2>&1 }
                Get-Process 'Docker Desktop', 'com.docker.backend', 'com.docker.build' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                Write-FriasLog 'Docker Desktop fechado' ok
            }
            if ($vm -or $dd) { $null = Invoke-FriasExternal 'wsl.exe' @('--shutdown'); Write-FriasLog 'VM do WSL desligada' ok }
        }
    }
    if ($Options -contains 'power') {
        $cur = ([regex]::Match((Invoke-FriasExternal 'powercfg.exe' @('/getactivescheme')).Output, '[0-9a-fA-F-]{36}')).Value
        $list = (Invoke-FriasExternal 'powercfg.exe' @('/list')).Output
        $best = [regex]::Match($list, '([0-9a-fA-F-]{36})\s+\((Desempenho M[aá]ximo|Ultimate Performance)\)').Groups[1].Value
        if (-not $best -and $list -match '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c') { $best = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' }
        if ($best -and $best -ne $cur) {
            if ($dry) { Write-FriasLog "trocaria o plano de energia para $best" dry }
            else { $state.PowerScheme = $cur; $null = Invoke-FriasExternal 'powercfg.exe' @('/setactive', $best); Write-FriasLog 'plano de energia no máximo' ok }
        } else { Write-FriasLog 'plano de energia já está no máximo' info }
    }
    if ($dry) { return }
    Start-Sleep -Seconds 2
    $state.FreedMB = [math]::Round(((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory - $before) / 1KB)
    $state | ConvertTo-Json -Depth 4 | Set-Content (Get-FriasFocusPath) -Encoding UTF8
    Write-FriasLog ("Modo Foco ligado: ~{0:N1} GB de RAM liberados." -f ($state.FreedMB / 1024)) ok
}

function Stop-FriasFocus {
    $s = Get-FriasFocusState
    if (-not $s) { Write-FriasLog 'O Modo Foco não está ligado.' info; return }
    $dry = Test-FriasDryRun
    Write-FriasLog "Desligando o Modo Foco$(if ($dry) { ' [simulação]' })" step
    if ($s.PowerScheme) {
        if ($dry) { Write-FriasLog "voltaria o plano de energia para $($s.PowerScheme)" dry }
        else { $null = Invoke-FriasExternal 'powercfg.exe' @('/setactive', $s.PowerScheme); Write-FriasLog 'plano de energia restaurado' ok }
    }
    foreach ($p in @($s.Relaunch | Select-Object -Unique)) {
        if (-not (Test-Path $p)) { continue }
        if ($dry) { Write-FriasLog "reabriria $p" dry; continue }
        $relArgs = if ($p -match 'OneDrive') { '/background' } else { $null }
        try { if ($relArgs) { Start-Process -FilePath $p -ArgumentList $relArgs } else { Start-Process -FilePath $p }; Write-FriasLog "reaberto: $(Split-Path $p -Leaf)" ok }
        catch { Write-FriasLog "não reabriu $p : $($_.Exception.Message)" warn }
    }
    if (-not $dry) { Remove-Item (Get-FriasFocusPath) -Force; Write-FriasLog 'Modo Foco desligado: tudo voltou como estava.' ok }
}
#endregion

#region 58-system.ps1
# ---------------------------------------------------------------------------
# Tela Sistema: recursos do Windows, correções com um clique, política de
# atualizações, DNS e atalhos para os painéis clássicos.
# Tudo respeita o modo simulação. Recursos, atualizações e DNS entram no
# journal (dá para desfazer); correções não têm desfazer (são reparos).
# ---------------------------------------------------------------------------

# ------------------------------------------------------ recursos do Windows --

function Get-FriasFeatureCatalog {
    @(
        [pscustomobject]@{ Id = 'wsl'; Kind = 'feature'; Names = @('Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform'); Pro = $false
            Name = 'WSL (Linux no Windows)'; Desc = 'Roda Ubuntu e outras distros Linux. Necessário para o Docker Desktop.' }
        [pscustomobject]@{ Id = 'hyperv'; Kind = 'feature'; Names = @('Microsoft-Hyper-V-All'); Pro = $true
            Name = 'Hyper-V'; Desc = 'Máquinas virtuais da Microsoft. Só nas edições Pro, Enterprise e Education.' }
        [pscustomobject]@{ Id = 'sandbox'; Kind = 'feature'; Names = @('Containers-DisposableClientVM'); Pro = $true
            Name = 'Área Restrita do Windows (Sandbox)'; Desc = 'Um Windows descartável para testar programas suspeitos. Fechou, apagou tudo.' }
        [pscustomobject]@{ Id = 'netfx3'; Kind = 'feature'; Names = @('NetFx3'); Pro = $false
            Name = '.NET Framework 3.5'; Desc = 'Pedido por jogos e programas mais antigos. Baixa pelo Windows Update.' }
        [pscustomobject]@{ Id = 'legacy-media'; Kind = 'feature'; Names = @('LegacyComponents', 'DirectPlay'); Pro = $false
            Name = 'Componentes legados (DirectPlay)'; Desc = 'Necessário para jogos antigos (anos 2000) rodarem.' }
        [pscustomobject]@{ Id = 'nfs'; Kind = 'feature'; Names = @('ServicesForNFS-ClientOnly', 'ClientForNFS-Infrastructure'); Pro = $true
            Name = 'Cliente NFS'; Desc = 'Acessa pastas compartilhadas de servidores Linux e NAS por NFS.' }
        [pscustomobject]@{ Id = 'openssh-server'; Kind = 'capability'; Names = @('OpenSSH.Server~~~~0.0.1.0'); Pro = $false
            Name = 'Servidor OpenSSH'; Desc = 'Permite acessar este PC por SSH de outra máquina. Libera a porta 22 no firewall.' }
        [pscustomobject]@{ Id = 'telnet'; Kind = 'feature'; Names = @('TelnetClient'); Pro = $false
            Name = 'Cliente Telnet'; Desc = 'Ferramenta antiga para testar portas e equipamentos de rede.' }
    ) | ForEach-Object { $_.Name = T $_.Name; $_.Desc = T $_.Desc; $_ }
}

function Get-FriasFeatureState($F) {
    try {
        if ($F.Kind -eq 'capability') {
            $s = "$((Get-WindowsCapability -Online -Name $F.Names[0] -ErrorAction Stop).State)"
            return $(if ($s -eq 'Installed') { 'on' } else { 'off' })
        }
        $states = foreach ($n in $F.Names) { "$((Get-WindowsOptionalFeature -Online -FeatureName $n -ErrorAction Stop).State)" }
        if (@($states | Where-Object { $_ -eq '' }).Count) { return 'missing' }
        if (@($states | Where-Object { $_ -like 'Enable*' }).Count -eq $states.Count) { return $(if ($states -contains 'EnablePending') { 'pending' } else { 'on' }) }
        return 'off'
    } catch { return $(if ($global:FriasCtx.IsAdmin) { 'missing' } else { 'unknown' }) }
}

function Get-FriasFeatureStates {
    foreach ($f in Get-FriasFeatureCatalog) { [pscustomobject]@{ Id = $f.Id; State = (Get-FriasFeatureState $f) } }
}

function Set-FriasWindowsFeature {
    param([string]$Id, [bool]$Enable)
    $f = Get-FriasFeatureCatalog | Where-Object Id -eq $Id
    if (-not $f) { throw "recurso desconhecido: $Id" }
    Write-FriasLog ((T '{0}: {1}') -f $f.Name, $(if ($Enable) { T 'ativando' } else { T 'desativando' })) step
    if (-not $global:FriasCtx.IsAdmin -and -not (Test-FriasDryRun)) { Write-FriasLog (T 'precisa rodar como admin') warn; return }
    $names = ($f.Names | ForEach-Object { "'$_'" }) -join ','
    if ($f.Kind -eq 'capability') {
        $on = "Add-WindowsCapability -Online -Name $names | Out-Null; Set-Service sshd -StartupType Automatic -ErrorAction SilentlyContinue; Start-Service sshd -ErrorAction SilentlyContinue"
        $off = "Stop-Service sshd -ErrorAction SilentlyContinue; Remove-WindowsCapability -Online -Name $names | Out-Null"
    } else {
        $on = "foreach (`$n in @($names)) { Enable-WindowsOptionalFeature -Online -FeatureName `$n -All -NoRestart | Out-Null }"
        $off = "foreach (`$n in @($names)) { Disable-WindowsOptionalFeature -Online -FeatureName `$n -NoRestart | Out-Null }"
    }
    Start-FriasJournal -Id "feature.$Id" -Title ((T 'Recurso do Windows: {0}') -f $f.Name)
    try {
        $global:FriasTmpCmd = $(if ($Enable) { $on } else { $off })
        Invoke-FriasAction ((T '{0} {1}') -f $f.Name, $(if ($Enable) { T 'ativado' } else { T 'desativado' })) { & ([scriptblock]::Create($global:FriasTmpCmd)) } -UndoCommand $(if ($Enable) { $off } else { $on })
        if (-not (Test-FriasDryRun)) { Write-FriasLog (T 'Reinicie o PC para terminar.') info }
    } catch { Write-FriasLog "$($f.Name): $($_.Exception.Message)" error }
    finally { Stop-FriasJournal }
}

# ---------------------------------------------------------------- correções --

function Get-FriasFixCatalog {
    @(
        [pscustomobject]@{ Id = 'wu-reset'; Minutes = 2; Restart = $false
            Name = 'Consertar o Windows Update'; Desc = 'Para os serviços, troca a pasta de downloads e o catálogo de assinaturas por pastas novas e liga tudo de novo. Resolve atualização travada ou com erro.' }
        [pscustomobject]@{ Id = 'net-reset'; Minutes = 1; Restart = $true
            Name = 'Resetar a rede'; Desc = 'Reseta Winsock e TCP/IP e limpa o cache de DNS. Para internet que caiu "do nada" ou sites que não abrem. Precisa reiniciar.' }
        [pscustomobject]@{ Id = 'sfc-dism'; Minutes = 20; Restart = $false
            Name = 'Reparar arquivos do sistema (DISM + SFC)'; Desc = 'Baixa cópias boas dos arquivos do Windows e troca os corrompidos. Para erros estranhos, travamentos e telas azuis. Demora.' }
        [pscustomobject]@{ Id = 'winget-repair'; Minutes = 2; Restart = $false
            Name = 'Reinstalar o winget'; Desc = 'Registra de novo o Instalador de Aplicativos e reseta as fontes do winget. Para quando a instalação de apps não funciona.' }
        [pscustomobject]@{ Id = 'time-sync'; Minutes = 1; Restart = $false
            Name = 'Acertar o relógio pela internet'; Desc = 'Configura servidores de hora confiáveis e sincroniza agora. Relógio errado quebra sites (erro de certificado) e jogos online.' }
        [pscustomobject]@{ Id = 'dns-flush'; Minutes = 1; Restart = $false
            Name = 'Limpar o cache de DNS'; Desc = 'Esquece endereços de sites guardados. Ajuda quando um site mudou de servidor e não abre.' }
        [pscustomobject]@{ Id = 'icon-cache'; Minutes = 1; Restart = $false
            Name = 'Recriar o cache de ícones'; Desc = 'Para ícones brancos, trocados ou que não aparecem.' }
        [pscustomobject]@{ Id = 'store-reset'; Minutes = 1; Restart = $false
            Name = 'Resetar a Microsoft Store'; Desc = 'Limpa o cache da Store. Para download travado ou Store que não abre.' }
    ) | ForEach-Object { $_.Name = T $_.Name; $_.Desc = T $_.Desc; $_ }
}

function Invoke-FriasFix {
    param([string]$Id)
    $f = Get-FriasFixCatalog | Where-Object Id -eq $Id
    if (-not $f) { throw "correção desconhecida: $Id" }
    Write-FriasLog $f.Name step
    $dry = Test-FriasDryRun
    $needAdmin = $Id -ne 'icon-cache'
    if ($needAdmin -and -not $global:FriasCtx.IsAdmin -and -not $dry) { Write-FriasLog (T 'precisa rodar como admin') warn; return }
    $x = { param($exe, [string[]]$a) if ($dry) { Write-FriasLog "$exe $($a -join ' ')" dry; return $null }; $r = Invoke-FriasExternal $exe $a; Write-FriasLog ((T '{0} terminou (código {1})') -f $exe, $r.ExitCode) $(if ($r.ExitCode -eq 0) { 'ok' } else { 'warn' }); $r }
    switch ($Id) {
        'wu-reset' {
            $svcs = 'wuauserv', 'bits', 'cryptsvc', 'msiserver', 'UsoSvc'
            if ($dry) { Write-FriasLog ((T 'pararia {0}, renomearia SoftwareDistribution e catroot2 e ligaria tudo de novo') -f ($svcs -join ', ')) dry; return }
            foreach ($s in $svcs) { Stop-Service $s -Force -ErrorAction SilentlyContinue }
            $stamp = Get-Date -Format 'yyyyMMddHHmmss'
            foreach ($p in "$env:SystemRoot\SoftwareDistribution", "$env:SystemRoot\System32\catroot2") {
                if (Test-Path $p) {
                    try { Rename-Item $p "$(Split-Path $p -Leaf).old-$stamp" -ErrorAction Stop; Write-FriasLog ((T 'renomeado: {0}') -f $p) ok }
                    catch { Write-FriasLog ((T 'não deu para renomear {0}: {1}') -f $p, $_.Exception.Message) warn }
                }
            }
            foreach ($s in $svcs) { Start-Service $s -ErrorAction SilentlyContinue }
            Write-FriasLog (T 'Windows Update resetado. Rode "Verificar atualizações" de novo.') ok
        }
        'net-reset' {
            $null = & $x 'netsh.exe' @('winsock', 'reset')
            $null = & $x 'netsh.exe' @('int', 'ip', 'reset')
            $null = & $x 'ipconfig.exe' @('/flushdns')
            if (-not $dry) { Write-FriasLog (T 'Reinicie o PC para terminar.') info }
        }
        'sfc-dism' {
            Set-FriasProgress 1 2 (T 'DISM: baixando e reparando a imagem do Windows (pode demorar)...')
            $null = & $x 'dism.exe' @('/Online', '/Cleanup-Image', '/RestoreHealth')
            Set-FriasProgress 2 2 (T 'SFC: verificando os arquivos do sistema...')
            $null = & $x 'sfc.exe' @('/scannow')
            if (-not $dry) { Write-FriasLog ((T 'Detalhes do SFC em {0}') -f "$env:SystemRoot\Logs\CBS\CBS.log") info }
        }
        'winget-repair' {
            if ($dry) { Write-FriasLog (T 'registraria o Instalador de Aplicativos e resetaria as fontes do winget') dry; return }
            try { Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop; Write-FriasLog (T 'Instalador de Aplicativos registrado') ok }
            catch { Write-FriasLog ((T 'não deu para registrar: {0}') -f $_.Exception.Message) warn }
            if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
                $tmp = Join-Path $env:TEMP 'frias-winget.msixbundle'
                try {
                    (New-Object Net.WebClient).DownloadFile('https://aka.ms/getwinget', $tmp)
                    Add-AppxPackage -Path $tmp -ErrorAction Stop
                    Write-FriasLog (T 'winget instalado de aka.ms/getwinget') ok
                } catch { Write-FriasLog ((T 'falhou: {0}') -f $_.Exception.Message) error }
                finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
            }
            if (Get-Command winget.exe -ErrorAction SilentlyContinue) { $null = & $x 'winget.exe' @('source', 'reset', '--force', '--disable-interactivity') }
        }
        'time-sync' {
            if ($dry) { Write-FriasLog 'w32tm /config /manualpeerlist:"time.windows.com,0x9 pool.ntp.org,0x9" /syncfromflags:manual /update; w32tm /resync /force' dry; return }
            Set-Service w32time -StartupType Automatic -ErrorAction SilentlyContinue
            Start-Service w32time -ErrorAction SilentlyContinue
            $null = & $x 'w32tm.exe' @('/config', '/manualpeerlist:time.windows.com,0x9 pool.ntp.org,0x9', '/syncfromflags:manual', '/update')
            $null = & $x 'w32tm.exe' @('/resync', '/force')
        }
        'dns-flush' { $null = & $x 'ipconfig.exe' @('/flushdns') }
        'icon-cache' { $null = & $x 'ie4uinit.exe' @('-show') }
        'store-reset' {
            if ($dry) { Write-FriasLog 'wsreset.exe' dry; return }
            Start-Process wsreset.exe
            Write-FriasLog (T 'A Store vai abrir sozinha quando terminar.') ok
        }
    }
}

# ---------------------------------------------------- política de updates --

function Get-FriasUpdatePolicy {
    $x = Get-FriasReg 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'PauseUpdatesExpiryTime'
    $d = [datetime]::MinValue
    if ($x -and [datetime]::TryParse("$x", [ref]$d) -and $d -gt (Get-Date)) { return [pscustomobject]@{ Mode = 'pause'; Until = $d } }
    if ((Get-FriasReg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferFeatureUpdates') -eq 1) { return [pscustomobject]@{ Mode = 'security'; Until = $null } }
    return [pscustomobject]@{ Mode = 'default'; Until = $null }
}

function Set-FriasUpdatePolicy {
    param([ValidateSet('default', 'security', 'pause')][string]$Mode)
    Write-FriasLog ((T 'Política de atualizações: {0}') -f @{ default = (T 'padrão do Windows'); security = (T 'só segurança'); pause = (T 'pausar 5 semanas') }[$Mode]) step
    $tw = @{}; foreach ($t in Get-FriasTweaks) { $tw[$t.Id] = $t }
    switch ($Mode) {
        'default' {
            foreach ($id in 'update.pause', 'update.defer-features') {
                if (Test-Path (Get-FriasJournalPath $id)) { Undo-FriasJournal -Id $id }
            }
            if ((Get-FriasUpdatePolicy).Mode -ne 'default' -and -not (Test-FriasDryRun)) {
                Write-FriasLog (T 'Ainda tem uma política que não foi aplicada por esta ferramenta. Remova em Configurações > Windows Update.') warn
            }
        }
        'security' { Invoke-FriasTweak $tw['update.defer-features'] }
        'pause' { Invoke-FriasTweak $tw['update.pause'] }
    }
}

# ---------------------------------------------------------------------- DNS --

function Get-FriasDnsProviders {
    [ordered]@{
        'auto'        = @{ Name = 'Automático (operadora)'; Servers = @(); Desc = 'Usa o DNS que o roteador entrega. Padrão do Windows.' }
        'cloudflare'  = @{ Name = 'Cloudflare'; Servers = @('1.1.1.1', '1.0.0.1'); Desc = 'O mais rápido na maioria dos lugares, com foco em privacidade.' }
        'google'      = @{ Name = 'Google'; Servers = @('8.8.8.8', '8.8.4.4'); Desc = 'Estável e rápido no mundo todo.' }
        'quad9'       = @{ Name = 'Quad9'; Servers = @('9.9.9.9', '149.112.112.112'); Desc = 'Bloqueia sites de golpe e malware conhecidos.' }
        'adguard'     = @{ Name = 'AdGuard'; Servers = @('94.140.14.14', '94.140.15.15'); Desc = 'Bloqueia anúncios e rastreadores em todo o PC.' }
        'cf-family'   = @{ Name = 'Cloudflare Família'; Servers = @('1.1.1.3', '1.0.0.3'); Desc = 'Bloqueia malware e conteúdo adulto. Bom para o PC das crianças.' }
    }
}

function Get-FriasDnsAdapters {
    Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up'
}

function Get-FriasDnsState {
    $ad = @(Get-FriasDnsAdapters) | Select-Object -First 1
    if (-not $ad) { return [pscustomobject]@{ Provider = 'auto'; Servers = @(); Adapter = $null } }
    $static = "$(Get-FriasReg "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($ad.InterfaceGuid)" 'NameServer')".Trim()
    $servers = @((Get-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses)
    $prov = 'custom'
    if (-not $static) { $prov = 'auto' }
    else {
        $p = Get-FriasDnsProviders
        foreach ($k in $p.Keys) { if ($p[$k].Servers.Count -and $p[$k].Servers[0] -eq $servers[0]) { $prov = $k } }
    }
    [pscustomobject]@{ Provider = $prov; Servers = $servers; Adapter = $ad.Name }
}

function Set-FriasDns {
    param([string]$Provider)
    $p = (Get-FriasDnsProviders)[$Provider]
    if (-not $p) { throw "DNS desconhecido: $Provider" }
    Write-FriasLog ((T 'DNS: {0}') -f (T $p.Name)) step
    if (-not $global:FriasCtx.IsAdmin -and -not (Test-FriasDryRun)) { Write-FriasLog (T 'precisa rodar como admin') warn; return }
    $ads = @(Get-FriasDnsAdapters)
    if (-not $ads) { Write-FriasLog (T 'Nenhum adaptador de rede conectado.') warn; return }
    Start-FriasJournal -Id 'dns' -Title (T 'DNS dos adaptadores de rede')
    try {
        foreach ($ad in $ads) {
            $static = "$(Get-FriasReg "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($ad.InterfaceGuid)" 'NameServer')".Trim()
            $undo = if ($static) { "Set-DnsClientServerAddress -InterfaceIndex $($ad.ifIndex) -ServerAddresses @('" + (($static -split '[ ,]+' | Where-Object { $_ }) -join "','") + "')" }
            else { "Set-DnsClientServerAddress -InterfaceIndex $($ad.ifIndex) -ResetServerAddresses" }
            $global:FriasTmpDns = @{ Index = $ad.ifIndex; Servers = $p.Servers }
            Invoke-FriasAction ((T 'DNS de {0} -> {1}') -f $ad.Name, $(if ($p.Servers) { $p.Servers -join ', ' } else { T 'automático' })) {
                $d = $global:FriasTmpDns
                if ($d.Servers) { Set-DnsClientServerAddress -InterfaceIndex $d.Index -ServerAddresses $d.Servers }
                else { Set-DnsClientServerAddress -InterfaceIndex $d.Index -ResetServerAddresses }
            } -UndoCommand $undo
        }
        if (-not (Test-FriasDryRun)) { Clear-DnsClientCache -ErrorAction SilentlyContinue }
    } catch { Write-FriasLog "DNS: $($_.Exception.Message)" error }
    finally { Stop-FriasJournal }
}

# ------------------------------------------------------------------ painéis --

function Get-FriasPanels {
    @(
        @{ Name = 'Painel de Controle'; Glyph = 0xE713; Cmd = 'control.exe' }
        @{ Name = 'Programas e Recursos'; Glyph = 0xE71D; Cmd = 'appwiz.cpl' }
        @{ Name = 'Conexões de Rede'; Glyph = 0xE839; Cmd = 'ncpa.cpl' }
        @{ Name = 'Som'; Glyph = 0xE767; Cmd = 'mmsys.cpl' }
        @{ Name = 'Opções de Energia'; Glyph = 0xE945; Cmd = 'powercfg.cpl' }
        @{ Name = 'Propriedades do Sistema'; Glyph = 0xE7F8; Cmd = 'sysdm.cpl' }
        @{ Name = 'Gerenciador de Dispositivos'; Glyph = 0xE772; Cmd = 'devmgmt.msc' }
        @{ Name = 'Gerenciamento de Disco'; Glyph = 0xEDA2; Cmd = 'diskmgmt.msc' }
        @{ Name = 'Serviços'; Glyph = 0xE912; Cmd = 'services.msc' }
        @{ Name = 'Gerenciamento do Computador'; Glyph = 0xE977; Cmd = 'compmgmt.msc' }
        @{ Name = 'Visualizador de Eventos'; Glyph = 0xE81C; Cmd = 'eventvwr.msc' }
        @{ Name = 'Firewall'; Glyph = 0xE83D; Cmd = 'firewall.cpl' }
        @{ Name = 'Mouse'; Glyph = 0xE962; Cmd = 'main.cpl' }
        @{ Name = 'Impressoras'; Glyph = 0xE749; Cmd = 'control.exe printers' }
        @{ Name = 'Data e Hora'; Glyph = 0xE787; Cmd = 'timedate.cpl' }
        @{ Name = 'Região'; Glyph = 0xE774; Cmd = 'intl.cpl' }
        @{ Name = 'Segurança e Manutenção'; Glyph = 0xE8D7; Cmd = 'wscui.cpl' }
        @{ Name = 'Restauração do Sistema'; Glyph = 0xE777; Cmd = 'rstrui.exe' }
        @{ Name = 'Configuração do Sistema'; Glyph = 0xE90F; Cmd = 'msconfig.exe' }
        @{ Name = 'Editor do Registro'; Glyph = 0xE943; Cmd = 'regedit.exe' }
    ) | ForEach-Object { $_.Name = T $_.Name; $_ }
}

# ------------------------------------------------------ primeiros passos --
# Para PC recém-formatado: Windows Update (com drivers), nome do PC, teclado
# ABNT2, fuso/relógio automáticos e tema. Tudo que mexe em configuração vai
# para o journal (dá para desfazer); Windows Update não tem desfazer.

function Invoke-FriasWindowsUpdate {
    param([switch]$Drivers)
    if (Test-FriasDryRun) { Write-FriasLog $(if ($Drivers) { 'procuraria e instalaria as atualizações do Windows e os drivers' } else { 'procuraria e instalaria as atualizações do Windows' }) dry; return }
    if (-not $global:FriasCtx.IsAdmin) { Write-FriasLog 'Windows Update precisa de admin.' warn; return }
    Write-FriasLog 'Procurando atualizações do Windows (pode levar alguns minutos)...' step
    try {
        $session = New-Object -ComObject Microsoft.Update.Session
        $session.ClientApplicationID = 'Frias.dev PC Setup'
        $crit = 'IsInstalled=0 and IsHidden=0'
        if (-not $Drivers) { $crit += " and Type='Software'" }
        $found = $session.CreateUpdateSearcher().Search($crit).Updates
        $list = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($u in $found) {
            if ($u.InstallationBehavior.CanRequestUserInput) { continue }
            if (-not $u.EulaAccepted) { $u.AcceptEula() }
            [void]$list.Add($u)
            Write-FriasLog "  $($u.Title)" info
        }
        if ($list.Count -eq 0) { Write-FriasLog 'O Windows já está em dia.' ok; return }
        if (Test-FriasCancel) { return }
        Write-FriasLog ((T 'Baixando {0} atualização(ões)...') -f $list.Count) info
        $dl = $session.CreateUpdateDownloader(); $dl.Updates = $list; [void]$dl.Download()
        if (Test-FriasCancel) { return }
        Write-FriasLog 'Instalando as atualizações...' info
        $inst = $session.CreateUpdateInstaller(); $inst.Updates = $list
        $r = $inst.Install()
        $ok = 0; for ($i = 0; $i -lt $list.Count; $i++) { if ($r.GetUpdateResult($i).ResultCode -eq 2) { $ok++ } }
        Write-FriasLog ((T '{0} de {1} atualizações instaladas.') -f $ok, $list.Count) $(if ($ok -eq $list.Count) { 'ok' } else { 'warn' })
        if ($r.RebootRequired) { Set-FriasNeedsRestart (T 'atualizações do Windows'); Write-FriasLog 'O Windows pede reinício para terminar as atualizações.' warn }
    } catch { Write-FriasLog "Windows Update falhou: $($_.Exception.Message)" error }
}

function Test-FriasPcName([string]$Name) {
    $Name -match '^[A-Za-z0-9-]{1,15}$' -and $Name -notmatch '^\d+$' -and $Name -notmatch '^-|-$'
}

function Set-FriasBasics {
    param($Settings)
    if (-not $Settings) { return }
    $do = $Settings.pcName -or $Settings.abnt2 -or $Settings.clock -or $Settings.theme
    if (-not $do) { return }
    Write-FriasLog 'Configuração básica do Windows' step
    Start-FriasJournal -Id 'basics' -Title 'Configuração básica do Windows'
    try {
        # nome do PC
        $name = "$($Settings.pcName)".Trim()
        if ($name -and $name -ne $env:COMPUTERNAME) {
            if (-not (Test-FriasPcName $name)) { Write-FriasLog ((T 'Nome de PC inválido: {0} (até 15 letras, números ou hífen)') -f $name) warn }
            elseif (-not $global:FriasCtx.IsAdmin -and -not (Test-FriasDryRun)) { Write-FriasLog 'Renomear o PC precisa de admin.' warn }
            else {
                $old = $env:COMPUTERNAME
                Invoke-FriasAction ((T 'Renomear o PC para {0}') -f $name) { Rename-Computer -NewName $name -Force -ErrorAction Stop } -UndoCommand "Rename-Computer -NewName '$old' -Force"
                if (-not (Test-FriasDryRun)) { Set-FriasNeedsRestart (T 'nome novo do PC') }
            }
        }
        # teclado ABNT2 na frente da lista do idioma principal
        if ($Settings.abnt2) {
            $list = Get-WinUserLanguageList
            $first = $list[0]
            $lcid = '{0:x4}' -f ([Globalization.CultureInfo]::GetCultureInfo($first.LanguageTag).LCID)
            $tip = "${lcid}:00010416"
            if ($first.InputMethodTips -contains $tip -and $first.InputMethodTips[0] -eq $tip) { Write-FriasLog 'Teclado ABNT2 já é o padrão.' info }
            else {
                Invoke-FriasAction (T 'Teclado ABNT2 como padrão') {
                    $l = Get-WinUserLanguageList
                    [void]$l[0].InputMethodTips.Remove($tip); $l[0].InputMethodTips.Insert(0, $tip)
                    Set-WinUserLanguageList $l -Force
                } -UndoCommand "`$l = Get-WinUserLanguageList; [void]`$l[0].InputMethodTips.Remove('$tip'); Set-WinUserLanguageList `$l -Force"
            }
        }
        # fuso automático + relógio sincronizado
        if ($Settings.clock) {
            Set-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Services\tzautoupdate' 'Start' 3
            Invoke-FriasFix -Id 'time-sync'
        }
        # tema
        if ($Settings.theme -in 'dark', 'light') {
            $v = if ($Settings.theme -eq 'light') { 1 } else { 0 }
            Set-FriasReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme' $v
            Set-FriasReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'SystemUsesLightTheme' $v
        }
    } catch { Write-FriasLog "Configuração básica: $($_.Exception.Message)" error }
    finally { Stop-FriasJournal }
}
#endregion

#region 60-report-profile.ps1
# ---------------------------------------------------------------------------
# Relatório antes/depois, perfis (JSON) e execução do plano.
# ---------------------------------------------------------------------------

function Get-FriasSnapshot {
    $os = Get-CimInstance Win32_OperatingSystem
    $memPerf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
    $totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
    $freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
    $procs = @(Get-Process -ErrorAction SilentlyContinue)
    $vmmem = ($procs | Where-Object { $_.Name -like 'vmmem*' } | Measure-Object WorkingSet64 -Sum).Sum
    $startup = @(Get-FriasStartupItems)
    $boot = Get-FriasBootInfo
    [ordered]@{
        Taken          = (Get-Date).ToString('s')
        LastBoot       = $os.LastBootUpTime.ToString('s')
        CpuLoadPct     = (Get-FriasCpuLoad)
        BootSec        = $(if ($boot) { $boot.MainPathSec } else { $null })
        PostBootSec    = $(if ($boot) { $boot.PostBootSec } else { $null })
        Computer       = $env:COMPUTERNAME
        OS             = "$($os.Caption) $($os.Version)"
        RamTotalGB     = $totalGB
        RamUsedGB      = [math]::Round($totalGB - $freeGB, 2)
        CommitGB       = $(if ($memPerf) { [math]::Round($memPerf.CommittedBytes / 1GB, 2) } else { $null })
        WslVmGB        = [math]::Round(($vmmem / 1GB), 2)
        Processes      = $procs.Count
        ServicesRunning = @(Get-Service -ErrorAction SilentlyContinue | Where-Object Status -eq 'Running').Count
        StartupEnabled = @($startup | Where-Object Enabled).Count
        StartupTotal   = $startup.Count
        AppxCount      = @(Get-FriasInstalledAppx).Count
        Disks          = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
                [ordered]@{ Drive = $_.DeviceID; Label = $_.VolumeName; SizeGB = [math]::Round($_.Size / 1GB, 1); FreeGB = [math]::Round($_.FreeSpace / 1GB, 2) }
            })
        TopProcesses   = @($procs | Group-Object Name | ForEach-Object {
                [ordered]@{ Name = $_.Name; MB = [math]::Round((($_.Group | Measure-Object WorkingSet64 -Sum).Sum) / 1MB) }
            } | Sort-Object { $_.MB } -Descending | Select-Object -First 8)
    }
}

function Get-FriasBaselinePath { Join-Path $global:FriasCtx.StateDir 'reports\baseline.json' }

function Save-FriasBaseline($Snap) {
    $p = Get-FriasBaselinePath
    $Snap | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $p -Encoding UTF8
}

function Get-FriasBaseline {
    $p = Get-FriasBaselinePath
    if (Test-Path $p) { try { return (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { } }
    return $null
}

function Format-FriasCompare {
    param($Before, $After, [string]$Title = 'Antes x depois', [switch]$NoCpu)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("## $(Convert-FriasText $Title)")
    $lines.Add(((T "Antes: {0}   Depois: {1}") -f $Before.Taken, $After.Taken))
    $lines.Add('')
    $lines.Add(('{0,-28}{1,12}{2,12}{3,12}' -f (T 'Métrica'), (T 'Antes'), (T 'Depois'), (T 'Diferença')))
    $row = {
        param($label, $b, $a, $unit = '', [switch]$LowerIsBetter)
        if ($null -eq $b -or $null -eq $a) { return }
        $label = Convert-FriasText $label
        $d = [double]$a - [double]$b
        $sign = if ($d -gt 0) { '+' } else { '' }
        $mark = ''
        if ($d -ne 0) { $good = if ($LowerIsBetter) { $d -lt 0 } else { $d -gt 0 }; $mark = if ($good) { '  ok' } else { '' } }
        $lines.Add(('{0,-28}{1,12}{2,12}{3,12}{4}' -f $label, "$b$unit", "$a$unit", "$sign$([math]::Round($d,2))$unit", $mark))
    }
    # tempo de boot só compara se houve um boot novo entre as duas medições
    if ($Before.LastBoot -and $After.LastBoot -and $Before.LastBoot -ne $After.LastBoot) {
        & $row 'Boot até a área de trabalho' $Before.BootSec $After.BootSec ' s' -LowerIsBetter
        & $row 'Boot até assentar' $Before.PostBootSec $After.PostBootSec ' s' -LowerIsBetter
    }
    if (-not $NoCpu) { & $row 'CPU em uso (média 3 s)' $Before.CpuLoadPct $After.CpuLoadPct '%' -LowerIsBetter }
    & $row 'RAM em uso' $Before.RamUsedGB $After.RamUsedGB ' GB' -LowerIsBetter
    & $row 'Memória comprometida' $Before.CommitGB $After.CommitGB ' GB' -LowerIsBetter
    & $row 'VM do WSL/Docker (vmmem)' $Before.WslVmGB $After.WslVmGB ' GB' -LowerIsBetter
    & $row 'Processos' $Before.Processes $After.Processes '' -LowerIsBetter
    & $row 'Serviços rodando' $Before.ServicesRunning $After.ServicesRunning '' -LowerIsBetter
    & $row 'Apps na inicialização' $Before.StartupEnabled $After.StartupEnabled '' -LowerIsBetter
    & $row 'Apps da Store (desta conta)' $Before.AppxCount $After.AppxCount '' -LowerIsBetter
    foreach ($d in $After.Disks) {
        $b = $Before.Disks | Where-Object { $_.Drive -eq $d.Drive } | Select-Object -First 1
        if ($b) { & $row ("Livre em {0} {1}" -f $d.Drive, $d.Label) $b.FreeGB $d.FreeGB ' GB' }
    }
    $lines.Add('')
    $lines.Add((T 'Top processos agora (MB): ') + (($After.TopProcesses | ForEach-Object { "$($_.Name) $($_.MB)" }) -join ', '))
    return ($lines -join "`r`n")
}

function Save-FriasReport([string]$Text, $Before, $After) {
    $base = Join-Path $global:FriasCtx.StateDir ("reports\relatorio-{0:yyyyMMdd-HHmmss}" -f (Get-Date))
    Set-Content -LiteralPath "$base.md" -Value $Text -Encoding UTF8
    [ordered]@{ Before = $Before; After = $After } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath "$base.json" -Encoding UTF8
    return "$base.md"
}

# Última comparação salva (execução ou medição pós-reinício), para o gráfico.
function Get-FriasLastCompare {
    $dir = Join-Path $global:FriasCtx.StateDir 'reports'
    if (-not (Test-Path $dir)) { return $null }
    $f = Get-ChildItem $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'relatorio-*.json' -or $_.Name -eq 'pos-reinicio.json' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $f) { return $null }
    try {
        $j = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        $title = if ($f.Name -eq 'pos-reinicio.json') { 'Antes x depois do reinício' } else { 'Antes x depois da última execução' }
        return @{ Before = $j.Before; After = $j.After; Title = $title }
    } catch { return $null }
}

# ---------------------------------------------------------------- perfis --

function New-FriasEmptyProfile {
    [ordered]@{
        schema = 1; name = 'Personalizado'; created = (Get-Date).ToString('s'); tool = "Frias.dev PC Setup $($global:FriasCtx.Version)"
        apps = @(); packageManager = 'auto'; tweaks = @()
        bloat = [ordered]@{ remove = @(); neverRemove = @(Get-FriasNeverRemoveDefault); deprovision = $false }
        startup = [ordered]@{ disable = @() }
        dev = [ordered]@{ stacks = @(); wslconfig = $null; defenderExclusions = @(); cleanup = @(); compactVhdx = $false }
        system = [ordered]@{ windowsUpdate = $false; drivers = $true; pcName = ''; abnt2 = $false; clock = $false; theme = '' }
    }
}

# Essencial = o básico seguro para qualquer PC. Os outros perfis partem dele.
function Get-FriasEssentialTweaks {
    @('ui.performance', 'gaming.gamedvr-off', 'privacy.suggestions-off', 'search.bing-off', 'privacy.adid-off',
        'taskbar.clean', 'storage.sense-on', 'gaming.gamemode-on', 'services.telemetry-off', 'privacy.telemetry-policy',
        'edge.background-off', 'widgets.off', 'defender.scan-cpu', 'apps.adobe-manual', 'memory.pagefile-auto',
        'privacy.activity-history-off', 'privacy.consumer-features-off', 'net.delivery-optimization-p2p-off',
        'devices.no-oem-apps', 'explorer.no-folder-discovery', 'privacy.scoobe-off')
}

function Get-FriasPresetApps([string]$Key) {
    $base = @('Google.Chrome', '7zip.7zip', 'VideoLAN.VLC')
    $extra = switch ($Key) {
        'essencial' { @('Microsoft.PowerToys') }
        'dev' {
            # só o que serve para qualquer linguagem; o resto vem das linguagens escolhidas em Pra dev
            @('Git.Git', 'GitHub.cli', 'Microsoft.VisualStudioCode', 'Microsoft.WindowsTerminal', 'Microsoft.PowerShell',
                'BurntSushi.ripgrep.MSVC', 'Microsoft.PowerToys', 'voidtools.Everything')
        }
        'gamer' {
            $g = @('Valve.Steam', 'EpicGames.EpicGamesLauncher', 'Discord.Discord', 'Guru3D.Afterburner', 'OBSProject.OBSStudio') + @(Get-FriasRuntimeIds)
            $drv = Get-FriasGpuDriverTarget (Get-FriasMainGpu)
            if ($drv -and $drv.AppId) { $g += $drv.AppId }
            $g
        }
        'criador' { @('OBSProject.OBSStudio', 'Audacity.Audacity', 'HandBrake.HandBrake', 'ShareX.ShareX', 'Figma.Figma', 'Gyan.FFmpeg', 'GIMP.GIMP.3', 'Discord.Discord') }
        default { @() }
    }
    # só o que existe no catálogo (IDs podem mudar entre versões)
    $known = @{}; foreach ($a in Get-FriasAppCatalog) { $known[$a.Id.ToLower()] = $a.Id }
    @($base + $extra | ForEach-Object { $known[$_.ToLower()] } | Where-Object { $_ } | Select-Object -Unique)
}

function Get-FriasPreset([string]$Name) {
    $p = New-FriasEmptyProfile
    $key = $Name.ToLower()
    $p.name = $Name
    $p.apps = Get-FriasPresetApps $key
    $all = @(Get-FriasTweaks | ForEach-Object Id)
    $p.tweaks = @(@(Get-FriasEssentialTweaks) + @(Get-FriasTweaks | Where-Object { $_.Profiles -contains $key } | ForEach-Object Id) |
        Where-Object { $all -contains $_ } | Select-Object -Unique)
    $p.bloat.remove = @(Get-FriasBloatCatalog | Where-Object Recommended | ForEach-Object Pattern)
    $p.system.windowsUpdate = $true; $p.system.clock = $true
    if ($key -eq 'gamer') { $p.bloat.remove = @($p.bloat.remove | Where-Object { $_ -notlike '*Xbox*' -and $_ -ne 'Microsoft.GamingApp' }) }
    $p.dev.cleanup = @(@('temp') + @(Get-FriasCleanupCatalog | Where-Object { $_.Profiles -contains $key } | ForEach-Object Id) | Select-Object -Unique)
    if ($key -eq 'dev') {
        # limite de RAM do WSL só vem ligado se o WSL já é usado nesse PC
        $p.dev.wslconfig = Get-FriasWslConfigDefault
        $p.dev.wslconfig.enabled = [bool](Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -ErrorAction SilentlyContinue)
        $p.dev.defenderExclusions = @(Get-FriasDefenderSuggestions)
    }
    return $p
}

function Get-FriasPresetNames { @('essencial', 'dev', 'gamer', 'criador') }

function ConvertTo-FriasPortablePath([string]$Path) {
    foreach ($v in 'LOCALAPPDATA', 'APPDATA', 'USERPROFILE') {
        $val = [Environment]::GetEnvironmentVariable($v)
        if ($val -and $Path.StartsWith($val, [StringComparison]::OrdinalIgnoreCase)) { return "%$v%" + $Path.Substring($val.Length) }
    }
    return $Path
}

function Export-FriasProfile($Plan, [string]$Path) {
    $Plan.created = (Get-Date).ToString('s')
    $out = $Plan | ConvertTo-Json -Depth 6 | ConvertFrom-Json   # cópia
    $out.dev.defenderExclusions = @($Plan.dev.defenderExclusions | ForEach-Object { ConvertTo-FriasPortablePath $_ })
    $out | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $Path -Encoding UTF8
    Write-FriasLog "Perfil exportado: $Path" ok
}

function Import-FriasProfile([string]$Path) {
    ConvertFrom-FriasProfileJson (Get-Content -LiteralPath $Path -Raw -Encoding UTF8)
}

function ConvertFrom-FriasProfileJson([string]$Json) {
    $j = $Json | ConvertFrom-Json
    if ($j.schema -ne 1) { throw "Perfil com schema desconhecido: $($j.schema)" }
    $p = New-FriasEmptyProfile
    $p.name = "$($j.name)"
    $p.apps = @($j.apps)
    if ($j.packageManager -in 'winget', 'choco', 'auto') { $p.packageManager = $j.packageManager }
    $p.tweaks = @($j.tweaks)
    if ($j.bloat) {
        $p.bloat.remove = @($j.bloat.remove)
        if ($j.bloat.neverRemove) { $p.bloat.neverRemove = @(@($j.bloat.neverRemove) + @(Get-FriasNeverRemoveDefault) | Select-Object -Unique) }
        $p.bloat.deprovision = [bool]$j.bloat.deprovision
    }
    if ($j.startup) { $p.startup.disable = @($j.startup.disable) }
    if ($j.system) {
        foreach ($k in 'windowsUpdate', 'drivers', 'abnt2', 'clock') { if ($null -ne $j.system.$k) { $p.system[$k] = [bool]$j.system.$k } }
        if ($j.system.theme -in 'dark', 'light') { $p.system.theme = $j.system.theme }
        if ($j.system.pcName) { $p.system.pcName = "$($j.system.pcName)" }
    }
    if ($j.dev) {
        if ($j.dev.wslconfig) {
            $w = Get-FriasWslConfigDefault
            foreach ($k in @($w.Keys)) { if ($null -ne $j.dev.wslconfig.$k) { $w[$k] = $j.dev.wslconfig.$k } }
            $p.dev.wslconfig = $w
        }
        $p.dev.defenderExclusions = @($j.dev.defenderExclusions | Where-Object { $_ } | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_) })
        $p.dev.cleanup = @($j.dev.cleanup)
        $p.dev.stacks = @($j.dev.stacks | Where-Object { $_ })
        $p.dev.compactVhdx = [bool]$j.dev.compactVhdx
    }
    # ignora IDs que esta versão não conhece
    $known = @(Get-FriasTweaks | ForEach-Object Id)
    $unknown = @($p.tweaks | Where-Object { $known -notcontains $_ })
    if ($unknown) { Write-FriasLog "Tweaks desconhecidos ignorados: $($unknown -join ', ')" warn }
    $p.tweaks = @($p.tweaks | Where-Object { $known -contains $_ })
    # só apps do catálogo (um perfil não instala pacote arbitrário)
    $cat = @{}; foreach ($a in Get-FriasAppCatalog) { $cat[$a.Id.ToLower()] = $a.Id }
    $unknownApps = @($p.apps | Where-Object { -not $cat["$_".ToLower()] })
    if ($unknownApps) { Write-FriasLog "Apps fora do catálogo ignorados: $($unknownApps -join ', ')" warn }
    $p.apps = @($p.apps | ForEach-Object { $cat["$_".ToLower()] } | Where-Object { $_ })
    $stackIds = @(Get-FriasDevStacks | ForEach-Object Id)
    $p.dev.stacks = @($p.dev.stacks | Where-Object { $stackIds -contains $_ })
    return $p
}

# ------------------------------------------------------------ compartilhar --
# Código "fs1.xxxx": o perfil compactado (gzip + base64 de URL). Não leva o que
# é desta máquina (pastas do antivírus) nem o que é padrão (lista Nunca remover).

function ConvertTo-FriasShareCode($Plan) {
    $o = [ordered]@{ v = 1; n = "$($Plan.name)"; a = @($Plan.apps); t = @($Plan.tweaks); b = @($Plan.bloat.remove); s = @($Plan.startup.disable); ds = @($Plan.dev.stacks); dc = @($Plan.dev.cleanup) }
    if ($Plan.packageManager -and $Plan.packageManager -ne 'auto') { $o.pm = $Plan.packageManager }
    $w = $Plan.dev.wslconfig
    if ($w -and $w.enabled) { $o.w = [ordered]@{ m = [int]$w.memoryGB; p = [int]$w.processors; s = [int]$w.swapGB } }
    $sy = $Plan.system
    if ($sy) { $o.sy = [ordered]@{ wu = [int][bool]$sy.windowsUpdate; dr = [int][bool]$sy.drivers; k = [int][bool]$sy.abnt2; c = [int][bool]$sy.clock; th = "$($sy.theme)" } }
    $json = $o | ConvertTo-Json -Compress -Depth 4
    $raw = [Text.Encoding]::UTF8.GetBytes($json)
    $ms = New-Object IO.MemoryStream
    $gz = New-Object IO.Compression.GZipStream($ms, [IO.Compression.CompressionMode]::Compress)
    $gz.Write($raw, 0, $raw.Length); $gz.Close()
    'fs1.' + ([Convert]::ToBase64String($ms.ToArray()).TrimEnd('=').Replace('+', '-').Replace('/', '_'))
}

function ConvertFrom-FriasShareCode([string]$Code) {
    $b = $Code.Trim().Substring(4).Replace('-', '+').Replace('_', '/')
    while ($b.Length % 4) { $b += '=' }
    $ms = New-Object IO.MemoryStream(, [Convert]::FromBase64String($b))
    $gz = New-Object IO.Compression.GZipStream($ms, [IO.Compression.CompressionMode]::Decompress)
    $o = (New-Object IO.StreamReader($gz, [Text.Encoding]::UTF8)).ReadToEnd() | ConvertFrom-Json
    $p = [ordered]@{ schema = 1; name = "$($o.n)"; apps = @($o.a); packageManager = $(if ($o.pm) { $o.pm } else { 'auto' }); tweaks = @($o.t)
        bloat = @{ remove = @($o.b) }; startup = @{ disable = @($o.s) }; dev = @{ stacks = @($o.ds); cleanup = @($o.dc) } }
    if ($o.w) { $p.dev.wslconfig = @{ enabled = $true; memoryGB = $o.w.m; processors = $o.w.p; swapGB = $o.w.s } }
    if ($o.sy) { $p.system = @{ windowsUpdate = [bool]$o.sy.wu; drivers = [bool]$o.sy.dr; abnt2 = [bool]$o.sy.k; clock = [bool]$o.sy.c; theme = "$($o.sy.th)" } }
    ConvertFrom-FriasProfileJson ($p | ConvertTo-Json -Depth 5)
}

# Aceita: arquivo .json, código fs1.xxx, link http(s) ou código curto do site (frias-xxxx).
# O que vem de fora (código ou link) nunca traz pastas para o antivírus pular.
function Import-FriasProfileSource([string]$Source) {
    $s = $Source.Trim().Trim('"')
    if ($s -match '^fs1\.[A-Za-z0-9_-]+$') { $p = ConvertFrom-FriasShareCode $s }
    elseif ($s -match '^(https?://\S+|frias-[a-z0-9]{4,16})$') {
        $url = if ($s -like 'http*') { $s } else { "$($global:FriasCtx.ProfileBaseUrl)$s.json" }
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $txt = [Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData($url)).Trim().TrimStart([char]0xFEFF)
        $p = if ($txt -match '^fs1\.') { ConvertFrom-FriasShareCode $txt } else { ConvertFrom-FriasProfileJson $txt }
    }
    elseif (Test-Path -LiteralPath $s) { return (Import-FriasProfile $s) }
    else { throw ((T 'Não reconheci "{0}": use um arquivo .json, um código fs1.… ou um link.') -f $s) }
    $p.dev.defenderExclusions = @()
    return $p
}

function Get-FriasShareCommand([string]$Code) {
    $u = $global:FriasCtx.BootstrapUrl -replace '^https?://', ''
    "iex `"& { `$(irm $u) } -Config $Code`""
}

# -------------------------------------------------------- execução do plano --

function Get-FriasPlanSummary($Plan) {
    $tw = @(Get-FriasTweaks | Where-Object { $Plan.tweaks -contains $_.Id })
    $l = @()
    $sy = $Plan.system
    if ($sy.windowsUpdate) { $l += $(if ($sy.drivers) { T '• Atualizar o Windows e os drivers (pode levar um tempo)' } else { T '• Atualizar o Windows (pode levar um tempo)' }) }
    if ($sy.pcName -and $sy.pcName -ne $env:COMPUTERNAME) { $l += (T '• Renomear o PC para {0}') -f $sy.pcName }
    if ($sy.abnt2) { $l += T '• Teclado ABNT2 como padrão' }
    if ($sy.clock) { $l += T '• Fuso e relógio no automático' }
    if ($sy.theme -eq 'dark') { $l += T '• Tema escuro' } elseif ($sy.theme -eq 'light') { $l += T '• Tema claro' }
    $n = @($Plan.apps).Count
    if ($n) { $l += (T '• Instalar {0} app(s)') -f $n }
    if ($tw.Count) {
        $l += (T '• Ligar {0} ajuste(s): {1} seguros, {2} avançados, {3} agressivos') -f $tw.Count, @($tw | Where-Object Level -eq 'Seguro').Count, @($tw | Where-Object Level -eq 'Avançado').Count, @($tw | Where-Object Level -eq 'Agressivo').Count
    }
    $n = @($Plan.bloat.remove).Count
    if ($n) { $l += (T '• Remover {0} app(s) de fábrica (não tem desfazer, mas dá para baixar de novo na Store)') -f $n }
    $n = @($Plan.startup.disable).Count
    if ($n) { $l += (T '• Tirar {0} app(s) da inicialização') -f $n }
    if ($Plan.dev.wslconfig -and $Plan.dev.wslconfig.enabled) { $l += (T '• Limitar a RAM do WSL e do Docker a {0} GB') -f $Plan.dev.wslconfig.memoryGB }
    $n = @($Plan.dev.defenderExclusions).Count
    if ($n) { $l += (T '• Tirar {0} pasta(s) da varredura do antivírus') -f $n }
    if (@($Plan.dev.cleanup).Count) { $l += (T '• Limpar: {0} (é cache, não volta)') -f ((@(Get-FriasCleanupCatalog | Where-Object { $Plan.dev.cleanup -contains $_.Id } | ForEach-Object { Convert-FriasText $_.Name })) -join ', ') }
    if ($Plan.dev.compactVhdx) { $l += T '• Compactar os discos do WSL e do Docker (fecha os dois)' }
    if (-not $l) { $l += T 'Nada marcado.' }
    $l -join "`r`n"
}
function Get-FriasRunSteps {
    @(
        [pscustomobject]@{ Id = 'restore'; Name = 'Ponto de restauração' }
        [pscustomobject]@{ Id = 'wu'; Name = 'Atualizações do Windows e drivers' }
        [pscustomobject]@{ Id = 'basics'; Name = 'Configuração básica do Windows' }
        [pscustomobject]@{ Id = 'tweaks'; Name = 'Ajustes' }
        [pscustomobject]@{ Id = 'startup'; Name = 'Inicialização' }
        [pscustomobject]@{ Id = 'bloat'; Name = 'Remover apps de fábrica' }
        [pscustomobject]@{ Id = 'dev'; Name = 'Pra dev (WSL e antivírus)' }
        [pscustomobject]@{ Id = 'cleanup'; Name = 'Limpeza' }
        [pscustomobject]@{ Id = 'apps'; Name = 'Instalar apps' }
    ) | ForEach-Object { $_.Name = T $_.Name; $_ }
}

function Invoke-FriasPlan {
    param($Plan, [switch]$ContinueWithoutRestorePoint)
    Initialize-FriasState
    $dry = Test-FriasDryRun
    Write-FriasLog ("Frias.dev PC Setup {0} - {1}{2}" -f $global:FriasCtx.Version, $Plan.name, $(if ($dry) { '  ' + (T '[DRY-RUN: nada será alterado]') })) step
    if (-not $global:FriasCtx.IsAdmin) { Write-FriasLog 'Rodando SEM admin: o que precisa de admin será pulado.' warn }
    $sys = $Plan.system

    # etapas que não vão rodar já aparecem como "pulado"
    $has = @{
        restore = $true; wu = [bool]($sys -and $sys.windowsUpdate)
        basics = [bool]($sys -and ($sys.pcName -or $sys.abnt2 -or $sys.clock -or $sys.theme))
        tweaks = [bool]@($Plan.tweaks).Count; startup = [bool]@($Plan.startup.disable).Count; bloat = [bool]@($Plan.bloat.remove).Count
        dev = [bool](($Plan.dev.wslconfig -and $Plan.dev.wslconfig.enabled) -or @($Plan.dev.defenderExclusions).Count)
        cleanup = [bool](@($Plan.dev.cleanup).Count -or $Plan.dev.compactVhdx); apps = [bool]@($Plan.apps).Count
    }
    foreach ($k in $has.Keys) { Set-FriasRunStep $k $(if ($has[$k]) { 'queue' } else { 'skip' }) }

    Set-FriasProgress 0 1 'Medindo o sistema (antes)...'
    $before = Get-FriasSnapshot
    if (-not (Get-FriasBaseline) -and -not $dry) { Save-FriasBaseline $before }

    $tweaks = @(Get-FriasTweaks | Where-Object { $Plan.tweaks -contains $_.Id })
    if (($tweaks.Id -contains 'memory.pagefile-move') -and ($tweaks.Id -contains 'memory.pagefile-auto')) {
        # os dois mexem no pagefile: o de mover já define tudo
        Write-FriasLog 'Pagefile: "mover para o SSD secundário" e "automático" estão marcados; fico só com o de mover.' info
        $tweaks = @($tweaks | Where-Object Id -ne 'memory.pagefile-auto')
    }
    if (($tweaks.Id -contains 'net.ipv6-off') -and ($tweaks.Id -contains 'net.ipv4-preferred')) {
        # os dois gravam DisabledComponents: desligar o IPv6 já cobre o "preferir IPv4"
        Write-FriasLog 'IPv6: "desligar" e "preferir IPv4" estão marcados; fico só com o de desligar.' info
        $tweaks = @($tweaks | Where-Object Id -ne 'net.ipv4-preferred')
    }
    $changesSystem = $tweaks.Count -or @($Plan.bloat.remove).Count -or @($Plan.startup.disable).Count -or $has.basics -or $has.wu -or
        ($Plan.dev.wslconfig -and $Plan.dev.wslconfig.enabled) -or @($Plan.dev.defenderExclusions).Count

    Set-FriasRunStep 'restore' 'running'
    if ($changesSystem) {
        $ok = New-FriasRestorePoint
        if (-not $ok -and -not $dry -and -not $ContinueWithoutRestorePoint) {
            Set-FriasRunStep 'restore' 'fail'
            Write-FriasLog 'Parei: sem ponto de restauração. Marque "continuar sem ponto de restauração" para seguir mesmo assim.' error
            return $null
        }
        $keys = @($tweaks | ForEach-Object { Get-FriasTweakKeys $_ })
        if (@($Plan.startup.disable).Count) {
            $keys += 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
            if ($global:FriasCtx.IsAdmin) { $keys += 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved' }
        }
        if (-not $global:FriasCtx.IsAdmin) { $keys = @($keys | Where-Object { $_ -notlike 'HKLM:*' }) }
        Backup-FriasRegistry -Keys $keys
        Set-FriasRunStep 'restore' 'ok'
    } else { Set-FriasRunStep 'restore' 'skip' }

    $steps = $tweaks.Count + 8
    $cnt = @{ n = 0 }
    $run = {
        param($id, $label, [scriptblock]$code)
        if (Test-FriasCancel) { return }
        if (-not $has[$id]) { return }
        $cnt.n++; Set-FriasProgress $cnt.n $steps $label
        Set-FriasRunStep $id 'running'
        try { & $code; Set-FriasRunStep $id $(if (Test-FriasCancel) { 'fail' } else { 'ok' }) }
        catch { Write-FriasLog "$label`: $($_.Exception.Message)" error; Set-FriasRunStep $id 'fail' }
    }
    & $run 'wu' (T 'Atualizações do Windows') { Invoke-FriasWindowsUpdate -Drivers:([bool]$sys.drivers) }
    & $run 'basics' (T 'Configuração básica') { Set-FriasBasics -Settings $sys }
    if ($has.tweaks -and -not (Test-FriasCancel)) {
        Set-FriasRunStep 'tweaks' 'running'
        foreach ($t in $tweaks) {
            if (Test-FriasCancel) { Write-FriasLog 'Cancelado pelo usuário.' warn; break }
            $cnt.n++; Set-FriasProgress $cnt.n $steps $t.Name
            Invoke-FriasTweak $t
        }
        Set-FriasRunStep 'tweaks' 'ok'
    }
    & $run 'startup' 'Inicialização' { Disable-FriasStartupApps -Names $Plan.startup.disable }
    & $run 'bloat' 'Bloatware' { Remove-FriasBloat -Patterns $Plan.bloat.remove -NeverRemove $Plan.bloat.neverRemove -Deprovision:([bool]$Plan.bloat.deprovision) }
    & $run 'dev' 'Perfil de dev' { Set-FriasWslConfig -Settings $Plan.dev.wslconfig; Add-FriasDefenderExclusions -Paths $Plan.dev.defenderExclusions }
    & $run 'cleanup' 'Limpeza' { Invoke-FriasCleanup -Ids $Plan.dev.cleanup; if ($Plan.dev.compactVhdx) { Compress-FriasVhdx -Paths @(Get-FriasDockerDisks | ForEach-Object Path) } }
    & $run 'apps' 'Apps' { Install-FriasApps -Ids $Plan.apps -Manager $(if ($Plan.packageManager) { $Plan.packageManager } else { 'auto' }) }

    $n = $steps; Set-FriasProgress $n $steps 'Medindo o sistema (depois)...'
    $after = Get-FriasSnapshot
    # logo depois de instalar a CPU ainda está ocupada (indexação, instaladores): fica de fora; vale a medição pós-reinício
    $text = Format-FriasCompare $before $after $(if ($dry) { 'Antes x depois (dry-run: nada mudou de verdade)' } else { 'Antes x depois desta execução' }) -NoCpu
    $restarts = @($tweaks | Where-Object Restart | ForEach-Object Restart | Select-Object -Unique)
    if ($restarts -and -not $dry) {
        $text += "`r`n`r`nPara valer tudo: $($restarts -join ', ')."
        if ($restarts | Where-Object { $_ -match 'Reiniciar o PC|Restart the PC' }) { Set-FriasNeedsRestart (T 'alguns ajustes') }
    }
    # o que importa é o PC depois de reiniciar: agenda a medição de verdade
    if ($changesSystem -and -not (Test-FriasCancel)) {
        Register-FriasPostRebootMeasure -Before $before
        if (-not $dry) { $text += "`r`n`r`nDepois de reiniciar, a ferramenta mede o PC sozinha (3 min após o login) e o resultado aparece em Relatório." }
    }
    $file = Save-FriasReport $text $before $after
    Write-FriasLog "Relatório salvo em $file" ok
    Write-FriasLog 'Pronto.' step
    return $text
}
#endregion

#region 74-gui-charts.ps1
# ---------------------------------------------------------------------------
# GUI: gráficos simples desenhados direto no WPF (sem biblioteca).
# Barras horizontais, barra empilhada e o antes/depois. Cinza para "antes",
# azul para "depois" e para o que dá para liberar; número sempre escrito ao lado.
# ---------------------------------------------------------------------------

$global:FriasChartColors = @{ Ink = '#4A73C9'; Accent = '#2FA52B'; Before = '#B5B5AA'; Track = '#E3EAF9'; Good = '#21A121'; Bad = '#D22F1E' }

function New-FriasBar([double]$Frac, [string]$Color, [double]$Height = 8, [string]$Track = '#E3EAF9') {
    $Frac = [math]::Max([double]0, [math]::Min([double]1, [double]$Frac))
    $g = New-Object System.Windows.Controls.Grid
    $g.Height = $Height; $g.VerticalAlignment = 'Center'
    foreach ($w in @([math]::Max($Frac, [double]0.0001), [math]::Max([double]1 - $Frac, [double]0.0001))) {
        $cd = New-Object System.Windows.Controls.ColumnDefinition
        $cd.Width = New-Object System.Windows.GridLength($w, [System.Windows.GridUnitType]::Star)
        $g.ColumnDefinitions.Add($cd)
    }
    $t = New-Object System.Windows.Controls.Border
    $t.Background = ConvertTo-FriasBrush $Track; $t.CornerRadius = [math]::Floor($Height / 2)
    [System.Windows.Controls.Grid]::SetColumnSpan($t, 2)
    [void]$g.Children.Add($t)
    if ($Frac -gt 0) {
        $f = New-Object System.Windows.Controls.Border
        $f.Background = ConvertTo-FriasBrush $Color; $f.CornerRadius = [math]::Floor($Height / 2)
        [void]$g.Children.Add($f)
    }
    return $g
}

# Segmentos: @{ Value = 10; Color = '#...' }. O resto do espaço fica como trilho.
function New-FriasStackBar($Segments, [double]$Total, [double]$Height = 12) {
    $g = New-Object System.Windows.Controls.Grid
    $g.Height = $Height
    $bg = New-Object System.Windows.Controls.Border
    $bg.Background = ConvertTo-FriasBrush $global:FriasChartColors.Track; $bg.CornerRadius = 3
    [void]$g.Children.Add($bg)
    $inner = New-Object System.Windows.Controls.Grid
    $used = 0; $i = 0
    foreach ($s in $Segments) {
        $v = [math]::Max([double]0, [double]$s.Value); $used += $v
        $cd = New-Object System.Windows.Controls.ColumnDefinition
        $cd.Width = New-Object System.Windows.GridLength([math]::Max($v, [double]0.0001), [System.Windows.GridUnitType]::Star)
        $inner.ColumnDefinitions.Add($cd)
        $b = New-Object System.Windows.Controls.Border
        $b.Background = ConvertTo-FriasBrush $s.Color
        $b.Margin = $(if ($i -gt 0) { '1,0,0,0' } else { '0' })
        [System.Windows.Controls.Grid]::SetColumn($b, $i); [void]$inner.Children.Add($b)
        $i++
    }
    $rest = New-Object System.Windows.Controls.ColumnDefinition
    $rest.Width = New-Object System.Windows.GridLength([math]::Max([double]$Total - $used, [double]0.0001), [System.Windows.GridUnitType]::Star)
    $inner.ColumnDefinitions.Add($rest)
    # cantos arredondados só por fora
    $clip = New-Object System.Windows.Controls.Border
    $clip.CornerRadius = 3; $clip.Child = $inner; $clip.ClipToBounds = $true
    [void]$g.Children.Add($clip)
    return $g
}

function New-FriasLegend($Items) {
    $wp = New-Object System.Windows.Controls.WrapPanel
    $wp.Margin = '0,8,0,0'
    foreach ($it in $Items) {
        $sp = New-Object System.Windows.Controls.StackPanel
        $sp.Orientation = 'Horizontal'; $sp.Margin = '0,0,18,2'
        if ($it.Color) {
            $sq = New-Object System.Windows.Controls.Border
            $sq.Width = 8; $sq.Height = 8; $sq.CornerRadius = 2; $sq.Margin = '0,0,6,0'; $sq.VerticalAlignment = 'Center'
            $sq.Background = ConvertTo-FriasBrush $it.Color
            [void]$sp.Children.Add($sq)
        }
        $t = New-FriasText $it.Text '#52525B' 12; $t.TextWrapping = 'NoWrap'
        [void]$sp.Children.Add($t)
        [void]$wp.Children.Add($sp)
    }
    return $wp
}

function New-FriasChartTitle([string]$Title, [string]$Note) {
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '0,0,0,12'
    $h = New-FriasText $Title '#215DC6' 14 'Bold'; $h.FontFamily = 'Trebuchet MS'; [void]$sp.Children.Add($h)
    if ($Note) { $n = New-FriasText $Note '#71717A' 12.5; $n.Margin = '0,3,0,0'; [void]$sp.Children.Add($n) }
    return $sp
}

# Linha "rótulo | barra | valor"
function New-FriasMeterRow([string]$Label, [double]$Frac, [string]$Value, [string]$Color = $global:FriasChartColors.Ink, [double]$LabelWidth = 170) {
    $g = New-Object System.Windows.Controls.Grid
    $g.Margin = '0,5'
    foreach ($w in $LabelWidth, '*', '170') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = "$w"; $g.ColumnDefinitions.Add($cd) }
    $l = New-FriasText $Label '#27272A' 13; $l.TextTrimming = 'CharacterEllipsis'; $l.TextWrapping = 'NoWrap'; $l.VerticalAlignment = 'Center'; $l.ToolTip = $Label
    [void]$g.Children.Add($l)
    $b = New-FriasBar $Frac $Color 8
    [System.Windows.Controls.Grid]::SetColumn($b, 1); [void]$g.Children.Add($b)
    $v = New-FriasText $Value '#52525B' 12.5; $v.TextWrapping = 'NoWrap'; $v.Margin = '14,0,0,0'; $v.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($v, 2); [void]$g.Children.Add($v)
    return $g
}

# Barras horizontais ordenadas: @{ Label; Value; Text }
function New-FriasBarsChart([string]$Title, [string]$Note, $Rows, [string]$Color = $global:FriasChartColors.Ink) {
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '0,0,0,24'
    [void]$sp.Children.Add((New-FriasChartTitle $Title $Note))
    $max = 0; foreach ($r in $Rows) { if ([double]$r.Value -gt $max) { $max = [double]$r.Value } }
    if (-not $max) { $max = 1 }
    foreach ($r in $Rows) { [void]$sp.Children.Add((New-FriasMeterRow $r.Label ($r.Value / $max) $r.Text $Color)) }
    return $sp
}

function Format-FriasSize([double]$MB) {
    if ($MB -ge 1024) { return ('{0:N1} GB' -f ($MB / 1024)) }
    return ('{0:N0} MB' -f $MB)
}

# ---------------------------------------------------------- antes/depois --

function Get-FriasCompareMetrics($Before, $After) {
    $m = @()
    if ($Before.LastBoot -and $After.LastBoot -and $Before.LastBoot -ne $After.LastBoot -and $Before.BootSec -and $After.BootSec) {
        $m += @{ Label = T 'Tempo de boot'; B = [double]$Before.BootSec; A = [double]$After.BootSec; Fmt = '{0:N0} s'; Lower = $true }
    }
    $m += @{ Label = T 'RAM em uso'; B = [double]$Before.RamUsedGB; A = [double]$After.RamUsedGB; Fmt = '{0:N1} GB'; Lower = $true }
    $m += @{ Label = T 'Apps que abrem com o Windows'; B = [double]$Before.StartupEnabled; A = [double]$After.StartupEnabled; Fmt = '{0:N0}'; Lower = $true }
    $m += @{ Label = T 'Processos rodando'; B = [double]$Before.Processes; A = [double]$After.Processes; Fmt = '{0:N0}'; Lower = $true }
    $m += @{ Label = T 'Serviços rodando'; B = [double]$Before.ServicesRunning; A = [double]$After.ServicesRunning; Fmt = '{0:N0}'; Lower = $true }
    $cb = @($Before.Disks) | Where-Object { $_.Drive -eq $env:SystemDrive } | Select-Object -First 1
    $ca = @($After.Disks) | Where-Object { $_.Drive -eq $env:SystemDrive } | Select-Object -First 1
    if ($cb -and $ca) { $m += @{ Label = (T 'Espaço livre no {0}') -f $env:SystemDrive; B = [double]$cb.FreeGB; A = [double]$ca.FreeGB; Fmt = '{0:N1} GB'; Lower = $false } }
    return $m
}

function New-FriasCompareChart($Data) {
    $c = $global:FriasChartColors
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '0,4,0,24'
    $when = ''
    try { $when = (T '{0} → {1}') -f ([datetime]$Data.Before.Taken).ToString('dd/MM HH:mm'), ([datetime]$Data.After.Taken).ToString('dd/MM HH:mm') } catch { }
    [void]$sp.Children.Add((New-FriasChartTitle (Convert-FriasText $Data.Title) $when))
    [void]$sp.Children.Add((New-FriasLegend @(@{ Color = $c.Before; Text = T 'antes' }, @{ Color = $c.Accent; Text = T 'depois' })))
    foreach ($m in (Get-FriasCompareMetrics $Data.Before $Data.After)) {
        $max = [math]::Max([math]::Max([double]$m.B, [double]$m.A), [double]0.0001)
        $blk = New-Object System.Windows.Controls.Grid
        $blk.Margin = '0,16,0,0'
        foreach ($w in '220', '*', '120') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $blk.ColumnDefinitions.Add($cd) }
        foreach ($i in 0, 1) { $rd = New-Object System.Windows.Controls.RowDefinition; $rd.Height = 'Auto'; $blk.RowDefinitions.Add($rd) }

        $lab = New-FriasText $m.Label '#27272A' 13; $lab.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetRowSpan($lab, 2); [void]$blk.Children.Add($lab)

        $rows = @(@{ V = $m.B; Col = $c.Before; Fg = '#71717A' }, @{ V = $m.A; Col = $c.Accent; Fg = '#18181B' })
        for ($i = 0; $i -lt 2; $i++) {
            $bar = New-FriasBar ($rows[$i].V / $max) $rows[$i].Col 10 'Transparent'
            $bar.Margin = '0,2'
            [System.Windows.Controls.Grid]::SetColumn($bar, 1); [System.Windows.Controls.Grid]::SetRow($bar, $i); [void]$blk.Children.Add($bar)
            $vt = New-FriasText ($m.Fmt -f $rows[$i].V) $rows[$i].Fg 12.5; $vt.Margin = '12,0,0,0'; $vt.TextWrapping = 'NoWrap'; $vt.VerticalAlignment = 'Center'
            if ($i -eq 1) {
                $d = $m.A - $m.B
                if ([math]::Abs($d) -ge 0.05) {
                    $good = if ($m.Lower) { $d -lt 0 } else { $d -gt 0 }
                    $sign = if ($d -gt 0) { '+' } else { '−' }
                    $vt.Inlines.Add((New-Object System.Windows.Documents.Run('  ')))
                    $run = New-Object System.Windows.Documents.Run($sign + ($m.Fmt -f [math]::Abs($d)))
                    $run.Foreground = ConvertTo-FriasBrush $(if ($good) { $c.Good } else { $c.Bad })
                    $vt.Inlines.Add($run)
                }
            }
            [System.Windows.Controls.Grid]::SetColumn($vt, 2); [System.Windows.Controls.Grid]::SetRow($vt, $i); [void]$blk.Children.Add($vt)
        }
        [void]$sp.Children.Add($blk)
    }
    return $sp
}

function Update-FriasReportChart($Data) {
    $ui = $global:FriasUi
    $ui.W.spReportChart.Children.Clear()
    if (-not $Data -or -not $Data.Before -or -not $Data.After) { return }
    [void]$ui.W.spReportChart.Children.Add((New-FriasCompareChart $Data))
}

# --------------------------------------------------------------- início --

function Build-FriasStats($Snap) {
    $ui = $global:FriasUi
    $ui.W.ugStats.Children.Clear()
    if (-not $Snap) { return }
    $c = @($Snap.Disks) | Where-Object { $_.Drive -eq $env:SystemDrive } | Select-Object -First 1
    $ink = $global:FriasChartColors.Ink
    $ram = New-FriasMeterRow (T 'Memória') ($Snap.RamUsedGB / [math]::Max($Snap.RamTotalGB, [double]1)) ((T '{0:N1} de {1:N0} GB em uso') -f $Snap.RamUsedGB, $Snap.RamTotalGB) $ink
    [void]$ui.W.ugStats.Children.Add($ram)
    if ($c) {
        $used = $c.SizeGB - $c.FreeGB
        [void]$ui.W.ugStats.Children.Add((New-FriasMeterRow ((T 'Disco {0}') -f $env:SystemDrive) ($used / [math]::Max($c.SizeGB, [double]1)) ((T '{0:N0} GB livres de {1:N0}') -f $c.FreeGB, $c.SizeGB) $ink))
    }
    [void]$ui.W.ugStats.Children.Add((New-FriasMeterRow (T 'Abrem com o Windows') ($Snap.StartupEnabled / [math]::Max($Snap.StartupTotal, [double]1)) ((T '{0} de {1} apps') -f $Snap.StartupEnabled, $Snap.StartupTotal) $ink))
    $wslTxt = if ($Snap.WslVmGB -gt 0) { (T 'usando {0:N1} GB') -f $Snap.WslVmGB } else { T 'parado' }
    if ($Snap.WslVmGB -gt 0 -or (Test-FriasWslInUse)) { [void]$ui.W.ugStats.Children.Add((New-FriasMeterRow (T 'WSL e Docker') ($Snap.WslVmGB / [math]::Max($Snap.RamTotalGB, [double]1)) $wslTxt $ink)) }
}

# ---------------------------------------------------------- diagnóstico --

function Build-FriasDiagChart($Snap) {
    $ui = $global:FriasUi
    $ui.W.spDiagChart.Children.Clear()
    if (-not $Snap -or -not $Snap.TopProcesses) { return }
    $rows = @($Snap.TopProcesses | Select-Object -First 8 | ForEach-Object { @{ Label = $_.Name; Value = [double]$_.MB; Text = Format-FriasSize $_.MB } })
    $note = (T '{0:N1} de {1:N0} GB em uso agora. Esses são os que mais pesam.') -f $Snap.RamUsedGB, $Snap.RamTotalGB
    [void]$ui.W.spDiagChart.Children.Add((New-FriasBarsChart (T 'Quem está usando a memória') $note $rows))
}

# -------------------------------------------------------- inicialização --

function Build-FriasStartupChart($Items, $Ram) {
    $ui = $global:FriasUi
    $ui.W.spStartupChart.Children.Clear()
    if (-not $Ram -or -not $Items) { return }
    $rows = @(foreach ($it in ($Items | Where-Object Enabled)) {
            $mb = $Ram["$($it.Scope)|$($it.Name)"]
            if ($mb -gt 0) { @{ Label = $it.Name; Value = [double]$mb; Text = Format-FriasSize $mb } }
        }) | Sort-Object { $_.Value } -Descending | Select-Object -First 8
    if (-not $rows) { return }
    $sum = 0; foreach ($r in $rows) { $sum += [double]$r.Value }
    $note = (T 'Juntos, ocupam {0} de RAM agora. Desligar aqui libera isso no próximo boot.') -f (Format-FriasSize $sum)
    [void]$ui.W.spStartupChart.Children.Add((New-FriasBarsChart (T 'Quanto cada um ocupa de memória') $note @($rows)))
}

# --------------------------------------------------------------- disco --

function Update-FriasDiskBar {
    $ui = $global:FriasUi
    if (-not $ui.Scan -or -not $ui.Scan.Snapshot) { return }
    $c = @($ui.Scan.Snapshot.Disks) | Where-Object { $_.Drive -eq $env:SystemDrive } | Select-Object -First 1
    if (-not $c) { return }
    $clean = 0; $measured = $false
    foreach ($id in $ui.CleanupChecks.Keys) {
        if ($ui.CleanupGB.ContainsKey($id)) { $measured = $true; if ($ui.CleanupChecks[$id].IsChecked) { $clean += $ui.CleanupGB[$id] } }
    }
    $sig = "$($c.FreeGB)|$clean|$measured"
    if ($ui.DiskSig -eq $sig) { return }
    $ui.DiskSig = $sig
    $k = $global:FriasChartColors
    $used = [math]::Max([double]$c.SizeGB - $c.FreeGB - $clean, [double]0)
    $ui.W.spDiskBar.Children.Clear()
    $t = New-FriasText ((T 'Disco {0}') -f $env:SystemDrive) '#27272A' 12.5 'SemiBold'; $t.Margin = '0,0,0,8'
    [void]$ui.W.spDiskBar.Children.Add($t)
    [void]$ui.W.spDiskBar.Children.Add((New-FriasStackBar @(@{ Value = $used; Color = $k.Ink }, @{ Value = $clean; Color = $k.Accent }) $c.SizeGB 12))
    $leg = @(@{ Color = $k.Ink; Text = (T 'usado {0:N0} GB') -f ($c.SizeGB - $c.FreeGB) })
    if ($measured) { $leg += @{ Color = $k.Accent; Text = (T 'dá para liberar {0:N1} GB') -f $clean } }
    $leg += @{ Color = '#E4E4E7'; Text = (T 'livre {0:N0} GB') -f $c.FreeGB }
    [void]$ui.W.spDiskBar.Children.Add((New-FriasLegend $leg))
    if (-not $measured) { $h = New-FriasText 'Clique em Medir tamanhos para ver quanto cada limpeza libera.' '#A1A1AA' 12; $h.Margin = '0,4,0,0'; [void]$ui.W.spDiskBar.Children.Add($h) }
}
#endregion

#region 75-gui-perf.ps1
# ---------------------------------------------------------------------------
# GUI: tela de Diagnóstico e card do Modo Foco (usados por 80-gui.ps1).
# ---------------------------------------------------------------------------

function Get-FriasStatusColor([string]$Status) {
    @{ ok = '#16A34A'; warn = '#D97706'; bad = '#DC2626'; info = '#2563EB' }[$Status]
}

function New-FriasDiagRow($Check, [switch]$Compact) {
    $ui = $global:FriasUi
    $g = New-Object System.Windows.Controls.Grid
    $g.Margin = $(if ($Compact) { '0,9' } else { '0,14' })
    foreach ($w in 'Auto', '*', 'Auto') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }

    $dot = New-Object System.Windows.Shapes.Ellipse
    $dot.Width = 8; $dot.Height = 8; $dot.Margin = '0,6,14,0'; $dot.VerticalAlignment = 'Top'
    $dot.Fill = ConvertTo-FriasBrush (Get-FriasStatusColor $Check.Status)
    [void]$g.Children.Add($dot)

    $mid = New-Object System.Windows.Controls.StackPanel
    [System.Windows.Controls.Grid]::SetColumn($mid, 1)
    $head = New-Object System.Windows.Controls.WrapPanel
    [void]$head.Children.Add((New-FriasText $Check.Title '#18181B' 13.5 'SemiBold'))
    $v = New-FriasText $Check.Value '#52525B' 12.5; $v.Margin = '10,1,0,0'; $v.TextWrapping = 'NoWrap'
    [void]$head.Children.Add($v)
    [void]$mid.Children.Add($head)
    if (-not $Compact -and $Check.Detail) { $d = New-FriasText $Check.Detail '#71717A' 12.5; $d.Margin = '0,4,0,0'; [void]$mid.Children.Add($d) }
    [void]$g.Children.Add($mid)

    if ($Check.FixKind) {
        $b = New-Object System.Windows.Controls.Button
        $b.Content = $Check.FixLabel; $b.Tag = $Check; $b.Padding = '12,5'; $b.Margin = '16,0,0,0'; $b.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($b, 2)
        if (($Check.FixKind -eq 'tweak' -and $ui.TweakChecks[$Check.FixArg] -and $ui.TweakChecks[$Check.FixArg].IsChecked) -or ($Check.FixKind -eq 'app' -and $ui.AppChecks[$Check.FixArg] -and $ui.AppChecks[$Check.FixArg].IsChecked)) { $b.Content = T 'Marcado ✓'; $b.IsEnabled = $false }
        $b.Add_Click({
                param($s)
                $c = $s.Tag; $ui = $global:FriasUi
                switch ($c.FixKind) {
                    'tweak' {
                        $cb = $ui.TweakChecks[$c.FixArg]
                        if ($cb) { $cb.IsChecked = $true; $s.Content = 'Marcado ✓'; $s.IsEnabled = $false; $ui.W.txtStatus.Text = (T 'Marcado em Ajustes. Clique em {0} quando quiser.') -f $ui.W.txtApply.Text }
                    }
                    'app' {
                        $cb = $ui.AppChecks[$c.FixArg]
                        if ($cb) { $cb.IsChecked = $true; $s.Content = T 'Marcado ✓'; $s.IsEnabled = $false; $ui.W.txtStatus.Text = (T 'Marcado em Apps. Clique em {0} quando quiser.') -f $ui.W.txtApply.Text }
                    }
                    'kit' {
                        $kit = Get-FriasAppKits | Where-Object Id -eq $c.FixArg
                        foreach ($id in @($kit.Ids)) { if ($ui.AppChecks[$id] -and -not $ui.AppTiles[$id].Installed) { $ui.AppChecks[$id].IsChecked = $true } }
                        $s.Content = T 'Marcado ✓'; $s.IsEnabled = $false; $ui.W.txtStatus.Text = (T 'Marcado em Apps. Clique em {0} quando quiser.') -f $ui.W.txtApply.Text
                    }
                    'nav' { & $global:FriasGoTo $c.FixArg }
                    'open' { try { Start-Process $c.FixArg } catch { $ui.W.txtStatus.Text = "Não deu para abrir: $($c.FixArg)" } }
                }
            })
        [void]$g.Children.Add($b)
    }
    return $g
}

function Build-FriasDiag($Checks) {
    $ui = $global:FriasUi
    $ui.W.spDiag.Children.Clear(); $ui.W.wpDiagSummary.Children.Clear()
    if ($ui.Scan) { Build-FriasDiagChart $ui.Scan.Snapshot }
    $labels = @{ bad = @('problema', 'problemas'); warn = @('para olhar', 'para olhar'); info = @('dica', 'dicas'); ok = @('em ordem', 'em ordem') }
    $first = $true
    foreach ($s in 'bad', 'warn', 'info', 'ok') {
        $n = @($Checks | Where-Object Status -eq $s).Count
        if (-not $n) { continue }
        $chip = New-FriasChip ("{0} {1}" -f $n, (T $labels[$s][[int]($n -gt 1)])) (Get-FriasStatusColor $s)
        if ($first) { $chip.Margin = '0'; $first = $false }
        [void]$ui.W.wpDiagSummary.Children.Add($chip)
    }

    $order = @{ bad = 0; warn = 1; info = 2 }
    $att = @($Checks | Where-Object Status -ne 'ok' | Sort-Object { $order[$_.Status] })
    $card = New-FriasCardBorder
    $sp = New-Object System.Windows.Controls.StackPanel
    $h = New-FriasIconHeading $(if ($att) { 'Vale olhar' } else { 'Nada para corrigir' }) $(if ($att) { 'dialog-warning' } else { 'dialog-information' }) 22; $h.Margin = '0,0,0,4'
    [void]$sp.Children.Add($h)
    if (-not $att) { $e = New-FriasText 'Tudo que dá para medir daqui está certo.'; $e.Margin = '0,0,0,10'; [void]$sp.Children.Add($e) }
    $i = 0
    foreach ($c in $att) { if ($i++) { [void]$sp.Children.Add((New-FriasDivider)) }; [void]$sp.Children.Add((New-FriasDiagRow $c)) }
    $card.Child = $sp
    [void]$ui.W.spDiag.Children.Add($card)

    $ok = @($Checks | Where-Object Status -eq 'ok')
    if ($ok) {
        $card2 = New-FriasCardBorder
        $sp2 = New-Object System.Windows.Controls.StackPanel
        $h2 = New-FriasIconHeading 'Em ordem' 'emblem-favorite' 22; $h2.Margin = '0,0,0,4'
        [void]$sp2.Children.Add($h2)
        $i = 0
        foreach ($c in $ok) { if ($i++) { [void]$sp2.Children.Add((New-FriasDivider)) }; [void]$sp2.Children.Add((New-FriasDiagRow $c -Compact)) }
        $card2.Child = $sp2
        [void]$ui.W.spDiag.Children.Add($card2)
    }

    $n = @($Checks | Where-Object { $_.Status -in 'bad', 'warn' }).Count
    $ui.W.btnHomeDiag.Visibility = 'Visible'
    $ui.W.btnHomeDiag.Content = $(if ($n -eq 1) { T '1 coisa para olhar no diagnóstico →' } elseif ($n) { (T '{0} coisas para olhar no diagnóstico →') -f $n } else { T 'Diagnóstico: tudo certo →' })
}

function Build-FriasFocusOpts {
    $ui = $global:FriasUi
    $ui.W.wpFocusOpts.Children.Clear(); $ui.FocusChecks = @{}
    $wsl = Test-FriasWslInUse
    foreach ($o in Get-FriasFocusCatalog) {
        if ($o.Id -eq 'wsl' -and -not $wsl) { continue }   # sem WSL, a opção não faz sentido
        $cb = New-FriasSmallCheck $o.Name $o.Id $null
        $cb.Width = 260; $cb.ToolTip = $o.Desc; $cb.IsChecked = [bool]$o.Default
        [void]$ui.W.wpFocusOpts.Children.Add($cb)
        $ui.FocusChecks[$o.Id] = $cb
    }
}

function Update-FriasFocusUi($State) {
    $ui = $global:FriasUi
    $on = [bool]$State
    $ui.W.chkFocus.IsChecked = $on
    foreach ($cb in $ui.FocusChecks.Values) { $cb.IsEnabled = -not $on }
    if ($on) {
        $since = try { ([datetime]$State.Started).ToString('HH:mm') } catch { '?' }
        $ui.W.txtFocusTitle.Text = T 'Modo Foco ligado'
        $ui.W.txtFocusSub.Text = ((T 'Ligado desde as {0}, liberou uns {1:N1} GB de RAM. Desligue para voltar tudo como estava.') -f $since, ([double]$State.FreedMB / 1024))
        $ui.W.txtFocusSub.Foreground = ConvertTo-FriasBrush '#16A34A'
    } else {
        $ui.W.txtFocusTitle.Text = T 'Modo Foco'
        $ui.W.txtFocusSub.Text = T 'Fecha o que roda em segundo plano enquanto você joga ou renderiza. Desligou, volta tudo.'
        $ui.W.txtFocusSub.Foreground = ConvertTo-FriasBrush '#71717A'
    }
}
#endregion

#region 76-gui-apps-system.ps1
# ---------------------------------------------------------------------------
# GUI: tela de Apps (catálogo grande, filtros, kits, status) e tela Sistema.
# Tarefas leves de leitura (atualizações disponíveis, estado do sistema)
# rodam em "side jobs", que não bloqueiam a janela nem o botão Aplicar.
# ---------------------------------------------------------------------------

function Start-FriasSideJob {
    param([string]$Name, [scriptblock]$Script, $Arg, [scriptblock]$OnDone)
    $ui = $global:FriasUi
    if ($ui.SideJobs.ContainsKey($Name)) { return }   # já rodando
    $ctx = $global:FriasCtx.Clone(); $ctx.Sync = $null
    $ps = New-FriasRunspacePS
    [void]$ps.AddScript({
            param($ctx, $code, $arg, $out, $name)
            $global:FriasCtx = $ctx
            try { $out[$name] = & ([scriptblock]::Create($code)) $arg } catch { $out[$name] = $null }
            finally { $out["$name.done"] = $true }
        }).AddArgument($ctx).AddArgument($Script.ToString()).AddArgument($Arg).AddArgument($ui.SideOut).AddArgument($Name)
    $ui.SideJobs[$Name] = @{ PS = $ps; Handle = $ps.BeginInvoke(); OnDone = $OnDone }
}

function Receive-FriasSideJobs {
    $ui = $global:FriasUi
    foreach ($name in @($ui.SideJobs.Keys)) {
        if (-not $ui.SideOut["$name.done"]) { continue }
        $job = $ui.SideJobs[$name]
        $res = $ui.SideOut[$name]
        $ui.SideOut.Remove($name); $ui.SideOut.Remove("$name.done"); $ui.SideJobs.Remove($name)
        try { $rs = $job.PS.Runspace; $job.PS.Dispose(); $rs.Close(); $rs.Dispose() } catch { }
        if ($job.OnDone) { try { & $job.OnDone $res } catch { } }
    }
}

# ------------------------------------------------------------------- APPS --

function Build-FriasAppsTab {
    $ui = $global:FriasUi
    $ui.W.spApps.Children.Clear(); $ui.AppChecks = @{}; $ui.AppTiles = @{}; $ui.AppSections = @(); $ui.TileW = $null
    $cats = Get-FriasAppCategories
    $catalog = @(Get-FriasAppCatalog)
    $ui.AppCatalog = @{}; foreach ($a in $catalog) { $ui.AppCatalog[$a.Id] = $a }

    # abas de categoria
    $ui.W.wpAppCats.Children.Clear()
    $mk = {
        param($key, $label, $count)
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $ui.Win.FindResource('Tab'); $rb.GroupName = 'appcat'; $rb.Tag = $key
        $rb.Content = $label; $rb.ToolTip = (T '{0} apps') -f $count
        $rb.Add_Checked({ param($s) $global:FriasUi.AppCat = "$($s.Tag)"; Update-FriasAppFilter })
        [void]$ui.W.wpAppCats.Children.Add($rb)
        $rb
    }
    $all = & $mk '' (T 'Todos') $catalog.Count
    foreach ($k in $cats.Keys) {
        $n = @($catalog | Where-Object Category -eq $k).Count
        if ($n) { $null = & $mk $k $cats[$k] $n }
    }
    $ui.AppCat = ''; $all.IsChecked = $true

    # kits: pílulas que dá para marcar várias; o estado reflete os apps marcados
    $ui.W.wpKits.Children.Clear(); $ui.KitChecks = @{}
    foreach ($kit in Get-FriasAppKits) {
        if (-not $kit.Ids) { continue }
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Pill')
        $cb.Content = "$($kit.Name) · $(@($kit.Ids).Count)"; $cb.Tag = $kit.Id
        $cb.ToolTip = (($kit.Ids | ForEach-Object { $ui.AppCatalog[$_].Name }) -join ', ')
        $cb.Add_Click({ param($x) Set-FriasKitSelection "$($x.Tag)" ([bool]$x.IsChecked) })
        [void]$ui.W.wpKits.Children.Add($cb)
        $ui.KitChecks[$kit.Id] = @{ Cb = $cb; Ids = @($kit.Ids); Name = $kit.Name }
    }
    foreach ($k in $cats.Keys) {
        $group = @($catalog | Where-Object Category -eq $k | Sort-Object Name)
        if (-not $group) { continue }
        $catIcons = @{ browsers = 'internet-web-browser'; communication = 'internet-group-chat'; development = 'applications-development'; documents = 'x-office-document'; games = 'applications-games'; microsoft = 'applications-system'; multimedia = 'applications-multimedia'; creative = 'applications-graphics'; protools = 'preferences-system'; selfhosted = 'network-server'; utilities = 'applications-accessories'; security = 'emblem-readonly' }
        $h = New-FriasIconHeading $cats[$k] $catIcons[$k] 22; $h.Margin = '2,18,0,10'
        [void]$ui.W.spApps.Children.Add($h)
        $list = New-Object System.Windows.Controls.WrapPanel
        [void]$ui.W.spApps.Children.Add($list)
        $ui.AppSections += , @($h, $list, $k)
        foreach ($app in $group) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Style = $ui.Win.FindResource('Tile'); $cb.Tag = $app.Id
            $cb.Width = 244; $cb.Height = 64; $cb.Margin = '0,0,10,10'
            $tip = "$($app.Name)`n$($app.Desc)`n`nwinget: $($app.Id)$(if ($app.Choco) { "`nchoco: $($app.Choco)" })$(if ($app.Foss) { "`n" + (T 'código aberto') })"
            $cb.ToolTip = $tip

            $grid = New-Object System.Windows.Controls.Grid
            foreach ($w in '34', '*') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $grid.ColumnDefinitions.Add($cd) }

            # ícone (a imagem do app; sem ícone, a inicial)
            $box = New-Object System.Windows.Controls.Border
            $box.Width = 34; $box.Height = 34; $box.CornerRadius = 9
            $col = Get-FriasAvatarColor $app.Name
            $box.Background = ConvertTo-FriasBrush ('#26' + $col.TrimStart('#'))
            $ig = New-Object System.Windows.Controls.Grid
            $letter = New-Object System.Windows.Controls.TextBlock
            $letter.Text = $app.Name.Substring(0, 1).ToUpper(); $letter.FontSize = 15; $letter.FontWeight = 'SemiBold'
            $letter.Foreground = ConvertTo-FriasBrush $col; $letter.HorizontalAlignment = 'Center'; $letter.VerticalAlignment = 'Center'
            $img = New-Object System.Windows.Controls.Image
            $img.Width = 28; $img.Height = 28; $img.Visibility = 'Collapsed'
            [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'HighQuality')
            [void]$ig.Children.Add($letter); [void]$ig.Children.Add($img)
            $box.Child = $ig
            [void]$grid.Children.Add($box)

            $txt = New-Object System.Windows.Controls.StackPanel
            $txt.Margin = '12,0,24,0'; $txt.VerticalAlignment = 'Center'
            [System.Windows.Controls.Grid]::SetColumn($txt, 1)
            $nameRow = New-Object System.Windows.Controls.StackPanel; $nameRow.Orientation = 'Horizontal'
            $dot = New-Object System.Windows.Shapes.Ellipse
            $dot.Width = 7; $dot.Height = 7; $dot.Margin = '0,1,7,0'; $dot.Visibility = 'Collapsed'; $dot.VerticalAlignment = 'Center'
            $n = New-Object System.Windows.Controls.TextBlock
            $n.Text = $app.Name; $n.FontSize = 13; $n.FontWeight = 'SemiBold'; $n.Foreground = ConvertTo-FriasBrush '#18181B'
            $n.TextTrimming = 'CharacterEllipsis'; $n.MaxWidth = 150
            [void]$nameRow.Children.Add($dot); [void]$nameRow.Children.Add($n)
            $sub = New-Object System.Windows.Controls.TextBlock
            $sub.Text = $app.Desc; $sub.FontSize = 11.5; $sub.Foreground = ConvertTo-FriasBrush '#71717A'
            $sub.TextTrimming = 'CharacterEllipsis'; $sub.Margin = '0,3,0,0'
            [void]$txt.Children.Add($nameRow); [void]$txt.Children.Add($sub)
            [void]$grid.Children.Add($txt)
            $st = $null
            $cb.Content = $grid
            [void]$list.Children.Add($cb)
            $ui.AppChecks[$app.Id] = $cb
            $ui.AppTiles[$app.Id] = @{ Img = $img; Letter = $letter; IconBox = $box; Sub = $sub; Dot = $dot; Status = $st; Name = $app.Name; Choco = $app.Choco; Foss = $app.Foss; Desc = $app.Desc; Category = $app.Category; Installed = $false; Update = $false }
            $cached = Get-FriasIconPath $app.Id
            if (Test-Path $cached) { Set-FriasTileIcon $app.Id $cached; $ui.IconApplied[$app.Id] = $true }
        }
    }
}
# Placa de vídeo do PC e onde vem o driver dela
function Update-FriasGpuBanner($Gpu) {
    $ui = $global:FriasUi
    if (-not $Gpu) { $ui.W.bdGpu.Visibility = 'Collapsed'; return }
    $ui.GpuTarget = Get-FriasGpuDriverTarget $Gpu
    $tgt = $ui.GpuTarget
    if ($Gpu.Vendor -eq 'none') {
        $ui.W.txtGpu.Text = T 'Placa de vídeo sem driver'
        $ui.W.txtGpuSub.Text = T 'O Windows está usando o driver genérico. Descubra o modelo da placa e baixe o driver no site do fabricante.'
        $ui.W.btnGpu.Visibility = 'Collapsed'
    } else {
        $ui.W.txtGpu.Text = (T 'Sua placa de vídeo: {0}') -f $Gpu.Name
        $ui.W.btnGpu.Visibility = $(if ($tgt) { 'Visible' } else { 'Collapsed' })
        if ($tgt -and $tgt.AppId -and $ui.AppTiles[$tgt.AppId]) {
            $inst = $ui.AppTiles[$tgt.AppId].Installed
            $ui.W.txtGpuSub.Text = $(if ($inst) { (T 'O {0} já está instalado e mantém o driver em dia.') -f $tgt.AppName } else { (T 'O driver e as atualizações dela vêm pelo {0}.') -f $tgt.AppName })
            $ui.W.btnGpu.Content = $(if ($inst) { (T '{0} instalado') -f $tgt.AppName } else { (T 'Marcar o {0}') -f $tgt.AppName })
            $ui.W.btnGpu.IsEnabled = -not $inst
        } elseif ($tgt) {
            $ui.W.txtGpuSub.Text = (T 'O driver dela não está no winget. O site oficial ({0}) reconhece a placa e baixa o certo.') -f $tgt.AppName
            $ui.W.btnGpu.Content = T 'Abrir o site do driver'
            $ui.W.btnGpu.IsEnabled = $true
        }
    }
    $ui.W.bdGpu.Visibility = 'Visible'
}
function Set-FriasKitSelection([string]$Id, [bool]$On) {
    $ui = $global:FriasUi
    $k = $ui.KitChecks[$Id]; if (-not $k) { return }
    if ($On) {
        foreach ($id in $k.Ids) { if ($ui.AppChecks[$id]) { $ui.AppChecks[$id].IsChecked = $true } }
        $ui.W.txtStatus.Text = (T 'Kit "{0}" marcado: {1} apps.') -f $k.Name, $k.Ids.Count
    } else {
        # tira só o que não é de outro kit que continua marcado
        $keep = @($ui.KitChecks.Keys | Where-Object { $_ -ne $Id -and $ui.KitChecks[$_].Cb.IsChecked } | ForEach-Object { $ui.KitChecks[$_].Ids })
        foreach ($id in $k.Ids) { if ($ui.AppChecks[$id] -and $keep -notcontains $id) { $ui.AppChecks[$id].IsChecked = $false } }
        $ui.W.txtStatus.Text = (T 'Kit "{0}" desmarcado.') -f $k.Name
    }
    Update-FriasKitStates
}

# Kit aparece marcado quando todos os apps dele estão marcados
function Update-FriasKitStates {
    $ui = $global:FriasUi
    if (-not $ui.KitChecks) { return }
    $n = 0
    foreach ($k in $ui.KitChecks.Values) {
        $all = @($k.Ids | Where-Object { $ui.AppChecks[$_] -and -not $ui.AppChecks[$_].IsChecked }).Count -eq 0
        if ($k.Cb.IsChecked -ne $all) { $k.Cb.IsChecked = $all }
        if ($all) { $n++ }
    }
    $ui.W.txtKitsSel.Text = $(if ($n -eq 1) { T '1 kit marcado' } elseif ($n) { (T '{0} kits marcados') -f $n } else { '' })
}
# Blocos de app esticam para ocupar a largura toda (sem sobra na direita)
function Update-FriasTileWidths {
    $ui = $global:FriasUi
    $w = $ui.W.spApps.ActualWidth
    if ($w -lt 300 -or -not $ui.AppChecks) { return }
    $w = $w - 2   # folga de arredondamento
    $n = [math]::Max(1, [math]::Floor($w / 254))
    $tw = [math]::Floor($w / $n) - 10
    if ($ui.TileW -eq $tw) { return }
    $ui.TileW = $tw
    foreach ($cb in $ui.AppChecks.Values) { $cb.Width = $tw }
}
function Update-FriasAppFilter {
    $ui = $global:FriasUi
    if (-not $ui.AppTiles) { return }
    $q = "$($ui.W.txtAppSearch.Text)".Trim()
    $foss = [bool]$ui.W.chkFossOnly.IsChecked
    $inst = [bool]$ui.W.chkInstalledOnly.IsChecked
    foreach ($id in $ui.AppChecks.Keys) {
        $t = $ui.AppTiles[$id]
        $show = (-not $ui.AppCat -or $t.Category -eq $ui.AppCat) -and
        (-not $q -or "$($t.Name) $id $($t.Choco) $($t.Desc)" -like "*$q*") -and
        (-not $foss -or $t.Foss) -and (-not $inst -or $t.Installed)
        $ui.AppChecks[$id].Visibility = $(if ($show) { 'Visible' } else { 'Collapsed' })
    }
    foreach ($sec in $ui.AppSections) {
        $any = @($sec[1].Children | Where-Object { $_.Visibility -eq 'Visible' }).Count -gt 0
        $sec[0].Visibility = $(if ($any) { 'Visible' } else { 'Collapsed' }); $sec[1].Visibility = $sec[0].Visibility
    }
}

function Update-FriasAppsInstalled($Scan) {
    $ui = $global:FriasUi
    $n = 0
    foreach ($id in $ui.AppTiles.Keys) {
        $t = $ui.AppTiles[$id]
        $t.Installed = ($Scan.Installed -contains $id) -or ($t.Choco -and ($Scan.Choco -contains $t.Choco.ToLower()))
        if ($t.Installed) { $n++ }
        Set-FriasTileStatus $id
    }
    $ui.W.txtAppsSub.Text = (T '{0} apps para escolher, {1} já instalados nesse PC.') -f $ui.AppTiles.Count, $n
    if (-not $Scan.HasWinget) { $ui.W.txtAppsSub.Text += ' ' + (T 'O winget não foi encontrado, então vai pelo Chocolatey.') }
    Update-FriasAppFilter
}

function Update-FriasAppsUpgradable($Ids) {
    $ui = $global:FriasUi
    $set = @{}; foreach ($i in @($Ids)) { $set["$i".ToLower()] = $true }
    $n = 0
    foreach ($id in $ui.AppTiles.Keys) {
        $t = $ui.AppTiles[$id]
        $t.Update = $t.Installed -and ($set.ContainsKey($id.ToLower()) -or ($t.Choco -and $set.ContainsKey("choco:$($t.Choco.ToLower())")))
        if ($t.Update) { $n++ }
        Set-FriasTileStatus $id
    }
    $ui.UpdatesCount = $n
    if ($n) { $ui.W.btnAppsSelectUpdates.Visibility = 'Visible'; $ui.W.btnAppsSelectUpdates.Content = (T 'Marcar os {0} com atualização') -f $n }
    else { $ui.W.btnAppsSelectUpdates.Visibility = 'Collapsed' }
}

function Set-FriasTileStatus([string]$Id) {
    $t = $global:FriasUi.AppTiles[$Id]
    if ($t.Update) {
        $t.Dot.Fill = ConvertTo-FriasBrush '#2563EB'; $t.Dot.Visibility = 'Visible'
        $t.Sub.Text = T 'tem atualização'; $t.Sub.Foreground = ConvertTo-FriasBrush '#2563EB'
    } elseif ($t.Installed) {
        $t.Dot.Fill = ConvertTo-FriasBrush '#16A34A'; $t.Dot.Visibility = 'Visible'
        $t.Sub.Text = T 'instalado'; $t.Sub.Foreground = ConvertTo-FriasBrush '#16A34A'
    } else {
        $t.Dot.Visibility = 'Collapsed'; $t.Sub.Text = $t.Desc; $t.Sub.Foreground = ConvertTo-FriasBrush '#71717A'
    }
}
function Start-FriasUpgradeCheck {
    $global:FriasUi.W.txtAppsUpdInfo.Text = T 'procurando atualizações…'
    Start-FriasSideJob -Name 'upgrades' -Script { @(Get-FriasUpgradable) } -OnDone {
        param($r)
        Update-FriasAppsUpgradable $r
        $global:FriasUi.W.txtAppsUpdInfo.Text = ''
    }
}

# ---------------------------------------------------------------- SISTEMA --

function Build-FriasSystemPage {
    $ui = $global:FriasUi
    # correções
    $ui.W.spFixes.Children.Clear()
    $i = 0
    foreach ($f in Get-FriasFixCatalog) {
        if ($i++) { [void]$ui.W.spFixes.Children.Add((New-FriasDivider)) }
        $g = New-Object System.Windows.Controls.Grid; $g.Margin = '0,12'
        foreach ($w in '*', 'Auto') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
        $sp = New-Object System.Windows.Controls.StackPanel
        $head = New-Object System.Windows.Controls.WrapPanel
        [void]$head.Children.Add((New-FriasText $f.Name '#18181B' 13.5 'SemiBold'))
        [void]$head.Children.Add((New-FriasChip ((T '~{0} min') -f $f.Minutes) '#52525B'))
        if ($f.Restart) { [void]$head.Children.Add((New-FriasChip (T 'pede reinício') '#71717A')) }
        [void]$sp.Children.Add($head)
        $d = New-FriasText $f.Desc '#71717A' 12.5; $d.Margin = '0,4,0,0'; [void]$sp.Children.Add($d)
        [void]$g.Children.Add($sp)
        $b = New-Object System.Windows.Controls.Button
        $b.Content = T 'Rodar'; $b.Tag = $f; $b.Padding = '14,5'; $b.Margin = '16,0,0,0'; $b.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($b, 1)
        $b.Add_Click({
                param($s)
                $f = $s.Tag
                $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'fix' -Arg $global:FriasTmpFix -OnDone { } }
                $global:FriasTmpFix = $f.Id
                if ($global:FriasUi.W.chkDryRun.IsChecked) { & $go; return }
                Show-FriasDialog $f.Name ("$($f.Desc)`n`n" + (T 'Leva uns {0} minuto(s). Continuar?') -f $f.Minutes) -OkText (T 'Rodar') -OnOk $go
            })
        [void]$g.Children.Add($b)
        [void]$ui.W.spFixes.Children.Add($g)
    }
    # painéis
    $ui.W.wpPanels.Children.Clear()
    foreach ($p in Get-FriasPanels) {
        $b = New-Object System.Windows.Controls.Button
        $b.Width = 176; $b.Margin = '0,0,8,8'; $b.Padding = '10,7'; $b.HorizontalContentAlignment = 'Left'; $b.Tag = $p.Cmd
        $sp = New-Object System.Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'
        $g = New-Object System.Windows.Controls.TextBlock; $g.Text = [string][char]$p.Glyph; $g.FontFamily = $ui.Win.FindResource('Icons'); $g.FontSize = 15; $g.Width = 26; $g.VerticalAlignment = 'Center'
        $t = New-Object System.Windows.Controls.TextBlock; $t.Text = $p.Name; $t.TextTrimming = 'CharacterEllipsis'; $t.MaxWidth = 130; $t.VerticalAlignment = 'Center'
        [void]$sp.Children.Add($g); [void]$sp.Children.Add($t)
        $b.Content = $sp
        $b.Add_Click({
                param($s)
                $parts = "$($s.Tag)" -split ' ', 2
                try { if ($parts.Count -gt 1) { Start-Process $parts[0] -ArgumentList $parts[1] } else { Start-Process $parts[0] } }
                catch { $global:FriasUi.W.txtStatus.Text = (T 'Não deu para abrir: {0}') -f $s.Tag }
            })
        [void]$ui.W.wpPanels.Children.Add($b)
    }
    # DNS
    $ui.W.wpDns.Children.Clear(); $ui.DnsButtons = @{}
    $prov = Get-FriasDnsProviders
    foreach ($k in $prov.Keys) {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $ui.Win.FindResource('Option'); $rb.GroupName = 'dns'; $rb.Tag = $k
        $rb.Content = T $prov[$k].Name
        $rb.Add_Checked({
                param($s)
                $p = (Get-FriasDnsProviders)["$($s.Tag)"]
                $global:FriasUi.W.txtDnsDesc.Text = "$(T $p.Desc)$(if ($p.Servers) { '  ·  ' + ($p.Servers -join ', ') })"
            })
        [void]$ui.W.wpDns.Children.Add($rb)
        $ui.DnsButtons[$k] = $rb
    }
    $ui.DnsButtons['auto'].IsChecked = $true
    Update-FriasUpdateDesc
}

function Update-FriasUpdateDesc {
    $ui = $global:FriasUi
    $ui.W.txtUpdDesc.Text = $(if ($ui.W.rbUpdSecurity.IsChecked) { T 'Recebe as correções de segurança (com 4 dias de folga) e só pega versão nova do Windows depois de um ano.' }
        elseif ($ui.W.rbUpdPause.IsChecked) { T 'Nada de atualização por 35 dias, o máximo que o Windows deixa. Bom antes de viagem, prova ou campeonato.' }
        else { T 'Do jeito que o Windows vem. Também desfaz o que a ferramenta tiver mudado aqui.' })
}

function Start-FriasSystemScan {
    $global:FriasUi.W.txtSysState.Text = T 'lendo…'
    Start-FriasSideJob -Name 'system' -Script {
        @{ Features = @(Get-FriasFeatureStates); Update = (Get-FriasUpdatePolicy); Dns = (Get-FriasDnsState) }
    } -OnDone { param($r) if ($r) { Update-FriasSystemState $r } }
}

function Update-FriasSystemState($S) {
    $ui = $global:FriasUi
    $ui.W.txtSysState.Text = ''
    # atualizações
    $u = $S.Update
    $ui.W.txtUpdState.Text = switch ($u.Mode) {
        'pause' { (T 'pausado até {0}') -f ([datetime]$u.Until).ToString('dd/MM/yyyy') }
        'security' { T 'hoje: só segurança' }
        default { T 'hoje: normal' }
    }
    # DNS
    $d = $S.Dns
    $name = if ($d.Provider -eq 'custom') { T 'personalizado' } else { T (Get-FriasDnsProviders)[$d.Provider].Name }
    $ui.W.txtDnsState.Text = (T 'hoje: {0}') -f $name
    if ($ui.DnsButtons[$d.Provider]) { $ui.DnsButtons[$d.Provider].IsChecked = $true }
    # recursos
    $ui.W.spFeatures.Children.Clear()
    $states = @{}; foreach ($f in $S.Features) { $states[$f.Id] = $f.State }
    $i = 0
    foreach ($f in Get-FriasFeatureCatalog) {
        $st = $states[$f.Id]
        if ($i++) { [void]$ui.W.spFeatures.Children.Add((New-FriasDivider)) }
        $g = New-Object System.Windows.Controls.Grid; $g.Margin = '0,11'
        foreach ($w in '*', 'Auto') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
        $sp = New-Object System.Windows.Controls.StackPanel
        $head = New-Object System.Windows.Controls.WrapPanel
        [void]$head.Children.Add((New-FriasText $f.Name '#18181B' 13.5 'SemiBold'))
        $chip = switch ($st) {
            'on' { New-FriasChip (T 'ativo') '#16A34A' }
            'pending' { New-FriasChip (T 'reinicie para terminar') '#D97706' }
            'missing' { New-FriasChip (T 'não disponível nesta edição') '#71717A' }
            'unknown' { $null }
            default { New-FriasChip (T 'desligado') '#52525B' }
        }
        if ($chip) { [void]$head.Children.Add($chip) }
        [void]$sp.Children.Add($head)
        $dd = New-FriasText $f.Desc '#71717A' 12.5; $dd.Margin = '0,3,0,0'; [void]$sp.Children.Add($dd)
        [void]$g.Children.Add($sp)
        if ($st -in 'on', 'off') {
            $b = New-Object System.Windows.Controls.Button
            $b.Content = $(if ($st -eq 'on') { T 'Desativar' } else { T 'Ativar' })
            $b.Tag = @{ Id = $f.Id; Enable = ($st -ne 'on'); Name = $f.Name }
            $b.Padding = '14,5'; $b.Margin = '16,0,0,0'; $b.VerticalAlignment = 'Center'
            [System.Windows.Controls.Grid]::SetColumn($b, 1)
            $b.Add_Click({
                    param($s)
                    $global:FriasTmpFeat = $s.Tag
                    $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'feature' -Arg $global:FriasTmpFeat -OnDone { Start-FriasSystemScan } }
                    if ($global:FriasUi.W.chkDryRun.IsChecked) { & $go; return }
                    Show-FriasDialog $s.Tag.Name $(if ($s.Tag.Enable) { T 'Ativar este recurso? Depois é preciso reiniciar o PC.' } else { T 'Desativar este recurso? Depois é preciso reiniciar o PC.' }) -OkText $s.Content -OnOk $go
                })
            [void]$g.Children.Add($b)
        }
        [void]$ui.W.spFeatures.Children.Add($g)
    }
    if (@($S.Features | Where-Object State -eq 'unknown').Count) {
        $w = New-FriasText 'Sem admin não dá para ver nem mudar esses recursos. Abra a ferramenta como administrador.' '#B45309' 12.5; $w.Margin = '0,8,0,4'
        $ui.W.spFeatures.Children.Insert(0, $w)
    }
}
#endregion

#region 77-gui-run.ps1
# ---------------------------------------------------------------------------
# GUI: tela de instalação (etapas e apps andando) e tela de conclusão
# (o que deu certo, o que falhou, reiniciar e apps padrão).
# O worker grava o andamento em Sync.Steps e Sync.Items; o timer lê aqui.
# ---------------------------------------------------------------------------

function Get-FriasRunLook([string]$Status, [switch]$App) {
    switch ($Status) {
        'queue' { @{ G = '○'; C = '#8C8C8C'; T = $(if ($App) { T 'na fila' } else { T 'esperando' }) } }
        'running' { @{ G = '►'; C = '#215DC6'; T = T 'fazendo agora…' } }
        'installing' { @{ G = '►'; C = '#215DC6'; T = T 'instalando…' } }
        'ok' { @{ G = '✓'; C = '#21A121'; T = $(if ($App) { T 'instalado' } else { T 'pronto' }) } }
        'fail' { @{ G = '✗'; C = '#D22F1E'; T = T 'falhou' } }
        'skip' { @{ G = '–'; C = '#8C8C8C'; T = $(if ($App) { T 'já tinha' } else { T 'nada a fazer' }) } }
        'sim' { @{ G = '○'; C = '#8C8C8C'; T = T 'simulado' } }
        default { @{ G = '○'; C = '#8C8C8C'; T = '' } }
    }
}

function New-FriasRunRow([string]$Name, $IconSource, [double]$Width) {
    $g = New-Object System.Windows.Controls.Grid
    $g.Margin = '0,3,12,3'; if ($Width) { $g.Width = $Width }
    foreach ($w in '20', 'Auto', '*', 'Auto') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
    $mark = New-FriasText '○' '#8C8C8C' 13 'Bold'; $mark.VerticalAlignment = 'Center'
    [void]$g.Children.Add($mark)
    if ($IconSource) {
        $img = New-Object System.Windows.Controls.Image; $img.Source = $IconSource; $img.Width = 18; $img.Height = 18; $img.Margin = '0,0,6,0'
        [System.Windows.Controls.Grid]::SetColumn($img, 1); [void]$g.Children.Add($img)
    }
    $n = New-FriasText $Name '#000000' 12.5; $n.TextTrimming = 'CharacterEllipsis'; $n.TextWrapping = 'NoWrap'; $n.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($n, 2); [void]$g.Children.Add($n)
    $st = New-FriasText '' '#8C8C8C' 11.5; $st.Margin = '8,0,0,0'; $st.TextWrapping = 'NoWrap'; $st.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($st, 3); [void]$g.Children.Add($st)
    return @{ Row = $g; Mark = $mark; Status = $st; Last = ''; Name = $Name }
}

function Set-FriasRunRow($Row, [string]$Status, [switch]$App) {
    if ($Row.Last -eq $Status) { return }
    $Row.Last = $Status
    $l = Get-FriasRunLook $Status -App:$App
    $Row.Mark.Text = $l.G; $Row.Mark.Foreground = ConvertTo-FriasBrush $l.C
    $Row.Status.Text = $l.T; $Row.Status.Foreground = ConvertTo-FriasBrush $l.C
}

# Monta a tela. -AppsOnly: só a lista de apps (instalar/tentar de novo).
function Start-FriasRunView {
    param([string[]]$AppIds, [switch]$AppsOnly, [string]$Title)
    $ui = $global:FriasUi
    $ui.RunSteps = @{}; $ui.RunApps = @{}; $ui.RunActive = $true; $ui.RunAppIds = @($AppIds)
    $ui.W.spRunSteps.Children.Clear(); $ui.W.wpRunApps.Children.Clear()
    $ui.W.bdRunDone.Visibility = 'Collapsed'
    $ui.W.txtRunTitle.Text = $(if ($Title) { $Title } else { T 'Aplicando...' })
    $ui.W.txtRunSub.Text = T 'Pode deixar rodando. Dá para acompanhar cada etapa e cada app aqui.'; $ui.W.txtRunSub.Visibility = 'Visible'
    $ui.W.spRunSteps.Parent.Parent.Visibility = $(if ($AppsOnly) { 'Collapsed' } else { 'Visible' })
    if (-not $AppsOnly) {
        foreach ($s in Get-FriasRunSteps) {
            $r = New-FriasRunRow $s.Name $null 0
            [void]$ui.W.spRunSteps.Children.Add($r.Row); $ui.RunSteps[$s.Id] = $r
            Set-FriasRunRow $r 'queue'
        }
    }
    foreach ($id in $AppIds) {
        $t = $ui.AppTiles[$id]
        $src = if ($t -and $t.Img.Visibility -eq 'Visible') { $t.Img.Source } else { $null }
        $r = New-FriasRunRow $(if ($t) { $t.Name } else { $id }) $src 250
        [void]$ui.W.wpRunApps.Children.Add($r.Row); $ui.RunApps[$id] = $r
        Set-FriasRunRow $r 'queue' -App
    }
    if (-not $AppIds) { [void]$ui.W.wpRunApps.Children.Add((New-FriasText 'Nenhum app marcado.' '#8C8C8C' 12.5)) }
    $ui.W.txtRunAppsCount.Text = ''
    Show-FriasRunPage
}

function Show-FriasRunPage {
    $ui = $global:FriasUi
    foreach ($k in $ui.Pages.Keys) { $ui.W[$ui.Pages[$k]].Visibility = 'Collapsed'; $ui.W[$k].IsChecked = $false }
    $ui.W.navMaint.IsChecked = $false
    $ui.W.pageRun.Visibility = 'Visible'
    $ui.W.pageRun.ScrollToTop()
}

function Update-FriasRunView {
    $ui = $global:FriasUi
    if (-not $ui.RunActive) { return }
    $sync = $ui.Sync
    if ($sync.Steps) { foreach ($k in @($sync.Steps.Keys)) { if ($ui.RunSteps[$k]) { Set-FriasRunRow $ui.RunSteps[$k] $sync.Steps[$k] } } }
    if ($sync.Items) {
        foreach ($k in @($sync.Items.Keys)) { if ($ui.RunApps[$k]) { Set-FriasRunRow $ui.RunApps[$k] $sync.Items[$k] -App } }
        $done = @($ui.RunApps.Values | Where-Object { $_.Last -in 'ok', 'skip', 'fail', 'sim' }).Count
        if ($ui.RunApps.Count) { $ui.W.txtRunAppsCount.Text = (T '{0} de {1}') -f $done, $ui.RunApps.Count }
    }
}

# Conclusão: o que deu certo, o que falhou e o que fazer agora
function Show-FriasRunDone([bool]$Dry) {
    $ui = $global:FriasUi
    Update-FriasRunView
    $ui.RunActive = $false
    $sync = $ui.Sync
    $fails = @($ui.RunApps.Keys | Where-Object { $ui.RunApps[$_].Last -eq 'fail' })
    $okApps = @($ui.RunApps.Keys | Where-Object { $ui.RunApps[$_].Last -eq 'ok' })
    $stepFails = @($ui.RunSteps.Keys | Where-Object { $ui.RunSteps[$_].Last -eq 'fail' })
    # o que ficou "esperando" (cancelado no meio) vira pulado
    foreach ($r in @($ui.RunSteps.Values) + @($ui.RunApps.Values)) { if ($r.Last -in 'queue', 'running', 'installing') { Set-FriasRunRow $r 'skip' } }
    $ui.RunFails = $fails
    $ui.W.txtRunSub.Text = ''; $ui.W.txtRunSub.Visibility = 'Collapsed'
    if ($Dry) { foreach ($r in @($ui.RunSteps.Values)) { if ($r.Last -eq 'ok') { Set-FriasRunRow $r 'sim' } } }
    if ($Dry) {
        $ui.W.txtRunTitle.Text = T 'Teste concluído'
        $ui.W.txtRunDone.Text = T 'Modo teste: nada foi mudado no PC.'
        $ui.W.txtRunDoneSub.Text = T 'O Log mostra cada coisa que seria feita. Para aplicar de verdade, desligue o modo teste em Configurações.'
    } elseif ($sync.Cancel) {
        $ui.W.txtRunTitle.Text = T 'Parado no meio'
        $ui.W.txtRunDone.Text = T 'Você parou a execução. O que já foi feito ficou feito, e dá para desfazer em Desfazer.'
        $ui.W.txtRunDoneSub.Text = ''
    } elseif ($fails -or $stepFails) {
        $ui.W.txtRunTitle.Text = T 'Pronto, com alguns problemas'
        $ui.W.txtRunDone.Text = $(if ($fails) { (T '{0} app(s) instalado(s), {1} falharam: {2}.') -f $okApps.Count, $fails.Count, (($fails | ForEach-Object { $ui.RunApps[$_].Name }) -join ', ') } else { T 'Alguma etapa deu erro. O Log mostra o motivo.' })
        $ui.W.txtRunDoneSub.Text = T 'Às vezes é só a internet ou o instalador do fabricante fora do ar. Tente de novo; se continuar, o Log mostra o erro.'
    } else {
        $ui.W.txtRunTitle.Text = T 'Pronto!'
        $ui.W.txtRunDone.Text = $(if ($ui.RunApps.Count) { (T 'Tudo certo: {0} app(s) instalado(s).') -f $okApps.Count } else { T 'Tudo certo.' })
        $ui.W.txtRunDoneSub.Text = T 'O que foi mudado está em Desfazer, com o valor de antes guardado.'
    }
    if ($sync.NeedsRestart -and -not $Dry) {
        $ui.W.txtRunDoneSub.Text = ("$($ui.W.txtRunDoneSub.Text) " + ((T 'Falta reiniciar para terminar ({0}).') -f (@($sync.RestartWhy) -join ', '))).Trim()
    }
    $ui.W.btnRunRestart.Visibility = $(if ($sync.NeedsRestart -and -not $Dry) { 'Visible' } else { 'Collapsed' })
    $ui.W.btnRunRetry.Visibility = $(if ($fails -and -not $Dry) { 'Visible' } else { 'Collapsed' })
    $ui.W.btnRunDefaults.Visibility = $(if ($okApps -and -not $Dry) { 'Visible' } else { 'Collapsed' })
    $ui.W.bdRunDone.Visibility = 'Visible'
    $ui.W.pageRun.ScrollToTop()
}
#endregion

#region 80-gui.ps1
# ---------------------------------------------------------------------------
# GUI WPF: janela sem moldura (WindowChrome), menu no topo, páginas e diálogo
# próprio. O trabalho pesado roda num runspace separado; log e progresso
# voltam por uma hashtable sincronizada. Os ícones dos apps baixam num
# segundo runspace e ficam em cache em StateDir\icons.
# ---------------------------------------------------------------------------

$global:FriasXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Frias.dev PC Setup" Width="1280" Height="820" MinWidth="1180" MinHeight="660"
        WindowStartupLocation="CenterScreen" WindowStyle="None" ResizeMode="CanResize"
        Background="#ECE9D8" Foreground="#000000" UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display"
        FontFamily="Tahoma" FontSize="12.5">
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="30" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>

  <Window.Resources>
    <FontFamily x:Key="Icons">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>
    <FontFamily x:Key="Display">Trebuchet MS, Tahoma</FontFamily>
    <FontFamily x:Key="Mono">Lucida Console, Consolas</FontFamily>

    <!-- cores do tema (inspirado no visual azul clássico) -->
    <LinearGradientBrush x:Key="TitleBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#0997FF" Offset="0"/>
      <GradientStop Color="#0053EE" Offset="0.12"/>
      <GradientStop Color="#0050EE" Offset="0.5"/>
      <GradientStop Color="#066AFF" Offset="0.88"/>
      <GradientStop Color="#0047D6" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="ToolbarBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#FBFAF6" Offset="0"/>
      <GradientStop Color="#EAE7DA" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="ButtonBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#FFFFFF" Offset="0"/>
      <GradientStop Color="#F3F3EE" Offset="0.6"/>
      <GradientStop Color="#D6D0C5" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="ButtonPressBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#E5E4DE" Offset="0"/>
      <GradientStop Color="#E3E2DA" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="GoBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#5FC85B" Offset="0"/>
      <GradientStop Color="#36A532" Offset="0.45"/>
      <GradientStop Color="#2C8E29" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="GoHoverBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#78D873" Offset="0"/>
      <GradientStop Color="#44B840" Offset="0.45"/>
      <GradientStop Color="#35A231" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BoxHeadBrush" StartPoint="0,0" EndPoint="1,0">
      <GradientStop Color="#FFFFFF" Offset="0"/>
      <GradientStop Color="#C6D3F7" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="PageBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#F4F7FE" Offset="0"/>
      <GradientStop Color="#E4EBFB" Offset="1"/>
    </LinearGradientBrush>

    <!-- botão clássico: degradê claro, borda azul-escura, brilho laranja ao passar o mouse -->
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Background" Value="{StaticResource ButtonBrush}"/>
      <Setter Property="BorderBrush" Value="#003C74"/>
      <Setter Property="Padding" Value="14,5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="MinWidth" Value="76"/>
      <Setter Property="HorizontalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="3">
              <Border x:Name="glow" BorderBrush="Transparent" BorderThickness="2" CornerRadius="2">
                <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
              </Border>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="glow" Property="BorderBrush" Value="#F8B330"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="{StaticResource ButtonPressBrush}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="#ACA899"/><Setter TargetName="bd" Property="BorderBrush" Value="#C9C7BA"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- botão verde grande (aplicar) -->
    <Style x:Key="Primary" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontFamily" Value="{StaticResource Display}"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="FontStyle" Value="Italic"/>
      <Setter Property="Padding" Value="24,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{StaticResource GoBrush}" BorderBrush="#1E6B1B" BorderThickness="1" CornerRadius="4,14,14,4">
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center">
                <ContentPresenter.Effect><DropShadowEffect ShadowDepth="1" BlurRadius="2" Opacity="0.6" Color="#0C3A0A"/></ContentPresenter.Effect>
              </ContentPresenter>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{StaticResource GoHoverBrush}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- link azul sublinhado ao passar o mouse -->
    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Foreground" Value="#0B4FC4"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border Background="Transparent" Padding="0,2"><ContentPresenter x:Name="cp" VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#3D85F5"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- botões da barra de título -->
    <Style x:Key="Chrome" TargetType="Button">
      <Setter Property="Width" Value="23"/>
      <Setter Property="Height" Value="23"/>
      <Setter Property="Margin" Value="2,0"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontFamily" Value="{StaticResource Icons}"/>
      <Setter Property="FontSize" Value="9"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" BorderBrush="White" BorderThickness="1" CornerRadius="3">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#5A8CF7" Offset="0"/><GradientStop Color="#2161E8" Offset="1"/></LinearGradientBrush>
              </Border.Background>
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#6FA0FF"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ChromeClose" TargetType="Button" BasedOn="{StaticResource Chrome}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" BorderBrush="White" BorderThickness="1" CornerRadius="3">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#E8806A" Offset="0"/><GradientStop Color="#C4381E" Offset="1"/></LinearGradientBrush>
              </Border.Background>
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#F08A73"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#FFFFFF"/>
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="BorderBrush" Value="#7F9DB9"/>
      <Setter Property="CaretBrush" Value="#000000"/>
      <Setter Property="SelectionBrush" Value="#316AC5"/>
      <Setter Property="Padding" Value="6,0"/>
      <Setter Property="MinHeight" Value="26"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#316AC5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- caixa de marcar clássica: quadrado branco, borda azul, visto verde -->
    <Style x:Key="Check" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Border x:Name="box" Width="14" Height="14" BorderBrush="#1C5180" BorderThickness="1" VerticalAlignment="Center">
                <Border.Background>
                  <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#DCDCD7" Offset="0"/><GradientStop Color="#FFFFFF" Offset="1"/></LinearGradientBrush>
                </Border.Background>
                <TextBlock x:Name="mk" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="10" FontWeight="Bold" Foreground="#21A121" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="#F8B330"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="mk" Property="Visibility" Value="Visible"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- "Switch" vira a mesma caixa de marcar, com o texto do lado -->
    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border x:Name="box" Width="14" Height="14" BorderBrush="#1C5180" BorderThickness="1" VerticalAlignment="Top" Margin="0,2,10,0">
                <Border.Background>
                  <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#DCDCD7" Offset="0"/><GradientStop Color="#FFFFFF" Offset="1"/></LinearGradientBrush>
                </Border.Background>
                <TextBlock x:Name="mk" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="10" FontWeight="Bold" Foreground="#21A121" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter Grid.Column="1" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="#F8B330"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="mk" Property="Visibility" Value="Visible"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- bloco de app: seleção azul-clara com borda azul, como no Explorer clássico -->
    <Style x:Key="Tile" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Border x:Name="bd" Background="#FFFFFF" BorderBrush="#C9D6F2" BorderThickness="1" CornerRadius="3" Padding="10,8">
              <Grid>
                <ContentPresenter VerticalAlignment="Center"/>
                <Border x:Name="box" Width="14" Height="14" BorderBrush="#1C5180" BorderThickness="1" Background="White" HorizontalAlignment="Right" VerticalAlignment="Top">
                  <TextBlock x:Name="mk" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="10" FontWeight="Bold" Foreground="#21A121" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
                </Border>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#F8B330"/><Setter TargetName="bd" Property="Background" Value="#FFFDF5"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#D9E5FB"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#316AC5"/>
                <Setter TargetName="mk" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Row" TargetType="CheckBox" BasedOn="{StaticResource Check}"/>

    <!-- pílula liga/desliga (kits e linguagens): botão que fica afundado e azul quando marcado -->
    <Style x:Key="Pill" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Margin" Value="0,0,6,6"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Border x:Name="bd" Background="{StaticResource ButtonBrush}" BorderBrush="#003C74" BorderThickness="1" CornerRadius="3" Padding="11,5">
              <StackPanel Orientation="Horizontal">
                <TextBlock x:Name="mk" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="10" FontWeight="Bold" VerticalAlignment="Center" Margin="0,0,6,0" Visibility="Collapsed"/>
                <ContentPresenter VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#E59700"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#316AC5"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#0A246A"/>
                <Setter Property="Foreground" Value="#FFFFFF"/>
                <Setter TargetName="mk" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- barra de ferramentas: botão que "levanta" ao passar o mouse e fica afundado quando ativo -->
    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="GroupName" Value="nav"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="3" Padding="9,5" Margin="1,0">
              <StackPanel Orientation="Horizontal">
                <Image x:Name="ic" Source="{TemplateBinding Tag}" Width="16" Height="16" RenderOptions.BitmapScalingMode="NearestNeighbor" VerticalAlignment="Center" Margin="0,0,6,0"/>
                <ContentPresenter VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#FFFFFF"/><Setter TargetName="bd" Property="BorderBrush" Value="#CECEC3"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#E3E2D9"/><Setter TargetName="bd" Property="BorderBrush" Value="#9D9D92"/><Setter Property="FontWeight" Value="Bold"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="NavIcon" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#215DC6"/>
      <Setter Property="GroupName" Value="nav"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontFamily" Value="{StaticResource Icons}"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="3" Width="32" Height="30" Margin="1,0">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#FFFFFF"/><Setter TargetName="bd" Property="BorderBrush" Value="#CECEC3"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#E3E2D9"/><Setter TargetName="bd" Property="BorderBrush" Value="#9D9D92"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- botões segmentados (idioma) -->
    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="11.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="{StaticResource ButtonBrush}" BorderBrush="#003C74" BorderThickness="1" Padding="9,3" Margin="0,0,-1,0">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#E59700"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#316AC5"/><Setter Property="Foreground" Value="#FFFFFF"/><Setter Property="FontWeight" Value="Bold"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- abas clássicas: a ativa fica branca, colada no conteúdo, com faixa laranja em cima -->
    <Style x:Key="Tab" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Margin" Value="0,0,2,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" BorderBrush="#919B9C" BorderThickness="1,1,1,0" CornerRadius="3,3,0,0" Padding="10,4" Margin="0,3,0,0">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#FFFFFF" Offset="0"/><GradientStop Color="#ECEBE6" Offset="1"/></LinearGradientBrush>
              </Border.Background>
              <Grid>
                <Border x:Name="top" Height="3" VerticalAlignment="Top" Margin="-10,-4,-10,0" CornerRadius="3,3,0,0" Background="#FFC83C" Visibility="Collapsed"/>
                <ContentPresenter VerticalAlignment="Center"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="top" Property="Visibility" Value="Visible"/><Setter TargetName="top" Property="Background" Value="#F8B330"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#FFFFFF"/>
                <Setter TargetName="bd" Property="Margin" Value="0,0,0,-1"/>
                <Setter TargetName="bd" Property="Padding" Value="10,6"/>
                <Setter TargetName="top" Property="Visibility" Value="Visible"/>
                <Setter TargetName="top" Property="Margin" Value="-10,-6,-10,0"/>
                <Setter Property="FontWeight" Value="Bold"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Chip" TargetType="RadioButton" BasedOn="{StaticResource Tab}"/>

    <!-- opção redonda clássica, bolinha verde -->
    <Style x:Key="Option" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,20,6"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Grid Width="14" Height="14" VerticalAlignment="Center">
                <Ellipse x:Name="ring" Stroke="#1C5180" StrokeThickness="1">
                  <Ellipse.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#DCDCD7" Offset="0"/><GradientStop Color="#FFFFFF" Offset="1"/></LinearGradientBrush></Ellipse.Fill>
                </Ellipse>
                <Ellipse x:Name="dot" Width="6" Height="6" Fill="#21A121" Visibility="Collapsed"/>
              </Grid>
              <ContentPresenter Margin="7,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ring" Property="Stroke" Value="#F8B330"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="dot" Property="Visibility" Value="Visible"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ponto de partida (perfil) -->
    <Style x:Key="PresetCard" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="GroupName" Value="preset"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="#FFFFFF" BorderBrush="#C9D6F2" BorderThickness="1" CornerRadius="3" Padding="12,10" Margin="0,0,0,6">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <Grid Width="14" Height="14" VerticalAlignment="Top" Margin="0,2,12,0">
                  <Ellipse x:Name="ring" Stroke="#1C5180" StrokeThickness="1" Fill="White"/>
                  <Ellipse x:Name="dot" Width="6" Height="6" Fill="#21A121" Visibility="Collapsed"/>
                </Grid>
                <ContentPresenter Grid.Column="1"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#F8B330"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#D9E5FB"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#316AC5"/>
                <Setter TargetName="dot" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- barra de rolagem azul clássica -->
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="15"/>
      <Setter Property="MinWidth" Value="15"/>
      <Setter Property="Background" Value="#F4F3EE"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Border Background="#F4F3EE">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.Thumb>
                  <Thumb><Thumb.Template><ControlTemplate TargetType="Thumb">
                    <Border CornerRadius="3" BorderBrush="#9EB4E6" BorderThickness="1" Margin="1,1">
                      <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#C9D8FC" Offset="0"/><GradientStop Color="#B6CAF8" Offset="1"/></LinearGradientBrush></Border.Background>
                    </Border>
                  </ControlTemplate></Thumb.Template></Thumb>
                </Track.Thumb>
              </Track>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="15"/>
          <Setter Property="MinHeight" Value="15"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Border Background="#F4F3EE">
                  <Track x:Name="PART_Track">
                    <Track.Thumb>
                      <Thumb><Thumb.Template><ControlTemplate TargetType="Thumb">
                        <Border CornerRadius="3" BorderBrush="#9EB4E6" BorderThickness="1" Margin="1,1">
                          <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#C9D8FC" Offset="0"/><GradientStop Color="#B6CAF8" Offset="1"/></LinearGradientBrush></Border.Background>
                        </Border>
                      </ControlTemplate></Thumb.Template></Thumb>
                    </Track.Thumb>
                  </Track>
                </Border>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="#FFFFE1"/>
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="BorderBrush" Value="#000000"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="6,3"/>
    </Style>

    <Style TargetType="ListBox">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Foreground" Value="#000000"/>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="bd" Padding="8,4" Background="Transparent"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#EEF3FD"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="bd" Property="Background" Value="#316AC5"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- barra de progresso de blocos verdes -->
    <Style TargetType="ProgressBar">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border x:Name="PART_Track" Background="Transparent"/>
              <Border x:Name="PART_Indicator" HorizontalAlignment="Left">
                <Border.Background>
                  <VisualBrush TileMode="Tile" Viewport="0,0,10,4" ViewportUnits="Absolute">
                    <VisualBrush.Visual>
                      <Grid Width="10" Height="4"><Rectangle Width="8" Height="4" Fill="#2FB82B" HorizontalAlignment="Left"/></Grid>
                    </VisualBrush.Visual>
                  </VisualBrush>
                </Border.Background>
              </Border>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- caixa de seção, como os painéis de tarefas clássicos -->
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#FFFFFF"/>
      <Setter Property="BorderBrush" Value="#B9C9EF"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="4"/>
      <Setter Property="Padding" Value="16,14"/>
      <Setter Property="Margin" Value="0,0,0,12"/>
    </Style>
    <Style x:Key="Box" TargetType="Border">
      <Setter Property="Background" Value="#FFFFE1"/>
      <Setter Property="BorderBrush" Value="#E2C822"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="3"/>
    </Style>
    <Style x:Key="H1" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="{StaticResource Display}"/>
      <Setter Property="FontSize" Value="23"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Foreground" Value="#003399"/>
    </Style>
    <Style x:Key="Sub" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Foreground" Value="#4D4D4D"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,4,0,16"/>
      <Setter Property="HorizontalAlignment" Value="Left"/>
    </Style>
    <Style x:Key="H2" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="{StaticResource Display}"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Foreground" Value="#215DC6"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="FontSize" Value="11.5"/>
      <Setter Property="Foreground" Value="#7A7A7A"/>
      <Setter Property="Margin" Value="10,14,0,4"/>
    </Style>
    <Style x:Key="Muted" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Foreground" Value="#5A5A5A"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
  </Window.Resources>

  <Border x:Name="root" BorderBrush="#0831D9" BorderThickness="3,0,3,3">
    <Grid>
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="30"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

        <!-- ===================== BARRA DE TÍTULO ===================== -->
        <Border Grid.Row="0" Background="{StaticResource TitleBrush}" Margin="-3,0">
          <DockPanel>
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,6,0">
              <Button x:Name="btnMin" Style="{StaticResource Chrome}" Content="&#xE921;"/>
              <Button x:Name="btnMax" Style="{StaticResource Chrome}" Content="&#xE922;"/>
              <Button x:Name="btnClose" Style="{StaticResource ChromeClose}" Content="&#xE8BB;"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="9,0,0,0">
              <Border Width="18" Height="18" CornerRadius="4" Background="#FFFFFF" Margin="0,0,7,0">
                <TextBlock Text="f" FontFamily="Trebuchet MS" FontWeight="Bold" FontStyle="Italic" FontSize="14" Foreground="#0B4FC4" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-2,0,0"/>
              </Border>
              <TextBlock Text="frias.dev setup" FontFamily="Trebuchet MS" FontWeight="Bold" FontSize="13.5" Foreground="White" VerticalAlignment="Center">
                <TextBlock.Effect><DropShadowEffect ShadowDepth="1" BlurRadius="1" Opacity="0.7" Color="#0A1C5A"/></TextBlock.Effect>
              </TextBlock>
            </StackPanel>
          </DockPanel>
        </Border>

        <!-- ===================== BARRA DE FERRAMENTAS ===================== -->
        <Border Grid.Row="1" Background="{StaticResource ToolbarBrush}" BorderBrush="#C5C2B2" BorderThickness="0,0,0,1" Padding="10,5">
          <DockPanel>
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
              <RadioButton x:Name="navUndo" Style="{StaticResource NavIcon}" Content="&#xE7A7;" ToolTip="Desfazer"/>
              <RadioButton x:Name="navLog" Style="{StaticResource NavIcon}" Content="&#xE81C;" ToolTip="Log"/>
              <RadioButton x:Name="navSettings" Style="{StaticResource NavIcon}" Content="&#xE713;" ToolTip="Configurações"/>
              <StackPanel Orientation="Horizontal" Margin="10,0,0,0" VerticalAlignment="Center">
                <RadioButton x:Name="rbLangPt" Style="{StaticResource Seg}" GroupName="lang" Content="PT"/>
                <RadioButton x:Name="rbLangEn" Style="{StaticResource Seg}" GroupName="lang" Content="EN"/>
              </StackPanel>
            </StackPanel>
            <WrapPanel VerticalAlignment="Center">
              <RadioButton x:Name="navHome"    Style="{StaticResource Nav}" Content="Início" IsChecked="True"/>
              <RadioButton x:Name="navApps"    Style="{StaticResource Nav}" Content="Apps"/>
              <RadioButton x:Name="navTweaks"  Style="{StaticResource Nav}" Content="Ajustes"/>
              <RadioButton x:Name="navBloat"   Style="{StaticResource Nav}" Content="Apps de fábrica"/>

              <RadioButton x:Name="navSystem"  Style="{StaticResource Nav}" Content="Sistema"/>
              <RadioButton x:Name="navDev"     Style="{StaticResource Nav}" Content="Pra dev"/>
              <Border Width="1" Height="22" Background="#C5C2B2" Margin="6,0"/>
              <RadioButton x:Name="navMaint"   Style="{StaticResource Nav}" GroupName="navmaint" Content="Manutenção ▾"/>
              <RadioButton x:Name="navStartup" Style="{StaticResource Nav}" Content="Inicialização" Visibility="Collapsed"/>
              <RadioButton x:Name="navDiag"    Style="{StaticResource Nav}" Content="Diagnóstico" Visibility="Collapsed"/>
              <RadioButton x:Name="navReport"  Style="{StaticResource Nav}" Content="Antes e depois" Visibility="Collapsed"/>
            </WrapPanel>
            <TextBlock x:Name="txtCrumb" Visibility="Collapsed"/>
          </DockPanel>
        </Border>
        <Border Grid.Row="2" Background="{StaticResource PageBrush}"/>
        <Grid Grid.Row="2" Margin="28,18,16,0">
          <!-- INÍCIO: duas colunas -->
          <ScrollViewer x:Name="pageHome" VerticalScrollBarVisibility="Auto">
            <Grid Margin="0,0,20,28">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="48"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <StackPanel Grid.Column="0">
                <TextBlock Text="Pra que você usa esse PC?" Style="{StaticResource H1}"/>
                <TextBlock Style="{StaticResource Sub}" Text="Escolha um ponto de partida. Ele só marca as opções nas outras telas, e nada muda até você clicar em Aplicar."/>
                <StackPanel x:Name="wpPresets"/>
              </StackPanel>
              <StackPanel Grid.Column="2" Margin="0,6,0,0">
                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <TextBlock Text="Primeiros passos" Style="{StaticResource H2}"/>
                    <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,10" Text="O que todo PC recém-formatado precisa. Roda antes dos apps, quando você clicar em Aplicar."/>
                    <CheckBox x:Name="chkWU" Style="{StaticResource Switch}" Margin="0,0,0,8">
                      <StackPanel>
                        <TextBlock Text="Atualizar o Windows e os drivers" FontWeight="Bold"/>
                        <TextBlock Style="{StaticResource Muted}" Text="Pode levar de 10 a 40 minutos na primeira vez."/>
                      </StackPanel>
                    </CheckBox>
                    <CheckBox x:Name="chkClock" Style="{StaticResource Switch}" Margin="0,0,0,8"><TextBlock Text="Fuso e relógio no automático"/></CheckBox>
                    <CheckBox x:Name="chkAbnt2" Style="{StaticResource Switch}" Margin="0,0,0,10"><TextBlock Text="Teclado ABNT2 (com ç) como padrão"/></CheckBox>
                    <Grid Margin="0,0,0,10">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="200"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                      <TextBlock Text="Nome do PC" VerticalAlignment="Center" Margin="0,0,10,0"/>
                      <TextBox x:Name="txtPcName" Grid.Column="1"/>
                      <TextBlock x:Name="txtPcNameHint" Grid.Column="2" Style="{StaticResource Muted}" FontSize="11.5" VerticalAlignment="Center" Margin="10,0,0,0"/>
                    </Grid>
                    <WrapPanel>
                      <TextBlock Text="Tema do Windows:" VerticalAlignment="Center" Margin="0,0,12,6"/>
                      <RadioButton x:Name="rbThemeKeep" Style="{StaticResource Option}" GroupName="theme" Content="Não mexer" IsChecked="True"/>
                      <RadioButton x:Name="rbThemeLight" Style="{StaticResource Option}" GroupName="theme" Content="Claro"/>
                      <RadioButton x:Name="rbThemeDark" Style="{StaticResource Option}" GroupName="theme" Content="Escuro"/>
                    </WrapPanel>
                  </StackPanel>
                </Border>

                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <DockPanel Margin="0,0,0,14">
                      <Button x:Name="btnHomeDiag" DockPanel.Dock="Right" Style="{StaticResource Link}" Content="Ver diagnóstico" Visibility="Collapsed"/>
                      <TextBlock Text="Esse PC agora" Style="{StaticResource H2}"/>
                    </DockPanel>
                    <StackPanel x:Name="ugStats"/>
                  </StackPanel>
                </Border>


                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <TextBlock Text="Compartilhar o setup" Style="{StaticResource H2}"/>
                    <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,12" Text="Gera um comando com tudo que você marcou. Quem colar no PowerShell abre a ferramenta com as mesmas opções marcadas, e nada é aplicado sem confirmar. Serve também para levar para outro PC."/>
                    <WrapPanel>
                      <Button x:Name="btnShareCopy" Content="Copiar comando" Margin="0,0,8,8"/>
                      <Button x:Name="btnSharePaste" Content="Colar código ou link" Margin="0,0,8,8"/>
                      <Button x:Name="btnExport" Style="{StaticResource Link}" Content="Salvar em arquivo" Margin="8,0,14,8"/>
                      <Button x:Name="btnImport" Style="{StaticResource Link}" Content="Abrir arquivo" Margin="0,0,0,8"/>
                    </WrapPanel>
                  </StackPanel>
                </Border>
              </StackPanel>
            </Grid>
          </ScrollViewer>
          <!-- INSTALANDO / CONCLUSÃO -->
          <ScrollViewer x:Name="pageRun" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,20,28">
              <TextBlock x:Name="txtRunTitle" Text="Aplicando..." Style="{StaticResource H1}"/>
              <TextBlock x:Name="txtRunSub" Style="{StaticResource Sub}" Text="Pode deixar rodando. Dá para acompanhar cada etapa e cada app aqui."/>
              <Border x:Name="bdRunDone" Style="{StaticResource Box}" Padding="16,14" Margin="0,0,0,14" Visibility="Collapsed">
                <StackPanel>
                  <TextBlock x:Name="txtRunDone" FontWeight="Bold" FontSize="13.5" TextWrapping="Wrap"/>
                  <TextBlock x:Name="txtRunDoneSub" Margin="0,4,0,12" TextWrapping="Wrap" Foreground="#4D4D4D"/>
                  <WrapPanel>
                    <Button x:Name="btnRunRestart" Content="Reiniciar agora" FontWeight="Bold" Margin="0,0,8,8"/>
                    <Button x:Name="btnRunRetry" Content="Tentar de novo os que falharam" Margin="0,0,8,8"/>
                    <Button x:Name="btnRunDefaults" Content="Escolher navegador e apps padrão" Margin="0,0,8,8"/>
                    <Button x:Name="btnRunReport" Style="{StaticResource Link}" Content="Ver o relatório completo" Margin="8,0,14,8"/>
                    <Button x:Name="btnRunLog" Style="{StaticResource Link}" Content="Ver o log" Margin="0,0,0,8"/>
                  </WrapPanel>
                </StackPanel>
              </Border>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="340"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <Border Style="{StaticResource Card}" VerticalAlignment="Top">
                  <StackPanel>
                    <TextBlock Text="Etapas" Style="{StaticResource H2}" Margin="0,0,0,8"/>
                    <StackPanel x:Name="spRunSteps"/>
                  </StackPanel>
                </Border>
                <Border Grid.Column="2" Style="{StaticResource Card}" VerticalAlignment="Top">
                  <StackPanel>
                    <DockPanel Margin="0,0,0,8">
                      <TextBlock x:Name="txtRunAppsCount" DockPanel.Dock="Right" Foreground="#4D4D4D"/>
                      <TextBlock Text="Apps" Style="{StaticResource H2}"/>
                    </DockPanel>
                    <WrapPanel x:Name="wpRunApps"/>
                  </StackPanel>
                </Border>
              </Grid>
            </StackPanel>
          </ScrollViewer>

          <!-- DIAGNÓSTICO -->
          <ScrollViewer x:Name="pageDiag" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel>
              <DockPanel Margin="0,0,20,0">
                <Button x:Name="btnDiagRun" DockPanel.Dock="Right" Content="Medir de novo" VerticalAlignment="Top"/>
                <TextBlock Text="Diagnóstico" Style="{StaticResource H1}"/>
              </DockPanel>
              <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,10" Text="O que está pesando nesse PC agora. Aqui é só leitura: o botão de cada item só marca o ajuste certo."/>
              <WrapPanel x:Name="wpDiagSummary" Margin="0,0,0,16"/>
            </StackPanel>
            
              <StackPanel Margin="0,0,20,28">
                <StackPanel x:Name="spDiagChart"/>
            <Border Style="{StaticResource Card}">
              <StackPanel>
                <CheckBox x:Name="chkFocus" Style="{StaticResource Switch}">
                  <StackPanel>
                    <TextBlock x:Name="txtFocusTitle" Text="Modo Foco" Style="{StaticResource H2}"/>
                    <TextBlock x:Name="txtFocusSub" Style="{StaticResource Muted}" Margin="0,3,0,0" Text="Fecha o que roda em segundo plano enquanto você joga ou renderiza. Desligou, volta tudo."/>
                  </StackPanel>
                </CheckBox>
                <WrapPanel x:Name="wpFocusOpts" Margin="0,12,0,0"/>
              </StackPanel>
            </Border>
                <StackPanel x:Name="spDiag"/>
              </StackPanel>

          </StackPanel></ScrollViewer>

          <!-- APPS -->
          <ScrollViewer x:Name="pageApps" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel Margin="0,0,20,0">
              <DockPanel>
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
                  <Button x:Name="btnAppsUninstall" Content="Desinstalar"/>
                  <Button x:Name="btnAppsUpdate" Content="Atualizar" Margin="8,0,0,0"/>
                  <Button x:Name="btnAppsInstall" Content="Instalar agora" Margin="8,0,0,0"/>
                </StackPanel>
                <StackPanel>
                  <TextBlock Text="Apps" Style="{StaticResource H1}"/>
                  <TextBlock x:Name="txtAppsSub" Style="{StaticResource Muted}" Margin="0,4,0,0" Text="Marque o que quer instalar."/>
                </StackPanel>
              </DockPanel>
              <Border x:Name="bdGpu" Style="{StaticResource Box}" Padding="14,10" Margin="0,16,0,0" Visibility="Collapsed">
                <DockPanel>
                  <Image x:Name="imgGpu" DockPanel.Dock="Left" Width="32" Height="32" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="NearestNeighbor"/>
                  <Button x:Name="btnGpu" DockPanel.Dock="Right" VerticalAlignment="Center" Margin="12,0,0,0"/>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock x:Name="txtGpu" FontWeight="SemiBold" FontSize="13"/>
                    <TextBlock x:Name="txtGpuSub" Style="{StaticResource Muted}" Margin="0,2,0,0"/>
                  </StackPanel>
                </DockPanel>
              </Border>
              <StackPanel Margin="0,20,0,0">
                <DockPanel>
                  <TextBlock x:Name="txtKitsSel" DockPanel.Dock="Right" Foreground="#71717A" FontSize="12.5" VerticalAlignment="Bottom"/>
                  <TextBlock Text="Kits prontos" Style="{StaticResource H2}"/>
                </DockPanel>
                <TextBlock Style="{StaticResource Muted}" Margin="0,2,0,12" Text="Escolha um ou mais. Cada kit marca os apps dele; clicar de novo desmarca."/>
                <WrapPanel x:Name="wpKits"/>
              </StackPanel>
              <DockPanel Margin="0,12,0,0">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                  <CheckBox x:Name="chkInstalledOnly" Style="{StaticResource Check}" Margin="16,0,0,0"><TextBlock Text="Só os instalados" FontSize="12.5"/></CheckBox>
                  <CheckBox x:Name="chkFossOnly" Style="{StaticResource Check}" Margin="16,0,0,0"><TextBlock Text="Só código aberto" FontSize="12.5"/></CheckBox>
                </StackPanel>
                <Grid>
                  <TextBox x:Name="txtAppSearch" Padding="32,0,10,0" Height="36" VerticalAlignment="Center"/><TextBlock x:Name="txtSearchHint" Text="Buscar: chrome, obs, vscode…" Foreground="#A1A1AA" VerticalAlignment="Center" Margin="34,0,0,0" IsHitTestVisible="False"/>
                  <TextBlock Text="&#xE721;" FontFamily="{StaticResource Icons}" Foreground="#A1A1AA" VerticalAlignment="Center" Margin="11,0,0,0" IsHitTestVisible="False"/>
                </Grid>
              </DockPanel>
              <DockPanel Margin="0,10,0,0">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                  <Button x:Name="btnAppsSelectUpdates" Style="{StaticResource Link}" Foreground="#2563EB" Margin="0,0,14,0" Visibility="Collapsed"/>
                  <Button x:Name="btnAppsUpgrade" Style="{StaticResource Link}" Content="Atualizar tudo" Margin="0,0,14,0"/>
                  <Button x:Name="btnAppsNone" Style="{StaticResource Link}" Content="Desmarcar tudo"/>
                </StackPanel>
                <TextBlock x:Name="txtAppsUpdInfo" Foreground="#A1A1AA" FontSize="12" VerticalAlignment="Center"/>
              </DockPanel>
              <Border BorderBrush="#919B9C" BorderThickness="0,0,0,1" Margin="0,12,0,0">
                <WrapPanel x:Name="wpAppCats"/>
              </Border>
            </StackPanel>
            <StackPanel x:Name="spApps" Margin="0,8,20,28"/>
          </StackPanel></ScrollViewer>

          <!-- AJUSTES (tweaks) -->
          <ScrollViewer x:Name="pageTweaks" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel Margin="0,0,20,0">
              <DockPanel>
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
                  <Button x:Name="btnTweakSafe" Content="Marcar os seguros"/>
                  <Button x:Name="btnTweakNone" Content="Desmarcar tudo" Margin="8,0,0,0"/>
                </StackPanel>
                <TextBlock Text="Ajustes" Style="{StaticResource H1}"/>
              </DockPanel>
              <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,14" Text="Cada ajuste guarda como estava antes, então dá para desfazer um por um."/>
              <Border BorderBrush="#919B9C" BorderThickness="0,0,0,1">
                <StackPanel Orientation="Horizontal">
                  <RadioButton x:Name="rbLvAll" Style="{StaticResource Tab}" GroupName="lv" Content="Todos" IsChecked="True"/>
                  <RadioButton x:Name="rbLvSafe" Style="{StaticResource Tab}" GroupName="lv" Content="Seguros"/>
                  <RadioButton x:Name="rbLvAdv" Style="{StaticResource Tab}" GroupName="lv" Content="Avançados"/>
                  <RadioButton x:Name="rbLvAgg" Style="{StaticResource Tab}" GroupName="lv" Content="Agressivos"/>
                </StackPanel>
              </Border>
            </StackPanel>
            <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="0"/></Grid.ColumnDefinitions><StackPanel x:Name="spTweaks" Margin="0,0,20,28"/></Grid>
          </StackPanel></ScrollViewer>

          <!-- APPS DE FÁBRICA -->
          <DockPanel x:Name="pageBloat" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Apps de fábrica" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Apps que vieram com o Windows. O que estiver em &quot;Nunca remover&quot; fica, mesmo se você marcar."/>
            </StackPanel>
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="40"/><ColumnDefinition Width="280"/></Grid.ColumnDefinitions>
              <ScrollViewer Grid.Column="0" VerticalScrollBarVisibility="Auto">
                <StackPanel Margin="0,0,8,28">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Os de sempre" Style="{StaticResource H2}" Margin="0,0,0,10"/>
                      <WrapPanel x:Name="wpBloat"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Outros apps da Store nesse PC" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,10" Text="Só marque o que você reconhece."/>
                      <WrapPanel x:Name="wpBloatOther"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </ScrollViewer>
              <StackPanel Grid.Column="2" Margin="0,0,20,0">
                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <TextBlock Text="Nunca remover" Style="{StaticResource H2}"/>
                    <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,10" Text="Um nome por linha. Aceita *."/>
                    <TextBox x:Name="txtNeverRemove" Height="260" Padding="10,8" VerticalContentAlignment="Top" AcceptsReturn="True" VerticalScrollBarVisibility="Auto" FontFamily="{StaticResource Mono}" FontSize="11.5"/>
                    <CheckBox x:Name="chkDeprovision" Style="{StaticResource Switch}" Margin="0,14,0,0">
                      <TextBlock Text="Remover também para contas novas" TextWrapping="Wrap" FontSize="12.5"/>
                    </CheckBox>
                    <TextBlock Style="{StaticResource Muted}" Margin="0,14,0,0" Foreground="#B45309" Text="Remover não tem desfazer. Se precisar de volta, é só baixar na Microsoft Store."/>
                  </StackPanel>
                </Border>
              </StackPanel>
            </Grid>
          </DockPanel>

          <!-- INICIALIZAÇÃO -->
          <ScrollViewer x:Name="pageStartup" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel>
              <TextBlock Text="Inicialização" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="O que abre junto com o Windows. Desligar aqui é igual ao Gerenciador de Tarefas: dá para religar quando quiser."/>
            </StackPanel>
            
              <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="0"/></Grid.ColumnDefinitions><StackPanel Margin="0,0,20,28">
                <StackPanel x:Name="spStartupChart"/>
                <Border Style="{StaticResource Card}" Padding="0,4,0,0"><StackPanel x:Name="spStartup"/></Border>
              </StackPanel></Grid>

          </StackPanel></ScrollViewer>

          <!-- PRA DEV -->
          <ScrollViewer x:Name="pageDev" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel>
              <TextBlock Text="Pra dev" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Escolha suas linguagens e a ferramenta cuida do resto: instala o que falta, limpa cache e tira as pastas certas do antivírus."/>
            </StackPanel>
            
              <StackPanel Margin="0,0,20,28">
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="Com o que você programa?" Style="{StaticResource H2}"/>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,14" Text="Marque quantas quiser. Cada uma marca os apps dela em Apps, a limpeza do cache dela e as pastas que o antivírus pode pular."/>
                  <WrapPanel x:Name="wpStacks"/>
                  <StackPanel x:Name="spStacksFound" Orientation="Horizontal" Margin="0,4,0,0" Visibility="Collapsed">
                    <TextBlock x:Name="txtStacksFound" Foreground="#71717A" FontSize="12.5" VerticalAlignment="Center"/>
                    <Button x:Name="btnStacksFound" Style="{StaticResource Link}" Foreground="#2563EB" Content="Marcar essas" Margin="10,0,0,0"/>
                  </StackPanel>
                </StackPanel>
              </Border>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="48"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <CheckBox x:Name="chkWsl" Style="{StaticResource Switch}">
                        <StackPanel><TextBlock Text="Limitar a RAM do WSL e do Docker" Style="{StaticResource H2}"/><TextBlock Style="{StaticResource Muted}" Margin="0,3,0,0" Text="Sem limite, a VM pega até metade da memória. Isso grava o .wslconfig."/></StackPanel>
                      </CheckBox>
                      <Grid Margin="0,16,0,0">
                        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/></Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0"><TextBlock Style="{StaticResource Muted}" Text="RAM (GB)" Margin="0,0,0,6"/><TextBox x:Name="txtWslMem"/></StackPanel>
                        <StackPanel Grid.Column="2"><TextBlock Style="{StaticResource Muted}" Text="CPUs" Margin="0,0,0,6"/><TextBox x:Name="txtWslCpu"/></StackPanel>
                        <StackPanel Grid.Column="4"><TextBlock Style="{StaticResource Muted}" Text="Swap (GB)" Margin="0,0,0,6"/><TextBox x:Name="txtWslSwap"/></StackPanel>
                        <StackPanel Grid.Column="6"><TextBlock Style="{StaticResource Muted}" Text="Desliga em (s)" Margin="0,0,0,6"/><TextBox x:Name="txtWslIdle"/></StackPanel>
                      </Grid>
                      <TextBlock Style="{StaticResource Muted}" Text="Devolver RAM pro Windows" Margin="0,16,0,8"/>
                      <WrapPanel>
                        <RadioButton x:Name="rbReclaimDrop" Style="{StaticResource Option}" GroupName="reclaim" Content="na hora (dropCache)" IsChecked="True"/>
                        <RadioButton x:Name="rbReclaimGradual" Style="{StaticResource Option}" GroupName="reclaim" Content="aos poucos"/>
                        <RadioButton x:Name="rbReclaimOff" Style="{StaticResource Option}" GroupName="reclaim" Content="não devolver"/>
                      </WrapPanel>
                      <CheckBox x:Name="chkWslSparse" Style="{StaticResource Switch}" Margin="0,12,0,0"><TextBlock Text="Disco que encolhe sozinho (sparse)" FontSize="12.5"/></CheckBox>
                      <CheckBox x:Name="chkWslShutdown" Style="{StaticResource Switch}" Margin="0,10,0,0"><TextBlock Text="Reiniciar o WSL no fim (fecha Docker e distros)" FontSize="12.5"/></CheckBox>
                      <TextBlock Style="{StaticResource Muted}" Text="Como está hoje" Margin="0,16,0,6"/>
                      <TextBox x:Name="txtWslCurrent" IsReadOnly="True" Height="120" Padding="10,8" VerticalContentAlignment="Top" FontFamily="{StaticResource Mono}" FontSize="11.5" VerticalScrollBarVisibility="Auto" Foreground="#52525B" Background="#FAFAFA"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Discos do Docker e do WSL" Style="{StaticResource H2}"/>
                      <TextBlock x:Name="txtDockerDisks" FontFamily="{StaticResource Mono}" FontSize="11.5" Foreground="#52525B" Margin="0,10,0,0" TextWrapping="Wrap" Text="..."/>
                      <CheckBox x:Name="chkCompact" Style="{StaticResource Switch}" Margin="0,14,0,0"><TextBlock Text="Compactar os discos (fecha Docker e WSL)" FontSize="12.5"/></CheckBox>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,12,0,10" Text="Pra mudar o disco de lugar sem perder imagens: Docker Desktop › Settings › Resources › Advanced › Disk image location."/>
                      <Button x:Name="btnDockerSettings" Content="Abrir o Docker Desktop" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
                <StackPanel Grid.Column="2">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <DockPanel>
                        <Button x:Name="btnMeasure" DockPanel.Dock="Right" Content="Medir tamanhos" VerticalAlignment="Top"/>
                        <StackPanel><TextBlock Text="Limpeza" Style="{StaticResource H2}"/><TextBlock Style="{StaticResource Muted}" Margin="0,3,0,0" Text="Cache e temporários. Apagou, não volta."/></StackPanel>
                      </DockPanel>
                      <StackPanel x:Name="spDiskBar" Margin="0,16,0,4"/>
                      <StackPanel x:Name="spCleanup" Margin="0,4,0,0"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Pastas que o antivírus ignora" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,10" Text="Deixa npm install, go build e Docker bem mais rápidos. Só código e cache, nunca Downloads."/>
                      <Border Style="{StaticResource Box}" Padding="4">
                        <ListBox x:Name="lbExcl" Height="150" FontFamily="{StaticResource Mono}" FontSize="11.5"/>
                      </Border>
                      <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
                        <Button x:Name="btnExclAdd" Content="Adicionar pasta"/>
                        <Button x:Name="btnExclRemove" Content="Tirar da lista" Margin="8,0,0,0"/>
                      </StackPanel>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </Grid>
              </StackPanel>

          </StackPanel></ScrollViewer>

          <!-- SISTEMA -->
          <ScrollViewer x:Name="pageSystem" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,20,28">
              <TextBlock Text="Sistema" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Atualizações, DNS, recursos do Windows e reparos."/>
              <TextBlock x:Name="txtSysState" Foreground="#A1A1AA" FontSize="12" Margin="0,-12,0,10"/>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="48"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <DockPanel>
                        <TextBlock x:Name="txtUpdState" DockPanel.Dock="Right" Foreground="#71717A" FontSize="12"/>
                        <TextBlock Text="Windows Update" Style="{StaticResource H2}"/>
                      </DockPanel>
                      <WrapPanel Margin="0,14,0,0">
                        <RadioButton x:Name="rbUpdDefault" Style="{StaticResource Option}" GroupName="upd" Content="Normal" IsChecked="True"/>
                        <RadioButton x:Name="rbUpdSecurity" Style="{StaticResource Option}" GroupName="upd" Content="Só segurança"/>
                        <RadioButton x:Name="rbUpdPause" Style="{StaticResource Option}" GroupName="upd" Content="Pausar 5 semanas"/>
                      </WrapPanel>
                      <TextBlock x:Name="txtUpdDesc" Style="{StaticResource Muted}" Margin="0,4,0,12"/>
                      <Button x:Name="btnUpdApply" Content="Usar essa opção" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <DockPanel>
                        <TextBlock x:Name="txtDnsState" DockPanel.Dock="Right" Foreground="#71717A" FontSize="12"/>
                        <TextBlock Text="DNS" Style="{StaticResource H2}"/>
                      </DockPanel>
                      <WrapPanel x:Name="wpDns" Margin="0,14,0,0"/>
                      <TextBlock x:Name="txtDnsDesc" Style="{StaticResource Muted}" Margin="0,4,0,12"/>
                      <Button x:Name="btnDnsApply" Content="Usar esse DNS" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Reparos" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,4" Text="Consertos comuns do Windows. Não mexem nos seus arquivos nem nas suas configurações."/>
                      <StackPanel x:Name="spFixes"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
                <StackPanel Grid.Column="2">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Recursos do Windows" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,4" Text="Ligar ou desligar pede reinício. Dá para voltar em Desfazer."/>
                      <StackPanel x:Name="spFeatures"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Atalhos do Windows" Style="{StaticResource H2}" Margin="0,0,0,10"/>
                      <WrapPanel x:Name="wpPanels"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </Grid>
            </StackPanel>
          </ScrollViewer>

          <!-- ANTES E DEPOIS -->
          <ScrollViewer x:Name="pageReport" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel Margin="0,0,20,0">
              <TextBlock Text="Antes e depois" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,14" Text="Compara o PC antes e depois do que você aplicou. O número que mais importa vem depois de reiniciar."/>
              <WrapPanel Margin="0,0,0,8">
                <Button x:Name="btnCompare" Content="Comparar com agora" Margin="0,0,8,8"/>
                <Button x:Name="btnBaseline" Content="Guardar o estado de agora" Margin="0,0,8,8"/>
                <Button x:Name="btnPostReboot" Content="Medir depois de reiniciar" Margin="0,0,8,8"/>
                <Button x:Name="btnShowPost" Content="Ver a medição pós-reinício" Margin="0,0,8,8" Visibility="Collapsed"/>
                <Button x:Name="btnOpenReports" Style="{StaticResource Link}" Content="Abrir a pasta dos relatórios" Margin="6,0,0,8"/>
              </WrapPanel>
            </StackPanel>
            
              <StackPanel Margin="0,0,20,28">
                <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="0"/></Grid.ColumnDefinitions><StackPanel x:Name="spReportChart"/></Grid>
                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <TextBlock Text="Detalhes" Style="{StaticResource H2}" Margin="0,0,0,10"/>
                    <TextBox x:Name="txtReport" IsReadOnly="True" VerticalContentAlignment="Top" Background="#FAFAFA" FontFamily="{StaticResource Mono}" FontSize="12" MinHeight="160"
                             HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap" Padding="14,12" Foreground="#3F3F46"
                             Text="Ainda não tem comparação. Aplique alguma coisa ou clique em Comparar com agora."/>
                  </StackPanel>
                </Border>
              </StackPanel>

          </StackPanel></ScrollViewer>

          <!-- DESFAZER -->
          <DockPanel x:Name="pageUndo" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top" Margin="0,0,20,0">
              <DockPanel>
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
                  <Button x:Name="btnUndoSel" Content="Desfazer os marcados"/>
                  <Button x:Name="btnUndoAll" Content="Desfazer tudo" Margin="8,0,0,0"/>
                </StackPanel>
                <TextBlock Text="Desfazer" Style="{StaticResource H1}"/>
              </DockPanel>
              <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,8" Text="Tudo que foi aplicado, com o valor de antes guardado."/>
              <Button x:Name="btnRestoreUi" Style="{StaticResource Link}" Content="Abrir a Restauração do Sistema do Windows" HorizontalAlignment="Left" Margin="0,0,0,16"/>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="0"/></Grid.ColumnDefinitions><Border Style="{StaticResource Card}" Margin="0,0,20,28" Padding="0,6,0,0" VerticalAlignment="Top"><StackPanel x:Name="spUndo"/></Border></Grid>
            </ScrollViewer>
          </DockPanel>

          <!-- LOG -->
          <DockPanel x:Name="pageLog" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Log" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,16" Text="Tudo que a ferramenta fez (ou faria, no modo teste)."/>
            </StackPanel>
            <TextBox x:Name="txtLog" IsReadOnly="True" VerticalContentAlignment="Top" Background="#FAFAFA" Margin="0,0,20,20" FontFamily="{StaticResource Mono}" FontSize="11.5"
                     VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap" Padding="14,12" Foreground="#3F3F46"/>
          </DockPanel>

          <!-- CONFIGURAÇÕES -->
          <ScrollViewer x:Name="pageSettings" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,20,28">
              <TextBlock Text="Configurações" Style="{StaticResource H1}" Margin="0,0,0,20"/>
              <Border Style="{StaticResource Card}">
                <CheckBox x:Name="chkDryRun" Style="{StaticResource Switch}">
                  <StackPanel>
                    <TextBlock Text="Modo teste" Style="{StaticResource H2}"/>
                    <TextBlock x:Name="txtDryHint" Style="{StaticResource Muted}" Margin="0,3,0,0" Text="Mostra no Log tudo o que seria feito, sem mudar nada no PC. Bom para conferir antes."/>
                  </StackPanel>
                </CheckBox>
              </Border>
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="Instalar apps com" Style="{StaticResource H2}"/>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,10" Text="No automático, tenta o winget primeiro e, se der erro, o Chocolatey."/>
                  <WrapPanel>
                    <RadioButton x:Name="rbMgrAuto" Style="{StaticResource Option}" GroupName="mgr" Content="Automático" IsChecked="True"/>
                    <RadioButton x:Name="rbMgrWinget" Style="{StaticResource Option}" GroupName="mgr" Content="Só winget"/>
                    <RadioButton x:Name="rbMgrChoco" Style="{StaticResource Option}" GroupName="mgr" Content="Só Chocolatey"/>
                  </WrapPanel>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource Card}">
                <CheckBox x:Name="chkNoRestore" Style="{StaticResource Switch}">
                  <StackPanel><TextBlock Text="Seguir sem ponto de restauração" Style="{StaticResource H2}"/><TextBlock Style="{StaticResource Muted}" Margin="0,3,0,0" Text="Normalmente, se o Windows não conseguir criar o ponto de restauração, a ferramenta para e não aplica nada."/></StackPanel>
                </CheckBox>
              </Border>
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="Onde ficam os arquivos" Style="{StaticResource H2}"/>
                  <TextBlock x:Name="txtStatePath" Style="{StaticResource Muted}" Margin="0,3,0,12" FontFamily="{StaticResource Mono}"/>
                  <StackPanel Orientation="Horizontal">
                    <Button x:Name="btnOpenState" Content="Abrir a pasta"/>
                    <Button x:Name="btnClearIcons" Content="Baixar os ícones de novo" Margin="8,0,0,0"/>
                  </StackPanel>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,12,0,0" Text="Os ícones dos apps vêm dos sites oficiais e ficam guardados nessa pasta. App sem ícone aparece com a inicial."/>
                </StackPanel>
              </Border>
              <TextBlock x:Name="txtSub" FontSize="11.5" Foreground="#A1A1AA" Margin="0,18,0,0"/>
            </StackPanel>
          </ScrollViewer>
        </Grid>

        <!-- barra de ação -->
        <Border Grid.Row="3" BorderBrush="#C5C2B2" BorderThickness="0,1,0,0" Padding="28,9,16,9" Background="{StaticResource ToolbarBrush}">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <StackPanel VerticalAlignment="Center">
              <TextBlock x:Name="txtSummary" FontSize="12.5" FontWeight="Bold" Foreground="#000000" Text="Nada marcado ainda"/>
              <TextBlock x:Name="txtStatus" FontSize="12" Foreground="#4D4D4D" Margin="0,2,0,0" Text="Carregando..." TextTrimming="CharacterEllipsis"/>
            </StackPanel>
            <StackPanel Grid.Column="1" Orientation="Horizontal">
              <TextBlock x:Name="txtTestNote" Text="Modo teste ligado: nada vai ser aplicado" Foreground="#C35A00" FontWeight="Bold" FontSize="12" VerticalAlignment="Center" Margin="0,0,16,0" Visibility="Collapsed"/>
              <Button x:Name="btnCancel" Content="Parar" Visibility="Collapsed"/>
              <Button x:Name="btnApply" Style="{StaticResource Primary}" Margin="8,0,0,0" Padding="22,9">
                <StackPanel Orientation="Horizontal">
                  <TextBlock x:Name="txtApplyIcon" Text="&#xE768;" FontFamily="{StaticResource Icons}" FontStyle="Normal" VerticalAlignment="Center" Margin="0,0,9,0" FontSize="13"/>
                  <TextBlock x:Name="txtApply" Text="Testar"/>
                </StackPanel>
              </Button>
            </StackPanel>
          </Grid>
        </Border>
        <ProgressBar x:Name="pb" Grid.Row="3" Height="4" VerticalAlignment="Top" Maximum="100" Value="0"/>
      </Grid>

      <!-- diálogo -->
      <Grid x:Name="ovl" Background="#40000000" Visibility="Collapsed">
        <Border Width="520" BorderBrush="#0831D9" BorderThickness="3" CornerRadius="7,7,0,0" HorizontalAlignment="Center" VerticalAlignment="Center" Background="#ECE9D8">
          <StackPanel>
            <Border Background="{StaticResource TitleBrush}" CornerRadius="4,4,0,0" Padding="10,5">
              <TextBlock x:Name="ovlTitle" FontFamily="Trebuchet MS" FontSize="13.5" FontWeight="Bold" Foreground="White">
                <TextBlock.Effect><DropShadowEffect ShadowDepth="1" BlurRadius="1" Opacity="0.7" Color="#0A1C5A"/></TextBlock.Effect>
              </TextBlock>
            </Border>
            <StackPanel Margin="18,14,18,16">
            <TextBlock x:Name="ovlBody" TextWrapping="Wrap" Foreground="#000000" FontSize="12.5" LineHeight="19"/>
            <TextBox x:Name="ovlInput" Margin="0,14,0,0" Visibility="Collapsed" FontFamily="{StaticResource Mono}" FontSize="11.5"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
              <Button x:Name="ovlOk" Content="Confirmar" FontWeight="Bold"/>
              <Button x:Name="ovlCancel" Content="Voltar" Margin="8,0,0,0"/>
            </StackPanel>
            </StackPanel>
          </StackPanel>
        </Border>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

# ------------------------------------------------------------ runspaces --

function New-FriasRunspacePS {
    # PowerShell + runspace com todas as funções *-Frias* desta sessão
    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    Get-ChildItem function: | Where-Object { $_.Name -like '*-Frias*' -or $_.Name -eq 'T' } | ForEach-Object {
        $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry($_.Name, $_.Definition)))
    }
    $rs = [runspacefactory]::CreateRunspace($iss)
    $rs.ApartmentState = 'STA'; $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    return $ps
}

function New-FriasWorker {
    param([string]$Job, $Arg, [scriptblock]$OnDone)
    $ui = $global:FriasUi
    if ($ui.Busy) { Show-FriasDialog 'Só um instante' 'Ainda tem uma tarefa rodando. Assim que ela acabar, você continua.' -InfoOnly; return }
    $ui.Busy = $true
    $ui.OnDone = $OnDone
    $sync = $ui.Sync
    $sync.Done = $false; $sync.Cancel = $false; $sync.Result = $null; $sync.Error = $null
    $sync.ProgressDone = 0; $sync.ProgressTotal = 0; $sync.ProgressText = ''
    $sync.Items = [hashtable]::Synchronized(@{}); $sync.Steps = [hashtable]::Synchronized(@{}); $sync.NeedsRestart = $false; $sync.RestartWhy = @()

    $ctx = $global:FriasCtx.Clone()
    $ctx.Sync = $sync
    $ctx.DryRun = [bool]$ui.W.chkDryRun.IsChecked
    $ctx.Journal = $null

    $ps = New-FriasRunspacePS
    [void]$ps.AddScript({
            param($ctx, $job, $arg)
            $global:FriasCtx = $ctx
            $ErrorActionPreference = 'Stop'
            try {
                Initialize-FriasState
                $ctx.Sync.Result = switch ($job) {
                    'scan' {
                        $tw = @{}; foreach ($t in Get-FriasTweaks) { $tw[$t.Id] = (Test-FriasTweak $t) }
                        $wsl = Join-Path $env:USERPROFILE '.wslconfig'
                        @{
                            Installed   = @(Get-FriasInstalledApps)
                            Choco       = @(Get-FriasChocoInstalled)
                            HasChoco    = [bool](Get-FriasChocoExe)
                            HasWinget   = [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
                            Appx        = @(Get-FriasInstalledAppx | ForEach-Object Name)
                            Startup     = @($st = @(Get-FriasStartupItems); $st)
                            StartupRam  = (Get-FriasStartupRam $st)
                            LastCompare = (Get-FriasLastCompare)
                            DevDetected = @(Get-FriasDevDetected)
                            Gpu         = (Get-FriasMainGpu)
                            Tweaks      = $tw
                            Journals    = @(Get-FriasJournals)
                            Docker      = @(Get-FriasDockerDisks)
                            DefSuggest  = @(Get-FriasDefenderSuggestions)
                            WslCurrent  = $(if (Test-Path $wsl) { Get-Content $wsl -Raw } else { '(não existe: o WSL usa até 50% da RAM)' })
                            WslDefault  = (Get-FriasWslConfigDefault)
                            Snapshot    = (Get-FriasSnapshot)
                            Focus       = (Get-FriasFocusState)
                            PostReport  = (Get-FriasPostRebootReport)
                            PostPending = (Get-FriasPostRebootPending)
                        }
                    }
                    'plan'     { Invoke-FriasPlan -Plan $arg.Plan -ContinueWithoutRestorePoint:$arg.NoRestore }
                    'install'  { Install-FriasApps -Ids $arg.Ids -Manager $arg.Manager; $null }
                    'update-apps'    { Update-FriasApps -Ids $arg; $null }
                    'uninstall-apps' { Uninstall-FriasApps -Ids $arg; $null }
                    'fix'      { Invoke-FriasFix -Id $arg; $null }
                    'feature'  { Set-FriasWindowsFeature -Id $arg.Id -Enable $arg.Enable; $null }
                    'updates'  { Set-FriasUpdatePolicy -Mode $arg; $null }
                    'dns'      { Set-FriasDns -Provider $arg; $null }
                    'upgrade'  { Update-FriasAllApps -Manager $arg; $null }
                    'undo'     { foreach ($id in $arg) { Undo-FriasJournal -Id $id }; $null }
                    'measure'  { @(Measure-FriasCleanup -Ids $arg) }
                    'compare'  {
                        $now = Get-FriasSnapshot; $base = Get-FriasBaseline
                        if ($base) { @{ Text = (Format-FriasCompare $base $now 'Estado guardado x agora'); Data = @{ Before = $base; After = $now; Title = 'Estado guardado x agora' } } }
                        else { Save-FriasBaseline $now; @{ Text = (T 'Não tinha nada guardado para comparar, então guardei o estado de agora ({0}). Compare de novo depois de aplicar ou reiniciar.') -f $now.Taken } }
                    }
                    'diag'       { @(Get-FriasDiagnostics) }
                    'focus-on'   { Start-FriasFocus -Options $arg; (Get-FriasFocusState) }
                    'focus-off'  { Stop-FriasFocus; (Get-FriasFocusState) }
                    'postreboot' { Register-FriasPostRebootMeasure; (Get-FriasPostRebootPending) }
                    'baseline' { $s = Get-FriasSnapshot; Save-FriasBaseline $s; (T 'Guardado: {0}. RAM em uso {1} GB, {2} apps abrindo com o Windows.') -f $s.Taken, $s.RamUsedGB, $s.StartupEnabled }
                }
            } catch {
                $ctx.Sync.Error = "$($_.Exception.Message)"
                Write-FriasLog "Erro: $($_.Exception.Message)" error
            } finally { $ctx.Sync.Done = $true }
        }).AddArgument($ctx).AddArgument($Job).AddArgument($Arg)
    $ui.Handle = $ps.BeginInvoke()
    $ui.PS = $ps
    $ui.W.btnCancel.Visibility = 'Visible'
    $ui.W.btnApply.IsEnabled = $false
}

function Complete-FriasWorker {
    $ui = $global:FriasUi
    try { $ui.PS.EndInvoke($ui.Handle) | Out-Null } catch { }
    try { $rs = $ui.PS.Runspace; $ui.PS.Dispose(); $rs.Close(); $rs.Dispose() } catch { }
    $ui.Busy = $false
    $ui.W.btnCancel.Visibility = 'Collapsed'
    $ui.W.btnApply.IsEnabled = $true
    $ui.W.pb.Value = 0
    $ui.W.txtStatus.Text = $(if ($ui.Sync.Error) { (T 'Erro: {0}') -f $ui.Sync.Error } elseif ($ui.Sync.Cancel) { T 'Cancelado.' } else { T 'Pronto.' })
    $cb = $ui.OnDone; $ui.OnDone = $null
    if ($cb) { & $cb $ui.Sync.Result }
}

function Start-FriasIconLoader {
    $ui = $global:FriasUi
    $ctx = $global:FriasCtx.Clone(); $ctx.Sync = $null
    $ps = New-FriasRunspacePS
    [void]$ps.AddScript({ param($ctx, $done) $global:FriasCtx = $ctx; try { Save-FriasAppIcons -Done $done } catch { } }).AddArgument($ctx).AddArgument($ui.IconDone)
    $ui.IconPS = $ps
    $ui.IconHandle = $ps.BeginInvoke()
}

# ------------------------------------------------------------- diálogo --

function Show-FriasDialog {
    param([string]$Title, [string]$Body, [scriptblock]$OnOk, [string]$OkText = 'Confirmar', [switch]$InfoOnly, [switch]$WithInput)
    $ui = $global:FriasUi
    $ui.W.ovlTitle.Text = Convert-FriasText $Title
    $ui.W.ovlBody.Text = (($Body -split "`r?`n") | ForEach-Object { Convert-FriasText $_ }) -join "`n"
    $ui.W.ovlOk.Content = $(if ($InfoOnly) { T 'Entendi' } else { T $OkText })
    $ui.W.ovlCancel.Visibility = $(if ($InfoOnly) { 'Collapsed' } else { 'Visible' })
    $ui.DialogOk = $OnOk
    $ui.W.ovlInput.Text = ''
    $ui.W.ovlInput.Visibility = $(if ($WithInput) { 'Visible' } else { 'Collapsed' })
    $ui.W.ovl.Visibility = 'Visible'
    if ($WithInput) { [void]$ui.W.ovlInput.Focus() }
}

# ------------------------------------------------------------ elementos --

function ConvertTo-FriasBrush([string]$c) { (New-Object System.Windows.Media.BrushConverter).ConvertFromString($c) }

function New-FriasText([string]$Text, [string]$Color = '#71717A', [double]$Size = 12.5, [string]$Weight = 'Normal') {
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = Convert-FriasText $Text; $t.FontSize = $Size; $t.TextWrapping = 'Wrap'
    $t.Foreground = ConvertTo-FriasBrush $Color
    $t.FontWeight = $Weight
    return $t
}

function New-FriasChip([string]$Text, [string]$Color) {
    $b = New-Object System.Windows.Controls.Border
    $b.CornerRadius = 5; $b.Padding = '7,1,7,2'; $b.Margin = '8,0,0,0'; $b.VerticalAlignment = 'Center'
    $b.Background = ConvertTo-FriasBrush ('#22' + $Color.TrimStart('#'))
    $t = New-FriasText $Text $Color 10.5 'SemiBold'; $t.TextWrapping = 'NoWrap'
    $b.Child = $t
    return $b
}

function New-FriasDivider {
    $d = New-Object System.Windows.Controls.Border
    $d.Height = 1; $d.Background = ConvertTo-FriasBrush '#EFEFF1'
    return $d
}

function New-FriasCardBorder {
    $b = New-Object System.Windows.Controls.Border
    $b.Style = $global:FriasUi.Win.FindResource('Card')
    return $b
}

function Get-FriasAvatarColor([string]$Name) {
    $pal = '#3B82F6', '#8B5CF6', '#EC4899', '#F97316', '#10B981', '#06B6D4', '#CA8A04', '#DC2626'
    $h = 0; foreach ($ch in $Name.ToCharArray()) { $h = ($h * 31 + [int]$ch) % 1000003 }
    return $pal[$h % $pal.Count]
}

function Set-FriasTileIcon([string]$Id, [string]$Path) {
    $t = $global:FriasUi.AppTiles[$Id]
    if (-not $t -or -not (Test-Path $Path)) { return }
    try {
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.DecodePixelWidth = 64; $bmp.UriSource = [uri]$Path; $bmp.EndInit()
        $t.Img.Source = $bmp
        $t.Img.Visibility = 'Visible'; $t.Letter.Visibility = 'Collapsed'
        $t.IconBox.Background = ConvertTo-FriasBrush '#00000000'
    } catch { }
}

# ----------------------------------------------------------- montagem ----

function Build-FriasPresets {
    $ui = $global:FriasUi
    $ui.W.wpPresets.Children.Clear(); $ui.PresetButtons = @{}
    $defs = @(
        @{ Key = 'essencial'; Icon = 'computer'; Title = 'Uso geral'; Desc = 'O básico que todo PC merece: sem propaganda, sem telemetria e sem app inútil.' }
        @{ Key = 'gamer'; Icon = 'input-gaming'; Title = 'Jogos'; Desc = 'O básico mais Steam, Epic, Discord, o driver da sua placa de vídeo, as bibliotecas que jogo pede e ajustes para rodar liso.' }
        @{ Key = 'criador'; Icon = 'camera-video'; Title = 'Criação de conteúdo'; Desc = 'O básico mais OBS, Audacity, HandBrake, GIMP e Figma.' }
        @{ Key = 'dev'; Icon = 'utilities-terminal'; Title = 'Programação'; Desc = 'O básico mais Git, VS Code e terminal. Depois você escolhe suas linguagens em Pra dev.' }
        @{ Key = ''; Icon = 'document-new'; Title = 'Do zero'; Desc = 'Nada marcado. Você escolhe tudo na mão.' }
    )
    foreach ($d in $defs) {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $ui.Win.FindResource('PresetCard'); $rb.Tag = $d.Key
        $row = New-Object System.Windows.Controls.DockPanel
        $ic = New-FriasIconImage $d.Icon 32; $ic.Margin = '0,0,12,0'; $ic.VerticalAlignment = 'Center'
        [System.Windows.Controls.DockPanel]::SetDock($ic, 'Left'); [void]$row.Children.Add($ic)
        $sp = New-Object System.Windows.Controls.StackPanel; $sp.VerticalAlignment = 'Center'
        $tt = New-FriasText $d.Title '#003399' 14.5 'Bold'; $tt.FontFamily = 'Trebuchet MS'
        [void]$sp.Children.Add($tt)
        $dd = New-FriasText $d.Desc '#4D4D4D' 12.5; $dd.Margin = '0,2,0,0'
        [void]$sp.Children.Add($dd)
        [void]$row.Children.Add($sp)
        $rb.Content = $row
        $rb.Add_Checked({
                param($s)
                $ui = $global:FriasUi
                if ($ui.Loading) { return }
                $key = "$($s.Tag)"
                if ($key) { Set-FriasUiProfile (Get-FriasPreset $key); $ui.ProfileName = $key }
                else {
                    $p = New-FriasEmptyProfile
                    if ($ui.Scan) { $p.dev.wslconfig = $ui.Scan.WslDefault; $p.dev.wslconfig.enabled = $false }
                    Set-FriasUiProfile $p; $ui.ProfileName = 'Personalizado'
                }
                $ui.W.txtStatus.Text = $(if ($key -eq 'dev') { T 'Pronto. Agora escolha suas linguagens em Pra dev.' } else { (T 'Pronto, já marquei as opções. Dê uma olhada nas telas e clique em {0}.') -f $ui.W.txtApply.Text })
                if ($key -eq 'dev' -and $ui.Scan) { Update-FriasStacksFound $ui.Scan.DevDetected }
            })
        [void]$ui.W.wpPresets.Children.Add($rb)
        $ui.PresetButtons[$d.Key] = $rb
    }
}

function Build-FriasTweaksTab([hashtable]$States) {
    $ui = $global:FriasUi
    $keep = @{}; foreach ($k in @($ui.TweakChecks.Keys)) { $keep[$k] = [bool]$ui.TweakChecks[$k].IsChecked }
    $ui.W.spTweaks.Children.Clear(); $ui.TweakChecks = @{}; $ui.TweakCards = @{}
    $levels = [ordered]@{
        'Seguro'    = @('#16A34A', 'Seguros', 'Não atrapalham nada. Dá para ligar em qualquer PC.')
        'Avançado'  = @('#D97706', 'Avançados', 'Mexem em serviços e regras do Windows. Leia antes de ligar.')
        'Agressivo' = @('#DC2626', 'Agressivos', 'Desligam coisas que alguém pode usar. Só ligue se tem certeza de que não precisa.')
    }
    foreach ($lv in $levels.Keys) {
        $card = New-Object System.Windows.Controls.StackPanel; $card.Margin = '0,24,0,0'
        $sp = $card
        $head = New-Object System.Windows.Controls.StackPanel; $head.Orientation = 'Horizontal'
        $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 7; $dot.Height = 7; $dot.Fill = ConvertTo-FriasBrush $levels[$lv][0]; $dot.Margin = '0,0,9,0'; $dot.VerticalAlignment = 'Center'
        [void]$head.Children.Add($dot)
        [void]$head.Children.Add((New-FriasText $levels[$lv][1] '#09090B' 14 'SemiBold'))
        [void]$sp.Children.Add($head)
        $hd = New-FriasText $levels[$lv][2] '#71717A' 12.5; $hd.Margin = '16,2,0,8'
        [void]$sp.Children.Add($hd)
        $grid2 = New-Object System.Windows.Controls.Primitives.UniformGrid; $grid2.Columns = 2
        [void]$sp.Children.Add($grid2)
        foreach ($t in (Get-FriasTweaks | Where-Object { $_.Level -eq $lv -and -not $_.Hidden })) {
            $cell = New-Object System.Windows.Controls.Border
            $cell.BorderBrush = ConvertTo-FriasBrush '#EFEFF1'; $cell.BorderThickness = '0,1,0,0'; $cell.Margin = '0,0,40,0'
            [void]$grid2.Children.Add($cell)
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Style = $ui.Win.FindResource('Switch'); $cb.Tag = $t.Id; $cb.Margin = '0,12'
            $content = New-Object System.Windows.Controls.StackPanel
            $title = New-Object System.Windows.Controls.WrapPanel
            [void]$title.Children.Add((New-FriasText $t.Name '#18181B' 13.5 'SemiBold'))
            $impColor = @{ 'alto' = '#16A34A'; 'médio' = '#2563EB'; 'baixo' = '#71717A'; 'conforto' = '#9333EA' }[$t.Impact]
            $impText = @{ 'alto' = 'faz diferença'; 'médio' = 'ajuda um pouco'; 'baixo' = 'efeito pequeno'; 'conforto' = 'mais conforto' }[$t.Impact]
            if ($impText) { [void]$title.Children.Add((New-FriasChip $impText $impColor)) }
            if ($t.Risk) { [void]$title.Children.Add((New-FriasChip 'risco' '#DC2626')) }
            if ($States -and $States[$t.Id]) { [void]$title.Children.Add((New-FriasChip 'já está assim' '#16A34A')) }
            [void]$content.Children.Add($title)
            $d = New-FriasText $t.Desc '#71717A' 12.5; $d.Margin = '0,3,0,0'
            [void]$content.Children.Add($d)
            $extra = @()
            if ($t.ImpactNote) { $extra += Convert-FriasText $t.ImpactNote }
            if ($t.Restart) { $extra += Convert-FriasText $t.Restart }
            if ($t.Admin -and -not $global:FriasCtx.IsAdmin) { $extra += T 'precisa abrir como admin' }
            if ($extra) { $n = New-FriasText ($extra -join '  ·  ') $(if ($t.Risk) { '#B91C1C' } else { '#A1A1AA' }) 12; $n.Margin = '0,3,0,0'; [void]$content.Children.Add($n) }
            $cb.Content = $content
            if ($keep.ContainsKey($t.Id)) { $cb.IsChecked = $keep[$t.Id] }
            $cell.Child = $cb
            $ui.TweakChecks[$t.Id] = $cb
        }
        [void]$ui.W.spTweaks.Children.Add($card)
        $ui.TweakCards[$lv] = $card
    }
    Update-FriasTweakFilter
}

function Update-FriasTweakFilter {
    $ui = $global:FriasUi
    $sel = if ($ui.W.rbLvSafe.IsChecked) { 'Seguro' } elseif ($ui.W.rbLvAdv.IsChecked) { 'Avançado' } elseif ($ui.W.rbLvAgg.IsChecked) { 'Agressivo' } else { $null }
    foreach ($k in $ui.TweakCards.Keys) { $ui.TweakCards[$k].Visibility = $(if (-not $sel -or $sel -eq $k) { 'Visible' } else { 'Collapsed' }) }
}

function New-FriasSmallCheck([string]$Text, [string]$Tag, [string]$Note) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Style = $global:FriasUi.Win.FindResource('Check'); $cb.Tag = $Tag; $cb.Width = 260; $cb.ToolTip = $Tag
    $sp = New-Object System.Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'
    $t = New-FriasText $Text '#27272A' 12.5; $t.TextWrapping = 'NoWrap'; $t.TextTrimming = 'CharacterEllipsis'; $t.MaxWidth = 200
    [void]$sp.Children.Add($t)
    if ($Note) { $n = New-FriasText $Note '#A1A1AA' 11; $n.Margin = '6,0,0,0'; $n.VerticalAlignment = 'Center'; [void]$sp.Children.Add($n) }
    $cb.Content = $sp
    return $cb
}

function Build-FriasBloatTab([string[]]$Appx) {
    $ui = $global:FriasUi
    $keep = @{}; foreach ($k in @($ui.BloatChecks.Keys)) { $keep[$k] = [bool]$ui.BloatChecks[$k].IsChecked }
    $ui.W.wpBloat.Children.Clear(); $ui.W.wpBloatOther.Children.Clear(); $ui.BloatChecks = @{}
    $never = Get-FriasNeverRemoveFromUi
    $known = @(Get-FriasBloatCatalog)
    $rows = foreach ($b in $known) { [pscustomobject]@{ B = $b; Inst = (@($Appx | Where-Object { $_ -like $b.Pattern }).Count -gt 0) } }
    foreach ($r in ($rows | Sort-Object @{ e = { -not $_.Inst } }, @{ e = { $_.B.Name } })) {
        $b = $r.B; $installed = $r.Inst
        $cb = New-FriasSmallCheck $b.Name $b.Pattern $(if (-not $installed) { 'não instalado' })
        # não instalado = nada para remover: esmaece e trava o clique (a seleção já ignora desabilitados)
        if (-not $installed) { $cb.Opacity = 0.55; $cb.IsEnabled = $false }
        if ($keep.ContainsKey($b.Pattern)) { $cb.IsChecked = $keep[$b.Pattern] }
        [void]$ui.W.wpBloat.Children.Add($cb)
        $ui.BloatChecks[$b.Pattern] = $cb
    }
    foreach ($name in ($Appx | Sort-Object -Unique)) {
        if (@($known | Where-Object { $name -like $_.Pattern }).Count) { continue }
        if (Test-FriasNeverRemove $name $never) { continue }
        $cb = New-FriasSmallCheck $name $name $null
        if ($keep.ContainsKey($name)) { $cb.IsChecked = $keep[$name] }
        [void]$ui.W.wpBloatOther.Children.Add($cb)
        $ui.BloatChecks[$name] = $cb
    }
}

function Get-FriasNeverRemoveFromUi {
    @($global:FriasUi.W.txtNeverRemove.Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# Inicialização: switch LIGADO = abre com o Windows. Desligar = entra no perfil.
function Build-FriasStartupTab($Items) {
    $ui = $global:FriasUi
    $keep = @{}; foreach ($k in @($ui.StartupChecks.Keys)) { $keep[$k] = [bool]$ui.StartupChecks[$k].IsChecked }
    $ui.W.spStartup.Children.Clear(); $ui.StartupChecks = @{}
    if (-not $Items) { $e = New-FriasText 'Nenhum app de inicialização encontrado.'; $e.Margin = '0,12'; [void]$ui.W.spStartup.Children.Add($e); return }
    $first = $true
    foreach ($it in ($Items | Sort-Object @{ e = { -not $_.Enabled } }, Name)) {
        if (-not $first) { [void]$ui.W.spStartup.Children.Add((New-FriasDivider)) }; $first = $false
        $key = "$($it.Scope)|$($it.Name)"
        $protected = Test-FriasStartupProtected $it.Name
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Switch'); $cb.Tag = $it.Name; $cb.Margin = '0,12'
        $cb.IsChecked = [bool]$it.Enabled
        $cb.IsEnabled = [bool]$it.Enabled -and -not $protected
        $content = New-Object System.Windows.Controls.StackPanel
        $title = New-Object System.Windows.Controls.WrapPanel
        [void]$title.Children.Add((New-FriasText $it.Name '#18181B' 13.5 'SemiBold'))
        $cb.ToolTip = "$(Convert-FriasText $it.Scope)`n$($it.Command)"
        if ($protected) { [void]$title.Children.Add((New-FriasChip 'protegido' '#16A34A')) }
        if (-not $it.Enabled) { [void]$title.Children.Add((New-FriasChip 'já não abre' '#71717A')) }
        [void]$content.Children.Add($title)
        $d = New-FriasText $it.Command '#A1A1AA' 11.5; $d.TextWrapping = 'NoWrap'; $d.TextTrimming = 'CharacterEllipsis'; $d.Margin = '0,4,0,0'; $d.ToolTip = $it.Command
        [void]$content.Children.Add($d)
        $cb.Content = $content
        $cb.Add_Unchecked({ param($s) $global:FriasUi.W.txtStatus.Text = (T '{0} não vai mais abrir com o Windows depois que você aplicar.') -f $s.Tag })
        if ($keep.ContainsKey($key) -and $cb.IsEnabled) { $cb.IsChecked = $keep[$key] }
        [void]$ui.W.spStartup.Children.Add($cb)
        $ui.StartupChecks[$key] = $cb
    }
}

function Build-FriasCleanupTab {
    $ui = $global:FriasUi
    $ui.W.spCleanup.Children.Clear(); $ui.CleanupChecks = @{}; $ui.CleanupSizes = @{}; $ui.CleanupGB = @{}; $ui.CleanupRows = @{}; $ui.DiskSig = $null
    # limpezas das linguagens primeiro, depois as gerais
    $all = @(Get-FriasCleanupCatalog)
    $ui.CleanupCatalog = @($all | Where-Object { @($_.Stack).Count }) + @($all | Where-Object { -not @($_.Stack).Count })
    foreach ($c in $ui.CleanupCatalog) {
        $row = New-Object System.Windows.Controls.Border
        $row.BorderBrush = ConvertTo-FriasBrush '#EFEFF1'; $row.BorderThickness = '0,0,0,1'
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Switch'); $cb.Tag = $c.Id; $cb.Margin = '0,10'
        $wp = New-Object System.Windows.Controls.WrapPanel
        [void]$wp.Children.Add((New-FriasText $c.Name '#27272A' 13))
        if ($c.Admin) { [void]$wp.Children.Add((New-FriasChip 'admin' '#52525B')) }
        $size = New-FriasText '' '#2563EB' 12 'SemiBold'; $size.Margin = '10,0,0,0'; $size.VerticalAlignment = 'Center'
        [void]$wp.Children.Add($size)
        $cb.Content = $wp
        $cb.Add_Click({ Update-FriasCleanupVisibility })
        $row.Child = $cb
        [void]$ui.W.spCleanup.Children.Add($row)
        $ui.CleanupChecks[$c.Id] = $cb
        $ui.CleanupSizes[$c.Id] = $size
        $ui.CleanupRows[$c.Id] = $row
    }
    Update-FriasCleanupVisibility
}

# ----------------------------------------------------------- linguagens --

function Get-FriasSelectedStacks { $sc = $global:FriasUi.StackChecks; if (-not $sc) { return @() }; @($sc.Keys | Where-Object { $sc[$_].IsChecked }) }

# Limpeza de linguagem só aparece se a linguagem foi escolhida (ou se já está marcada)
function Update-FriasCleanupVisibility {
    $ui = $global:FriasUi
    if (-not $ui.CleanupRows) { return }
    $sel = Get-FriasSelectedStacks
    foreach ($c in $ui.CleanupCatalog) {
        $show = (-not @($c.Stack).Count) -or @($c.Stack | Where-Object { $sel -contains $_ }).Count -or $ui.CleanupChecks[$c.Id].IsChecked
        $ui.CleanupRows[$c.Id].Visibility = $(if ($show) { 'Visible' } else { 'Collapsed' })
    }
    $ui.DiskSig = $null
}

function Build-FriasDevStacks {
    $ui = $global:FriasUi
    $ui.W.wpStacks.Children.Clear(); $ui.StackChecks = @{}
    $ui.DevStacks = @(Get-FriasDevStacks)
    foreach ($s in $ui.DevStacks) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Pill'); $cb.Tag = $s.Id; $cb.Content = $s.Name
        $cb.ToolTip = (@($s.Apps | ForEach-Object { if ($ui.AppCatalog[$_]) { $ui.AppCatalog[$_].Name } }) -join ', ')
        # Click só dispara quando a pessoa clica (não quando um perfil é carregado)
        $cb.Add_Click({ param($x) Set-FriasStackSelection "$($x.Tag)" ([bool]$x.IsChecked) })
        [void]$ui.W.wpStacks.Children.Add($cb)
        $ui.StackChecks[$s.Id] = $cb
    }
}

function Set-FriasStackSelection([string]$Id, [bool]$On) {
    $ui = $global:FriasUi
    $st = $ui.DevStacks | Where-Object Id -eq $Id
    if (-not $st) { return }
    $others = @($ui.DevStacks | Where-Object { $_.Id -ne $Id -and $ui.StackChecks[$_.Id].IsChecked })
    $otherApps = @($others | ForEach-Object { $_.Apps })
    $otherFolders = @($others | ForEach-Object { $_.Folders })
    $n = 0
    foreach ($a in $st.Apps) {
        $cb = $ui.AppChecks[$a]; if (-not $cb) { continue }
        if ($On) { if (-not $ui.AppTiles[$a].Installed) { $cb.IsChecked = $true; $n++ } }
        elseif ($otherApps -notcontains $a) { $cb.IsChecked = $false }
    }
    # limpezas leves entram sozinhas; as que obrigam a baixar tudo de novo ficam para a pessoa marcar
    $light = 'npm', 'pnpm', 'yarn', 'pip', 'uv', 'go-build', 'composer'
    foreach ($c in ($ui.CleanupCatalog | Where-Object { @($_.Stack) -contains $Id })) {
        $shared = @($c.Stack | Where-Object { $_ -ne $Id -and $ui.StackChecks[$_].IsChecked }).Count
        if ($On -and $light -contains $c.Id) { $ui.CleanupChecks[$c.Id].IsChecked = $true }
        elseif (-not $On -and -not $shared) { $ui.CleanupChecks[$c.Id].IsChecked = $false }
    }
    foreach ($p in $st.Folders) {
        if ($On) { if ((Test-Path $p) -and -not ($ui.W.lbExcl.Items -contains $p)) { [void]$ui.W.lbExcl.Items.Add($p) } }
        elseif ($otherFolders -notcontains $p) { $ui.W.lbExcl.Items.Remove($p) }
    }
    Update-FriasCleanupVisibility
    if ($ui.Scan) { Update-FriasStacksFound $ui.Scan.DevDetected }
    $ui.W.txtStatus.Text = $(if ($On) { if ($n) { (T '{0}: {1} app(s) marcado(s) em Apps, mais a limpeza do cache.') -f $st.Name, $n } else { (T '{0}: o que precisa já está instalado. Limpeza do cache marcada.') -f $st.Name } } else { (T '{0} desmarcado.') -f $st.Name })
}

function Update-FriasStacksFound($Detected) {
    $ui = $global:FriasUi
    $ui.StacksFound = @($Detected | Where-Object { $ui.StackChecks[$_] -and -not $ui.StackChecks[$_].IsChecked })
    if (-not $ui.StacksFound) { $ui.W.spStacksFound.Visibility = 'Collapsed'; return }
    $names = @($ui.StacksFound | ForEach-Object { $id = $_; ($ui.DevStacks | Where-Object Id -eq $id).Name })
    $ui.W.txtStacksFound.Text = (T 'Já tem nesse PC: {0}.') -f ($names -join ', ')
    $ui.W.spStacksFound.Visibility = 'Visible'
}
function Build-FriasUndoTab($Journals) {
    $ui = $global:FriasUi
    $ui.W.spUndo.Children.Clear(); $ui.UndoChecks = @{}
    if (-not $Journals) {
        $e = New-FriasText 'Nada para desfazer. Quando você aplicar alguma coisa, ela aparece aqui.' '#71717A' 13; $e.Margin = '0,10'
        [void]$ui.W.spUndo.Children.Add($e); return
    }
    $first = $true
    foreach ($j in $Journals) {
        if (-not $first) { [void]$ui.W.spUndo.Children.Add((New-FriasDivider)) }; $first = $false
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Check'); $cb.Tag = $j.Id; $cb.Margin = '0,10'
        $sp = New-Object System.Windows.Controls.StackPanel
        [void]$sp.Children.Add((New-FriasText $j.Title '#18181B' 13 'SemiBold'))
        [void]$sp.Children.Add((New-FriasText ((T '{0} mudança(s) · aplicado em {1}') -f $j.Count, ($j.Applied -replace 'T', ' ')) '#71717A' 11.5))
        $cb.Content = $sp
        [void]$ui.W.spUndo.Children.Add($cb)
        $ui.UndoChecks[$j.Id] = $cb
    }
}

# ---------------------------------------------------- perfil <-> controles --

function Set-FriasUiProfile($p) {
    $ui = $global:FriasUi
    foreach ($k in $ui.AppChecks.Keys) { $ui.AppChecks[$k].IsChecked = (@($p.apps) -contains $k) }
    foreach ($k in $ui.TweakChecks.Keys) { $ui.TweakChecks[$k].IsChecked = (@($p.tweaks) -contains $k) }
    foreach ($k in $ui.BloatChecks.Keys) { $ui.BloatChecks[$k].IsChecked = (@($p.bloat.remove) -contains $k) }
    foreach ($cb in $ui.StartupChecks.Values) { if ($cb.IsEnabled) { $cb.IsChecked = -not (@($p.startup.disable) -contains $cb.Tag) } }
    foreach ($k in $ui.CleanupChecks.Keys) { $ui.CleanupChecks[$k].IsChecked = (@($p.dev.cleanup) -contains $k) }
    foreach ($k in $ui.StackChecks.Keys) { $ui.StackChecks[$k].IsChecked = (@($p.dev.stacks) -contains $k) }
    Update-FriasCleanupVisibility
    $ui.W.txtNeverRemove.Text = (@($p.bloat.neverRemove) -join "`r`n")
    $ui.W.chkDeprovision.IsChecked = [bool]$p.bloat.deprovision
    switch ("$($p.packageManager)") { 'winget' { $ui.W.rbMgrWinget.IsChecked = $true } 'choco' { $ui.W.rbMgrChoco.IsChecked = $true } default { $ui.W.rbMgrAuto.IsChecked = $true } }
    $w = $p.dev.wslconfig
    if (-not $w) { $w = $ui.WslDefault; $ui.W.chkWsl.IsChecked = $false } else { $ui.W.chkWsl.IsChecked = [bool]$w.enabled }
    if ($w) {
        $ui.W.txtWslMem.Text = "$($w.memoryGB)"; $ui.W.txtWslCpu.Text = "$($w.processors)"
        $ui.W.txtWslSwap.Text = "$($w.swapGB)"; $ui.W.txtWslIdle.Text = "$($w.vmIdleTimeoutSec)"
        switch ("$($w.autoMemoryReclaim)") { 'gradual' { $ui.W.rbReclaimGradual.IsChecked = $true } 'disabled' { $ui.W.rbReclaimOff.IsChecked = $true } default { $ui.W.rbReclaimDrop.IsChecked = $true } }
        $ui.W.chkWslSparse.IsChecked = [bool]$w.sparseVhd; $ui.W.chkWslShutdown.IsChecked = [bool]$w.shutdownWsl
    }
    $ui.W.lbExcl.Items.Clear()
    foreach ($e in @($p.dev.defenderExclusions)) { if ($e) { [void]$ui.W.lbExcl.Items.Add($e) } }
    $ui.W.chkCompact.IsChecked = [bool]$p.dev.compactVhdx
    $sy = $p.system
    if ($sy) {
        $ui.W.chkWU.IsChecked = [bool]$sy.windowsUpdate; $ui.W.chkClock.IsChecked = [bool]$sy.clock; $ui.W.chkAbnt2.IsChecked = [bool]$sy.abnt2
        $ui.W.txtPcName.Text = "$($sy.pcName)"
        switch ("$($sy.theme)") { 'dark' { $ui.W.rbThemeDark.IsChecked = $true } 'light' { $ui.W.rbThemeLight.IsChecked = $true } default { $ui.W.rbThemeKeep.IsChecked = $true } }
    }
}

function Get-FriasUiProfile {
    $ui = $global:FriasUi
    $p = New-FriasEmptyProfile
    $p.name = $(if ($ui.ProfileName) { $ui.ProfileName } else { 'Personalizado' })
    $sel = { param($h) @($h.Values | Where-Object { $_.IsChecked -and $_.IsEnabled } | ForEach-Object { "$($_.Tag)" } | Select-Object -Unique) }
    $p.apps = & $sel $ui.AppChecks
    $p.packageManager = $(if ($ui.W.rbMgrWinget.IsChecked) { 'winget' } elseif ($ui.W.rbMgrChoco.IsChecked) { 'choco' } else { 'auto' })
    $p.tweaks = & $sel $ui.TweakChecks
    $p.bloat.remove = & $sel $ui.BloatChecks
    $p.bloat.neverRemove = @(Get-FriasNeverRemoveFromUi)
    $p.bloat.deprovision = [bool]$ui.W.chkDeprovision.IsChecked
    $p.startup.disable = @($ui.StartupChecks.Values | Where-Object { $_.IsEnabled -and -not $_.IsChecked } | ForEach-Object { "$($_.Tag)" } | Select-Object -Unique)
    $p.dev.cleanup = & $sel $ui.CleanupChecks
    $p.dev.stacks = @(Get-FriasSelectedStacks)
    $pc = "$($ui.W.txtPcName.Text)".Trim()
    $p.system = [ordered]@{ windowsUpdate = [bool]$ui.W.chkWU.IsChecked; drivers = $true
        pcName = $(if ($pc -and $pc -ne $env:COMPUTERNAME -and (Test-FriasPcName $pc)) { $pc } else { '' })
        abnt2 = [bool]$ui.W.chkAbnt2.IsChecked; clock = [bool]$ui.W.chkClock.IsChecked
        theme = $(if ($ui.W.rbThemeDark.IsChecked) { 'dark' } elseif ($ui.W.rbThemeLight.IsChecked) { 'light' } else { '' }) }
    $p.dev.defenderExclusions = @($ui.W.lbExcl.Items | ForEach-Object { "$_" })
    $p.dev.compactVhdx = [bool]$ui.W.chkCompact.IsChecked
    $num = { param($t, $d) $n = 0; if ([int]::TryParse("$t", [ref]$n) -and $n -ge 0) { $n } else { $d } }
    $p.dev.wslconfig = [ordered]@{
        enabled = [bool]$ui.W.chkWsl.IsChecked
        memoryGB = & $num $ui.W.txtWslMem.Text 8
        processors = & $num $ui.W.txtWslCpu.Text 4
        swapGB = & $num $ui.W.txtWslSwap.Text 4
        autoMemoryReclaim = $(if ($ui.W.rbReclaimGradual.IsChecked) { 'gradual' } elseif ($ui.W.rbReclaimOff.IsChecked) { 'disabled' } else { 'dropCache' })
        sparseVhd = [bool]$ui.W.chkWslSparse.IsChecked
        vmIdleTimeoutSec = & $num $ui.W.txtWslIdle.Text 60
        shutdownWsl = [bool]$ui.W.chkWslShutdown.IsChecked
    }
    return $p
}

function Update-FriasSummary {
    $ui = $global:FriasUi
    $cnt = { param($h) @($h.Values | Where-Object { $_.IsChecked -and $_.IsEnabled }).Count }
    $parts = @()
    $pl = { param($n, $one, $many) (T $(if ($n -eq 1) { $one } else { $many })) -f $n }
    $a = & $cnt $ui.AppChecks; if ($a) { $parts += & $pl $a '{0} app' '{0} apps' }
    $t = & $cnt $ui.TweakChecks; if ($t) { $parts += & $pl $t '{0} ajuste' '{0} ajustes' }
    $b = & $cnt $ui.BloatChecks; if ($b) { $parts += & $pl $b '{0} para remover' '{0} para remover' }
    $s = @($ui.StartupChecks.Values | Where-Object { $_.IsEnabled -and -not $_.IsChecked }).Count; if ($s) { $parts += & $pl $s '{0} a menos na inicialização' '{0} a menos na inicialização' }
    $c = & $cnt $ui.CleanupChecks; if ($c) { $parts += & $pl $c '{0} limpeza' '{0} limpezas' }
    if ($ui.W.chkWsl.IsChecked) { $parts += T 'limite de RAM do WSL' }
    if ($ui.W.chkWU.IsChecked) { $parts = @(T 'Windows Update') + $parts }
    $e = $ui.W.lbExcl.Items.Count; if ($e) { $parts += & $pl $e '{0} pasta fora do antivírus' '{0} pastas fora do antivírus' }
    $ui.W.txtSummary.Text = $(if ($parts) { $parts -join '  ·  ' } else { T 'Nada marcado ainda' })
    $dry = [bool]$ui.W.chkDryRun.IsChecked
    $ui.W.txtApply.Text = $(if ($dry) { T 'Testar' } else { T 'Aplicar' })
    $ui.W.txtApplyIcon.Text = $(if ($dry) { [string][char]0xE768 } else { [string][char]0xE73E })
    $ui.W.txtTestNote.Visibility = $(if ($dry) { 'Visible' } else { 'Collapsed' })
}

# --------------------------------------------------------------- janela ----

function Show-FriasGui {
    param($InitialProfile)
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

    $xml = [xml]$global:FriasXaml
    if ($global:FriasCtx.Lang -eq 'en') {
        # traduz os textos fixos do XAML antes de carregar
        foreach ($node in $xml.SelectNodes('//*')) {
            foreach ($attr in @($node.Attributes)) {
                if ($attr.LocalName -in 'Text', 'Content', 'ToolTip', 'Title') { $attr.Value = T $attr.Value }
            }
        }
    }
    $win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xml))
    # telas pequenas: limita à área de trabalho e centraliza (senão a barra de título sai da tela)
    $wa = [System.Windows.SystemParameters]::WorkArea
    $win.MinWidth = [math]::Min($win.MinWidth, $wa.Width); $win.MinHeight = [math]::Min($win.MinHeight, $wa.Height)
    $win.Width = [math]::Min($win.Width, $wa.Width); $win.Height = [math]::Min($win.Height, $wa.Height)
    $win.WindowStartupLocation = 'Manual'
    $win.Left = $wa.Left + [math]::Max(0, ($wa.Width - $win.Width) / 2); $win.Top = $wa.Top + [math]::Max(0, ($wa.Height - $win.Height) / 2)
    $W = @{}
    $xml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object {
        $n = $_.Attributes | Where-Object LocalName -eq 'Name' | Select-Object -First 1
        $W[$n.Value] = $win.FindName($n.Value)
    }
    $sync = [hashtable]::Synchronized(@{ Log = New-Object System.Collections.Concurrent.ConcurrentQueue[string]; Done = $false; Cancel = $false })
    $global:FriasUi = @{
        Win = $win; W = $W; Sync = $sync; Busy = $false; Loading = $false
        AppChecks = @{}; AppTiles = @{}; TweakChecks = @{}; TweakCards = @{}; BloatChecks = @{}; StartupChecks = @{}; CleanupChecks = @{}; CleanupSizes = @{}; UndoChecks = @{}; StackChecks = @{}
        IconDone = [hashtable]::Synchronized(@{}); IconApplied = @{}
        WslDefault = $null; Scan = $null; InitialProfile = $InitialProfile; ProfileName = $null; DialogOk = $null
        SideJobs = @{}; SideOut = [hashtable]::Synchronized(@{}); Relaunch = $null; AppCat = ''
    }
    $ui = $global:FriasUi
    $global:FriasCtx.Sync = $sync
    Initialize-FriasState

    $W.txtSub.Text = "v$($global:FriasCtx.Version)$(if (-not $global:FriasCtx.IsAdmin) { ' · ' + (T 'sem admin') })"
    $W.txtStatePath.Text = $global:FriasCtx.StateDir
    $W.chkDryRun.IsChecked = [bool]$global:FriasCtx.DryRun
    $W.txtPcNameHint.Text = (T 'hoje: {0}') -f $env:COMPUTERNAME
    $W.txtPcName.Add_TextChanged({
            $ui = $global:FriasUi; $s = "$($ui.W.txtPcName.Text)".Trim()
            if (-not $s -or $s -eq $env:COMPUTERNAME) { $ui.W.txtPcNameHint.Text = (T 'hoje: {0}') -f $env:COMPUTERNAME; $ui.W.txtPcNameHint.Foreground = ConvertTo-FriasBrush '#5A5A5A' }
            elseif (Test-FriasPcName $s) { $ui.W.txtPcNameHint.Text = T 'ok, troca depois de reiniciar'; $ui.W.txtPcNameHint.Foreground = ConvertTo-FriasBrush '#21A121' }
            else { $ui.W.txtPcNameHint.Text = T 'até 15 letras, números ou hífen'; $ui.W.txtPcNameHint.Foreground = ConvertTo-FriasBrush '#D22F1E' }
        })
    $W.btnRunRestart.Add_Click({
            Show-FriasDialog 'Reiniciar agora?' 'Salve o que estiver aberto. O PC reinicia em 15 segundos.' -OkText 'Reiniciar' -OnOk {
                Start-Process shutdown.exe -ArgumentList '/r /t 15 /c "Frias.dev PC Setup: reiniciando para terminar o setup."'
                $global:FriasUi.W.txtStatus.Text = T 'Reiniciando em 15 segundos (para cancelar: shutdown /a).'
            }
        })
    $W.btnRunRetry.Add_Click({
            $ui = $global:FriasUi; $ids = @($ui.RunFails)
            if (-not $ids) { return }
            Start-FriasRunView -AppIds $ids -AppsOnly -Title (T 'Tentando de novo...')
            New-FriasWorker -Job 'install' -Arg @{ Ids = $ids; Manager = (& $global:FriasGetMgr) } -OnDone { Show-FriasRunDone $global:FriasRunDry; & $global:FriasDoScan }
        })
    $W.btnRunDefaults.Add_Click({ try { Start-Process 'ms-settings:defaultapps' } catch { } })
    $W.btnRunReport.Add_Click({ & $global:FriasGoTo 'navReport' })
    $W.btnRunLog.Add_Click({ & $global:FriasGoTo 'navLog' })
    $W.txtNeverRemove.Text = (Get-FriasNeverRemoveDefault) -join "`r`n"

    Build-FriasPresets
    Build-FriasAppsTab
    Build-FriasTweaksTab @{}
    Build-FriasCleanupTab
    Build-FriasDevStacks
    Build-FriasFocusOpts
    Build-FriasSystemPage
    # ícones: barra de ferramentas, títulos e banner da placa de vídeo
    $W.navMaint.Tag = Get-FriasIcon 'utilities-system-monitor' 16
    $navIcons = @{ navHome = 'go-home'; navApps = 'package-x-generic'; navTweaks = 'preferences-system'; navBloat = 'user-trash-full'
        navStartup = 'preferences-system-session'; navSystem = 'computer'; navDev = 'utilities-terminal'; navDiag = 'utilities-system-monitor'; navReport = 'x-office-presentation' }
    foreach ($k in $navIcons.Keys) { $W[$k].Tag = Get-FriasIcon $navIcons[$k] 16 }
    foreach ($p in @(@('navUndo', 'edit-undo'), @('navLog', 'text-x-generic'), @('navSettings', 'preferences-desktop'))) { $W[$p[0]].Content = New-FriasIconImage $p[1] 22 }
    $W.imgGpu.Source = Get-FriasIcon 'video-display' 32
    Add-FriasHeadingIcons $win
    Start-FriasIconLoader

    # --- idioma: troca reabre a janela no outro idioma, mantendo as escolhas
    $ui.Loading = $true
    if ($global:FriasCtx.Lang -eq 'en') { $W.rbLangEn.IsChecked = $true } else { $W.rbLangPt.IsChecked = $true }
    $ui.Loading = $false
    foreach ($rb in 'rbLangPt', 'rbLangEn') {
        $W[$rb].Add_Checked({
                param($s)
                $ui = $global:FriasUi
                if ($ui.Loading) { return }
                $lang = if ($s.Name -eq 'rbLangEn') { 'en' } else { 'pt' }
                if ($lang -eq $global:FriasCtx.Lang) { return }
                if ($ui.Busy) {
                    $ui.Loading = $true; $(if ($lang -eq 'en') { $ui.W.rbLangPt } else { $ui.W.rbLangEn }).IsChecked = $true; $ui.Loading = $false
                    Show-FriasDialog 'Só um instante' 'Ainda tem uma tarefa rodando. Assim que ela acabar, dá para trocar o idioma.' -InfoOnly
                    return
                }
                try { Set-FriasSetting 'lang' $lang } catch { }
                $ui.Relaunch = @{ Lang = $lang; Profile = $(if ($ui.Scan) { Get-FriasUiProfile } else { $ui.InitialProfile }) }
                $ui.ForceClose = $true
                $ui.Win.Close()
            })
    }

    # --- navegação
    $pages = [ordered]@{ navHome = 'pageHome'; navDiag = 'pageDiag'; navApps = 'pageApps'; navTweaks = 'pageTweaks'; navBloat = 'pageBloat'; navStartup = 'pageStartup'; navDev = 'pageDev'; navSystem = 'pageSystem'; navReport = 'pageReport'; navUndo = 'pageUndo'; navLog = 'pageLog'; navSettings = 'pageSettings' }
    $ui.Pages = $pages
    foreach ($nav in $pages.Keys) {
        $W[$nav].Add_Checked({
                param($s)
                $ui = $global:FriasUi
                foreach ($k in $ui.Pages.Keys) { $ui.W[$ui.Pages[$k]].Visibility = $(if ($k -eq $s.Name) { 'Visible' } else { 'Collapsed' }) }
                $ui.W.pageRun.Visibility = 'Collapsed'
                $ui.W.navMaint.IsChecked = ($s.Name -in 'navStartup', 'navDiag', 'navReport')
                $ui.W.txtCrumb.Text = "Frias.dev PC Setup  /  $($s.Content)"
            })
    }
    $W.txtCrumb.Text = "Frias.dev PC Setup  /  $($W.navHome.Content)"
    $global:FriasGoTo = { param($nav) $global:FriasUi.W[$nav].IsChecked = $true }

    $W.navMaint.Add_Click({
            $ui = $global:FriasUi
            if (-not $ui.MaintMenu) {
                $m = New-Object System.Windows.Controls.ContextMenu
                foreach ($it in @(@('navStartup', 'Inicialização', 'preferences-system-session', 'O que abre junto com o Windows'), @('navDiag', 'Diagnóstico', 'utilities-system-monitor', 'O que está pesando no PC agora'), @('navReport', 'Antes e depois', 'x-office-presentation', 'Compara o PC antes e depois de aplicar'))) {
                    $mi = New-Object System.Windows.Controls.MenuItem
                    $mi.Header = T $it[1]; $mi.Tag = $it[0]; $mi.ToolTip = T $it[3]
                    $mi.Icon = New-FriasIconImage $it[2] 16
                    $mi.Add_Click({ param($s) $global:FriasUi.W["$($s.Tag)"].IsChecked = $true })
                    [void]$m.Items.Add($mi)
                }
                $m.PlacementTarget = $ui.W.navMaint; $m.Placement = 'Bottom'
                $ui.MaintMenu = $m
            }
            $ui.MaintMenu.IsOpen = $true
            $cur = @('navStartup', 'navDiag', 'navReport' | Where-Object { $ui.W[$_].IsChecked })
            $ui.W.navMaint.IsChecked = [bool]$cur
        })

    # --- janela sem moldura
    $W.btnMin.Add_Click({ $global:FriasUi.Win.WindowState = 'Minimized' })
    $W.btnMax.Add_Click({ $w = $global:FriasUi.Win; $w.WindowState = $(if ($w.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' }) })
    $W.btnClose.Add_Click({ $global:FriasUi.Win.Close() })
    $win.Add_StateChanged({
            $ui = $global:FriasUi
            $max = $ui.Win.WindowState -eq 'Maximized'
            # maximizada sem moldura passa um pouco da tela: compensa com margem
            $ui.W.root.Margin = $(if ($max) { '7' } else { '0' })
            $ui.W.btnMax.Content = $(if ($max) { [string][char]0xE923 } else { [string][char]0xE922 })
        })

    # --- diálogo
    $W.ovlCancel.Add_Click({ $global:FriasUi.W.ovl.Visibility = 'Collapsed'; $global:FriasUi.DialogOk = $null })
    $W.ovlOk.Add_Click({
            $ui = $global:FriasUi
            $ui.W.ovl.Visibility = 'Collapsed'
            $cb = $ui.DialogOk; $ui.DialogOk = $null
            if ($cb) { & $cb }
        })

    # --- timer: log, progresso, resumo e ícones
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $ui.Tick = 0
    $timer.Add_Tick({
            $ui = $global:FriasUi
            $ui.Tick++
            $line = $null; $sb = New-Object Text.StringBuilder
            while ($ui.Sync.Log.TryDequeue([ref]$line)) { [void]$sb.AppendLine($line) }
            if ($sb.Length) { $ui.W.txtLog.AppendText($sb.ToString()); $ui.W.txtLog.ScrollToEnd() }
            if ($ui.Busy) {
                if ($ui.Sync.ProgressTotal -gt 0) { $ui.W.pb.Value = [math]::Min(100, 100 * $ui.Sync.ProgressDone / $ui.Sync.ProgressTotal) }
                else { $ui.W.pb.Value = ($ui.W.pb.Value + 2) % 100 }
                if ($ui.Sync.ProgressText) { $ui.W.txtStatus.Text = $ui.Sync.ProgressText }
                if ($ui.Sync.Done) { Complete-FriasWorker }
            }
            foreach ($id in @($ui.IconDone.Keys)) {
                if (-not $ui.IconApplied.ContainsKey($id)) { $ui.IconApplied[$id] = $true; Set-FriasTileIcon $id $ui.IconDone[$id] }
            }
            if ($ui.RunActive) { Update-FriasRunView }
            if ($ui.Tick % 4 -eq 0) { Update-FriasSummary; Receive-FriasSideJobs; Update-FriasDiskBar; Update-FriasKitStates }
            if ($global:FriasCtx.Lang -eq 'en' -and $ui.W.txtStatus.Text -ne $ui.LastStatus) {
                $ui.LastStatus = Convert-FriasText $ui.W.txtStatus.Text; $ui.W.txtStatus.Text = $ui.LastStatus
            }
        })
    $timer.Start()

    # --- scan
    $global:FriasDoScan = {
        $global:FriasUi.W.txtStatus.Text = T 'Vendo o que tem nesse PC...'
        New-FriasWorker -Job 'scan' -OnDone {
            param($r)
            $ui = $global:FriasUi
            if (-not $r) { return }
            $first = -not $ui.Scan
            $ui.Scan = $r
            $ui.WslDefault = $r.WslDefault
            Update-FriasAppsInstalled $r
            Build-FriasTweaksTab $r.Tweaks
            Build-FriasBloatTab $r.Appx
            Build-FriasStartupTab $r.Startup
            Build-FriasStartupChart $r.Startup $r.StartupRam
            Update-FriasStacksFound $r.DevDetected
            Update-FriasGpuBanner $r.Gpu
            Update-FriasReportChart $r.LastCompare
            $ui.DiskSig = $null
            Build-FriasUndoTab $r.Journals
            Build-FriasStats $r.Snapshot
            Update-FriasFocusUi $r.Focus
            $ui.W.btnShowPost.Visibility = $(if ($r.PostReport) { 'Visible' } else { 'Collapsed' })
            $ui.W.btnPostReboot.Content = $(if ($r.PostPending) { T 'Medição agendada ✓' } else { T 'Medir depois de reiniciar' })
            if ($r.PostReport -and $first) { $ui.W.txtReport.Text = $r.PostReport }
            $ui.W.txtWslCurrent.Text = $r.WslCurrent
            $ui.W.txtDockerDisks.Text = $(if ($r.Docker) { ($r.Docker | ForEach-Object { '{0,6:N1} GB  {1}' -f $_.SizeGB, $_.Path }) -join "`n" } else { T 'Nenhum disco do Docker/WSL encontrado.' })
            if ($first) {
                if ($ui.InitialProfile) { Set-FriasUiProfile $ui.InitialProfile; $ui.ProfileName = $ui.InitialProfile.name }
                else {
                    $p = New-FriasEmptyProfile; $p.dev.wslconfig = $r.WslDefault; $p.dev.wslconfig.enabled = $false
                    $p.dev.defenderExclusions = $r.DefSuggest
                    Set-FriasUiProfile $p
                }
            }
            $ui.W.txtStatus.Text = T 'Pronto. Escolha um ponto de partida ou marque o que quiser.'
            if ($first) { Start-FriasUpgradeCheck; Start-FriasSystemScan }
            if (-not $ui.Diag) { & $global:FriasDoDiag }
        }
    }
    $global:FriasDoDiag = {
        $global:FriasUi.W.txtStatus.Text = T 'Medindo o PC...'
        New-FriasWorker -Job 'diag' -OnDone {
            param($r)
            $global:FriasUi.Diag = @($r)
            Build-FriasDiag @($r)
            $global:FriasUi.W.txtStatus.Text = T 'Pronto.'
        }
    }

    # --- eventos
    $W.btnImport.Add_Click({
            $dlg = New-Object Microsoft.Win32.OpenFileDialog
            $dlg.Filter = 'Perfil JSON (*.json)|*.json'
            if ($dlg.ShowDialog()) {
                try {
                    $p = Import-FriasProfile $dlg.FileName
                    Set-FriasUiProfile $p; $global:FriasUi.ProfileName = $p.name
                    foreach ($rb in $global:FriasUi.PresetButtons.Values) { $global:FriasUi.Loading = $true; $rb.IsChecked = $false; $global:FriasUi.Loading = $false }
                    $global:FriasUi.W.txtStatus.Text = "Perfil importado: $($p.name)"
                } catch { Show-FriasDialog 'Não deu para importar' "O arquivo não parece um perfil válido.`n`n$($_.Exception.Message)" -InfoOnly }
            }
        })
    $W.btnExport.Add_Click({
            $dlg = New-Object Microsoft.Win32.SaveFileDialog
            $dlg.Filter = 'Perfil JSON (*.json)|*.json'; $dlg.FileName = 'frias-perfil.json'
            if ($dlg.ShowDialog()) { Export-FriasProfile (Get-FriasUiProfile) $dlg.FileName; $global:FriasUi.W.txtStatus.Text = "Exportado: $($dlg.FileName)" }
        })

    $W.btnApply.Add_Click({
            $ui = $global:FriasUi
            $p = Get-FriasUiProfile
            $run = {
                $ui = $global:FriasUi
                $pl = Get-FriasUiProfile
                $global:FriasRunDry = [bool]$ui.W.chkDryRun.IsChecked
                Start-FriasRunView -AppIds @($pl.apps) -Title $(if ($global:FriasRunDry) { T 'Testando...' } else { T 'Aplicando...' })
                New-FriasWorker -Job 'plan' -Arg @{ Plan = $pl; NoRestore = [bool]$ui.W.chkNoRestore.IsChecked } -OnDone {
                    param($r)
                    if ($r) { $global:FriasUi.W.txtReport.Text = $r }
                    Show-FriasRunDone $global:FriasRunDry
                    & $global:FriasDoScan
                }
            }
            if ($ui.W.chkDryRun.IsChecked) { & $run; return }
            Show-FriasDialog 'Aplicar de verdade?' ("$(Get-FriasPlanSummary $p)`n`n" + (T 'Antes de mexer em qualquer coisa, a ferramenta cria um ponto de restauração e guarda uma cópia do registro.')) -OkText 'Aplicar' -OnOk $run
        })
    $W.btnCancel.Add_Click({ $global:FriasUi.Sync.Cancel = $true; $global:FriasUi.W.txtStatus.Text = T 'Parando assim que o passo atual terminar...' })

    $W.chkFossOnly.Add_Click({ Update-FriasAppFilter })
    $W.chkInstalledOnly.Add_Click({ Update-FriasAppFilter })
    $global:FriasSelApps = { @($global:FriasUi.AppChecks.Keys | Where-Object { $global:FriasUi.AppChecks[$_].IsChecked }) }
    $W.btnAppsSelectUpdates.Add_Click({ foreach ($id in $global:FriasUi.AppTiles.Keys) { if ($global:FriasUi.AppTiles[$id].Update) { $global:FriasUi.AppChecks[$id].IsChecked = $true } } })
    $W.btnAppsUpdate.Add_Click({
            $ids = & $global:FriasSelApps
            if (-not $ids) { Show-FriasDialog 'Nenhum app marcado' 'Marque os apps que quer atualizar.' -InfoOnly; return }
            & $global:FriasGoTo 'navLog'
            New-FriasWorker -Job 'update-apps' -Arg $ids -OnDone { & $global:FriasDoScan; Start-FriasUpgradeCheck }
        })
    $W.btnAppsUninstall.Add_Click({
            $ids = & $global:FriasSelApps
            if (-not $ids) { Show-FriasDialog 'Nenhum app marcado' 'Marque os apps que quer desinstalar.' -InfoOnly; return }
            $global:FriasTmpIds = $ids
            $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'uninstall-apps' -Arg $global:FriasTmpIds -OnDone { & $global:FriasDoScan } }
            if ($global:FriasUi.W.chkDryRun.IsChecked) { & $go; return }
            $names = ($ids | ForEach-Object { $global:FriasUi.AppTiles[$_].Name }) -join ', '
            Show-FriasDialog 'Desinstalar?' ((T 'Vai desinstalar {0}. Não tem como desfazer.') -f $names) -OkText 'Desinstalar' -OnOk $go
        })
    $W.rbUpdDefault.Add_Checked({ Update-FriasUpdateDesc })
    $W.rbUpdSecurity.Add_Checked({ Update-FriasUpdateDesc })
    $W.rbUpdPause.Add_Checked({ Update-FriasUpdateDesc })
    $W.btnUpdApply.Add_Click({
            $ui = $global:FriasUi
            $global:FriasTmpMode = if ($ui.W.rbUpdSecurity.IsChecked) { 'security' } elseif ($ui.W.rbUpdPause.IsChecked) { 'pause' } else { 'default' }
            $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'updates' -Arg $global:FriasTmpMode -OnDone { Start-FriasSystemScan } }
            if ($ui.W.chkDryRun.IsChecked) { & $go; return }
            Show-FriasDialog 'Mudar o Windows Update?' $ui.W.txtUpdDesc.Text -OkText 'Aplicar' -OnOk $go
        })
    $W.btnDnsApply.Add_Click({
            $ui = $global:FriasUi
            $global:FriasTmpDnsSel = @($ui.DnsButtons.Keys | Where-Object { $ui.DnsButtons[$_].IsChecked })[0]
            $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'dns' -Arg $global:FriasTmpDnsSel -OnDone { Start-FriasSystemScan } }
            if ($ui.W.chkDryRun.IsChecked) { & $go; return }
            Show-FriasDialog 'Trocar o DNS?' ((T 'As conexões ativas vão passar a usar {0}. Dá para voltar em Desfazer.') -f $ui.DnsButtons[$global:FriasTmpDnsSel].Content) -OkText 'Trocar' -OnOk $go
        })
    $W.spApps.Add_SizeChanged({ Update-FriasTileWidths })
    $W.txtAppSearch.Add_TextChanged({ $global:FriasUi.W.txtSearchHint.Visibility = $(if ($global:FriasUi.W.txtAppSearch.Text) { 'Collapsed' } else { 'Visible' }); Update-FriasAppFilter })
    $mgr = { $ui = $global:FriasUi; if ($ui.W.rbMgrWinget.IsChecked) { 'winget' } elseif ($ui.W.rbMgrChoco.IsChecked) { 'choco' } else { 'auto' } }
    $global:FriasGetMgr = $mgr
    $W.btnAppsNone.Add_Click({ foreach ($cb in $global:FriasUi.AppChecks.Values) { $cb.IsChecked = $false } })
    $W.btnAppsInstall.Add_Click({
            $ids = @($global:FriasUi.AppChecks.Keys | Where-Object { $global:FriasUi.AppChecks[$_].IsChecked })
            if (-not $ids) { Show-FriasDialog 'Nenhum app marcado' 'Marque os apps que quer instalar.' -InfoOnly; return }
            $global:FriasRunDry = [bool]$global:FriasUi.W.chkDryRun.IsChecked
            Start-FriasRunView -AppIds $ids -AppsOnly -Title (T 'Instalando apps...')
            New-FriasWorker -Job 'install' -Arg @{ Ids = $ids; Manager = (& $global:FriasGetMgr) } -OnDone { Show-FriasRunDone $global:FriasRunDry; & $global:FriasDoScan }
        })
    $W.btnAppsUpgrade.Add_Click({ & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'upgrade' -Arg (& $global:FriasGetMgr) -OnDone { } })

    foreach ($rb in 'rbLvAll', 'rbLvSafe', 'rbLvAdv', 'rbLvAgg') { $W[$rb].Add_Checked({ Update-FriasTweakFilter }) }
    $W.btnTweakSafe.Add_Click({ foreach ($t in Get-FriasTweaks) { if ($t.Level -eq 'Seguro') { $global:FriasUi.TweakChecks[$t.Id].IsChecked = $true } } })
    $W.btnTweakNone.Add_Click({ foreach ($cb in $global:FriasUi.TweakChecks.Values) { $cb.IsChecked = $false } })

    $W.btnExclAdd.Add_Click({
            $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
            $dlg.Description = 'Pasta de código ou cache para o Defender ignorar'
            if ($dlg.ShowDialog() -eq 'OK') {
                $p = $dlg.SelectedPath
                $bad = @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:USERPROFILE, [Environment]::GetFolderPath('MyDocuments'), (Join-Path $env:USERPROFILE 'Downloads'), $env:TEMP)
                if ($bad -contains $p.TrimEnd('\')) { Show-FriasDialog 'Pasta ampla demais' "Excluir '$p' do antivírus deixaria muita coisa sem proteção. Escolha uma pasta de projeto ou de cache." -InfoOnly; return }
                if (-not ($global:FriasUi.W.lbExcl.Items -contains $p)) { [void]$global:FriasUi.W.lbExcl.Items.Add($p) }
            }
        })
    $W.btnExclRemove.Add_Click({ $s = $global:FriasUi.W.lbExcl.SelectedItem; if ($s) { $global:FriasUi.W.lbExcl.Items.Remove($s) } })

    $W.btnMeasure.Add_Click({
            New-FriasWorker -Job 'measure' -Arg @($global:FriasUi.CleanupChecks.Keys) -OnDone {
                param($r)
                foreach ($m in @($r)) {
                    $t = $global:FriasUi.CleanupSizes[$m.Id]
                    if ($t) { $t.Text = $(if ($m.SizeGB -ge 0.01) { '~{0:N2} GB' -f $m.SizeGB } else { T 'só dá para medir na hora' }) }; $global:FriasUi.CleanupGB[$m.Id] = [double]$m.SizeGB
                }
            }
        })
    $W.btnDockerSettings.Add_Click({
            $exe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
            if (Test-Path $exe) { Start-Process $exe } else { Show-FriasDialog 'Docker Desktop não encontrado' 'Instale pelo catálogo de apps (Docker Desktop).' -InfoOnly }
        })

    $W.btnGpu.Add_Click({
            $ui = $global:FriasUi; $tgt = $ui.GpuTarget
            if (-not $tgt) { return }
            if ($tgt.AppId -and $ui.AppChecks[$tgt.AppId]) {
                $ui.AppChecks[$tgt.AppId].IsChecked = $true; $ui.W.btnGpu.Content = T 'Marcado ✓'; $ui.W.btnGpu.IsEnabled = $false
            } else { try { Start-Process $tgt.Url } catch { } }
        })
    $W.btnShareCopy.Add_Click({
            $ui = $global:FriasUi
            $code = ConvertTo-FriasShareCode (Get-FriasUiProfile)
            [System.Windows.Clipboard]::SetText((Get-FriasShareCommand $code))
            $ui.W.txtStatus.Text = (T 'Comando copiado ({0} caracteres). É só mandar: quem colar no PowerShell abre com o seu setup marcado.') -f (Get-FriasShareCommand $code).Length
        })
    $W.btnSharePaste.Add_Click({
            Show-FriasDialog 'Abrir um setup compartilhado' 'Cole o comando, o código (fs1.…) ou o link que te mandaram. Ele só marca as opções: você revisa tudo antes de aplicar.' -OkText 'Abrir' -WithInput -OnOk {
                $ui = $global:FriasUi
                $s = "$($ui.W.ovlInput.Text)".Trim()
                if ($s -match '-Config\s+"?([^"\s]+)') { $s = $Matches[1] }   # colaram o comando inteiro
                if (-not $s) { return }
                try {
                    $p = Import-FriasProfileSource $s
                    Set-FriasUiProfile $p; $ui.ProfileName = $p.name
                    foreach ($rb in $ui.PresetButtons.Values) { $ui.Loading = $true; $rb.IsChecked = $false; $ui.Loading = $false }
                    $ui.W.txtStatus.Text = (T 'Setup aberto: {0} apps, {1} ajustes. Revise as telas e clique em {2}.') -f @($p.apps).Count, @($p.tweaks).Count, $ui.W.txtApply.Text
                } catch { Show-FriasDialog 'Não deu para abrir' ((T 'Esse código ou link não funcionou.') + "`n`n$($_.Exception.Message)") -InfoOnly }
            }
        })
    $W.btnStacksFound.Add_Click({
            $ui = $global:FriasUi
            foreach ($id in @($ui.StacksFound)) { $ui.StackChecks[$id].IsChecked = $true; Set-FriasStackSelection $id $true }
            $ui.W.spStacksFound.Visibility = 'Collapsed'
        })
    $W.btnDiagRun.Add_Click({ & $global:FriasDoDiag })
    $W.btnHomeDiag.Add_Click({ & $global:FriasGoTo 'navDiag' })
    $W.btnPostReboot.Add_Click({
            New-FriasWorker -Job 'postreboot' -OnDone {
                param($r)
                $ui = $global:FriasUi
                if ($r) { $ui.W.btnPostReboot.Content = 'Medição agendada ✓'; $ui.W.txtStatus.Text = 'Agendado: 3 minutos depois do próximo login a ferramenta mede o PC sozinha.' }
                else { $ui.W.txtStatus.Text = $(if ($ui.W.chkDryRun.IsChecked) { T 'Modo teste: nada foi agendado. Desligue o modo teste para agendar.' } else { 'Não deu para agendar: veja o Log.' }) }
            }
        })
    $W.btnShowPost.Add_Click({ if ($global:FriasUi.Scan.PostReport) { $global:FriasUi.W.txtReport.Text = $global:FriasUi.Scan.PostReport } })
    $W.chkFocus.Add_Click({
            $ui = $global:FriasUi
            $on = [bool]$ui.W.chkFocus.IsChecked
            $opts = @($ui.FocusChecks.Values | Where-Object IsChecked | ForEach-Object { "$($_.Tag)" })
            if ($on -and -not $opts) { $ui.W.chkFocus.IsChecked = $false; Show-FriasDialog 'Nada marcado' 'Marque pelo menos uma opção do Modo Foco.' -InfoOnly; return }
            $job = if ($on) { 'focus-on' } else { 'focus-off' }
            New-FriasWorker -Job $job -Arg $opts -OnDone {
                param($state)
                Update-FriasFocusUi $state
                $ui = $global:FriasUi
                if ($ui.W.chkDryRun.IsChecked) { $ui.W.txtStatus.Text = T 'Modo teste: o Log mostra o que seria fechado. Desligue o modo teste para valer.' }
            }
        })
    $W.btnCompare.Add_Click({ New-FriasWorker -Job 'compare' -OnDone { param($r) if ($r) { $global:FriasUi.W.txtReport.Text = "$($r.Text)"; Update-FriasReportChart $r.Data } } })
    $W.btnBaseline.Add_Click({ New-FriasWorker -Job 'baseline' -OnDone { param($r) $global:FriasUi.W.txtReport.Text = "$r" } })
    $W.btnOpenReports.Add_Click({ Initialize-FriasState; Start-Process explorer.exe (Join-Path $global:FriasCtx.StateDir 'reports') })
    $W.btnOpenState.Add_Click({ Initialize-FriasState; Start-Process explorer.exe $global:FriasCtx.StateDir })
    $W.btnRestoreUi.Add_Click({ Start-Process rstrui.exe })
    $W.btnClearIcons.Add_Click({
            $ui = $global:FriasUi
            Get-ChildItem (Join-Path $global:FriasCtx.StateDir 'icons') -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            $ui.IconDone.Clear(); $ui.IconApplied = @{}
            Build-FriasAppsTab
            if ($ui.Scan) { Update-FriasAppsInstalled $ui.Scan }
            Start-FriasIconLoader
            $ui.W.txtStatus.Text = 'Baixando os ícones de novo...'
        })

    $global:FriasUndo = {
        param([string[]]$ids)
        if (-not $ids) { Show-FriasDialog 'Nada marcado' 'Marque o que quer desfazer.' -InfoOnly; return }
        $global:FriasUndoIds = $ids
        $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'undo' -Arg $global:FriasUndoIds -OnDone { & $global:FriasDoScan } }
        if ($global:FriasUi.W.chkDryRun.IsChecked) { & $go; return }
        Show-FriasDialog 'Desfazer?' ((T 'Volta {0} item(s) para como estava antes.') -f $ids.Count) -OkText 'Desfazer' -OnOk $go
    }
    $W.btnUndoSel.Add_Click({ & $global:FriasUndo @($global:FriasUi.UndoChecks.Keys | Where-Object { $global:FriasUi.UndoChecks[$_].IsChecked }) })
    $W.btnUndoAll.Add_Click({ & $global:FriasUndo @($global:FriasUi.UndoChecks.Keys) })

    $win.Add_Closing({
            param($s, $e)
            $ui = $global:FriasUi
            if ($ui.Busy -and -not $ui.ForceClose) {
                $e.Cancel = $true
                Show-FriasDialog 'Tem uma tarefa rodando' 'Se fechar agora, ela para depois do passo atual. Fechar mesmo assim?' -OkText 'Fechar' -OnOk {
                    $global:FriasUi.Sync.Cancel = $true; $global:FriasUi.ForceClose = $true; $global:FriasUi.Win.Close()
                }
            }
        })
    $win.Add_ContentRendered({ Update-FriasSummary; & $global:FriasDoScan })

    Write-FriasLog "Frias.dev PC Setup $($global:FriasCtx.Version) iniciado ($(if ($global:FriasCtx.IsAdmin) { 'admin' } else { 'sem admin' }))." info
    [void]$win.ShowDialog()
    foreach ($j in @($ui.SideJobs.Values)) { try { $j.PS.Stop(); $j.PS.Dispose() } catch { } }
    $timer.Stop()
    try { $ui.IconPS.Stop(); $ui.IconPS.Dispose() } catch { }
    $global:FriasCtx.Sync = $null
    return $ui.Relaunch
}
#endregion

#region 90-main.ps1
# ---------------------------------------------------------------------------
# Entrada: elevação, modos de linha de comando e GUI.
# ---------------------------------------------------------------------------

function Get-FriasArgsLine {
    $a = @()
    if ($Preset) { $a += "-Preset `"$Preset`"" }
    if ($Config) { $a += "-Config `"$(if (Test-Path -LiteralPath $Config) { (Resolve-Path $Config).Path } else { $Config })`"" }
    if ($Run) { $a += '-Run' }
    if ($DryRun) { $a += '-DryRun' }
    if ($Export) { $a += "-Export `"$Export`"" }
    if ($Undo) { $a += "-Undo `"$Undo`"" }
    if ($Report) { $a += '-Report' }
    if ($ContinueWithoutRestorePoint) { $a += '-ContinueWithoutRestorePoint' }
    if ($PackageManager) { $a += "-PackageManager $PackageManager" }
    if ($Diagnose) { $a += '-Diagnose' }
    if ($Focus) { $a += "-Focus $Focus" }
    if ($Lang) { $a += "-Lang $Lang" }
    $a -join ' '
}

function Start-FriasElevated {
    # Reabre como admin. Se veio por "irm | iex" não existe arquivo, então
    # salvamos uma cópia local a partir do bootstrap.
    $exe = (Get-Process -Id $PID).Path
    if (-not $exe) { $exe = 'powershell.exe' }
    if ($PSCommandPath) {
        $argLine = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`" $(Get-FriasArgsLine)"
    } else {
        $argLine = "-NoProfile -ExecutionPolicy Bypass -STA -Command `"irm '$($global:FriasCtx.BootstrapUrl)' | iex`""
    }
    try {
        Start-Process -FilePath $exe -ArgumentList $argLine -Verb RunAs
        return $true
    } catch {
        Write-Host 'Precisa de permissão de administrador. Rode de novo e aceite o UAC (ou use -NoElevate para só simular).' -ForegroundColor Yellow
        return $false
    }
}

# Banner no terminal enquanto a janela carrega. ASCII puro (o bloco █ vira lixo
# em console fora de UTF-8), revelado linha a linha, nas cores da marca.
function Show-FriasBanner {
    $art = @(
        '#### ###  ###   ##   ###      ###  #### #  #',
        '#    #  #  #   #  # #         #  # #    #  #',
        '###  ###   #   ####  ##       #  # ###  #  #',
        '#    # #   #   #  #    #      #  # #    #  #',
        '#    #  # ###  #  # ###  #    ###  ####  ##'
    )
    try {
        Write-Host ''
        foreach ($line in $art) { Write-Host "  $line" -ForegroundColor Cyan; Start-Sleep -Milliseconds 45 }
        Write-Host ''
        Write-Host ("  frias.dev PC Setup  v{0}" -f $global:FriasCtx.Version) -ForegroundColor White
        Write-Host ("  " + (T 'seu Windows pronto depois de formatar')) -ForegroundColor DarkGray
        Write-Host ''
        Write-Host -NoNewline ("  " + (T 'abrindo a interface')) -ForegroundColor DarkCyan
        for ($i = 0; $i -lt 3; $i++) { Start-Sleep -Milliseconds 110; Write-Host -NoNewline '.' -ForegroundColor DarkCyan }
        Write-Host ''
    } catch { }   # nunca deixar o banner atrapalhar a abertura
}

function Start-Frias {
    if ($PostReboot) { Invoke-FriasPostReboot; return }   # chamado pela tarefa agendada
    $needsAdmin = -not ($NoElevate -or $Export -or $Report -or $Diagnose -or ($Run -and $DryRun) -or ($Focus -and $DryRun))
    if ($needsAdmin -and -not $global:FriasCtx.IsAdmin) {
        if (Start-FriasElevated) { return }
        $global:FriasCtx.DryRun = $true
        Write-Host 'Seguindo sem admin em modo dry-run.' -ForegroundColor Yellow
    }
    Initialize-FriasState
    $global:FriasCtx.Lang = Resolve-FriasLang $Lang

    if ($Diagnose) {
        $color = @{ ok = 'Green'; warn = 'Yellow'; bad = 'Red'; info = 'Cyan' }
        $mark = @{ ok = ' ok '; warn = ' !! '; bad = 'RUIM'; info = 'info' }
        foreach ($c in Get-FriasDiagnostics) {
            Write-Host ("[{0}] {1,-11} {2}: {3}" -f $mark[$c.Status], $c.Area, $c.Title, $c.Value) -ForegroundColor $color[$c.Status]
            if ($c.Status -ne 'ok') { Write-Host "       $($c.Detail)$(if ($c.FixKind -eq 'tweak') { "  (tweak: $($c.FixArg))" })" -ForegroundColor DarkGray }
        }
        return
    }
    if ($Focus) {
        if ($Focus -eq 'on') { Start-FriasFocus } else { Stop-FriasFocus }
        return
    }

    $profileObj = $null
    if ($Config) { $profileObj = Import-FriasProfileSource $Config }
    elseif ($Preset) {
        if ((Get-FriasPresetNames) -notcontains $Preset.ToLower()) { throw "Perfil desconhecido: $Preset (use: $((Get-FriasPresetNames) -join ', '))" }
        $profileObj = Get-FriasPreset $Preset
    }

    if ($PackageManager -and $profileObj) { $profileObj.packageManager = $PackageManager }

    if ($Export) {
        if (-not $profileObj) { $profileObj = New-FriasEmptyProfile }
        Export-FriasProfile $profileObj $Export
        return
    }
    if ($Undo) {
        $ids = if ($Undo -eq 'all') { @(Get-FriasJournals | ForEach-Object Id) } else { @($Undo -split ',') }
        foreach ($id in $ids) { Undo-FriasJournal -Id $id.Trim() }
        return
    }
    if ($Report) {
        $now = Get-FriasSnapshot
        $base = Get-FriasBaseline
        if ($base) { Write-Host (Format-FriasCompare $base $now 'Linha de base x agora') }
        else { Save-FriasBaseline $now; Write-Host "Linha de base salva agora ($($now.Taken)). Rode -Report de novo depois para comparar." }
        return
    }
    if ($Run) {
        if (-not $profileObj) { throw 'Use -Run junto com -Preset ou -Config.' }
        Write-Host (((Get-FriasPlanSummary $profileObj) -split "`r?`n" | ForEach-Object { Convert-FriasText $_ }) -join "`n")
        $text = Invoke-FriasPlan -Plan $profileObj -ContinueWithoutRestorePoint:$ContinueWithoutRestorePoint
        if ($text) { Write-Host ''; Write-Host $text }
        return
    }

    # GUI: WPF precisa de thread STA
    if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
        if ($PSCommandPath) {
            Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`" $(Get-FriasArgsLine) -NoElevate" -Wait
            return
        }
        throw 'A GUI precisa de PowerShell em modo STA (powershell.exe -STA).'
    }
    # trocar o idioma fecha a janela e abre de novo no outro idioma, com as mesmas escolhas
    Show-FriasBanner
    $next = Show-FriasGui -InitialProfile $profileObj
    while ($next) {
        $global:FriasCtx.Lang = $next.Lang
        $global:FriasEnCache = $null
        $next = Show-FriasGui -InitialProfile $next.Profile
    }
}

try { Start-Frias }
catch {
    Write-Host "Erro: $($_.Exception.Message)" -ForegroundColor Red
    if ($global:FriasCtx.LogFile) { Write-Host "Log: $($global:FriasCtx.LogFile)" }
    # sai com erro quando roda como arquivo (-File); via 'irm | iex' não fecha o PowerShell da pessoa
    if ($PSCommandPath) { exit 1 }
}
#endregion

