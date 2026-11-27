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
