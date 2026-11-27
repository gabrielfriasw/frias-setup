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
