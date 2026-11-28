# ---------------------------------------------------------------------------
# Catálogo (formato novo, 8 colunas), categorias, kits, atualizações
# disponíveis, atualizar e desinstalar app por app.
# ---------------------------------------------------------------------------

function Get-FriasAppCatalog {
    $en = $global:FriasCtx.Lang -eq 'en'
    foreach ($line in ((Get-FriasAppTable) -split "`r?`n")) {
        if (-not $line.Trim() -or $line.TrimStart().StartsWith('#')) { continue }
        $c = @($line -split '\|' | ForEach-Object { $_.Trim() })
        if ($c.Count -lt 8) { continue }
        $icon = $c[5]
        $iconUrl = if (-not $icon) { $null }
        elseif ($icon -like 'url:*') { $icon.Substring(4) }
        else { 'https://www.google.com/s2/favicons?sz=64&domain_url=' + [uri]::EscapeDataString("https://$icon") }
        [pscustomobject]@{
            Id = $c[0]; Name = $c[1]; Category = $c[2]; Foss = ($c[3] -eq '1')
            Choco = $(if ($c[4]) { $c[4] } else { $null })
            IconUrl = $iconUrl
            Desc = $(if ($en -and $c[7]) { $c[7] } else { $c[6] })
            Profiles = @()
        }
    }
}

function Get-FriasAppCategories {
    $c = [ordered]@{
        browsers      = 'Navegadores'
        communication = 'Comunicação'
        development   = 'Desenvolvimento'
        documents     = 'Documentos e PDF'
        games         = 'Jogos'
        creative      = 'Criação'
        multimedia    = 'Multimídia'
        utilities     = 'Utilitários'
        security      = 'Segurança e privacidade'
        protools      = 'Ferramentas pro'
        microsoft     = 'Ferramentas Microsoft'
        selfhosted    = 'Self-hosted e streaming'
    }
    $out = [ordered]@{}; foreach ($k in $c.Keys) { $out[$k] = T $c[$k] }
    $out
}

# Kits: um clique marca um conjunto de apps (só os que existem no catálogo)
function Get-FriasAppKits {
    $kits = @(
        @{ Id = 'basico'; Name = 'Básico'; Ids = @('Google.Chrome', '7zip.7zip', 'VideoLAN.VLC', 'Microsoft.PowerToys', 'voidtools.Everything', 'SumatraPDF.SumatraPDF') }
        @{ Id = 'estudante'; Name = 'Estudante'; Ids = @('Google.Chrome', 'TheDocumentFoundation.LibreOffice', 'Obsidian.Obsidian', 'DigitalScholar.Zotero', 'SumatraPDF.SumatraPDF', 'Notion.Notion', 'Zoom.Zoom', '7zip.7zip') }
        @{ Id = 'escritorio'; Name = 'Escritório'; Ids = @('Google.Chrome', 'ONLYOFFICE.DesktopEditors', 'geeksoftwareGmbH.PDF24Creator', 'Zoom.Zoom', 'Microsoft.Teams', 'Mozilla.Thunderbird', '7zip.7zip') }
        @{ Id = 'gamer'; Name = 'Gamer'; Ids = @('Valve.Steam', 'EpicGames.EpicGamesLauncher', 'GOG.Galaxy', 'Discord.Discord', 'Guru3D.Afterburner', 'REALiX.HWiNFO', 'Playnite.Playnite') }
        @{ Id = 'runtimes'; Name = 'Pra jogo abrir'; Ids = @(Get-FriasRuntimeIds) }
        @{ Id = 'streamer'; Name = 'Streamer'; Ids = @('OBSProject.OBSStudio', 'Discord.Discord', 'ShareX.ShareX', 'Audacity.Audacity', 'HandBrake.HandBrake', 'VideoLAN.VLC', 'File-New-Project.EarTrumpet') }
        @{ Id = 'devweb'; Name = 'Dev web'; Ids = @('Git.Git', 'GitHub.cli', 'Microsoft.VisualStudioCode', 'OpenJS.NodeJS.LTS', 'pnpm.pnpm', 'Microsoft.WindowsTerminal', 'Microsoft.PowerShell', 'Docker.DockerDesktop', 'Bruno.Bruno') }
        @{ Id = 'privacidade'; Name = 'Privacidade'; Ids = @('Brave.Brave', 'Bitwarden.Bitwarden', 'Proton.ProtonVPN', 'OpenWhisperSystems.Signal', 'KeePassXCTeam.KeePassXC', 'Proton.ProtonMail') }
    )
    $known = @{}; foreach ($a in Get-FriasAppCatalog) { $known[$a.Id.ToLower()] = $a.Id }
    foreach ($k in $kits) {
        [pscustomobject]@{ Id = $k.Id; Name = (T $k.Name); Ids = @($k.Ids | ForEach-Object { $known[$_.ToLower()] } | Where-Object { $_ }) }
    }
}

# --------------------------------------------------- atualizações disponíveis --

# IDs com atualização (winget upgrade + choco outdated). A tabela do winget é
# lida pelas posições das colunas do cabeçalho, que não dependem do idioma.
function Get-FriasUpgradable {
    $ErrorActionPreference = 'Continue'
    $ids = New-Object System.Collections.Generic.List[string]
    if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
        $oldEnc = [Console]::OutputEncoding
        try {
            [Console]::OutputEncoding = [Text.Encoding]::UTF8
            $lines = @(& winget.exe upgrade --include-unknown --accept-source-agreements --disable-interactivity 2>$null | ForEach-Object { "$_" })
        } catch { $lines = @() } finally { try { [Console]::OutputEncoding = $oldEnc } catch { } }
        $sep = -1
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^-{10,}') { $sep = $i; break } }
        if ($sep -gt 0) {
            $head = $lines[$sep - 1]
            $cols = @([regex]::Matches($head, '\S+') | ForEach-Object { $_.Index })
            if ($cols.Count -ge 3) {
                for ($i = $sep + 1; $i -lt $lines.Count; $i++) {
                    $l = $lines[$i]
                    if (-not $l.Trim() -or $l.Length -lt $cols[2]) { break }
                    $id = $l.Substring($cols[1], $cols[2] - $cols[1]).Trim()
                    if ($id -and $id -notmatch '\s') { $ids.Add($id.TrimEnd([char]0x2026)) }
                }
            }
        }
    }
    $choco = Get-FriasChocoExe
    if ($choco) {
        foreach ($l in @(& $choco outdated -r 2>$null)) { if ($l -match '^([^|]+)\|') { $ids.Add("choco:$($Matches[1].ToLower())") } }
    }
    return @($ids)
}

# ------------------------------------------------ atualizar e desinstalar --

function Update-FriasApps {
    param([string[]]$Ids)
    $Ids = @($Ids | Where-Object { $_ }); if (-not $Ids) { return }
    $catalog = @{}; foreach ($a in Get-FriasAppCatalog) { $catalog[$a.Id] = $a }
    Write-FriasLog ((T 'Atualizando {0} app(s)') -f $Ids.Count) step
    $chocoInst = @(Get-FriasChocoInstalled); $chocoExe = Get-FriasChocoExe
    foreach ($id in $Ids) {
        if (Test-FriasCancel) { return }
        $a = $catalog[$id]; $name = if ($a) { $a.Name } else { $id }
        $viaChoco = $a -and $a.Choco -and $chocoExe -and ($chocoInst -contains $a.Choco.ToLower())
        if (Test-FriasDryRun) { Write-FriasLog $(if ($viaChoco) { "choco upgrade $($a.Choco) -y" } else { "winget upgrade --id $id -e" }) dry; continue }
        $r = if ($viaChoco) { Invoke-FriasExternal $chocoExe @('upgrade', $a.Choco, '-y', '--no-progress', '-r') }
        else { Invoke-FriasExternal 'winget.exe' @('upgrade', '--id', $id, '-e', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity') }
        # -1978335189: já está na última versão
        if ($r.ExitCode -in 0, 1641, 3010, -1978335189) { Write-FriasLog ((T 'atualizado: {0}') -f $name) ok }
        else { Write-FriasLog ((T 'não atualizou: {0} (código {1})') -f $name, $r.ExitCode) error }
    }
}

function Uninstall-FriasApps {
    param([string[]]$Ids)
    $Ids = @($Ids | Where-Object { $_ }); if (-not $Ids) { return }
    $catalog = @{}; foreach ($a in Get-FriasAppCatalog) { $catalog[$a.Id] = $a }
    Write-FriasLog ((T 'Desinstalando {0} app(s)') -f $Ids.Count) step
    $wingetInst = @(Get-FriasInstalledApps); $chocoInst = @(Get-FriasChocoInstalled); $chocoExe = Get-FriasChocoExe
    foreach ($id in $Ids) {
        if (Test-FriasCancel) { return }
        $a = $catalog[$id]; $name = if ($a) { $a.Name } else { $id }
        $viaChoco = $a -and $a.Choco -and $chocoExe -and ($chocoInst -contains $a.Choco.ToLower()) -and ($wingetInst -notcontains $id)
        if (-not $viaChoco -and $wingetInst -notcontains $id) { Write-FriasLog ((T 'não está instalado: {0}') -f $name) info; continue }
        if (Test-FriasDryRun) { Write-FriasLog $(if ($viaChoco) { "choco uninstall $($a.Choco) -y" } else { "winget uninstall --id $id -e" }) dry; continue }
        $r = if ($viaChoco) { Invoke-FriasExternal $chocoExe @('uninstall', $a.Choco, '-y', '--no-progress', '-r') }
        else { Invoke-FriasExternal 'winget.exe' @('uninstall', '--id', $id, '-e', '--silent', '--accept-source-agreements', '--disable-interactivity') }
        if ($r.ExitCode -in 0, 1605, 1614, 1641, 3010) { Write-FriasLog ((T 'desinstalado: {0}') -f $name) ok }
        else { Write-FriasLog ((T 'não desinstalou: {0} (código {1})') -f $name, $r.ExitCode) error }
    }
}
