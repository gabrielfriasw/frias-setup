# ---------------------------------------------------------------------------
# Diagnóstico (só leitura) e medição pós-reinício.
# Cada checagem devolve status ok / warn / bad / info, o valor encontrado,
# uma explicação e, quando dá, uma correção:
#   FixKind 'tweak' = marca o tweak (aplica pelo fluxo normal, com dry-run e desfazer)
#   FixKind 'nav'   = abre uma tela da ferramenta
#   FixKind 'open'  = abre um app/página do Windows
# ---------------------------------------------------------------------------

function New-FriasCheck {
    param([string]$Id, [string]$Area, [string]$Title, [string]$Status, [string]$Value, [string]$Detail,
        [string]$FixKind, [string]$FixArg, [string]$FixLabel)
    [pscustomobject]@{ Id = $Id; Area = (T $Area); Title = (Convert-FriasText $Title); Status = $Status; Value = (Convert-FriasText $Value); Detail = (Convert-FriasText $Detail)
        FixKind = $FixKind; FixArg = $FixArg; FixLabel = (T $FixLabel) }
}

function Get-FriasCpuLoad {
    # uso médio de CPU (%) em ~3 s, sem contador localizado
    $vals = for ($i = 0; $i -lt 3; $i++) {
        (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'").PercentProcessorTime
        if ($i -lt 2) { Start-Sleep -Milliseconds 1000 }
    }
    [math]::Round((($vals | Measure-Object -Average).Average), 1)
}

function Get-FriasBootInfo {
    # evento 100 do Diagnostics-Performance: tempo do último boot (precisa de admin)
    try {
        $e = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 1 -ErrorAction Stop
        $d = @{}; foreach ($n in ([xml]$e.ToXml()).Event.EventData.Data) { $d[$n.Name] = $n.'#text' }
        [pscustomobject]@{
            When        = $e.TimeCreated
            BootSec     = [math]::Round([double]$d['BootTime'] / 1000, 1)
            MainPathSec = [math]::Round([double]$d['MainPathBootTime'] / 1000, 1)
            PostBootSec = [math]::Round([double]$d['BootPostBootTime'] / 1000, 1)
        }
    } catch { $null }
}

function Get-FriasBackgroundCpu {
    # tempo de CPU / tempo de vida de cada app (por nome): quem gasta CPU direto, mesmo parado
    $skip = 'Idle', 'System', 'Registry', 'Memory Compression', 'Secure System', 'smss', 'csrss', 'wininit', 'services', 'lsass'
    $now = Get-Date
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID -and $skip -notcontains $_.Name } | Group-Object Name | ForEach-Object {
        $cpu = 0; $age = 0
        foreach ($p in $_.Group) {
            try { $cpu += [double]$p.CPU; $a = ($now - $p.StartTime).TotalSeconds; if ($a -gt $age) { $age = $a } } catch { }
        }
        if ($age -ge 600 -and $cpu -gt 0) {
            [pscustomobject]@{ Name = $_.Name; Pct = [math]::Round(100 * $cpu / $age, 1); CpuSec = [math]::Round($cpu); AgeMin = [math]::Round($age / 60) }
        }
    } | Sort-Object Pct -Descending
}

function Get-FriasDiagnostics {
    $checks = New-Object System.Collections.Generic.List[object]
    $add = { param($c) [void]$checks.Add($c) }
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem

    # ---- memória
    $mods = @(Get-CimInstance Win32_PhysicalMemory)
    if ($mods) {
        $rated = ($mods | Measure-Object Speed -Maximum).Maximum
        $cfg = ($mods | Measure-Object ConfiguredClockSpeed -Minimum).Minimum
        $type = switch ([int]$mods[0].SMBIOSMemoryType) { 26 { 'DDR4' } 34 { 'DDR5' } default { 'RAM' } }
        $val = (T $(if ($mods.Count -gt 1) { '{0} a {1} MT/s ({2} pentes)' } else { '{0} a {1} MT/s ({2} pente)' })) -f $type, $cfg, $mods.Count
        if (-not $cfg -or -not $rated) {
            & $add (New-FriasCheck 'ram.expo' 'Memória' 'Perfil EXPO/XMP da RAM' 'info' 'velocidade não informada' 'O Windows não informou a velocidade da RAM (comum em máquina virtual).')
        } elseif ($cfg -lt $rated) {
            & $add (New-FriasCheck 'ram.expo' 'Memória' 'Perfil EXPO/XMP da RAM' 'bad' $val "Os pentes aguentam $rated MT/s mas estão rodando a $cfg. Ligue o EXPO (AMD) ou XMP (Intel) na BIOS: é o maior ganho de desempenho grátis que existe, principalmente em Ryzen.")
        } elseif (($type -eq 'DDR4' -and $cfg -le 2666) -or ($type -eq 'DDR5' -and $cfg -le 4800)) {
            & $add (New-FriasCheck 'ram.expo' 'Memória' 'Perfil EXPO/XMP da RAM' 'warn' $val "Essa é a velocidade padrão (JEDEC). Se o pente for vendido como mais rápido (veja a etiqueta: $($mods[0].PartNumber.Trim())), ligue o EXPO/XMP na BIOS.")
        } else {
            & $add (New-FriasCheck 'ram.expo' 'Memória' 'Perfil EXPO/XMP da RAM' 'ok' $val 'A RAM está na velocidade nominal.')
        }
    }
    $totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB)
    $usedPct = [math]::Round(100 * (1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize))
    & $add (New-FriasCheck 'ram.use' 'Memória' 'RAM em uso agora' $(if ($usedPct -ge 85) { 'warn' } else { 'ok' }) "$usedPct% de $totalGB GB" $(if ($usedPct -ge 85) { 'Pouca RAM livre: o Windows começa a comprimir e paginar. Veja o que está aberto e o teto do WSL.' } else { 'Folga boa.' }))

    # ---- WSL
    $vm = (Get-Process vmmem* -ErrorAction SilentlyContinue | Measure-Object WorkingSet64 -Sum).Sum
    $wslcfg = Join-Path $env:USERPROFILE '.wslconfig'
    $hasCap = (Test-Path $wslcfg) -and ((Get-Content $wslcfg -Raw) -match '(?m)^\s*memory\s*=')
    if (Test-Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss') {
        $v = (T '{0:N1} GB agora') -f ($vm / 1GB)
        if ($hasCap) { & $add (New-FriasCheck 'wsl.cap' 'Memória' 'Teto de RAM do WSL/Docker' 'ok' $v 'O .wslconfig limita a VM.') }
        else { & $add (New-FriasCheck 'wsl.cap' 'Memória' 'Teto de RAM do WSL/Docker' 'warn' $v "Sem teto, a VM do WSL pode pegar até 50% da RAM ($([math]::Round($totalGB/2)) GB) e demora para devolver." 'nav' 'navDev' 'Configurar') }
    }

    # ---- pagefile
    $pf = @(Get-CimInstance Win32_PageFileUsage)
    $sysPf = $pf | Where-Object { $_.Name -like "$env:SystemDrive*" } | Select-Object -First 1
    if ($sysPf) {
        $v = (T "{0:N0} GB no {1} (pico de uso: {2:N1} GB)") -f ($sysPf.AllocatedBaseSize / 1024), $env:SystemDrive, ($sysPf.PeakUsage / 1024)
        $target = Get-FriasPagefileTarget
        if ($sysPf.AllocatedBaseSize -ge 16384 -and $target) {
            & $add (New-FriasCheck 'pagefile.size' 'Disco' 'Pagefile no disco do sistema' 'warn' $v "Dá para deixar só 4-8 GB no $env:SystemDrive e pôr o resto no $($target.Drive) ($($target.FreeGB) GB livres)." 'tweak' 'memory.pagefile-move' 'Marcar o ajuste')
        } else { & $add (New-FriasCheck 'pagefile.size' 'Disco' 'Pagefile' 'ok' $v 'Tamanho razoável para o disco do sistema.') }
    }

    # ---- discos
    foreach ($d in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3')) {
        if (-not $d.Size) { continue }
        $pct = [math]::Round(100 * $d.FreeSpace / $d.Size)
        $v = (T '{0:N0} GB livres de {1:N0} GB ({2}%)') -f ($d.FreeSpace / 1GB), ($d.Size / 1GB), $pct
        $st = if ($pct -lt 10) { 'bad' } elseif ($pct -lt 20) { 'warn' } else { 'ok' }
        $isSys = $d.DeviceID -eq $env:SystemDrive
        & $add (New-FriasCheck "disk.free.$($d.DeviceID)" 'Disco' "Espaço livre em $($d.DeviceID) $($d.VolumeName)" $st $v $(if ($st -ne 'ok') { 'SSD muito cheio fica mais lento para gravar e o Windows não consegue atualizar direito.' } else { 'Folga boa.' }) $(if ($st -ne 'ok' -and $isSys) { 'nav' }) $(if ($st -ne 'ok' -and $isSys) { 'navDev' }) $(if ($st -ne 'ok' -and $isSys) { 'Limpar' }))
    }
    foreach ($pd in @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { "$($_.BusType)" -ne 'USB' })) {
        $rc = $null; try { $rc = $pd | Get-StorageReliabilityCounter -ErrorAction Stop } catch { }
        $wear = if ($rc -and $null -ne $rc.Wear) { [int]$rc.Wear } else { $null }
        $v = "$($pd.MediaType) $($pd.BusType) · $($pd.HealthStatus)$(if ($null -ne $wear) { " · desgaste $wear%" })$(if ($rc -and $rc.Temperature) { " · $($rc.Temperature) °C" })"
        $st = if ("$($pd.HealthStatus)" -ne 'Healthy' -or ($null -ne $wear -and $wear -ge 90)) { 'bad' } elseif ($null -ne $wear -and $wear -ge 70) { 'warn' } else { 'ok' }
        & $add (New-FriasCheck "disk.health.$($pd.DeviceId)" 'Disco' "Saúde: $($pd.FriendlyName)" $st $v $(if ($st -eq 'ok') { 'Sem sinal de problema.' } else { 'Faça backup e planeje trocar este disco.' }))
    }
    $trim = "$(fsutil behavior query DisableDeleteNotify 2>$null | Select-Object -First 1)"
    if ($trim -match '=\s*0') { & $add (New-FriasCheck 'disk.trim' 'Disco' 'TRIM dos SSDs' 'ok' 'ligado' 'O SSD é avisado do que foi apagado e mantém a velocidade.') }
    elseif ($trim -match '=\s*1') { & $add (New-FriasCheck 'disk.trim' 'Disco' 'TRIM dos SSDs' 'bad' 'desligado' 'Sem TRIM o SSD fica mais lento com o tempo. Rode como admin: fsutil behavior set DisableDeleteNotify 0') }
    $tmp = Get-FriasFolderSize $env:TEMP
    if ($tmp -gt 2GB) { & $add (New-FriasCheck 'disk.temp' 'Disco' 'Pasta de temporários' 'warn' ('{0:N1} GB' -f ($tmp / 1GB)) 'Arquivos temporários acumulados. A Limpeza, em Pra dev, resolve.' 'nav' 'navDev' 'Limpar') }

    # ---- CPU / energia / GPU
    $scheme = "$(powercfg /getactivescheme 2>$null)"
    $schemeName = if ($scheme -match '\((.+)\)') { $Matches[1] } else { $scheme }
    if ($scheme -match 'Economia|Power saver') { & $add (New-FriasCheck 'power.plan' 'CPU' 'Plano de energia' 'bad' $schemeName 'Economia de energia segura o clock da CPU.' 'tweak' 'power.high-performance' 'Marcar o ajuste') }
    else { & $add (New-FriasCheck 'power.plan' 'CPU' 'Plano de energia' 'ok' $schemeName 'Em desktop, Equilibrado ou Alto desempenho já sobem o clock na hora.') }

    $bg = @(Get-FriasBackgroundCpu | Where-Object { $_.Pct -ge 3 } | Select-Object -First 5)
    if ($bg) {
        $txt = ($bg | ForEach-Object { (T '{0} ~{1}% de um núcleo') -f $_.Name, $_.Pct }) -join ' · '
        & $add (New-FriasCheck 'cpu.background' 'CPU' 'Apps gastando CPU direto' 'warn' "$($bg.Count) app(s)" "Média desde que abriram: $txt. Se você não estava usando esses apps, eles estão rodando à toa em segundo plano." 'open' 'taskmgr.exe' 'Gerenciador de Tarefas')
    } else { & $add (New-FriasCheck 'cpu.background' 'CPU' 'Apps gastando CPU direto' 'ok' 'nenhum acima de 3%' 'Nada rodando pesado em segundo plano.') }

    $adobeSvc = Get-CimInstance Win32_Service -Filter "Name='AdobeUpdateService'" -ErrorAction SilentlyContinue
    $adobeSt = @(Get-FriasStartupItems | Where-Object { $_.Enabled -and $_.Name -match 'Adobe|CCXProcess|Creative Cloud' })
    if (($adobeSvc -and $adobeSvc.StartMode -eq 'Auto') -or $adobeSt.Count) {
        & $add (New-FriasCheck 'apps.adobe' 'CPU' 'Adobe Creative Cloud em segundo plano' 'warn' (((T '{0} item(ns) na inicialização') -f $adobeSt.Count) + $(if ($adobeSvc -and $adobeSvc.StartMode -eq 'Auto') { T ' + serviço automático' })) 'O Creative Cloud e seus ajudantes costumam gastar CPU e RAM o tempo todo, mesmo sem nenhum app da Adobe aberto.' 'tweak' 'apps.adobe-manual' 'Marcar o ajuste')
    }

    $hags = Get-FriasReg 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode'
    $gpus = @(Get-FriasGpuInfo | Where-Object Vendor -ne 'none')
    if (-not $gpus -and @(Get-FriasGpuInfo | Where-Object Vendor -eq 'none').Count) {
        & $add (New-FriasCheck 'gpu.nodriver' 'GPU' 'Placa de vídeo sem driver' 'bad' 'Adaptador Básico da Microsoft' 'O Windows está usando o driver genérico: sem aceleração, jogo nenhum roda direito. Instale o driver do fabricante.' 'nav' 'navApps' 'Ver o driver certo')
    }
    foreach ($g in ($gpus | Where-Object { $_.Vendor -in 'nvidia', 'amd', 'intel' })) {   # driver da caixa do Windows não conta
        $age = if ($g.DriverDate) { [int]((Get-Date) - $g.DriverDate).TotalDays } else { $null }
        $tgt = Get-FriasGpuDriverTarget $g
        $v = $(if ($null -ne $age) { (T 'driver {0}, de {1} dias atrás') -f $g.DriverVersion, $age } else { "driver $($g.DriverVersion)" })
        if ($null -ne $age -and $age -gt 180) {
            if ($tgt -and $tgt.AppId) { & $add (New-FriasCheck "gpu.driver" 'GPU' "Driver: $($g.Name)" 'warn' $v ((T 'Driver com mais de 6 meses: versões novas costumam corrigir desempenho em jogos recentes. O {0} mantém atualizado sozinho.') -f $tgt.AppName) 'app' $tgt.AppId ((T 'Marcar o {0}') -f $tgt.AppName)) }
            else { & $add (New-FriasCheck "gpu.driver" 'GPU' "Driver: $($g.Name)" 'warn' $v 'Driver com mais de 6 meses: versões novas costumam corrigir desempenho em jogos recentes.' $(if ($tgt) { 'open' }) $(if ($tgt) { $tgt.Url }) $(if ($tgt) { 'Baixar driver' })) }
        }
        else { & $add (New-FriasCheck "gpu.driver" 'GPU' "Driver: $($g.Name)" 'ok' $v 'Driver recente.') }
    }

    # ---- monitores: Hz e em qual saída estão ligados
    $disp = @(); try { $disp = @(Get-FriasDisplays) } catch { }
    $slow = @($disp | Where-Object { $_.MaxHz -ge ($_.Hz + 10) })
    foreach ($d in $slow) {
        $mon = if ($d.Monitor -and $d.Monitor -notmatch 'Generic|Genérico') { $d.Monitor } else { T 'O monitor' }
        & $add (New-FriasCheck "display.hz.$($d.Device)" 'Tela' 'Monitor abaixo da taxa máxima' 'bad' ((T '{0} Hz (aguenta {1} Hz)') -f $d.Hz, $d.MaxHz) ((T '{0} aguenta {1} Hz em {2}x{3}, mas está em {4}. É só trocar em Configurações › Tela › Tela avançada; o jogo fica bem mais fluido.') -f $mon, $d.MaxHz, $d.Width, $d.Height, $d.Hz) 'open' 'ms-settings:display-advanced' 'Abrir configuração')
    }
    if ($disp -and -not $slow) {
        & $add (New-FriasCheck 'display.hz' 'Tela' 'Taxa de atualização do monitor' 'ok' (($disp | ForEach-Object { "$($_.Hz) Hz" }) -join ' · ') 'No máximo que o monitor aguenta.')
    }
    $dedicated = $gpus | Where-Object { -not $_.Integrated -and $_.Vendor -in 'nvidia', 'amd' } | Select-Object -First 1
    if ($dedicated -and $disp -and -not (Test-FriasLaptop)) {
        $onBoard = @($disp | Where-Object { $a = $_.Adapter; @($gpus | Where-Object { $_.Integrated -and $_.Name -eq $a }).Count })
        if ($onBoard) {
            & $add (New-FriasCheck 'display.igpu' 'Tela' 'Monitor ligado na placa-mãe' 'bad' $onBoard[0].Adapter ((T 'Tem monitor ligado na saída de vídeo da placa-mãe ({0}) em vez da {1}. Assim o jogo roda no vídeo integrado, bem mais fraco. Passe o cabo para as saídas da placa de vídeo, mais embaixo na traseira do gabinete.') -f $onBoard[0].Adapter, $dedicated.Name))
        } else {
            & $add (New-FriasCheck 'display.igpu' 'Tela' 'Monitor na placa de vídeo' 'ok' $dedicated.Name 'O monitor está ligado na placa de vídeo, como deve ser.')
        }
    }

    # ---- pacote de runtimes
    $miss = @(Get-FriasRuntimesMissing)
    if ($miss) { & $add (New-FriasCheck 'runtimes' 'Sistema' 'Bibliotecas que jogos pedem' 'warn' ((T 'faltam {0}') -f $miss.Count) ((T 'Faltando: {0}. Sem elas, alguns jogos não abrem e reclamam de DLL (MSVCP140.dll, d3dx9_43.dll...).') -f ($miss -join ', ')) 'kit' 'runtimes' 'Marcar o pacote') }
    else { & $add (New-FriasCheck 'runtimes' 'Sistema' 'Bibliotecas que jogos pedem' 'ok' 'instaladas' 'Visual C++, DirectX 9, XNA e OpenAL estão aí.') }

    # ---- ativação
    $act = Get-FriasWindowsActivated
    if ($act -eq $false) { & $add (New-FriasCheck 'sys.activation' 'Sistema' 'Windows não ativado' 'warn' 'sem ativação' 'Sem ativação aparece a marca d''água e não dá para personalizar o Windows.' 'open' 'ms-settings:activation' 'Abrir ativação') }
    elseif ($act) { & $add (New-FriasCheck 'sys.activation' 'Sistema' 'Ativação do Windows' 'ok' 'ativado' 'Tudo certo.') }
    if ($gpus | Where-Object { $_.Vendor -in 'nvidia', 'amd' }) {
        if ([int]$hags -eq 2) { & $add (New-FriasCheck 'gpu.hags' 'GPU' 'Agendamento de GPU por hardware (HAGS)' 'ok' 'ligado' 'Menos latência em GPUs recentes.') }
        else { & $add (New-FriasCheck 'gpu.hags' 'GPU' 'Agendamento de GPU por hardware (HAGS)' 'warn' 'desligado' 'Em GPUs NVIDIA 10+ e AMD RX 5000+ costuma reduzir a latência.' 'tweak' 'gpu.hags-on' 'Marcar o ajuste') }
    }
    $gm = Get-FriasReg 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled'
    if ($null -ne $gm -and [int]$gm -eq 0) { & $add (New-FriasCheck 'gpu.gamemode' 'GPU' 'Modo de Jogo' 'warn' 'desligado' 'Com ele, o Windows segura atualizações e prioriza o jogo aberto.' 'tweak' 'gaming.gamemode-on' 'Marcar o ajuste') }
    else { & $add (New-FriasCheck 'gpu.gamemode' 'GPU' 'Modo de Jogo' 'ok' 'ligado' 'O Windows prioriza o jogo aberto.') }

    # ---- segurança x desempenho
    try {
        $dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop
        if (@($dg.SecurityServicesRunning) -contains 2) {
            & $add (New-FriasCheck 'sec.hvci' 'Segurança' 'Integridade de Memória (HVCI)' 'info' 'ligada' 'Protege contra drivers maliciosos e custa de 5 a 10% em alguns jogos. A ferramenta não desliga isso sozinha: se quiser, a decisão é sua, em Segurança do Windows.' 'open' 'windowsdefender://coreisolation' 'Abrir configuração')
        } else { & $add (New-FriasCheck 'sec.hvci' 'Segurança' 'Integridade de Memória (HVCI)' 'ok' 'desligada' 'Sem custo de desempenho em jogos.') }
    } catch { }
    try {
        $mp = Get-MpPreference -ErrorAction Stop
        if ($mp.ScanAvgCPULoadFactor -gt 25) { & $add (New-FriasCheck 'sec.defender-cpu' 'Segurança' 'CPU da varredura do Defender' 'info' "até $($mp.ScanAvgCPULoadFactor)%" "A varredura agendada pode usar até $($mp.ScanAvgCPULoadFactor)% da CPU (o padrão é 50%). Dá para limitar a 25% sem perder proteção." 'tweak' 'defender.scan-cpu' 'Marcar o ajuste') }
        else { & $add (New-FriasCheck 'sec.defender-cpu' 'Segurança' 'CPU da varredura do Defender' 'ok' "até $($mp.ScanAvgCPULoadFactor)%" 'Varredura limitada.') }
    } catch { }

    # ---- navegador
    $chrome = (Test-Path "$env:ProgramFiles\Google\Chrome\Application\chrome.exe") -or (Test-Path "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe") -or (Test-Path "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe")
    if ($chrome) {
        $mem = (Get-Process chrome -ErrorAction SilentlyContinue | Measure-Object WorkingSet64 -Sum).Sum
        $pol = Get-FriasReg 'HKLM:\SOFTWARE\Policies\Google\Chrome' 'HighEfficiencyModeEnabled'
        $v = (T '{0:N1} GB agora') -f ($mem / 1GB)
        if ([int]$pol -eq 1) { & $add (New-FriasCheck 'browser.chrome' 'Navegador' 'Economia de memória do Chrome' 'ok' $v 'Ligada por política.') }
        else { & $add (New-FriasCheck 'browser.chrome' 'Navegador' 'Economia de memória do Chrome' $(if ($mem -gt 3GB) { 'warn' } else { 'info' }) $v 'Abas paradas podem devolver RAM. Você também pode ligar em chrome://settings/performance sem usar política.' 'tweak' 'browser.memory-saver' 'Marcar o ajuste') }
    }

    # ---- inicialização / sistema
    $st = @(Get-FriasStartupItems | Where-Object Enabled)
    & $add (New-FriasCheck 'startup.count' 'Sistema' 'Apps na inicialização' $(if ($st.Count -gt 8) { 'warn' } else { 'ok' }) "$($st.Count) ligados" $(if ($st.Count -gt 8) { 'Cada app na inicialização atrasa o boot e fica ocupando RAM.' } else { 'Quantidade razoável.' }) 'nav' 'navStartup' 'Revisar')
    $up = (Get-Date) - $os.LastBootUpTime
    if ($up.TotalDays -ge 7) { & $add (New-FriasCheck 'sys.uptime' 'Sistema' 'Tempo ligado sem reiniciar' 'info' ((T '{0:N0} dias') -f $up.TotalDays) 'Com a Inicialização Rápida, "desligar" não reinicia o kernel. Reiniciar de vez em quando libera memória presa.') }
    $pending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
    if ($pending) { & $add (New-FriasCheck 'sys.reboot' 'Sistema' 'Atualização esperando reinício' 'warn' 'pendente' 'Enquanto não reinicia, o Windows Update fica trabalhando em segundo plano.') }
    $boot = Get-FriasBootInfo
    if ($boot) {
        & $add (New-FriasCheck 'sys.boot' 'Sistema' 'Tempo do último boot' $(if ($boot.BootSec -gt 60) { 'warn' } else { 'ok' }) ((T "{0:N0} s até a área de trabalho + {1:N0} s até assentar") -f $boot.MainPathSec, $boot.PostBootSec) "Medido pelo Windows em $($boot.When.ToString('dd/MM HH:mm')). O segundo número cresce com cada app na inicialização.")
    }
    return $checks
}

# ------------------------------------------------------ medição pós-reinício --

function Get-FriasPostTaskName { 'FriasSetup-MedicaoPosReinicio' }

function Register-FriasPostRebootMeasure {
    param($Before)
    $script = $global:FriasCtx.ScriptPath
    if (Test-FriasDryRun) { Write-FriasLog 'agendaria a medição 3 min depois do próximo login' dry; return }
    if (-not $script -or -not (Test-Path $script)) { Write-FriasLog 'Sem o arquivo do script (veio por irm | iex?): não dá para agendar a medição.' warn; return }
    if (-not $global:FriasCtx.IsAdmin) { Write-FriasLog 'Agendar a medição precisa de admin.' warn; return }
    Initialize-FriasState
    $bin = Join-Path $global:FriasCtx.StateDir 'bin'
    New-Item -ItemType Directory -Path $bin -Force | Out-Null
    $copy = Join-Path $bin 'frias-setup.ps1'
    if ($script -ne $copy) { Copy-Item -LiteralPath $script $copy -Force }
    if (-not $Before) { $Before = Get-FriasSnapshot }
    $Before | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $global:FriasCtx.StateDir 'reports\pre-reinicio.json') -Encoding UTF8

    $user = "$env:USERDOMAIN\$env:USERNAME"
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$copy`" -PostReboot"
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $trigger.Delay = 'PT3M'
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    Register-ScheduledTask -TaskName (Get-FriasPostTaskName) -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'Frias.dev PC Setup: mede o PC 3 min depois do login e compara com antes. Roda uma vez e se apaga.' -Force | Out-Null
    Write-FriasLog 'Medição agendada: 3 minutos depois do próximo login (roda uma vez e se apaga).' ok
}

function Get-FriasPostRebootPending { [bool](Get-ScheduledTask -TaskName (Get-FriasPostTaskName) -ErrorAction SilentlyContinue) }

function Invoke-FriasPostReboot {
    Initialize-FriasState
    $dir = Join-Path $global:FriasCtx.StateDir 'reports'
    $preFile = Join-Path $dir 'pre-reinicio.json'
    try {
        $after = Get-FriasSnapshot
        $before = if (Test-Path $preFile) { Get-Content $preFile -Raw -Encoding UTF8 | ConvertFrom-Json } else { Get-FriasBaseline }
        if ($before) {
            $text = Format-FriasCompare $before $after 'Antes x depois do reinício'
            Set-Content (Join-Path $dir 'pos-reinicio.md') $text -Encoding UTF8
            [ordered]@{ Before = $before; After = $after } | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $dir 'pos-reinicio.json') -Encoding UTF8
            Set-Content (Join-Path $dir ("pos-reinicio-{0:yyyyMMdd-HHmm}.md" -f (Get-Date))) $text -Encoding UTF8
            Write-FriasLog 'Medição pós-reinício salva.' ok
        }
    } finally {
        Unregister-ScheduledTask -TaskName (Get-FriasPostTaskName) -Confirm:$false -ErrorAction SilentlyContinue
    }
}

function Get-FriasPostRebootReport {
    $f = Join-Path $global:FriasCtx.StateDir 'reports\pos-reinicio.md'
    if (Test-Path $f) { Get-Content $f -Raw -Encoding UTF8 } else { $null }
}
