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
