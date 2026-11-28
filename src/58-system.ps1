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
