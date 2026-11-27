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
