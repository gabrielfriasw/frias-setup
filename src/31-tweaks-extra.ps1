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
