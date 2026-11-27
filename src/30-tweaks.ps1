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
