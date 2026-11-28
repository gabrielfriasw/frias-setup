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