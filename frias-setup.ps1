<#
  Frias.dev PC Setup
  Setup e otimização do Windows 11 com GUI: apps via winget, tweaks em níveis,
  remoção de bloatware, perfil de dev, dry-run, relatório antes/depois e desfazer.

  Uso rápido (admin):  irm frias.dev/setup | iex
  Uso local:           powershell -ExecutionPolicy Bypass -File .\frias-setup.ps1 [-DryRun] [-Preset dev]

  Parâmetros:
    -Preset <dev|gamer|criador|frias>  pré-seleciona um perfil embutido
    -Config <arquivo.json>             importa um perfil exportado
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
    Version       = '2026.11.27'
    BootstrapUrl  = 'https://frias.dev/setup'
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
    $h['ativado'] = 'enabled'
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
    $h['Kit "{0}" marcado: {1} apps.'] = 'Kit "{0}" selected: {1} apps.'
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
    $h['Marcar os seguros'] = 'Select safe ones'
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
    $h['Ajustes'] = 'Settings'
    $h['Arquivos'] = 'Files'
    $h['Atualizar'] = 'Update'
    $h['Atualizar todos'] = 'Update all'
    $h['Calcular tamanhos'] = 'Calculate sizes'
    $h['Carregando...'] = 'Loading...'
    $h['Desenvolvimento'] = 'Development'
    $h['Ferramentas Microsoft'] = 'Microsoft tools'
    $h['Instalar'] = 'Install'
    $h['Limpeza'] = 'Cleanup'
    $h['Lista conhecida'] = 'Known list'
    $h['Modo Foco'] = 'Focus Mode'
    $h['Nunca remover'] = 'Never remove'
    $h['Ociosa (s)'] = 'Idle (s)'
    $h['Pausar 5 semanas'] = 'Pause 5 weeks'
    $h['Perfil em JSON'] = 'Profile as JSON'
    $h['Remover'] = 'Remove'
    $h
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
    Write-FriasLog "Instalando $($Ids.Count) app(s) via $(@{ winget = 'winget'; choco = 'Chocolatey'; auto = 'winget + Chocolatey' }[$Manager])" step

    $hasWinget = [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
    $needChoco = $Manager -eq 'choco' -or ($Manager -eq 'auto' -and -not $hasWinget)
    if (Test-FriasDryRun) {
        foreach ($id in $Ids) {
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
        if ($wingetInstalled -contains $id -or ($choco -and $chocoInstalled -contains $choco.ToLower())) { Write-FriasLog "já instalado: $name" info; continue }
        Write-FriasLog "instalando $name ..." info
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
        if ($ok) { Write-FriasLog "instalado: $name" ok } else { Write-FriasLog "não instalado: $name" error }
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
# nível e impacto. Ficaram DE FORA de propósito (risco alto, ganho pequeno):
# desligar BitLocker, desligar IPv6, serviços em manual em massa, remover o Edge.
# ---------------------------------------------------------------------------

function Get-FriasTweaksExtra {
    $R = { param($Path, $Name, $Value, $Type = 'DWord') [pscustomobject]@{ Path = $Path; Name = $Name; Value = $Value; Type = $Type } }
    $ADV = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    $tw = {
        param($Id, $Level, $Admin, $Restart, $Profiles, $Name, $Desc, $Impact, $Note, $Reg, $Apply, $Test)
        [pscustomobject]@{ Id = $Id; Level = $Level; Admin = $Admin; Restart = $Restart; Profiles = @($Profiles); Name = $Name; Desc = $Desc
            Impact = $Impact; ImpactNote = $Note; Reg = @($Reg); Apply = $Apply; Test = $Test }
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

function Get-FriasDefenderSuggestions {
    $s = New-Object System.Collections.Generic.List[string]
    foreach ($p in @(
            (Join-Path $env:LOCALAPPDATA 'npm-cache'), (Join-Path $env:APPDATA 'npm'),
            (Join-Path $env:LOCALAPPDATA 'pnpm'), (Join-Path $env:LOCALAPPDATA 'go-build'),
            (Join-Path $env:USERPROFILE 'go'), (Join-Path $env:USERPROFILE '.cargo'),
            (Join-Path $env:LOCALAPPDATA 'Docker\wsl'), (Join-Path $env:USERPROFILE 'source\repos'),
            (Join-Path $env:USERPROFILE 'dev'), (Join-Path $env:USERPROFILE 'projects'))) {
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
    $go = (Get-Command go.exe -ErrorAction SilentlyContinue)
    $goCache = if ($go) { (& go.exe env GOCACHE 2>$null) } else { Join-Path $env:LOCALAPPDATA 'go-build' }
    $goMod = if ($go) { (& go.exe env GOMODCACHE 2>$null) } else { Join-Path $env:USERPROFILE 'go\pkg\mod' }
    @(
        [pscustomobject]@{ Id = 'temp'; Name = 'Temporários (usuário e Windows)'; Admin = $false; Profiles = @('dev', 'gamer', 'criador')
            Paths = @($env:TEMP, (Join-Path $env:SystemRoot 'Temp')); Cmd = $null }
        [pscustomobject]@{ Id = 'gpu-shaders'; Name = 'Cache de shaders (NVIDIA/AMD/DirectX)'; Admin = $false; Profiles = @('gamer')
            Paths = @((Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache'), (Join-Path $env:LOCALAPPDATA 'NVIDIA\GLCache'), (Join-Path $env:LOCALAPPDATA 'D3DSCache'), (Join-Path $env:LOCALAPPDATA 'AMD\DxCache'), (Join-Path $env:LOCALAPPDATA 'AMD\DxcCache')); Cmd = $null }
        [pscustomobject]@{ Id = 'npm'; Name = 'Cache do npm'; Admin = $false; Profiles = @('dev')
            Paths = @((Join-Path $env:LOCALAPPDATA 'npm-cache')); Cmd = { if (Get-Command npm -ErrorAction SilentlyContinue) { & npm cache clean --force 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'pnpm'; Name = 'Store do pnpm (só pacotes sem uso)'; Admin = $false; Profiles = @('dev')
            Paths = @(); Cmd = { if (Get-Command pnpm -ErrorAction SilentlyContinue) { & pnpm store prune 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'go-build'; Name = 'Cache de build do Go'; Admin = $false; Profiles = @('dev')
            Paths = @($goCache); Cmd = { if (Get-Command go -ErrorAction SilentlyContinue) { & go clean -cache 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'go-mod'; Name = 'Cache de módulos do Go (baixa de novo depois)'; Admin = $false; Profiles = @()
            Paths = @($goMod); Cmd = { if (Get-Command go -ErrorAction SilentlyContinue) { & go clean -modcache 2>&1 | Out-Null } } }
        [pscustomobject]@{ Id = 'docker'; Name = 'Docker: imagens sem uso e cache de build'; Admin = $false; Profiles = @('dev')
            Paths = @(); Cmd = {
                if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Write-FriasLog 'docker não encontrado' info; return }
                $null = & docker info 2>&1
                if ($LASTEXITCODE -ne 0) { Write-FriasLog 'Docker não está rodando: abra o Docker Desktop para limpar.' warn; return }
                & docker image prune -a -f 2>&1 | Select-Object -Last 1 | ForEach-Object { Write-FriasLog "docker image prune: $_" info }
                & docker builder prune -a -f 2>&1 | Select-Object -Last 1 | ForEach-Object { Write-FriasLog "docker builder prune: $_" info }
            } }
        [pscustomobject]@{ Id = 'wu-cache'; Name = 'Downloads do Windows Update'; Admin = $true; Profiles = @()
            Paths = @((Join-Path $env:SystemRoot 'SoftwareDistribution\Download')); Cmd = {
                Stop-Service wuauserv -Force -ErrorAction SilentlyContinue
                Clear-FriasFolder (Join-Path $env:SystemRoot 'SoftwareDistribution\Download')
                Start-Service wuauserv -ErrorAction SilentlyContinue
            } }
        [pscustomobject]@{ Id = 'recycle'; Name = 'Esvaziar a Lixeira'; Admin = $false; Profiles = @()
            Paths = @(); Cmd = { Clear-RecycleBin -Force -ErrorAction SilentlyContinue } }
        [pscustomobject]@{ Id = 'delivery-cache'; Name = 'Cache da Otimização de Entrega (Windows Update)'; Admin = $true; Profiles = @()
            Paths = @(); Cmd = { if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) { Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue } } }
        [pscustomobject]@{ Id = 'winsxs'; Name = 'Componentes antigos do Windows (WinSxS, demora alguns minutos)'; Admin = $true; Profiles = @()
            Paths = @(); Cmd = {
                $r = Invoke-FriasExternal 'dism.exe' @('/Online', '/Cleanup-Image', '/StartComponentCleanup', '/NoRestart')
                Write-FriasLog ((T 'DISM terminou (código {0})') -f $r.ExitCode) $(if ($r.ExitCode -eq 0) { 'ok' } else { 'warn' })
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
        if ($cfg -and $rated -and $cfg -lt $rated) {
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
            & $add (New-FriasCheck 'pagefile.size' 'Disco' 'Pagefile no disco do sistema' 'warn' $v "Dá para deixar só 4-8 GB no $env:SystemDrive e pôr o resto no $($target.Drive) ($($target.FreeGB) GB livres)." 'tweak' 'memory.pagefile-move' 'Marcar tweak')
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
    if ($tmp -gt 2GB) { & $add (New-FriasCheck 'disk.temp' 'Disco' 'Pasta de temporários' 'warn' ('{0:N1} GB' -f ($tmp / 1GB)) 'Temporários acumulados. A limpeza na tela Dev resolve.' 'nav' 'navDev' 'Limpar') }

    # ---- CPU / energia / GPU
    $scheme = "$(powercfg /getactivescheme 2>$null)"
    $schemeName = if ($scheme -match '\((.+)\)') { $Matches[1] } else { $scheme }
    if ($scheme -match 'Economia|Power saver') { & $add (New-FriasCheck 'power.plan' 'CPU' 'Plano de energia' 'bad' $schemeName 'Economia de energia segura o clock da CPU.' 'tweak' 'power.high-performance' 'Marcar tweak') }
    else { & $add (New-FriasCheck 'power.plan' 'CPU' 'Plano de energia' 'ok' $schemeName 'Em desktop, Equilibrado ou Alto desempenho já sobem o clock na hora.') }

    $bg = @(Get-FriasBackgroundCpu | Where-Object { $_.Pct -ge 3 } | Select-Object -First 5)
    if ($bg) {
        $txt = ($bg | ForEach-Object { (T '{0} ~{1}% de um núcleo') -f $_.Name, $_.Pct }) -join ' · '
        & $add (New-FriasCheck 'cpu.background' 'CPU' 'Apps gastando CPU direto' 'warn' "$($bg.Count) app(s)" "Média desde que abriram: $txt. Se você não estava usando esses apps, eles estão rodando à toa em segundo plano." 'open' 'taskmgr.exe' 'Gerenciador de Tarefas')
    } else { & $add (New-FriasCheck 'cpu.background' 'CPU' 'Apps gastando CPU direto' 'ok' 'nenhum acima de 3%' 'Nada rodando pesado em segundo plano.') }

    $adobeSvc = Get-CimInstance Win32_Service -Filter "Name='AdobeUpdateService'" -ErrorAction SilentlyContinue
    $adobeSt = @(Get-FriasStartupItems | Where-Object { $_.Enabled -and $_.Name -match 'Adobe|CCXProcess|Creative Cloud' })
    if (($adobeSvc -and $adobeSvc.StartMode -eq 'Auto') -or $adobeSt.Count) {
        & $add (New-FriasCheck 'apps.adobe' 'CPU' 'Adobe Creative Cloud em segundo plano' 'warn' (((T '{0} item(ns) na inicialização') -f $adobeSt.Count) + $(if ($adobeSvc -and $adobeSvc.StartMode -eq 'Auto') { T ' + serviço automático' })) 'O Creative Cloud e seus ajudantes costumam gastar CPU e RAM o tempo todo, mesmo sem nenhum app da Adobe aberto.' 'tweak' 'apps.adobe-manual' 'Marcar tweak')
    }

    $hags = Get-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode'
    $gpus = @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -notmatch 'Basic|Remote|Virtual|Parsec' })
    foreach ($g in $gpus) {
        $age = if ($g.DriverDate) { [int]((Get-Date) - $g.DriverDate).TotalDays } else { $null }
        $url = if ($g.Name -match 'NVIDIA') { 'https://www.nvidia.com/pt-br/drivers/' } elseif ($g.Name -match 'AMD|Radeon') { 'https://www.amd.com/pt/support/download/drivers.html' } elseif ($g.Name -match 'Intel') { 'https://www.intel.com.br/content/www/br/pt/support/detect.html' } else { $null }
        $v = $(if ($null -ne $age) { (T 'driver {0}, de {1} dias atrás') -f $g.DriverVersion, $age } else { "driver $($g.DriverVersion)" })
        if ($null -ne $age -and $age -gt 180) { & $add (New-FriasCheck "gpu.driver" 'GPU' "Driver: $($g.Name)" 'warn' $v 'Driver com mais de 6 meses: versões novas costumam corrigir desempenho em jogos recentes.' $(if ($url) { 'open' }) $url $(if ($url) { 'Baixar driver' })) }
        else { & $add (New-FriasCheck "gpu.driver" 'GPU' "Driver: $($g.Name)" 'ok' $v 'Driver recente.') }
    }
    if ($gpus | Where-Object { $_.Name -match 'NVIDIA|AMD|Radeon' }) {
        if ([int]$hags -eq 2) { & $add (New-FriasCheck 'gpu.hags' 'GPU' 'Agendamento de GPU por hardware (HAGS)' 'ok' 'ligado' 'Menos latência em GPUs recentes.') }
        else { & $add (New-FriasCheck 'gpu.hags' 'GPU' 'Agendamento de GPU por hardware (HAGS)' 'warn' 'desligado' 'Em GPUs NVIDIA 10+ e AMD RX 5000+ costuma reduzir a latência.' 'tweak' 'gpu.hags-on' 'Marcar tweak') }
    }
    $gm = Get-FriasReg 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled'
    if ($null -ne $gm -and [int]$gm -eq 0) { & $add (New-FriasCheck 'gpu.gamemode' 'GPU' 'Modo de Jogo' 'warn' 'desligado' 'Com ele, o Windows segura atualizações e prioriza o jogo aberto.' 'tweak' 'gaming.gamemode-on' 'Marcar tweak') }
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
        if ($mp.ScanAvgCPULoadFactor -gt 25) { & $add (New-FriasCheck 'sec.defender-cpu' 'Segurança' 'CPU da varredura do Defender' 'info' "até $($mp.ScanAvgCPULoadFactor)%" "A varredura agendada pode usar até $($mp.ScanAvgCPULoadFactor)% da CPU (o padrão é 50%). Dá para limitar a 25% sem perder proteção." 'tweak' 'defender.scan-cpu' 'Marcar tweak') }
        else { & $add (New-FriasCheck 'sec.defender-cpu' 'Segurança' 'CPU da varredura do Defender' 'ok' "até $($mp.ScanAvgCPULoadFactor)%" 'Varredura limitada.') }
    } catch { }

    # ---- navegador
    $chrome = (Test-Path "$env:ProgramFiles\Google\Chrome\Application\chrome.exe") -or (Test-Path "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe") -or (Test-Path "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe")
    if ($chrome) {
        $mem = (Get-Process chrome -ErrorAction SilentlyContinue | Measure-Object WorkingSet64 -Sum).Sum
        $pol = Get-FriasReg 'HKLM:\SOFTWARE\Policies\Google\Chrome' 'HighEfficiencyModeEnabled'
        $v = (T '{0:N1} GB agora') -f ($mem / 1GB)
        if ([int]$pol -eq 1) { & $add (New-FriasCheck 'browser.chrome' 'Navegador' 'Economia de memória do Chrome' 'ok' $v 'Ligada por política.') }
        else { & $add (New-FriasCheck 'browser.chrome' 'Navegador' 'Economia de memória do Chrome' $(if ($mem -gt 3GB) { 'warn' } else { 'info' }) $v 'Abas paradas podem devolver RAM. Você também pode ligar em chrome://settings/performance sem usar política.' 'tweak' 'browser.memory-saver' 'Marcar tweak') }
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
    param($Before, $After, [string]$Title = 'Antes x depois')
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
    & $row 'CPU em uso (média 3 s)' $Before.CpuLoadPct $After.CpuLoadPct '%' -LowerIsBetter
    & $row 'RAM em uso' $Before.RamUsedGB $After.RamUsedGB ' GB' -LowerIsBetter
    & $row 'Memória comprometida' $Before.CommitGB $After.CommitGB ' GB' -LowerIsBetter
    & $row 'VM do WSL/Docker (vmmem)' $Before.WslVmGB $After.WslVmGB ' GB' -LowerIsBetter
    & $row 'Processos' $Before.Processes $After.Processes '' -LowerIsBetter
    & $row 'Serviços rodando' $Before.ServicesRunning $After.ServicesRunning '' -LowerIsBetter
    & $row 'Apps na inicialização' $Before.StartupEnabled $After.StartupEnabled '' -LowerIsBetter
    & $row 'Apps da Store (Appx)' $Before.AppxCount $After.AppxCount '' -LowerIsBetter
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

# ---------------------------------------------------------------- perfis --

function New-FriasEmptyProfile {
    [ordered]@{
        schema = 1; name = 'Personalizado'; created = (Get-Date).ToString('s'); tool = "Frias.dev PC Setup $($global:FriasCtx.Version)"
        apps = @(); packageManager = 'auto'; tweaks = @()
        bloat = [ordered]@{ remove = @(); neverRemove = @(Get-FriasNeverRemoveDefault); deprovision = $false }
        startup = [ordered]@{ disable = @() }
        dev = [ordered]@{ wslconfig = $null; defenderExclusions = @(); cleanup = @(); compactVhdx = $false }
    }
}

# Essencial = o básico seguro para qualquer PC. Os outros perfis partem dele.
function Get-FriasEssentialTweaks {
    @('ui.performance', 'gaming.gamedvr-off', 'privacy.suggestions-off', 'search.bing-off', 'privacy.adid-off',
        'taskbar.clean', 'storage.sense-on', 'gaming.gamemode-on', 'services.telemetry-off', 'privacy.telemetry-policy',
        'edge.background-off', 'widgets.off', 'defender.scan-cpu', 'apps.adobe-manual', 'memory.pagefile-auto',
        'privacy.activity-history-off', 'privacy.consumer-features-off', 'net.delivery-optimization-p2p-off',
        'devices.no-oem-apps', 'explorer.no-folder-discovery')
}

function Get-FriasPresetApps([string]$Key) {
    $base = @('Google.Chrome', '7zip.7zip', 'VideoLAN.VLC')
    $extra = switch ($Key) {
        'essencial' { @('Microsoft.PowerToys') }
        'dev' {
            @('Git.Git', 'GitHub.cli', 'Microsoft.VisualStudioCode', 'Microsoft.WindowsTerminal', 'Microsoft.PowerShell',
                'OpenJS.NodeJS.LTS', 'pnpm.pnpm', 'GoLang.Go', 'Python.Python.3.14', 'Docker.DockerDesktop',
                'BurntSushi.ripgrep.MSVC', 'Microsoft.PowerToys', 'voidtools.Everything', 'Bruno.Bruno')
        }
        'gamer' { @('Valve.Steam', 'EpicGames.EpicGamesLauncher', 'Discord.Discord', 'Guru3D.Afterburner', 'OBSProject.OBSStudio') }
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
    if ($key -eq 'gamer') { $p.bloat.remove = @($p.bloat.remove | Where-Object { $_ -notlike '*Xbox*' -and $_ -ne 'Microsoft.GamingApp' }) }
    $p.dev.cleanup = @(@('temp') + @(Get-FriasCleanupCatalog | Where-Object { $_.Profiles -contains $key } | ForEach-Object Id) | Select-Object -Unique)
    if ($key -eq 'dev') {
        $p.dev.wslconfig = Get-FriasWslConfigDefault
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
    $j = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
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
    if ($j.dev) {
        if ($j.dev.wslconfig) {
            $w = Get-FriasWslConfigDefault
            foreach ($k in @($w.Keys)) { if ($null -ne $j.dev.wslconfig.$k) { $w[$k] = $j.dev.wslconfig.$k } }
            $p.dev.wslconfig = $w
        }
        $p.dev.defenderExclusions = @($j.dev.defenderExclusions | Where-Object { $_ } | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_) })
        $p.dev.cleanup = @($j.dev.cleanup)
        $p.dev.compactVhdx = [bool]$j.dev.compactVhdx
    }
    # ignora IDs que esta versão não conhece
    $known = @(Get-FriasTweaks | ForEach-Object Id)
    $unknown = @($p.tweaks | Where-Object { $known -notcontains $_ })
    if ($unknown) { Write-FriasLog "Tweaks desconhecidos ignorados: $($unknown -join ', ')" warn }
    $p.tweaks = @($p.tweaks | Where-Object { $known -contains $_ })
    return $p
}

# -------------------------------------------------------- execução do plano --

function Get-FriasPlanSummary($Plan) {
    $tw = @(Get-FriasTweaks | Where-Object { $Plan.tweaks -contains $_.Id })
    $l = @(
        "Apps para instalar: $(@($Plan.apps).Count) (via $(if ($Plan.packageManager) { $Plan.packageManager } else { 'auto' }))"
        "Tweaks: $($tw.Count) (seguros $(@($tw | Where-Object Level -eq 'Seguro').Count), avançados $(@($tw | Where-Object Level -eq 'Avançado').Count), agressivos $(@($tw | Where-Object Level -eq 'Agressivo').Count))"
        "Bloatware para remover: $(@($Plan.bloat.remove).Count)  (sem desfazer automático)"
        "Apps de inicialização para desligar: $(@($Plan.startup.disable).Count)"
        ".wslconfig: $(if ($Plan.dev.wslconfig -and $Plan.dev.wslconfig.enabled) { (T 'sim, teto de {0} GB') -f $Plan.dev.wslconfig.memoryGB } else { T 'não' })"
        "Exclusões do Defender: $(@($Plan.dev.defenderExclusions).Count)"
        "Limpezas: $(@($Plan.dev.cleanup) -join ', ')  (sem desfazer, é cache)"
        "Compactar discos do WSL/Docker: $(if ($Plan.dev.compactVhdx) { T 'sim (fecha o Docker e o WSL)' } else { T 'não' })"
    )
    $l -join "`r`n"
}

function Invoke-FriasPlan {
    param($Plan, [switch]$ContinueWithoutRestorePoint)
    Initialize-FriasState
    $dry = Test-FriasDryRun
    Write-FriasLog ("Frias.dev PC Setup {0} - {1}{2}" -f $global:FriasCtx.Version, $Plan.name, $(if ($dry) { '  ' + (T '[DRY-RUN: nada será alterado]') })) step
    if (-not $global:FriasCtx.IsAdmin) { Write-FriasLog 'Rodando SEM admin: o que precisa de admin será pulado.' warn }

    Set-FriasProgress 0 1 'Medindo o sistema (antes)...'
    $before = Get-FriasSnapshot
    if (-not (Get-FriasBaseline) -and -not $dry) { Save-FriasBaseline $before }

    $tweaks = @(Get-FriasTweaks | Where-Object { $Plan.tweaks -contains $_.Id })
    if (($tweaks.Id -contains 'memory.pagefile-move') -and ($tweaks.Id -contains 'memory.pagefile-auto')) {
        # os dois mexem no pagefile: o de mover já define tudo
        Write-FriasLog 'Pagefile: "mover para o SSD secundário" e "automático" estão marcados; fico só com o de mover.' info
        $tweaks = @($tweaks | Where-Object Id -ne 'memory.pagefile-auto')
    }
    $changesSystem = $tweaks.Count -or @($Plan.bloat.remove).Count -or @($Plan.startup.disable).Count -or
        ($Plan.dev.wslconfig -and $Plan.dev.wslconfig.enabled) -or @($Plan.dev.defenderExclusions).Count

    if ($changesSystem) {
        $ok = New-FriasRestorePoint
        if (-not $ok -and -not $dry -and -not $ContinueWithoutRestorePoint) {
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
    }

    $steps = $tweaks.Count + 6
    $n = 0
    foreach ($t in $tweaks) {
        if (Test-FriasCancel) { Write-FriasLog 'Cancelado pelo usuário.' warn; break }
        $n++; Set-FriasProgress $n $steps $t.Name
        Invoke-FriasTweak $t
    }
    if (-not (Test-FriasCancel)) {
        $n++; Set-FriasProgress $n $steps 'Inicialização'
        Disable-FriasStartupApps -Names $Plan.startup.disable
        $n++; Set-FriasProgress $n $steps 'Bloatware'
        Remove-FriasBloat -Patterns $Plan.bloat.remove -NeverRemove $Plan.bloat.neverRemove -Deprovision:([bool]$Plan.bloat.deprovision)
        $n++; Set-FriasProgress $n $steps 'Perfil de dev'
        Set-FriasWslConfig -Settings $Plan.dev.wslconfig
        Add-FriasDefenderExclusions -Paths $Plan.dev.defenderExclusions
        $n++; Set-FriasProgress $n $steps 'Limpeza'
        Invoke-FriasCleanup -Ids $Plan.dev.cleanup
        if ($Plan.dev.compactVhdx) { Compress-FriasVhdx -Paths @(Get-FriasDockerDisks | ForEach-Object Path) }
        $n++; Set-FriasProgress $n $steps 'Apps (winget)'
        Install-FriasApps -Ids $Plan.apps -Manager $(if ($Plan.packageManager) { $Plan.packageManager } else { 'auto' })
    }

    $n = $steps; Set-FriasProgress $n $steps 'Medindo o sistema (depois)...'
    $after = Get-FriasSnapshot
    $text = Format-FriasCompare $before $after $(if ($dry) { 'Antes x depois (dry-run: nada mudou de verdade)' } else { 'Antes x depois desta execução' })
    $restarts = @($tweaks | Where-Object Restart | ForEach-Object Restart | Select-Object -Unique)
    if ($restarts -and -not $dry) { $text += "`r`n`r`nPara valer tudo: $($restarts -join ', ')." }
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

#region 75-gui-perf.ps1
# ---------------------------------------------------------------------------
# GUI: tela de Diagnóstico e card do Modo Foco (usados por 80-gui.ps1).
# ---------------------------------------------------------------------------

function Get-FriasStatusColor([string]$Status) {
    @{ ok = '#22C55E'; warn = '#F59E0B'; bad = '#EF4444'; info = '#60A5FA' }[$Status]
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
    [void]$head.Children.Add((New-FriasText $Check.Title '#F4F4F5' 13.5 'SemiBold'))
    $v = New-FriasText $Check.Value '#A1A1AA' 12.5; $v.Margin = '10,1,0,0'; $v.TextWrapping = 'NoWrap'
    [void]$head.Children.Add($v)
    [void]$mid.Children.Add($head)
    if (-not $Compact -and $Check.Detail) { $d = New-FriasText $Check.Detail '#8A8A96' 12.5; $d.Margin = '0,4,0,0'; [void]$mid.Children.Add($d) }
    [void]$g.Children.Add($mid)

    if ($Check.FixKind) {
        $b = New-Object System.Windows.Controls.Button
        $b.Content = $Check.FixLabel; $b.Tag = $Check; $b.Padding = '12,5'; $b.Margin = '16,0,0,0'; $b.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($b, 2)
        if ($Check.FixKind -eq 'tweak' -and $ui.TweakChecks[$Check.FixArg] -and $ui.TweakChecks[$Check.FixArg].IsChecked) { $b.Content = 'Marcado ✓'; $b.IsEnabled = $false }
        $b.Add_Click({
                param($s)
                $c = $s.Tag; $ui = $global:FriasUi
                switch ($c.FixKind) {
                    'tweak' {
                        $cb = $ui.TweakChecks[$c.FixArg]
                        if ($cb) { $cb.IsChecked = $true; $s.Content = 'Marcado ✓'; $s.IsEnabled = $false; $ui.W.txtStatus.Text = "Tweak marcado na tela Tweaks. Clique em $($ui.W.txtApply.Text) quando quiser." }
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
    $labels = @{ bad = @('problema', 'problemas'); warn = @('ponto de atenção', 'pontos de atenção'); info = @('dica', 'dicas'); ok = @('ok', 'ok') }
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
    $card = New-FriasCardBorder; $card.Padding = '22,16,22,8'
    $sp = New-Object System.Windows.Controls.StackPanel
    $h = New-FriasText $(if ($att) { 'Vale a pena olhar' } else { 'Nada para corrigir' }) '#FAFAFA' 15 'SemiBold'; $h.Margin = '0,0,0,4'
    [void]$sp.Children.Add($h)
    if (-not $att) { $e = New-FriasText 'Tudo que dá para medir daqui está em ordem.'; $e.Margin = '0,0,0,10'; [void]$sp.Children.Add($e) }
    $i = 0
    foreach ($c in $att) { if ($i++) { [void]$sp.Children.Add((New-FriasDivider)) }; [void]$sp.Children.Add((New-FriasDiagRow $c)) }
    $card.Child = $sp
    [void]$ui.W.spDiag.Children.Add($card)

    $ok = @($Checks | Where-Object Status -eq 'ok')
    if ($ok) {
        $card2 = New-FriasCardBorder; $card2.Padding = '22,16,22,8'
        $sp2 = New-Object System.Windows.Controls.StackPanel
        $h2 = New-FriasText 'Em ordem' '#FAFAFA' 15 'SemiBold'; $h2.Margin = '0,0,0,4'
        [void]$sp2.Children.Add($h2)
        $i = 0
        foreach ($c in $ok) { if ($i++) { [void]$sp2.Children.Add((New-FriasDivider)) }; [void]$sp2.Children.Add((New-FriasDiagRow $c -Compact)) }
        $card2.Child = $sp2
        [void]$ui.W.spDiag.Children.Add($card2)
    }

    $n = @($Checks | Where-Object { $_.Status -in 'bad', 'warn' }).Count
    $ui.W.btnHomeDiag.Visibility = 'Visible'
    $ui.W.btnHomeDiag.Content = $(if ($n -eq 1) { T 'Diagnóstico: 1 ponto de atenção  →' } elseif ($n) { (T 'Diagnóstico: {0} pontos de atenção  →') -f $n } else { T 'Diagnóstico: tudo em ordem  →' })
}

function Build-FriasFocusOpts {
    $ui = $global:FriasUi
    $ui.W.wpFocusOpts.Children.Clear(); $ui.FocusChecks = @{}
    foreach ($o in Get-FriasFocusCatalog) {
        $cb = New-FriasSmallCheck $o.Name $o.Id $null
        $cb.Width = 290; $cb.ToolTip = $o.Desc; $cb.IsChecked = [bool]$o.Default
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
        $ui.W.txtFocusSub.Text = ((T 'Desde as {0} · ~{1:N1} GB de RAM liberados. Desligue para reabrir tudo e voltar o plano de energia.') -f $since, ([double]$State.FreedMB / 1024))
        $ui.W.txtFocusSub.Foreground = ConvertTo-FriasBrush '#4ADE80'
    } else {
        $ui.W.txtFocusTitle.Text = T 'Liberar o PC para jogar ou renderizar'
        $ui.W.txtFocusSub.Text = T 'Temporário: ao desligar, tudo volta como estava. Não precisa reiniciar.'
        $ui.W.txtFocusSub.Foreground = ConvertTo-FriasBrush '#8A8A96'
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
    $ui.W.spApps.Children.Clear(); $ui.AppChecks = @{}; $ui.AppTiles = @{}; $ui.AppSections = @()
    $cats = Get-FriasAppCategories
    $catalog = @(Get-FriasAppCatalog)
    $ui.AppCatalog = @{}; foreach ($a in $catalog) { $ui.AppCatalog[$a.Id] = $a }

    # chips de categoria
    $ui.W.wpAppCats.Children.Clear()
    $mk = {
        param($key, $label, $count)
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $ui.Win.FindResource('Chip'); $rb.GroupName = 'appcat'; $rb.Tag = $key
        $rb.Content = "$label  $count"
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

    # kits
    $ui.W.wpKits.Children.Clear()
    foreach ($kit in Get-FriasAppKits) {
        if (-not $kit.Ids) { continue }
        $b = New-Object System.Windows.Controls.Button
        $b.Content = $kit.Name; $b.Tag = $kit.Ids; $b.Padding = '12,4'; $b.Margin = '0,0,8,8'
        $b.ToolTip = (($kit.Ids | ForEach-Object { $ui.AppCatalog[$_].Name }) -join ', ')
        $b.Add_Click({
                param($s)
                $ui = $global:FriasUi
                foreach ($id in $s.Tag) { if ($ui.AppChecks[$id]) { $ui.AppChecks[$id].IsChecked = $true } }
                $ui.W.txtStatus.Text = (T 'Kit "{0}" marcado: {1} apps.') -f $s.Content, @($s.Tag).Count
            })
        [void]$ui.W.wpKits.Children.Add($b)
    }

    foreach ($k in $cats.Keys) {
        $group = @($catalog | Where-Object Category -eq $k | Sort-Object Name)
        if (-not $group) { continue }
        $h = New-FriasText $cats[$k] '#F4F4F5' 14.5 'SemiBold'; $h.Margin = '2,4,0,12'
        [void]$ui.W.spApps.Children.Add($h)
        $wrap = New-Object System.Windows.Controls.WrapPanel; $wrap.Margin = '0,0,0,18'
        [void]$ui.W.spApps.Children.Add($wrap)
        $ui.AppSections += , @($h, $wrap, $k)
        foreach ($app in $group) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Style = $ui.Win.FindResource('Tile'); $cb.Tag = $app.Id
            $cb.Width = 244; $cb.Height = 64; $cb.Margin = '0,0,10,10'
            $tip = "$($app.Name)`n$($app.Desc)`n`nwinget: $($app.Id)$(if ($app.Choco) { "`nchoco: $($app.Choco)" })$(if ($app.Foss) { "`n" + (T 'código aberto') })"
            $cb.ToolTip = $tip

            $grid = New-Object System.Windows.Controls.Grid
            $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = '34'
            $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = '*'
            $grid.ColumnDefinitions.Add($c0); $grid.ColumnDefinitions.Add($c1)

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
            $n.Text = $app.Name; $n.FontSize = 13; $n.FontWeight = 'SemiBold'; $n.Foreground = ConvertTo-FriasBrush '#F4F4F5'
            $n.TextTrimming = 'CharacterEllipsis'; $n.MaxWidth = 150
            [void]$nameRow.Children.Add($dot); [void]$nameRow.Children.Add($n)
            $sub = New-Object System.Windows.Controls.TextBlock
            $sub.Text = $app.Desc; $sub.FontSize = 11; $sub.Foreground = ConvertTo-FriasBrush '#6B6B76'
            $sub.TextTrimming = 'CharacterEllipsis'; $sub.Margin = '0,3,0,0'
            [void]$txt.Children.Add($nameRow); [void]$txt.Children.Add($sub)
            [void]$grid.Children.Add($txt)

            $cb.Content = $grid
            [void]$wrap.Children.Add($cb)
            $ui.AppChecks[$app.Id] = $cb
            $ui.AppTiles[$app.Id] = @{ Img = $img; Letter = $letter; IconBox = $box; Sub = $sub; Dot = $dot; Name = $app.Name; Choco = $app.Choco; Foss = $app.Foss; Desc = $app.Desc; Category = $app.Category; Installed = $false; Update = $false }
            $cached = Get-FriasIconPath $app.Id
            if (Test-Path $cached) { Set-FriasTileIcon $app.Id $cached; $ui.IconApplied[$app.Id] = $true }
        }
    }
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
    $mgr = @()
    $mgr += $(if ($Scan.HasWinget) { T 'winget ok' } else { T 'sem winget' })
    $mgr += $(if ($Scan.HasChoco) { T 'Chocolatey ok' } else { T 'Chocolatey não instalado (instala sozinho se precisar)' })
    $ui.W.txtAppsSub.Text = (T '{0} apps no catálogo, {1} instalados aqui. {2}.') -f $ui.AppTiles.Count, $n, ($mgr -join ' · ')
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
    if ($n) { $ui.W.btnAppsSelectUpdates.Visibility = 'Visible'; $ui.W.btnAppsSelectUpdates.Content = (T '{0} com atualização: marcar') -f $n }
    else { $ui.W.btnAppsSelectUpdates.Visibility = 'Collapsed' }
}

function Set-FriasTileStatus([string]$Id) {
    $t = $global:FriasUi.AppTiles[$Id]
    if ($t.Update) {
        $t.Dot.Fill = ConvertTo-FriasBrush '#60A5FA'; $t.Dot.Visibility = 'Visible'
        $t.Sub.Text = T 'atualização disponível'; $t.Sub.Foreground = ConvertTo-FriasBrush '#60A5FA'
    } elseif ($t.Installed) {
        $t.Dot.Fill = ConvertTo-FriasBrush '#22C55E'; $t.Dot.Visibility = 'Visible'
        $t.Sub.Text = T 'instalado'; $t.Sub.Foreground = ConvertTo-FriasBrush '#4ADE80'
    } else {
        $t.Dot.Visibility = 'Collapsed'; $t.Sub.Text = $t.Desc; $t.Sub.Foreground = ConvertTo-FriasBrush '#6B6B76'
    }
}

function Start-FriasUpgradeCheck {
    $global:FriasUi.W.txtAppsUpdInfo.Text = T 'procurando atualizações...'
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
        [void]$head.Children.Add((New-FriasText $f.Name '#F4F4F5' 13.5 'SemiBold'))
        [void]$head.Children.Add((New-FriasChip ((T '~{0} min') -f $f.Minutes) '#A1A1AA'))
        if ($f.Restart) { [void]$head.Children.Add((New-FriasChip (T 'pede reinício') '#71717A')) }
        [void]$sp.Children.Add($head)
        $d = New-FriasText $f.Desc '#8A8A96' 12.5; $d.Margin = '0,4,0,0'; [void]$sp.Children.Add($d)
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
        $b.Width = 186; $b.Margin = '0,0,10,10'; $b.Padding = '12,10'; $b.HorizontalContentAlignment = 'Left'; $b.Tag = $p.Cmd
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
        $rb.Style = $ui.Win.FindResource('Chip'); $rb.GroupName = 'dns'; $rb.Tag = $k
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
    $ui.W.txtUpdDesc.Text = $(if ($ui.W.rbUpdSecurity.IsChecked) { T 'Correções de segurança com 4 dias de atraso e versões novas do Windows só depois de 1 ano. É o que o WinUtil chama de "Security".' }
        elseif ($ui.W.rbUpdPause.IsChecked) { T 'Nenhuma atualização por 35 dias (o máximo do Windows). Bom antes de uma viagem, prova ou campeonato.' }
        else { T 'Como o Windows vem de fábrica. Também desfaz o que esta ferramenta mudou aqui.' })
}

function Start-FriasSystemScan {
    $global:FriasUi.W.txtSysState.Text = T 'lendo o estado do sistema...'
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
        'pause' { (T 'Agora: pausadas até {0}') -f ([datetime]$u.Until).ToString('dd/MM/yyyy') }
        'security' { T 'Agora: só segurança' }
        default { T 'Agora: padrão do Windows' }
    }
    # DNS
    $d = $S.Dns
    $name = if ($d.Provider -eq 'custom') { T 'personalizado' } else { T (Get-FriasDnsProviders)[$d.Provider].Name }
    $ui.W.txtDnsState.Text = (T 'Agora: {0}{1}') -f $name, $(if ($d.Servers) { "  ·  " + (@($d.Servers) -join ', ') } else { '' })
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
        [void]$head.Children.Add((New-FriasText $f.Name '#F4F4F5' 13.5 'SemiBold'))
        $chip = switch ($st) {
            'on' { New-FriasChip (T 'ativo') '#22C55E' }
            'pending' { New-FriasChip (T 'reinicie para terminar') '#F59E0B' }
            'missing' { New-FriasChip (T 'não disponível nesta edição') '#71717A' }
            'unknown' { New-FriasChip (T 'precisa de admin') '#71717A' }
            default { New-FriasChip (T 'desligado') '#A1A1AA' }
        }
        [void]$head.Children.Add($chip)
        [void]$sp.Children.Add($head)
        $dd = New-FriasText $f.Desc '#8A8A96' 12.5; $dd.Margin = '0,3,0,0'; [void]$sp.Children.Add($dd)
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
}
#endregion

#region 80-gui.ps1
# ---------------------------------------------------------------------------
# GUI WPF: janela sem moldura (WindowChrome), sidebar, páginas e diálogo
# próprio. O trabalho pesado roda num runspace separado; log e progresso
# voltam por uma hashtable sincronizada. Os ícones dos apps baixam num
# segundo runspace e ficam em cache em StateDir\icons.
# ---------------------------------------------------------------------------

$global:FriasXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Frias.dev PC Setup" Width="1320" Height="840" MinWidth="1120" MinHeight="680"
        WindowStartupLocation="CenterScreen" WindowStyle="None" ResizeMode="CanResize"
        Background="#09090B" Foreground="#F4F4F5" UseLayoutRounding="True" SnapsToDevicePixels="True"
        FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="44" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>

  <Window.Resources>
    <FontFamily x:Key="Icons">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>
    <FontFamily x:Key="Display">Segoe UI Variable Display, Segoe UI</FontFamily>
    <FontFamily x:Key="Mono">Cascadia Mono, Consolas</FontFamily>

    <!-- botões -->
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#E4E4E7"/>
      <Setter Property="Background" Value="#16161A"/>
      <Setter Property="BorderBrush" Value="#26262D"/>
      <Setter Property="Padding" Value="14,8"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8"/>
              <Border x:Name="hv" Background="#12FFFFFF" CornerRadius="8" Visibility="Collapsed"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="hv" Property="Visibility" Value="Visible"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#006DFD"/>
      <Setter Property="BorderBrush" Value="#1A7DFF"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Chrome" TargetType="Button">
      <Setter Property="Width" Value="46"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="Foreground" Value="#A1A1AA"/>
      <Setter Property="FontFamily" Value="{StaticResource Icons}"/>
      <Setter Property="FontSize" Value="10"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="Transparent"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#1C1C22"/><Setter Property="Foreground" Value="White"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ChromeClose" TargetType="Button" BasedOn="{StaticResource Chrome}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="Transparent"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#E81123"/><Setter Property="Foreground" Value="White"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- campos -->
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#111114"/>
      <Setter Property="Foreground" Value="#F4F4F5"/>
      <Setter Property="BorderBrush" Value="#24242B"/>
      <Setter Property="CaretBrush" Value="#F4F4F5"/>
      <Setter Property="SelectionBrush" Value="#006DFD"/>
      <Setter Property="Padding" Value="10,7"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#006DFD"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- switch (toggle) -->
    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#F4F4F5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <ContentPresenter VerticalAlignment="Center" Margin="0,0,18,0"/>
              <Border x:Name="track" Grid.Column="1" Width="38" Height="22" CornerRadius="11" Background="#27272F" VerticalAlignment="Center">
                <Ellipse x:Name="thumb" Width="16" Height="16" Fill="#8A8A96" HorizontalAlignment="Left" Margin="3,0"/>
              </Border>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="track" Property="Background" Value="#006DFD"/>
                <Setter TargetName="thumb" Property="Fill" Value="White"/>
                <Setter TargetName="thumb" Property="HorizontalAlignment" Value="Right"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- tile de app -->
    <Style x:Key="Tile" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#F4F4F5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Border x:Name="bd" Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="12" Padding="12,10">
              <Grid>
                <ContentPresenter VerticalAlignment="Center"/>
                <Border x:Name="dot" Width="18" Height="18" CornerRadius="9" Background="#006DFD" HorizontalAlignment="Right" VerticalAlignment="Center" Visibility="Collapsed">
                  <TextBlock Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="9" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Border>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#141418"/><Setter TargetName="bd" Property="BorderBrush" Value="#2C2C35"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#0A1424"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#006DFD"/>
                <Setter TargetName="dot" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- checkbox pequeno -->
    <Style x:Key="Check" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#E4E4E7"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Border x:Name="box" Width="16" Height="16" CornerRadius="4" BorderBrush="#3A3A44" BorderThickness="1.5" Background="Transparent" VerticalAlignment="Center">
                <TextBlock x:Name="mk" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="9" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="#5A5A66"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="box" Property="Background" Value="#006DFD"/>
                <Setter TargetName="box" Property="BorderBrush" Value="#006DFD"/>
                <Setter TargetName="mk" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- navegação -->
    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#9A9AA6"/>
      <Setter Property="GroupName" Value="nav"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="Transparent" CornerRadius="8" Padding="12,9" Margin="0,1">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="{TemplateBinding Tag}" FontFamily="{StaticResource Icons}" FontSize="15" Width="22" VerticalAlignment="Center"/>
                <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#131317"/><Setter Property="Foreground" Value="#E4E4E7"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#18181D"/><Setter Property="Foreground" Value="White"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- controle segmentado -->
    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#9A9AA6"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="Transparent" CornerRadius="6" Padding="12,5">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#E4E4E7"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#232329"/><Setter Property="Foreground" Value="White"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- chip (filtros) -->
    <Style x:Key="Chip" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#A1A1AA"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Margin" Value="0,0,8,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="#111114" BorderBrush="#1F1F26" BorderThickness="1" CornerRadius="14" Padding="12,5">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#2E2E38"/><Setter Property="Foreground" Value="#E4E4E7"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#F4F4F5"/><Setter TargetName="bd" Property="BorderBrush" Value="#F4F4F5"/><Setter Property="Foreground" Value="#09090B"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- card de perfil -->
    <Style x:Key="PresetCard" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#F4F4F5"/>
      <Setter Property="GroupName" Value="preset"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="14" Padding="18" Width="184" Height="176" Margin="0,0,12,12">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#2C2C35"/><Setter TargetName="bd" Property="Background" Value="#141418"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#006DFD"/><Setter TargetName="bd" Property="Background" Value="#0A1424"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- scrollbar fina -->
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="10"/>
      <Setter Property="MinWidth" Value="10"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb>
                <Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border CornerRadius="3" Background="#2A2A32" Margin="3,2"/></ControlTemplate></Thumb.Template></Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="10"/>
          <Setter Property="MinHeight" Value="10"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Track x:Name="PART_Track">
                  <Track.Thumb>
                    <Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border CornerRadius="3" Background="#2A2A32" Margin="2,3"/></ControlTemplate></Thumb.Template></Thumb>
                  </Track.Thumb>
                </Track>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="#1C1C22"/>
      <Setter Property="Foreground" Value="#E4E4E7"/>
      <Setter Property="BorderBrush" Value="#2C2C35"/>
      <Setter Property="Padding" Value="8,5"/>
    </Style>

    <Style TargetType="ListBox">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Foreground" Value="#E4E4E7"/>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="bd" CornerRadius="6" Padding="10,6" Background="Transparent"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#16161A"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="bd" Property="Background" Value="#0A1424"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ProgressBar">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border x:Name="PART_Track" Background="Transparent"/>
              <Border x:Name="PART_Indicator" Background="#006DFD" HorizontalAlignment="Left"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#0F0F12"/>
      <Setter Property="BorderBrush" Value="#1C1C22"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="14"/>
      <Setter Property="Padding" Value="20"/>
      <Setter Property="Margin" Value="0,0,0,16"/>
    </Style>
    <Style x:Key="H1" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="{StaticResource Display}"/>
      <Setter Property="FontSize" Value="26"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#FAFAFA"/>
    </Style>
    <Style x:Key="Sub" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13.5"/>
      <Setter Property="Foreground" Value="#8A8A96"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,6,0,22"/>
    </Style>
    <Style x:Key="H2" TargetType="TextBlock">
      <Setter Property="FontSize" Value="14.5"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#F4F4F5"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="FontSize" Value="11"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#5C5C68"/>
      <Setter Property="Margin" Value="12,16,0,6"/>
    </Style>
    <Style x:Key="Muted" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Foreground" Value="#8A8A96"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
  </Window.Resources>

  <Border x:Name="root" BorderBrush="#1C1C22" BorderThickness="1">
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="232"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

      <!-- ===================== SIDEBAR ===================== -->
      <Border Grid.Column="0" Background="#0B0B0E" BorderBrush="#17171C" BorderThickness="0,0,1,0">
        <DockPanel Margin="12,14,12,14">
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="10,4,0,14">
            <Border Width="30" Height="30" CornerRadius="9" Background="#006DFD">
              <TextBlock Text="f" FontFamily="{StaticResource Display}" FontWeight="Bold" FontSize="17" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-3,0,0"/>
            </Border>
            <StackPanel Margin="10,0,0,0" VerticalAlignment="Center">
              <TextBlock Text="frias.dev" FontFamily="{StaticResource Display}" FontWeight="SemiBold" FontSize="14.5"/>
              <TextBlock Text="PC Setup" FontSize="11" Foreground="#6B6B76"/>
            </StackPanel>
          </StackPanel>

          <StackPanel DockPanel.Dock="Bottom">
            <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="3" Margin="0,0,0,8">
              <UniformGrid Columns="2">
                <RadioButton x:Name="rbLangPt" Style="{StaticResource Seg}" GroupName="lang" Content="Português"/>
                <RadioButton x:Name="rbLangEn" Style="{StaticResource Seg}" GroupName="lang" Content="English"/>
              </UniformGrid>
            </Border>
            <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="12" Padding="14,12">
              <CheckBox x:Name="chkDryRun" Style="{StaticResource Switch}" IsChecked="True">
                <StackPanel>
                  <TextBlock Text="Modo simulação" FontWeight="SemiBold" FontSize="12.5"/>
                  <TextBlock x:Name="txtDryHint" Text="nada é alterado" FontSize="11" Foreground="#6B6B76"/>
                </StackPanel>
              </CheckBox>
            </Border>
            <TextBlock x:Name="txtSub" FontSize="10.5" Foreground="#4A4A55" Margin="6,10,0,0" TextWrapping="Wrap"/>
          </StackPanel>

          <StackPanel>
            <TextBlock Text="CONFIGURAR" Style="{StaticResource Label}"/>
            <RadioButton x:Name="navHome"    Style="{StaticResource Nav}" Tag="&#xE80F;" Content="Início" IsChecked="True"/>
            <RadioButton x:Name="navDiag"    Style="{StaticResource Nav}" Tag="&#xE9D9;" Content="Diagnóstico"/>
            <RadioButton x:Name="navApps"    Style="{StaticResource Nav}" Tag="&#xE71D;" Content="Apps"/>
            <RadioButton x:Name="navTweaks"  Style="{StaticResource Nav}" Tag="&#xE9E9;" Content="Tweaks"/>
            <RadioButton x:Name="navBloat"   Style="{StaticResource Nav}" Tag="&#xE74D;" Content="Bloatware"/>
            <RadioButton x:Name="navStartup" Style="{StaticResource Nav}" Tag="&#xE7E8;" Content="Inicialização"/>
            <RadioButton x:Name="navDev"     Style="{StaticResource Nav}" Tag="&#xE943;" Content="Dev"/>
            <RadioButton x:Name="navSystem"  Style="{StaticResource Nav}" Tag="&#xE770;" Content="Sistema"/>
            <TextBlock Text="ACOMPANHAR" Style="{StaticResource Label}"/>
            <RadioButton x:Name="navReport"  Style="{StaticResource Nav}" Tag="&#xE9D2;" Content="Relatório"/>
            <RadioButton x:Name="navUndo"    Style="{StaticResource Nav}" Tag="&#xE7A7;" Content="Desfazer"/>
            <RadioButton x:Name="navLog"     Style="{StaticResource Nav}" Tag="&#xE81C;" Content="Log"/>
            <RadioButton x:Name="navSettings" Style="{StaticResource Nav}" Tag="&#xE713;" Content="Ajustes"/>
          </StackPanel>
        </DockPanel>
      </Border>

      <!-- ===================== CONTEÚDO ===================== -->
      <Grid Grid.Column="1">
        <Grid.RowDefinitions><RowDefinition Height="44"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

        <DockPanel Grid.Row="0">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
            <Button x:Name="btnMin" Style="{StaticResource Chrome}" Content="&#xE921;"/>
            <Button x:Name="btnMax" Style="{StaticResource Chrome}" Content="&#xE922;"/>
            <Button x:Name="btnClose" Style="{StaticResource ChromeClose}" Content="&#xE8BB;"/>
          </StackPanel>
          <TextBlock x:Name="txtCrumb" VerticalAlignment="Center" Margin="40,0,0,0" FontSize="12" Foreground="#5C5C68"/>
        </DockPanel>

        <Grid Grid.Row="1" Margin="40,4,28,0">
          <!-- INÍCIO -->
          <ScrollViewer x:Name="pageHome" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,12,24">
              <TextBlock Text="Seu Windows, do seu jeito." Style="{StaticResource H1}" FontSize="30"/>
              <TextBlock Style="{StaticResource Sub}" Text="Escolha um perfil para começar. Ele só marca as opções nas outras telas: você revisa tudo e nada muda até clicar em Aplicar."/>
              <WrapPanel x:Name="wpPresets"/>
              <DockPanel Width="980" HorizontalAlignment="Left" Margin="0,22,0,12">
                <Button x:Name="btnHomeDiag" DockPanel.Dock="Right" Content="Ver diagnóstico" Padding="12,5" Visibility="Collapsed"/>
                <TextBlock Text="Esta máquina agora" Style="{StaticResource H2}" VerticalAlignment="Center"/>
              </DockPanel>
              <UniformGrid x:Name="ugStats" Columns="4" HorizontalAlignment="Left" Width="980"/>
              <TextBlock Text="Modo Foco" Style="{StaticResource H2}" Margin="0,22,0,12"/>
              <Border Style="{StaticResource Card}" Width="968" HorizontalAlignment="Left">
                <StackPanel>
                  <CheckBox x:Name="chkFocus" Style="{StaticResource Switch}">
                    <StackPanel>
                      <TextBlock x:Name="txtFocusTitle" Text="Liberar o PC para jogar ou renderizar" Style="{StaticResource H2}" FontSize="13.5"/>
                      <TextBlock x:Name="txtFocusSub" Style="{StaticResource Muted}" Text="Temporário: ao desligar, tudo volta como estava. Não precisa reiniciar."/>
                    </StackPanel>
                  </CheckBox>
                  <WrapPanel x:Name="wpFocusOpts" Margin="0,14,0,0"/>
                </StackPanel>
              </Border>
              <TextBlock Text="Perfil em JSON" Style="{StaticResource H2}" Margin="0,22,0,6"/>
              <TextBlock Style="{StaticResource Muted}" Text="Salve suas escolhas para usar em outro PC, ou carregue um perfil exportado." Margin="0,0,0,12"/>
              <StackPanel Orientation="Horizontal">
                <Button x:Name="btnImport"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8E5;" FontFamily="{StaticResource Icons}" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Importar perfil"/></StackPanel></Button>
                <Button x:Name="btnExport" Margin="8,0,0,0"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74E;" FontFamily="{StaticResource Icons}" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Exportar perfil"/></StackPanel></Button>
              </StackPanel>
            </StackPanel>
          </ScrollViewer>

          <!-- DIAGNÓSTICO -->
          <DockPanel x:Name="pageDiag" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Diagnóstico" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,6,0,16" Text="O que realmente pesa nesta máquina, medido agora. Só leitura: as correções marcam o tweak certo e passam pelo fluxo normal (simulação, confirmação e desfazer)."/>
              <DockPanel Margin="0,0,12,16">
                <Button x:Name="btnDiagRun" DockPanel.Dock="Right" Content="Rodar de novo"/>
                <WrapPanel x:Name="wpDiagSummary" VerticalAlignment="Center"/>
              </DockPanel>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="spDiag" Margin="0,0,12,24"/></ScrollViewer>
          </DockPanel>

          <!-- APPS -->
          <DockPanel x:Name="pageApps" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Apps" Style="{StaticResource H1}"/>
              <TextBlock x:Name="txtAppsSub" Style="{StaticResource Sub}" Margin="0,6,0,14" Text="Clique nos apps para marcar. Ponto verde: instalado. Ponto azul: tem atualização."/>
              <DockPanel Margin="0,0,12,12">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                  <Button x:Name="btnAppsUninstall" Content="Desinstalar"/>
                  <Button x:Name="btnAppsUpdate" Content="Atualizar" Margin="8,0,0,0"/>
                  <Button x:Name="btnAppsInstall" Style="{StaticResource Primary}" Content="Instalar" Margin="8,0,0,0"/>
                </StackPanel>
                <Grid Width="230" HorizontalAlignment="Left">
                  <TextBox x:Name="txtAppSearch" Padding="34,7,10,7"/>
                  <TextBlock Text="&#xE721;" FontFamily="{StaticResource Icons}" Foreground="#6B6B76" VerticalAlignment="Center" Margin="12,0,0,0" IsHitTestVisible="False"/>
                </Grid>
                <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="3" Margin="12,0,0,0" HorizontalAlignment="Left">
                  <StackPanel Orientation="Horizontal">
                    <RadioButton x:Name="rbMgrAuto" Style="{StaticResource Seg}" GroupName="mgr" Content="Auto" IsChecked="True" ToolTip="winget primeiro; se falhar, Chocolatey"/>
                    <RadioButton x:Name="rbMgrWinget" Style="{StaticResource Seg}" GroupName="mgr" Content="winget"/>
                    <RadioButton x:Name="rbMgrChoco" Style="{StaticResource Seg}" GroupName="mgr" Content="Chocolatey"/>
                  </StackPanel>
                </Border>
                <CheckBox x:Name="chkFossOnly" Style="{StaticResource Check}" Margin="14,0,0,0" VerticalAlignment="Center"><TextBlock Text="Só código aberto" FontSize="12.5"/></CheckBox>
                <CheckBox x:Name="chkInstalledOnly" Style="{StaticResource Check}" Margin="14,0,0,0" VerticalAlignment="Center"><TextBlock Text="Só instalados" FontSize="12.5"/></CheckBox>
              </DockPanel>
              <WrapPanel x:Name="wpAppCats" Margin="0,0,12,4"/>
              <DockPanel Margin="0,0,12,10">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
                  <TextBlock x:Name="txtAppsUpdInfo" Foreground="#6B6B76" FontSize="12" VerticalAlignment="Center" Margin="0,0,10,8"/>
                  <Button x:Name="btnAppsSelectUpdates" Padding="12,4" Margin="0,0,8,8" Visibility="Collapsed"/>
                  <Button x:Name="btnAppsUpgrade" Content="Atualizar todos" Padding="12,4" Margin="0,0,8,8"/>
                  <Button x:Name="btnAppsNone" Content="Limpar seleção" Padding="12,4" Margin="0,0,0,8"/>
                </StackPanel>
                <TextBlock Text="Kits" Foreground="#6B6B76" FontSize="12" VerticalAlignment="Top" Margin="2,5,12,0"/>
                <WrapPanel x:Name="wpKits"/>
              </DockPanel>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="spApps" Margin="0,0,12,24"/></ScrollViewer>
          </DockPanel>

          <!-- TWEAKS -->
          <DockPanel x:Name="pageTweaks" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Tweaks" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,6,0,16" Text="Cada tweak guarda o valor original antes de mudar, então dá para desfazer um por um."/>
              <DockPanel Margin="0,0,12,16">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                  <Button x:Name="btnTweakNone" Content="Limpar seleção"/>
                  <Button x:Name="btnTweakSafe" Content="Marcar os seguros" Margin="8,0,0,0"/>
                </StackPanel>
                <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="3" HorizontalAlignment="Left">
                  <StackPanel Orientation="Horizontal">
                    <RadioButton x:Name="rbLvAll" Style="{StaticResource Seg}" GroupName="lv" Content="Todos" IsChecked="True"/>
                    <RadioButton x:Name="rbLvSafe" Style="{StaticResource Seg}" GroupName="lv" Content="Seguro"/>
                    <RadioButton x:Name="rbLvAdv" Style="{StaticResource Seg}" GroupName="lv" Content="Avançado"/>
                    <RadioButton x:Name="rbLvAgg" Style="{StaticResource Seg}" GroupName="lv" Content="Agressivo"/>
                  </StackPanel>
                </Border>
              </DockPanel>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="spTweaks" Margin="0,0,12,24"/></ScrollViewer>
          </DockPanel>

          <!-- BLOATWARE -->
          <DockPanel x:Name="pageBloat" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Bloatware" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Apps da Store que vieram de fábrica. O que está em &quot;Nunca remover&quot; fica protegido, mesmo se você marcar."/>
            </StackPanel>
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="300"/></Grid.ColumnDefinitions>
              <ScrollViewer Grid.Column="0" VerticalScrollBarVisibility="Auto">
                <StackPanel Margin="0,0,16,24">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Lista conhecida" Style="{StaticResource H2}" Margin="0,0,0,10"/>
                      <WrapPanel x:Name="wpBloat"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Outros apps instalados" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,10" Text="Tudo que não está na lista acima nem em &quot;Nunca remover&quot;."/>
                      <WrapPanel x:Name="wpBloatOther"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </ScrollViewer>
              <Border Grid.Column="1" Style="{StaticResource Card}" VerticalAlignment="Top" Margin="0,0,12,0">
                <StackPanel>
                  <TextBlock Text="Nunca remover" Style="{StaticResource H2}"/>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,10" Text="Um pacote por linha, aceita *. Vai junto no perfil."/>
                  <TextBox x:Name="txtNeverRemove" Height="300" AcceptsReturn="True" VerticalScrollBarVisibility="Auto" FontFamily="{StaticResource Mono}" FontSize="11.5"/>
                  <CheckBox x:Name="chkDeprovision" Style="{StaticResource Switch}" Margin="0,14,0,0">
                    <TextBlock Text="Remover também para novos usuários" TextWrapping="Wrap" FontSize="12.5"/>
                  </CheckBox>
                  <Border Background="#1A1405" BorderBrush="#3A2C08" BorderThickness="1" CornerRadius="8" Padding="10,8" Margin="0,14,0,0">
                    <TextBlock Foreground="#E8B64C" TextWrapping="Wrap" FontSize="12" Text="App removido não tem desfazer automático. Dá para reinstalar pela Microsoft Store."/>
                  </Border>
                </StackPanel>
              </Border>
            </Grid>
          </DockPanel>

          <!-- INICIALIZAÇÃO -->
          <DockPanel x:Name="pageStartup" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Inicialização" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Desligue o que não precisa abrir junto com o Windows. Funciona igual ao Gerenciador de Tarefas, então dá para religar a qualquer momento."/>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <Border Style="{StaticResource Card}" Padding="20,8" Margin="0,0,12,24" VerticalAlignment="Top"><StackPanel x:Name="spStartup"/></Border>
            </ScrollViewer>
          </DockPanel>

          <!-- DEV -->
          <DockPanel x:Name="pageDev" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Dev" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="WSL e Docker com teto de RAM, antivírus fora das pastas de código e limpeza de caches."/>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <Grid Margin="0,0,12,24">
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <CheckBox x:Name="chkWsl" Style="{StaticResource Switch}">
                        <StackPanel><TextBlock Text=".wslconfig" Style="{StaticResource H2}"/><TextBlock Style="{StaticResource Muted}" Text="Limita a RAM da VM do WSL/Docker (sem isso ela pega até 50% da memória)."/></StackPanel>
                      </CheckBox>
                      <Grid Margin="0,16,0,0">
                        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/></Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0"><TextBlock Style="{StaticResource Muted}" Text="RAM (GB)" Margin="0,0,0,6"/><TextBox x:Name="txtWslMem"/></StackPanel>
                        <StackPanel Grid.Column="2"><TextBlock Style="{StaticResource Muted}" Text="CPUs" Margin="0,0,0,6"/><TextBox x:Name="txtWslCpu"/></StackPanel>
                        <StackPanel Grid.Column="4"><TextBlock Style="{StaticResource Muted}" Text="Swap (GB)" Margin="0,0,0,6"/><TextBox x:Name="txtWslSwap"/></StackPanel>
                        <StackPanel Grid.Column="6"><TextBlock Style="{StaticResource Muted}" Text="Ociosa (s)" Margin="0,0,0,6"/><TextBox x:Name="txtWslIdle"/></StackPanel>
                      </Grid>
                      <TextBlock Style="{StaticResource Muted}" Text="Devolver RAM ao Windows" Margin="0,16,0,6"/>
                      <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="3" HorizontalAlignment="Left">
                        <StackPanel Orientation="Horizontal">
                          <RadioButton x:Name="rbReclaimDrop" Style="{StaticResource Seg}" GroupName="reclaim" Content="dropCache" IsChecked="True"/>
                          <RadioButton x:Name="rbReclaimGradual" Style="{StaticResource Seg}" GroupName="reclaim" Content="gradual"/>
                          <RadioButton x:Name="rbReclaimOff" Style="{StaticResource Seg}" GroupName="reclaim" Content="desligado"/>
                        </StackPanel>
                      </Border>
                      <CheckBox x:Name="chkWslSparse" Style="{StaticResource Switch}" Margin="0,16,0,0"><TextBlock Text="Disco esparso: o .vhdx encolhe sozinho" FontSize="12.5"/></CheckBox>
                      <CheckBox x:Name="chkWslShutdown" Style="{StaticResource Switch}" Margin="0,10,0,0"><TextBlock Text="Reiniciar o WSL no fim (fecha Docker e distros)" FontSize="12.5"/></CheckBox>
                      <TextBlock Style="{StaticResource Muted}" Text="Arquivo atual" Margin="0,16,0,6"/>
                      <TextBox x:Name="txtWslCurrent" IsReadOnly="True" Height="130" FontFamily="{StaticResource Mono}" FontSize="11.5" VerticalScrollBarVisibility="Auto" Foreground="#A1A1AA"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Discos do Docker e WSL" Style="{StaticResource H2}"/>
                      <TextBlock x:Name="txtDockerDisks" FontFamily="{StaticResource Mono}" FontSize="11.5" Foreground="#A1A1AA" Margin="0,10,0,0" TextWrapping="Wrap" Text="..."/>
                      <CheckBox x:Name="chkCompact" Style="{StaticResource Switch}" Margin="0,14,0,0"><TextBlock Text="Compactar os .vhdx (fecha Docker e WSL)" FontSize="12.5"/></CheckBox>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,12,0,10" Text="Para mudar o disco de lugar, use Docker Desktop › Settings › Resources › Advanced › Disk image location. Ele move os dados sem perder as imagens."/>
                      <Button x:Name="btnDockerSettings" Content="Abrir o Docker Desktop" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
                <StackPanel Grid.Column="2">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Exclusões do Defender" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,10" Text="Acelera npm install, go build e o Docker. Exclua só código e caches, nunca Downloads."/>
                      <Border Background="#0B0B0E" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="4">
                        <ListBox x:Name="lbExcl" Height="170" FontFamily="{StaticResource Mono}" FontSize="11.5"/>
                      </Border>
                      <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
                        <Button x:Name="btnExclAdd" Content="Adicionar pasta"/>
                        <Button x:Name="btnExclRemove" Content="Remover" Margin="8,0,0,0"/>
                      </StackPanel>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <DockPanel>
                        <Button x:Name="btnMeasure" DockPanel.Dock="Right" Content="Calcular tamanhos" Padding="10,5"/>
                        <StackPanel><TextBlock Text="Limpeza" Style="{StaticResource H2}"/><TextBlock Style="{StaticResource Muted}" Text="Cache e temporários. Não tem desfazer."/></StackPanel>
                      </DockPanel>
                      <StackPanel x:Name="spCleanup" Margin="0,8,0,0"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </Grid>
            </ScrollViewer>
          </DockPanel>

          <!-- SISTEMA -->
          <ScrollViewer x:Name="pageSystem" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,12,24">
              <TextBlock Text="Sistema" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Atualizações, DNS, recursos do Windows, reparos com um clique e atalhos para os painéis clássicos."/>
              <TextBlock x:Name="txtSysState" Foreground="#6B6B76" FontSize="12" Margin="0,-12,0,12"/>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Atualizações do Windows" Style="{StaticResource H2}"/>
                      <TextBlock x:Name="txtUpdState" Style="{StaticResource Muted}" Margin="0,4,0,12"/>
                      <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="3" HorizontalAlignment="Left">
                        <StackPanel Orientation="Horizontal">
                          <RadioButton x:Name="rbUpdDefault" Style="{StaticResource Seg}" GroupName="upd" Content="Padrão" IsChecked="True"/>
                          <RadioButton x:Name="rbUpdSecurity" Style="{StaticResource Seg}" GroupName="upd" Content="Só segurança"/>
                          <RadioButton x:Name="rbUpdPause" Style="{StaticResource Seg}" GroupName="upd" Content="Pausar 5 semanas"/>
                        </StackPanel>
                      </Border>
                      <TextBlock x:Name="txtUpdDesc" Style="{StaticResource Muted}" Margin="0,10,0,12"/>
                      <Button x:Name="btnUpdApply" Content="Aplicar política" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="DNS" Style="{StaticResource H2}"/>
                      <TextBlock x:Name="txtDnsState" Style="{StaticResource Muted}" Margin="0,4,0,12"/>
                      <WrapPanel x:Name="wpDns"/>
                      <TextBlock x:Name="txtDnsDesc" Style="{StaticResource Muted}" Margin="0,4,0,12"/>
                      <Button x:Name="btnDnsApply" Content="Usar este DNS" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
                <Border Grid.Column="2" Style="{StaticResource Card}" VerticalAlignment="Top" Padding="20,16,20,8">
                  <StackPanel>
                    <TextBlock Text="Recursos do Windows" Style="{StaticResource H2}"/>
                    <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,4" Text="Ligar e desligar pedem reinício. Dá para desfazer na tela Desfazer."/>
                    <StackPanel x:Name="spFeatures"/>
                  </StackPanel>
                </Border>
              </Grid>
              <Border Style="{StaticResource Card}" Padding="20,16,20,8">
                <StackPanel>
                  <TextBlock Text="Correções com um clique" Style="{StaticResource H2}"/>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,4" Text="Reparos comuns do Windows. Não mudam suas configurações nem seus arquivos."/>
                  <StackPanel x:Name="spFixes"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="Painéis clássicos" Style="{StaticResource H2}" Margin="0,0,0,12"/>
                  <WrapPanel x:Name="wpPanels"/>
                </StackPanel>
              </Border>
            </StackPanel>
          </ScrollViewer>

          <!-- RELATÓRIO -->
          <DockPanel x:Name="pageReport" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Relatório" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,6,0,16" Text="Antes x depois de cada execução. Salve uma linha de base e compare depois de reiniciar."/>
              <StackPanel Orientation="Horizontal" Margin="0,0,0,16">
                <Button x:Name="btnCompare" Style="{StaticResource Primary}" Content="Comparar com a linha de base"/>
                <Button x:Name="btnBaseline" Content="Salvar linha de base" Margin="8,0,0,0"/>
                <Button x:Name="btnOpenReports" Content="Abrir pasta" Margin="8,0,0,0"/>
                <Button x:Name="btnPostReboot" Content="Agendar medição pós-reinício" Margin="8,0,0,0"/>
                <Button x:Name="btnShowPost" Content="Ver medição pós-reinício" Margin="8,0,0,0" Visibility="Collapsed"/>
              </StackPanel>
            </StackPanel>
            <Border Style="{StaticResource Card}" Padding="4" Margin="0,0,12,20">
              <TextBox x:Name="txtReport" IsReadOnly="True" BorderThickness="0" Background="Transparent" FontFamily="{StaticResource Mono}" FontSize="12"
                       VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap" Padding="14,12"
                       Text="Ainda não tem relatório. Clique em Simular/Aplicar ou compare com a linha de base."/>
            </Border>
          </DockPanel>

          <!-- DESFAZER -->
          <DockPanel x:Name="pageUndo" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Desfazer" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,6,0,16" Text="Tudo que foi aplicado, com o valor original guardado. Com o modo simulação ligado, só mostra o que voltaria."/>
              <StackPanel Orientation="Horizontal" Margin="0,0,0,16">
                <Button x:Name="btnUndoSel" Style="{StaticResource Primary}" Content="Desfazer marcados"/>
                <Button x:Name="btnUndoAll" Content="Desfazer tudo" Margin="8,0,0,0"/>
                <Button x:Name="btnRestoreUi" Content="Restauração do Sistema" Margin="8,0,0,0"/>
              </StackPanel>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <Border Style="{StaticResource Card}" Margin="0,0,12,24" VerticalAlignment="Top"><StackPanel x:Name="spUndo"/></Border>
            </ScrollViewer>
          </DockPanel>

          <!-- LOG -->
          <DockPanel x:Name="pageLog" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Log" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,6,0,16" Text="Tudo que foi feito (ou seria feito, no modo simulação)."/>
            </StackPanel>
            <Border Style="{StaticResource Card}" Padding="4" Margin="0,0,12,20">
              <TextBox x:Name="txtLog" IsReadOnly="True" BorderThickness="0" Background="Transparent" FontFamily="{StaticResource Mono}" FontSize="11.5"
                       VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap" Padding="14,12" Foreground="#C4C4CC"/>
            </Border>
          </DockPanel>

          <!-- AJUSTES -->
          <ScrollViewer x:Name="pageSettings" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,12,24" MaxWidth="760" HorizontalAlignment="Left">
              <TextBlock Text="Ajustes" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Segurança da execução e onde ficam os arquivos."/>
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <CheckBox x:Name="chkNoRestore" Style="{StaticResource Switch}">
                    <StackPanel><TextBlock Text="Continuar sem ponto de restauração" Style="{StaticResource H2}" FontSize="13.5"/><TextBlock Style="{StaticResource Muted}" Text="Por padrão, se o Windows não criar o ponto de restauração, nada é aplicado."/></StackPanel>
                  </CheckBox>
                  <Border Height="1" Background="#1C1C22" Margin="0,16"/>
                  <TextBlock Text="Arquivos" Style="{StaticResource H2}" FontSize="13.5"/>
                  <TextBlock x:Name="txtStatePath" Style="{StaticResource Muted}" Margin="0,4,0,12" FontFamily="{StaticResource Mono}"/>
                  <StackPanel Orientation="Horizontal">
                    <Button x:Name="btnOpenState" Content="Abrir pasta de estado"/>
                    <Button x:Name="btnClearIcons" Content="Baixar ícones de novo" Margin="8,0,0,0"/>
                  </StackPanel>
                  <Border Height="1" Background="#1C1C22" Margin="0,16"/>
                  <TextBlock Text="Ícones dos apps" Style="{StaticResource H2}" FontSize="13.5"/>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,0" Text="Baixados uma vez dos sites oficiais (favicon via Google) e guardados em cache. Quem não tem ícone aparece com a inicial."/>
                </StackPanel>
              </Border>
            </StackPanel>
          </ScrollViewer>
        </Grid>

        <!-- barra de ação -->
        <Border Grid.Row="2" Background="#0B0B0E" BorderBrush="#17171C" BorderThickness="0,1,0,0" Padding="40,14,28,14">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <StackPanel VerticalAlignment="Center">
              <TextBlock x:Name="txtSummary" FontSize="13" Foreground="#E4E4E7" Text="Nada selecionado"/>
              <TextBlock x:Name="txtStatus" FontSize="11.5" Foreground="#6B6B76" Margin="0,2,0,0" Text="Carregando..." TextTrimming="CharacterEllipsis"/>
            </StackPanel>
            <StackPanel Grid.Column="1" Orientation="Horizontal">
              <Button x:Name="btnCancel" Content="Cancelar" Visibility="Collapsed"/>
              <Button x:Name="btnApply" Style="{StaticResource Primary}" Margin="8,0,0,0" Padding="20,10">
                <StackPanel Orientation="Horizontal">
                  <TextBlock x:Name="txtApplyIcon" Text="&#xE768;" FontFamily="{StaticResource Icons}" VerticalAlignment="Center" Margin="0,0,10,0" FontSize="12"/>
                  <TextBlock x:Name="txtApply" Text="Simular"/>
                </StackPanel>
              </Button>
            </StackPanel>
          </Grid>
        </Border>
        <ProgressBar x:Name="pb" Grid.Row="2" Height="2" VerticalAlignment="Top" Maximum="100" Value="0"/>
      </Grid>

      <!-- diálogo -->
      <Grid x:Name="ovl" Grid.ColumnSpan="2" Background="#B8000000" Visibility="Collapsed">
        <Border Width="540" Background="#111114" BorderBrush="#26262E" BorderThickness="1" CornerRadius="16" Padding="26,24" HorizontalAlignment="Center" VerticalAlignment="Center">
          <StackPanel>
            <TextBlock x:Name="ovlTitle" FontFamily="{StaticResource Display}" FontSize="19" FontWeight="SemiBold"/>
            <TextBlock x:Name="ovlBody" Margin="0,12,0,0" TextWrapping="Wrap" Foreground="#A1A1AA" FontSize="13" LineHeight="21"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,24,0,0">
              <Button x:Name="ovlCancel" Content="Cancelar"/>
              <Button x:Name="ovlOk" Style="{StaticResource Primary}" Content="Confirmar" Margin="8,0,0,0"/>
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
    if ($ui.Busy) { Show-FriasDialog 'Espere um pouco' 'Tem uma tarefa rodando. Quando ela terminar você pode continuar.' -InfoOnly; return }
    $ui.Busy = $true
    $ui.OnDone = $OnDone
    $sync = $ui.Sync
    $sync.Done = $false; $sync.Cancel = $false; $sync.Result = $null; $sync.Error = $null
    $sync.ProgressDone = 0; $sync.ProgressTotal = 0; $sync.ProgressText = ''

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
                            Startup     = @(Get-FriasStartupItems)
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
                        if ($base) { Format-FriasCompare $base $now 'Linha de base x agora' }
                        else { Save-FriasBaseline $now; "Ainda não havia linha de base; salvei a de agora ($($now.Taken))." }
                    }
                    'diag'       { @(Get-FriasDiagnostics) }
                    'focus-on'   { Start-FriasFocus -Options $arg; (Get-FriasFocusState) }
                    'focus-off'  { Stop-FriasFocus; (Get-FriasFocusState) }
                    'postreboot' { Register-FriasPostRebootMeasure; (Get-FriasPostRebootPending) }
                    'baseline' { $s = Get-FriasSnapshot; Save-FriasBaseline $s; "Linha de base salva: $($s.Taken)`r`nRAM em uso $($s.RamUsedGB) GB · $($s.StartupEnabled) apps na inicialização." }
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
    param([string]$Title, [string]$Body, [scriptblock]$OnOk, [string]$OkText = 'Confirmar', [switch]$InfoOnly)
    $ui = $global:FriasUi
    $ui.W.ovlTitle.Text = Convert-FriasText $Title
    $ui.W.ovlBody.Text = (($Body -split "`r?`n") | ForEach-Object { Convert-FriasText $_ }) -join "`n"
    $ui.W.ovlOk.Content = $(if ($InfoOnly) { 'Ok' } else { T $OkText })
    $ui.W.ovlCancel.Visibility = $(if ($InfoOnly) { 'Collapsed' } else { 'Visible' })
    $ui.DialogOk = $OnOk
    $ui.W.ovl.Visibility = 'Visible'
}

# ------------------------------------------------------------ elementos --

function ConvertTo-FriasBrush([string]$c) { (New-Object System.Windows.Media.BrushConverter).ConvertFromString($c) }

function New-FriasText([string]$Text, [string]$Color = '#8A8A96', [double]$Size = 12.5, [string]$Weight = 'Normal') {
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
    $d.Height = 1; $d.Background = ConvertTo-FriasBrush '#18181D'
    return $d
}

function New-FriasCardBorder {
    $b = New-Object System.Windows.Controls.Border
    $b.Style = $global:FriasUi.Win.FindResource('Card')
    return $b
}

function Get-FriasAvatarColor([string]$Name) {
    $pal = '#3B82F6', '#8B5CF6', '#EC4899', '#F97316', '#10B981', '#06B6D4', '#EAB308', '#EF4444'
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
        @{ Key = 'essencial'; Glyph = [char]0xE734; Title = 'Essencial'; Desc = 'O básico para qualquer PC: sem propaganda, telemetria e bloatware, mais leve.' }
        @{ Key = 'dev'; Glyph = [char]0xE943; Title = 'Dev'; Desc = 'Essencial + Git, Node, Go, Docker e WSL com teto de RAM.' }
        @{ Key = 'gamer'; Glyph = [char]0xE7FC; Title = 'Gamer'; Desc = 'Essencial + Steam, Epic e Discord, HAGS e prioridade para jogos.' }
        @{ Key = 'criador'; Glyph = [char]0xE714; Title = 'Criação'; Desc = 'Essencial + OBS, Audacity, HandBrake, GIMP e Figma.' }
        @{ Key = ''; Glyph = [char]0xE70F; Title = 'Do zero'; Desc = 'Nada marcado. Você escolhe item por item.' }
    )
    foreach ($d in $defs) {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $ui.Win.FindResource('PresetCard'); $rb.Tag = $d.Key
        $sp = New-Object System.Windows.Controls.StackPanel
        $ib = New-Object System.Windows.Controls.Border
        $ib.Width = 38; $ib.Height = 38; $ib.CornerRadius = 10; $ib.HorizontalAlignment = 'Left'
        $ib.Background = ConvertTo-FriasBrush '#18181D'
        $g = New-FriasText ([string]$d.Glyph) '#E4E4E7' 16
        $g.FontFamily = $ui.Win.FindResource('Icons'); $g.HorizontalAlignment = 'Center'; $g.VerticalAlignment = 'Center'
        $ib.Child = $g
        [void]$sp.Children.Add($ib)
        $tt = New-FriasText $d.Title '#FAFAFA' 15 'SemiBold'; $tt.Margin = '0,14,0,4'
        [void]$sp.Children.Add($tt)
        [void]$sp.Children.Add((New-FriasText $d.Desc '#8A8A96' 12))
        $rb.Content = $sp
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
                $ui.W.txtStatus.Text = "Perfil carregado. Revise as telas e clique em $($ui.W.txtApply.Text)."
            })
        [void]$ui.W.wpPresets.Children.Add($rb)
        $ui.PresetButtons[$d.Key] = $rb
    }
}

function Build-FriasStats($Snap) {
    $ui = $global:FriasUi
    $ui.W.ugStats.Children.Clear()
    if (-not $Snap) { return }
    $c = $Snap.Disks | Where-Object { $_.Drive -eq $env:SystemDrive } | Select-Object -First 1
    # vírgula na frente: sem ela o PowerShell achata o array de arrays
    $tiles = @(
        , @('RAM em uso', ('{0:N1} GB' -f $Snap.RamUsedGB), ('de {0:N0} GB' -f $Snap.RamTotalGB))
        , @('Na inicialização', "$($Snap.StartupEnabled)", "de $($Snap.StartupTotal) apps")
        , @("Livre no $($env:SystemDrive)", $(if ($c) { '{0:N0} GB' -f $c.FreeGB } else { '-' }), $(if ($c) { 'de {0:N0} GB' -f $c.SizeGB } else { '' }))
        , @('VM do WSL/Docker', ('{0:N1} GB' -f $Snap.WslVmGB), $(if ($Snap.WslVmGB -gt 0) { 'rodando agora' } else { 'parada' }))
    )
    foreach ($t in $tiles) {
        $b = New-Object System.Windows.Controls.Border
        $b.Style = $ui.Win.FindResource('Card'); $b.Margin = '0,0,12,0'; $b.Padding = '18,16'
        $sp = New-Object System.Windows.Controls.StackPanel
        [void]$sp.Children.Add((New-FriasText $t[0] '#8A8A96' 12))
        $v = New-FriasText $t[1] '#FAFAFA' 24 'SemiBold'; $v.FontFamily = $ui.Win.FindResource('Display'); $v.Margin = '0,6,0,0'
        [void]$sp.Children.Add($v)
        [void]$sp.Children.Add((New-FriasText $t[2] '#5C5C68' 11.5))
        $b.Child = $sp
        [void]$ui.W.ugStats.Children.Add($b)
    }
}

function Build-FriasTweaksTab([hashtable]$States) {
    $ui = $global:FriasUi
    $keep = @{}; foreach ($k in @($ui.TweakChecks.Keys)) { $keep[$k] = [bool]$ui.TweakChecks[$k].IsChecked }
    $ui.W.spTweaks.Children.Clear(); $ui.TweakChecks = @{}; $ui.TweakCards = @{}
    $levels = [ordered]@{
        'Seguro'    = @('#22C55E', 'Sem efeito colateral relevante. Bom para qualquer PC.')
        'Avançado'  = @('#F59E0B', 'Mexe em serviços e políticas da máquina. Leia antes de ligar.')
        'Agressivo' = @('#EF4444', 'Desliga recursos que alguém pode usar. Só ligue se sabe que não precisa.')
    }
    foreach ($lv in $levels.Keys) {
        $card = New-FriasCardBorder; $card.Padding = '22,18,22,8'
        $sp = New-Object System.Windows.Controls.StackPanel
        $head = New-Object System.Windows.Controls.StackPanel; $head.Orientation = 'Horizontal'
        $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 8; $dot.Height = 8; $dot.Fill = ConvertTo-FriasBrush $levels[$lv][0]; $dot.Margin = '0,0,10,0'; $dot.VerticalAlignment = 'Center'
        [void]$head.Children.Add($dot)
        [void]$head.Children.Add((New-FriasText $lv '#FAFAFA' 15 'SemiBold'))
        [void]$sp.Children.Add($head)
        $hd = New-FriasText $levels[$lv][1] '#8A8A96' 12.5; $hd.Margin = '18,2,0,12'
        [void]$sp.Children.Add($hd)
        foreach ($t in (Get-FriasTweaks | Where-Object { $_.Level -eq $lv -and -not $_.Hidden })) {
            [void]$sp.Children.Add((New-FriasDivider))
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Style = $ui.Win.FindResource('Switch'); $cb.Tag = $t.Id; $cb.Margin = '0,14'
            $content = New-Object System.Windows.Controls.StackPanel
            $title = New-Object System.Windows.Controls.WrapPanel
            [void]$title.Children.Add((New-FriasText $t.Name '#F4F4F5' 13.5 'SemiBold'))
            if ($States -and $States[$t.Id]) { [void]$title.Children.Add((New-FriasChip 'já aplicado' '#22C55E')) }
            if ($t.Admin) { [void]$title.Children.Add((New-FriasChip 'admin' '#A1A1AA')) }
            $impColor = @{ 'alto' = '#22C55E'; 'médio' = '#60A5FA'; 'baixo' = '#A1A1AA'; 'conforto' = '#C084FC' }[$t.Impact]
            [void]$title.Children.Insert(1, (New-FriasChip $(if ($t.Impact -eq 'conforto') { 'conforto' } else { "impacto $($t.Impact)" }) $impColor))
            if ($t.Restart) { [void]$title.Children.Add((New-FriasChip $t.Restart.ToLower() '#71717A')) }
            [void]$content.Children.Add($title)
            $d = New-FriasText $t.Desc '#8A8A96' 12.5; $d.Margin = '0,4,0,0'
            [void]$content.Children.Add($d)
            if ($t.ImpactNote) { $n = New-FriasText $t.ImpactNote '#5C5C68' 11.5; $n.Margin = '0,3,0,0'; $n.FontStyle = 'Italic'; [void]$content.Children.Add($n) }
            $cb.Content = $content
            if ($keep.ContainsKey($t.Id)) { $cb.IsChecked = $keep[$t.Id] }
            [void]$sp.Children.Add($cb)
            $ui.TweakChecks[$t.Id] = $cb
        }
        $card.Child = $sp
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
    $t = New-FriasText $Text '#E4E4E7' 12.5; $t.TextWrapping = 'NoWrap'; $t.TextTrimming = 'CharacterEllipsis'; $t.MaxWidth = 200
    [void]$sp.Children.Add($t)
    if ($Note) { $n = New-FriasText $Note '#5C5C68' 11; $n.Margin = '6,0,0,0'; $n.VerticalAlignment = 'Center'; [void]$sp.Children.Add($n) }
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
        if (-not $installed) { $cb.Opacity = 0.55 }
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
        [void]$title.Children.Add((New-FriasText $it.Name '#F4F4F5' 13.5 'SemiBold'))
        [void]$title.Children.Add((New-FriasChip $it.Scope.ToLower() '#A1A1AA'))
        if ($protected) { [void]$title.Children.Add((New-FriasChip 'protegido' '#22C55E')) }
        if (-not $it.Enabled) { [void]$title.Children.Add((New-FriasChip 'já desligado' '#71717A')) }
        [void]$content.Children.Add($title)
        $d = New-FriasText $it.Command '#5C5C68' 11.5; $d.TextWrapping = 'NoWrap'; $d.TextTrimming = 'CharacterEllipsis'; $d.Margin = '0,4,0,0'; $d.ToolTip = $it.Command
        [void]$content.Children.Add($d)
        $cb.Content = $content
        $cb.Add_Unchecked({ param($s) $global:FriasUi.W.txtStatus.Text = "$($s.Tag) vai deixar de abrir com o Windows ao aplicar." })
        if ($keep.ContainsKey($key) -and $cb.IsEnabled) { $cb.IsChecked = $keep[$key] }
        [void]$ui.W.spStartup.Children.Add($cb)
        $ui.StartupChecks[$key] = $cb
    }
}

function Build-FriasCleanupTab {
    $ui = $global:FriasUi
    $ui.W.spCleanup.Children.Clear(); $ui.CleanupChecks = @{}; $ui.CleanupSizes = @{}
    $first = $true
    foreach ($c in Get-FriasCleanupCatalog) {
        if (-not $first) { [void]$ui.W.spCleanup.Children.Add((New-FriasDivider)) }; $first = $false
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Switch'); $cb.Tag = $c.Id; $cb.Margin = '0,10'
        $row = New-Object System.Windows.Controls.WrapPanel
        [void]$row.Children.Add((New-FriasText $c.Name '#E4E4E7' 13))
        if ($c.Admin) { [void]$row.Children.Add((New-FriasChip 'admin' '#A1A1AA')) }
        $size = New-FriasText '' '#60A5FA' 12 'SemiBold'; $size.Margin = '10,0,0,0'; $size.VerticalAlignment = 'Center'
        [void]$row.Children.Add($size)
        $cb.Content = $row
        [void]$ui.W.spCleanup.Children.Add($cb)
        $ui.CleanupChecks[$c.Id] = $cb
        $ui.CleanupSizes[$c.Id] = $size
    }
}

function Build-FriasUndoTab($Journals) {
    $ui = $global:FriasUi
    $ui.W.spUndo.Children.Clear(); $ui.UndoChecks = @{}
    if (-not $Journals) {
        $e = New-FriasText 'Nada aplicado ainda (ou tudo já foi desfeito).' '#8A8A96' 13
        [void]$ui.W.spUndo.Children.Add($e); return
    }
    $first = $true
    foreach ($j in $Journals) {
        if (-not $first) { [void]$ui.W.spUndo.Children.Add((New-FriasDivider)) }; $first = $false
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Check'); $cb.Tag = $j.Id; $cb.Margin = '0,10'
        $sp = New-Object System.Windows.Controls.StackPanel
        [void]$sp.Children.Add((New-FriasText $j.Title '#F4F4F5' 13 'SemiBold'))
        [void]$sp.Children.Add((New-FriasText ("{0} alteração(ões) · aplicado em {1}" -f $j.Count, ($j.Applied -replace 'T', ' ')) '#6B6B76' 11.5))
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
    $t = & $cnt $ui.TweakChecks; if ($t) { $parts += & $pl $t '{0} tweak' '{0} tweaks' }
    $b = & $cnt $ui.BloatChecks; if ($b) { $parts += & $pl $b '{0} remoção' '{0} remoções' }
    $s = @($ui.StartupChecks.Values | Where-Object { $_.IsEnabled -and -not $_.IsChecked }).Count; if ($s) { $parts += & $pl $s '{0} fora da inicialização' '{0} fora da inicialização' }
    $c = & $cnt $ui.CleanupChecks; if ($c) { $parts += & $pl $c '{0} limpeza' '{0} limpezas' }
    if ($ui.W.chkWsl.IsChecked) { $parts += '.wslconfig' }
    $e = $ui.W.lbExcl.Items.Count; if ($e) { $parts += & $pl $e '{0} exclusão do Defender' '{0} exclusões do Defender' }
    $ui.W.txtSummary.Text = $(if ($parts) { $parts -join '  ·  ' } else { T 'Nada selecionado' })
    $dry = [bool]$ui.W.chkDryRun.IsChecked
    $ui.W.txtApply.Text = $(if ($dry) { T 'Simular' } else { T 'Aplicar' })
    $ui.W.txtApplyIcon.Text = $(if ($dry) { [string][char]0xE768 } else { [string][char]0xE73E })
    $ui.W.txtDryHint.Text = $(if ($dry) { T 'nada é alterado' } else { T 'vai aplicar de verdade' })
    $ui.W.txtDryHint.Foreground = ConvertTo-FriasBrush $(if ($dry) { '#6B6B76' } else { '#F59E0B' })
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
    $W = @{}
    $xml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object {
        $n = $_.Attributes | Where-Object LocalName -eq 'Name' | Select-Object -First 1
        $W[$n.Value] = $win.FindName($n.Value)
    }
    $sync = [hashtable]::Synchronized(@{ Log = New-Object System.Collections.Concurrent.ConcurrentQueue[string]; Done = $false; Cancel = $false })
    $global:FriasUi = @{
        Win = $win; W = $W; Sync = $sync; Busy = $false; Loading = $false
        AppChecks = @{}; AppTiles = @{}; TweakChecks = @{}; TweakCards = @{}; BloatChecks = @{}; StartupChecks = @{}; CleanupChecks = @{}; CleanupSizes = @{}; UndoChecks = @{}
        IconDone = [hashtable]::Synchronized(@{}); IconApplied = @{}
        WslDefault = $null; Scan = $null; InitialProfile = $InitialProfile; ProfileName = $null; DialogOk = $null
        SideJobs = @{}; SideOut = [hashtable]::Synchronized(@{}); Relaunch = $null; AppCat = ''
    }
    $ui = $global:FriasUi
    $global:FriasCtx.Sync = $sync
    Initialize-FriasState

    $W.txtSub.Text = "v$($global:FriasCtx.Version) · $(if ($global:FriasCtx.IsAdmin) { 'admin' } else { T 'sem admin: só simulação' })"
    $W.txtStatePath.Text = $global:FriasCtx.StateDir
    $W.txtNeverRemove.Text = (Get-FriasNeverRemoveDefault) -join "`r`n"

    Build-FriasPresets
    Build-FriasAppsTab
    Build-FriasTweaksTab @{}
    Build-FriasCleanupTab
    Build-FriasFocusOpts
    Build-FriasSystemPage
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
                    Show-FriasDialog 'Espere um pouco' 'Tem uma tarefa rodando. Quando ela terminar você pode trocar o idioma.' -InfoOnly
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
                $ui.W.txtCrumb.Text = "Frias.dev PC Setup  /  $($s.Content)"
            })
    }
    $W.txtCrumb.Text = "Frias.dev PC Setup  /  $($W.navHome.Content)"
    $global:FriasGoTo = { param($nav) $global:FriasUi.W[$nav].IsChecked = $true }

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
            if ($ui.Tick % 4 -eq 0) { Update-FriasSummary; Receive-FriasSideJobs }
            if ($global:FriasCtx.Lang -eq 'en' -and $ui.W.txtStatus.Text -ne $ui.LastStatus) {
                $ui.LastStatus = Convert-FriasText $ui.W.txtStatus.Text; $ui.W.txtStatus.Text = $ui.LastStatus
            }
        })
    $timer.Start()

    # --- scan
    $global:FriasDoScan = {
        $global:FriasUi.W.txtStatus.Text = T 'Lendo o estado do sistema (apps, tweaks, inicialização)...'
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
            Build-FriasUndoTab $r.Journals
            Build-FriasStats $r.Snapshot
            Update-FriasFocusUi $r.Focus
            $ui.W.btnShowPost.Visibility = $(if ($r.PostReport) { 'Visible' } else { 'Collapsed' })
            $ui.W.btnPostReboot.Content = $(if ($r.PostPending) { T 'Medição agendada ✓' } else { T 'Agendar medição pós-reinício' })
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
            $ui.W.txtStatus.Text = T 'Pronto. Escolha um perfil ou marque o que quiser.'
            if ($first) { Start-FriasUpgradeCheck; Start-FriasSystemScan }
            if (-not $ui.Diag) { & $global:FriasDoDiag }
        }
    }
    $global:FriasDoDiag = {
        $global:FriasUi.W.txtStatus.Text = T 'Rodando o diagnóstico...'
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
                & $global:FriasGoTo 'navLog'
                New-FriasWorker -Job 'plan' -Arg @{ Plan = (Get-FriasUiProfile); NoRestore = [bool]$ui.W.chkNoRestore.IsChecked } -OnDone {
                    param($r)
                    if ($r) { $global:FriasUi.W.txtReport.Text = $r; & $global:FriasGoTo 'navReport' }
                    & $global:FriasDoScan
                }
            }
            if ($ui.W.chkDryRun.IsChecked) { & $run; return }
            Show-FriasDialog 'Aplicar de verdade?' ("$(Get-FriasPlanSummary $p)`n`nAntes de mudar qualquer coisa: ponto de restauração e backup do registro.") -OkText 'Aplicar' -OnOk $run
        })
    $W.btnCancel.Add_Click({ $global:FriasUi.Sync.Cancel = $true; $global:FriasUi.W.txtStatus.Text = 'Cancelando depois do passo atual...' })

    $W.chkFossOnly.Add_Click({ Update-FriasAppFilter })
    $W.chkInstalledOnly.Add_Click({ Update-FriasAppFilter })
    $global:FriasSelApps = { @($global:FriasUi.AppChecks.Keys | Where-Object { $global:FriasUi.AppChecks[$_].IsChecked }) }
    $W.btnAppsSelectUpdates.Add_Click({ foreach ($id in $global:FriasUi.AppTiles.Keys) { if ($global:FriasUi.AppTiles[$id].Update) { $global:FriasUi.AppChecks[$id].IsChecked = $true } } })
    $W.btnAppsUpdate.Add_Click({
            $ids = & $global:FriasSelApps
            if (-not $ids) { Show-FriasDialog 'Nenhum app marcado' 'Marque os apps que quer atualizar (ou clique em "com atualização: marcar").' -InfoOnly; return }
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
            Show-FriasDialog 'Desinstalar?' ((T 'Vai desinstalar: {0}. Isso não tem desfazer.') -f $names) -OkText 'Desinstalar' -OnOk $go
        })
    $W.rbUpdDefault.Add_Checked({ Update-FriasUpdateDesc })
    $W.rbUpdSecurity.Add_Checked({ Update-FriasUpdateDesc })
    $W.rbUpdPause.Add_Checked({ Update-FriasUpdateDesc })
    $W.btnUpdApply.Add_Click({
            $ui = $global:FriasUi
            $global:FriasTmpMode = if ($ui.W.rbUpdSecurity.IsChecked) { 'security' } elseif ($ui.W.rbUpdPause.IsChecked) { 'pause' } else { 'default' }
            $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'updates' -Arg $global:FriasTmpMode -OnDone { Start-FriasSystemScan } }
            if ($ui.W.chkDryRun.IsChecked) { & $go; return }
            Show-FriasDialog 'Mudar a política de atualizações?' $ui.W.txtUpdDesc.Text -OkText 'Aplicar' -OnOk $go
        })
    $W.btnDnsApply.Add_Click({
            $ui = $global:FriasUi
            $global:FriasTmpDnsSel = @($ui.DnsButtons.Keys | Where-Object { $ui.DnsButtons[$_].IsChecked })[0]
            $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'dns' -Arg $global:FriasTmpDnsSel -OnDone { Start-FriasSystemScan } }
            if ($ui.W.chkDryRun.IsChecked) { & $go; return }
            Show-FriasDialog 'Trocar o DNS?' ((T 'Todos os adaptadores conectados vão usar: {0}. Dá para voltar na tela Desfazer.') -f $ui.DnsButtons[$global:FriasTmpDnsSel].Content) -OkText 'Trocar' -OnOk $go
        })
    $W.txtAppSearch.Add_TextChanged({ Update-FriasAppFilter })
    $mgr = { $ui = $global:FriasUi; if ($ui.W.rbMgrWinget.IsChecked) { 'winget' } elseif ($ui.W.rbMgrChoco.IsChecked) { 'choco' } else { 'auto' } }
    $global:FriasGetMgr = $mgr
    $W.btnAppsNone.Add_Click({ foreach ($cb in $global:FriasUi.AppChecks.Values) { $cb.IsChecked = $false } })
    $W.btnAppsInstall.Add_Click({
            $ids = @($global:FriasUi.AppChecks.Keys | Where-Object { $global:FriasUi.AppChecks[$_].IsChecked })
            if (-not $ids) { Show-FriasDialog 'Nenhum app marcado' 'Clique nos apps que quer instalar e tente de novo.' -InfoOnly; return }
            & $global:FriasGoTo 'navLog'
            New-FriasWorker -Job 'install' -Arg @{ Ids = $ids; Manager = (& $global:FriasGetMgr) } -OnDone { & $global:FriasDoScan }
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
                    if ($t) { $t.Text = $(if ($m.SizeGB -ge 0.01) { '~{0:N2} GB' -f $m.SizeGB } else { 'medido ao rodar' }) }
                }
            }
        })
    $W.btnDockerSettings.Add_Click({
            $exe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
            if (Test-Path $exe) { Start-Process $exe } else { Show-FriasDialog 'Docker Desktop não encontrado' 'Instale pelo catálogo de apps (Docker Desktop).' -InfoOnly }
        })

    $W.btnDiagRun.Add_Click({ & $global:FriasDoDiag })
    $W.btnHomeDiag.Add_Click({ & $global:FriasGoTo 'navDiag' })
    $W.btnPostReboot.Add_Click({
            New-FriasWorker -Job 'postreboot' -OnDone {
                param($r)
                $ui = $global:FriasUi
                if ($r) { $ui.W.btnPostReboot.Content = 'Medição agendada ✓'; $ui.W.txtStatus.Text = 'Agendado: 3 minutos depois do próximo login a ferramenta mede o PC sozinha.' }
                else { $ui.W.txtStatus.Text = $(if ($ui.W.chkDryRun.IsChecked) { 'Simulação: nada foi agendado. Desligue o modo simulação para agendar.' } else { 'Não deu para agendar: veja o Log.' }) }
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
                if ($ui.W.chkDryRun.IsChecked) { $ui.W.txtStatus.Text = 'Simulação do Modo Foco: veja no Log o que seria fechado. Desligue o modo simulação para valer.' }
            }
        })
    $W.btnCompare.Add_Click({ New-FriasWorker -Job 'compare' -OnDone { param($r) $global:FriasUi.W.txtReport.Text = "$r" } })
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
        Show-FriasDialog 'Desfazer?' "Volta $($ids.Count) item(s) para o valor original." -OkText 'Desfazer' -OnOk $go
    }
    $W.btnUndoSel.Add_Click({ & $global:FriasUndo @($global:FriasUi.UndoChecks.Keys | Where-Object { $global:FriasUi.UndoChecks[$_].IsChecked }) })
    $W.btnUndoAll.Add_Click({ & $global:FriasUndo @($global:FriasUi.UndoChecks.Keys) })

    $win.Add_Closing({
            param($s, $e)
            $ui = $global:FriasUi
            if ($ui.Busy -and -not $ui.ForceClose) {
                $e.Cancel = $true
                Show-FriasDialog 'Tem uma tarefa rodando' 'Fechar agora cancela depois do passo atual. Quer fechar mesmo assim?' -OkText 'Fechar' -OnOk {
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
    if ($Config) { $a += "-Config `"$((Resolve-Path $Config).Path)`"" }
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
    if ($Config) { $profileObj = Import-FriasProfile $Config }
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
}
#endregion

