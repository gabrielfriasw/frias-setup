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
    foreach ($id in $Ids) { Set-FriasRunItem $id 'queue' }
    Write-FriasLog "Instalando $($Ids.Count) app(s) via $(@{ winget = 'winget'; choco = 'Chocolatey'; auto = 'winget + Chocolatey' }[$Manager])" step

    $hasWinget = [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
    $needChoco = $Manager -eq 'choco' -or ($Manager -eq 'auto' -and -not $hasWinget)
    if (Test-FriasDryRun) {
        foreach ($id in $Ids) {
            Set-FriasRunItem $id 'sim'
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
        if ($wingetInstalled -contains $id -or ($choco -and $chocoInstalled -contains $choco.ToLower())) { Write-FriasLog "já instalado: $name" info; Set-FriasRunItem $id 'skip'; continue }
        Write-FriasLog "instalando $name ..." info
        Set-FriasRunItem $id 'installing'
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
        if ($ok -and $id -eq 'Microsoft.PowerToys') {
            # o instalador abre a tela de boas-vindas sozinho; fecha só ela (o PowerToys continua rodando)
            Start-Sleep -Seconds 6
            Get-Process -Name 'PowerToys.Settings', 'PowerToys.OOBE' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        }
        if ($ok) { Write-FriasLog "instalado: $name" ok; Set-FriasRunItem $id 'ok' } else { Write-FriasLog "não instalado: $name" error; Set-FriasRunItem $id 'fail' }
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
