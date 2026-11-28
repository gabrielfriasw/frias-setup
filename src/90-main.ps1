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
