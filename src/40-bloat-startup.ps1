# ---------------------------------------------------------------------------
# Bloatware (Appx) com lista "nunca remover", e apps de inicialização
# (desligados pela chave StartupApproved, do mesmo jeito que o Gerenciador de
# Tarefas faz, então dá para religar).
# ---------------------------------------------------------------------------

function Get-FriasBloatCatalog {
    # Recommended = marcado por padrão nos perfis
    $b = { param($Pattern, $Name, $Recommended = $true) [pscustomobject]@{ Pattern = $Pattern; Name = $Name; Recommended = $Recommended } }
    @(
        & $b 'Microsoft.BingNews'                    'Notícias (Bing News)'
        & $b 'Microsoft.BingWeather'                 'Clima (Bing Weather)'
        & $b 'Microsoft.BingSearch'                  'Bing Search'
        & $b 'Microsoft.GetHelp'                     'Obter Ajuda'
        & $b 'Microsoft.Getstarted'                  'Dicas'
        & $b 'Microsoft.MicrosoftSolitaireCollection' 'Solitaire Collection'
        & $b 'Microsoft.MicrosoftOfficeHub'          'Microsoft 365 (Office Hub)'
        & $b 'Microsoft.People'                      'Pessoas'
        & $b 'Microsoft.PowerAutomateDesktop'        'Power Automate'
        & $b 'Microsoft.Todos'                       'Microsoft To Do'
        & $b 'Microsoft.WindowsFeedbackHub'          'Hub de Feedback'
        & $b 'Microsoft.WindowsMaps'                 'Mapas'
        & $b 'Microsoft.ZuneVideo'                   'Filmes e TV'
        & $b 'Clipchamp.Clipchamp'                   'Clipchamp'
        & $b 'Microsoft.549981C3F5F10'               'Cortana'
        & $b 'Microsoft.MixedReality.Portal'         'Portal de Realidade Misturada'
        & $b 'Microsoft.SkypeApp'                    'Skype'
        & $b 'Microsoft.OutlookForWindows'           'Outlook (novo)' $false
        & $b 'Microsoft.Windows.DevHome'             'Dev Home'
        & $b 'MicrosoftCorporationII.QuickAssist'    'Assistência Rápida' $false
        & $b 'Microsoft.WindowsSoundRecorder'        'Gravador de Som' $false
        & $b 'Microsoft.WindowsAlarms'               'Relógio/Alarmes' $false
        & $b 'Microsoft.ZuneMusic'                   'Media Player' $false
        & $b 'Microsoft.YourPhone'                   'Link to Phone' $false
        & $b 'Microsoft.MicrosoftStickyNotes'        'Sticky Notes' $false
        & $b 'Microsoft.GamingApp'                   'App Xbox' $false
        & $b 'Microsoft.XboxGamingOverlay'           'Xbox Game Bar' $false
        & $b 'Microsoft.Copilot'                     'Copilot (app)' $false
        & $b 'king.com.*'                            'Jogos King (Candy Crush...)'
        & $b '*Disney*'                              'Disney+'
        & $b 'SpotifyAB.SpotifyMusic'                'Spotify (Store)' $false
        & $b '*TikTok*'                              'TikTok'
        & $b 'Facebook.*'                            'Facebook/Instagram'
        & $b 'AmazonVideo.PrimeVideo'                'Prime Video'
    )
}

# Nunca remover: coisas que quebram o Windows, a Store, o winget ou jogos,
# e o que o usuário pediu para manter (Teams).
function Get-FriasNeverRemoveDefault {
    @(
        'MSTeams', 'MicrosoftTeams', 'Microsoft.Teams*',
        'Microsoft.WindowsStore', 'Microsoft.StorePurchaseApp', 'Microsoft.DesktopAppInstaller',
        'Microsoft.WindowsTerminal', 'Microsoft.WindowsCalculator', 'Microsoft.WindowsNotepad',
        'Microsoft.Windows.Photos', 'Microsoft.ScreenSketch', 'Microsoft.Paint', 'Microsoft.SecHealthUI',
        'Microsoft.VCLibs*', 'Microsoft.UI.Xaml*', 'Microsoft.NET.Native*', 'Microsoft.WindowsAppRuntime*',
        'Microsoft.Xbox.TCUI', 'Microsoft.XboxIdentityProvider', 'Microsoft.XboxSpeechToTextOverlay',
        'Microsoft.HEIFImageExtension', 'Microsoft.HEVCVideoExtension', 'Microsoft.VP9VideoExtensions',
        'Microsoft.WebMediaExtensions', 'Microsoft.WebpImageExtension', 'Microsoft.RawImageExtension', 'Microsoft.AV1VideoExtension',
        'Microsoft.AAD.BrokerPlugin', 'Microsoft.AccountsControl', 'Microsoft.Windows.ShellExperienceHost',
        'Microsoft.Windows.StartMenuExperienceHost', 'MicrosoftWindows.Client.*', 'Microsoft.WindowsCamera',
        'NVIDIACorp.NVIDIAControlPanel', 'RealtekSemiconductorCorp.*', 'AdvancedMicroDevicesInc*',
        # infraestrutura que aparece como "app" mas não é bloat
        'Microsoft.Winget.Source', 'MicrosoftCorporationII.WindowsSubsystemForLinux', 'MicrosoftCorporationII.WinAppRuntime*',
        'Microsoft.LanguageExperiencePack*', 'Microsoft.*VideoExtension*', 'Microsoft.*ImageExtension*', 'Microsoft.*AudioExtension*',
        'Microsoft.ApplicationCompatibilityEnhancements', 'Microsoft.WidgetsPlatformRuntime', 'Microsoft.StartExperiencesApp',
        'MicrosoftWindows.CrossDevice', 'Microsoft.Windows.DevHomeAzureExtension', 'Microsoft.OneDriveSync', 'Microsoft.MicrosoftEdge*',
        'Microsoft.GamingServices', 'Microsoft.Services.Store.Engagement', 'Microsoft.DirectXRuntime', 'Microsoft.Office.ActionsServer'
    )
}

function Test-FriasNeverRemove([string]$PackageName, [string[]]$NeverRemove) {
    foreach ($p in $NeverRemove) { if ($PackageName -like $p) { return $true } }
    return $false
}

function Get-FriasInstalledAppx {
    try {
        Get-AppxPackage -ErrorAction Stop |
            Where-Object { -not $_.IsFramework -and $_.SignatureKind -ne 'System' } |
            Select-Object Name, PackageFullName, Version, SignatureKind
    } catch { @() }
}

function Remove-FriasBloat {
    param([string[]]$Patterns, [string[]]$NeverRemove, [switch]$Deprovision)
    $Patterns = @($Patterns | Where-Object { $_ })
    if ($Patterns.Count -eq 0) { return }
    if (-not $NeverRemove) { $NeverRemove = Get-FriasNeverRemoveDefault }
    Write-FriasLog "Removendo bloatware ($($Patterns.Count) item(s))" step
    $installed = @(Get-FriasInstalledAppx)
    $removedLog = Join-Path $global:FriasCtx.StateDir 'undo\_appx-removidos.txt'
    foreach ($pat in $Patterns) {
        if (Test-FriasCancel) { return }
        $hits = @($installed | Where-Object { $_.Name -like $pat })
        if ($hits.Count -eq 0) { Write-FriasLog "não instalado: $pat" info; continue }
        foreach ($pkg in $hits) {
            if (Test-FriasNeverRemove $pkg.Name $NeverRemove) { Write-FriasLog "protegido (nunca remover): $($pkg.Name)" warn; continue }
            if (Test-FriasDryRun) { Write-FriasLog "removeria $($pkg.Name) $($pkg.Version)$(if ($Deprovision) { ' + provisionamento' })" dry; continue }
            try {
                Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
                Add-Content -LiteralPath $removedLog -Value ("{0:s}`t{1}`t{2}" -f (Get-Date), $pkg.Name, $pkg.PackageFullName) -Encoding UTF8
                Write-FriasLog "removido $($pkg.Name)" ok
            } catch { Write-FriasLog "falha ao remover $($pkg.Name): $($_.Exception.Message)" error }
        }
        if ($Deprovision -and $global:FriasCtx.IsAdmin -and -not (Test-FriasDryRun)) {
            Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -like $pat -and -not (Test-FriasNeverRemove $_.DisplayName $NeverRemove) } | ForEach-Object {
                try { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction Stop | Out-Null; Write-FriasLog "desprovisionado $($_.DisplayName)" ok }
                catch { Write-FriasLog "falha ao desprovisionar $($_.DisplayName): $($_.Exception.Message)" warn }
            }
        }
    }
    if (-not (Test-FriasDryRun)) { Write-FriasLog 'Apps removidos não têm "desfazer" automático: reinstale pela Microsoft Store se precisar (lista em undo\_appx-removidos.txt).' info }
}

# ------------------------------------------------------------ inicialização --

function Get-FriasStartupItems {
    $sources = @(
        @{ Run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Scope = 'Usuário' }
        @{ Run = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Scope = 'Máquina' }
        @{ Run = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32'; Scope = 'Máquina (32 bits)' }
    )
    foreach ($s in $sources) {
        if (-not (Test-Path $s.Run)) { continue }
        $props = (Get-Item $s.Run).Property
        foreach ($name in $props) {
            $cmd = Get-FriasReg $s.Run $name
            $state = Get-FriasReg $s.Approved $name
            $enabled = ($null -eq $state) -or (([byte[]]$state)[0] % 2 -eq 0)
            [pscustomobject]@{ Name = $name; Command = "$cmd"; Scope = $s.Scope; Enabled = $enabled; ApprovedKey = $s.Approved }
        }
    }
    $folders = @(
        @{ Path = [Environment]::GetFolderPath('Startup'); Approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; Scope = 'Pasta Inicializar (usuário)' }
        @{ Path = [Environment]::GetFolderPath('CommonStartup'); Approved = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; Scope = 'Pasta Inicializar (todos)' }
    )
    foreach ($f in $folders) {
        if (-not $f.Path -or -not (Test-Path $f.Path)) { continue }
        Get-ChildItem $f.Path -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object {
            $state = Get-FriasReg $f.Approved $_.Name
            $enabled = ($null -eq $state) -or (([byte[]]$state)[0] % 2 -eq 0)
            [pscustomobject]@{ Name = $_.Name; Command = $_.FullName; Scope = $f.Scope; Enabled = $enabled; ApprovedKey = $f.Approved }
        }
    }
}

# RAM que cada app de inicialização está usando agora (pelo .exe do comando).
# Chave "Escopo|Nome", valor em MB. Atalhos da pasta Inicializar ficam de fora.
function Get-FriasStartupRam($Items) {
    $out = @{}
    $procs = @{}
    foreach ($g in (Get-Process -ErrorAction SilentlyContinue | Group-Object Name)) { $procs[$g.Name.ToLower()] = ($g.Group | Measure-Object WorkingSet64 -Sum).Sum }
    foreach ($it in @($Items)) {
        $cmd = "$($it.Command)"
        $exe = if ($cmd -match '"([^"]+?\.exe)"') { $matches[1] } elseif ($cmd -match '([^\s"]+?\.exe)') { $matches[1] } else { $null }
        if (-not $exe) { continue }
        $n = [IO.Path]::GetFileNameWithoutExtension($exe).ToLower()
        if ($procs.ContainsKey($n)) { $out["$($it.Scope)|$($it.Name)"] = [math]::Round($procs[$n] / 1MB) }
    }
    return $out
}

function Get-FriasStartupBytes([bool]$Enable) {
    # Formato StartupApproved: 12 bytes; byte 0 = 02 (ligado) / 03 (desligado), bytes 4-11 = FILETIME
    $bytes = New-Object byte[] 12
    $bytes[0] = $(if ($Enable) { 2 } else { 3 })
    if (-not $Enable) { [BitConverter]::GetBytes((Get-Date).ToFileTime()).CopyTo($bytes, 4) }
    return , $bytes
}

function Set-FriasStartupItem {
    param($Item, [bool]$Enable)
    $bytes = Get-FriasStartupBytes $Enable
    Start-FriasJournal -Id ("startup.{0}" -f $Item.Name) -Title "Inicialização: $($Item.Name)"
    try { Set-FriasReg -Path $Item.ApprovedKey -Name $Item.Name -Value $bytes -Type Binary }
    catch { Write-FriasLog "falha em $($Item.Name): $($_.Exception.Message)" error }
    finally { Stop-FriasJournal }
}

function Disable-FriasStartupApps {
    param([string[]]$Names)
    $Names = @($Names | Where-Object { $_ })
    if ($Names.Count -eq 0) { return }
    Write-FriasLog "Apps de inicialização: desligando $($Names.Count)" step
    $items = @(Get-FriasStartupItems)
    foreach ($n in $Names) {
        if (Test-FriasStartupProtected $n) { Write-FriasLog "protegido, não desligo: $n" warn; continue }
        # o mesmo app pode estar no Run do usuário e no da máquina
        $hits = @($items | Where-Object { $_.Name -eq $n })
        if ($hits.Count -eq 0) { Write-FriasLog "não encontrado na inicialização: $n" info; continue }
        foreach ($it in $hits) {
            if (-not $it.Enabled) { Write-FriasLog "já está desligado: $n ($($it.Scope))" info; continue }
            if ($it.ApprovedKey -like 'HKLM:*' -and -not $global:FriasCtx.IsAdmin -and -not (Test-FriasDryRun)) { Write-FriasLog "precisa de admin: $n ($($it.Scope))" warn; continue }
            Set-FriasStartupItem $it $false
        }
    }
}

function Test-FriasStartupProtected([string]$Name) {
    # bandeja do Defender e afins: nunca desligar
    foreach ($p in 'SecurityHealth', 'Windows Defender*', 'WindowsDefender*') { if ($Name -like $p) { return $true } }
    return $false
}
