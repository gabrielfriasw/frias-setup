# ---------------------------------------------------------------------------
# GUI: gráficos simples desenhados direto no WPF (sem biblioteca).
# Barras horizontais, barra empilhada e o antes/depois. Cinza para "antes",
# azul para "depois" e para o que dá para liberar; número sempre escrito ao lado.
# ---------------------------------------------------------------------------

$global:FriasChartColors = @{ Ink = '#4A73C9'; Accent = '#2FA52B'; Before = '#B5B5AA'; Track = '#E3EAF9'; Good = '#21A121'; Bad = '#D22F1E' }

function New-FriasBar([double]$Frac, [string]$Color, [double]$Height = 8, [string]$Track = '#E3EAF9') {
    $Frac = [math]::Max([double]0, [math]::Min([double]1, [double]$Frac))
    $g = New-Object System.Windows.Controls.Grid
    $g.Height = $Height; $g.VerticalAlignment = 'Center'
    foreach ($w in @([math]::Max($Frac, [double]0.0001), [math]::Max([double]1 - $Frac, [double]0.0001))) {
        $cd = New-Object System.Windows.Controls.ColumnDefinition
        $cd.Width = New-Object System.Windows.GridLength($w, [System.Windows.GridUnitType]::Star)
        $g.ColumnDefinitions.Add($cd)
    }
    $t = New-Object System.Windows.Controls.Border
    $t.Background = ConvertTo-FriasBrush $Track; $t.CornerRadius = [math]::Floor($Height / 2)
    [System.Windows.Controls.Grid]::SetColumnSpan($t, 2)
    [void]$g.Children.Add($t)
    if ($Frac -gt 0) {
        $f = New-Object System.Windows.Controls.Border
        $f.Background = ConvertTo-FriasBrush $Color; $f.CornerRadius = [math]::Floor($Height / 2)
        [void]$g.Children.Add($f)
    }
    return $g
}

# Segmentos: @{ Value = 10; Color = '#...' }. O resto do espaço fica como trilho.
function New-FriasStackBar($Segments, [double]$Total, [double]$Height = 12) {
    $g = New-Object System.Windows.Controls.Grid
    $g.Height = $Height
    $bg = New-Object System.Windows.Controls.Border
    $bg.Background = ConvertTo-FriasBrush $global:FriasChartColors.Track; $bg.CornerRadius = 3
    [void]$g.Children.Add($bg)
    $inner = New-Object System.Windows.Controls.Grid
    $used = 0; $i = 0
    foreach ($s in $Segments) {
        $v = [math]::Max([double]0, [double]$s.Value); $used += $v
        $cd = New-Object System.Windows.Controls.ColumnDefinition
        $cd.Width = New-Object System.Windows.GridLength([math]::Max($v, [double]0.0001), [System.Windows.GridUnitType]::Star)
        $inner.ColumnDefinitions.Add($cd)
        $b = New-Object System.Windows.Controls.Border
        $b.Background = ConvertTo-FriasBrush $s.Color
        $b.Margin = $(if ($i -gt 0) { '1,0,0,0' } else { '0' })
        [System.Windows.Controls.Grid]::SetColumn($b, $i); [void]$inner.Children.Add($b)
        $i++
    }
    $rest = New-Object System.Windows.Controls.ColumnDefinition
    $rest.Width = New-Object System.Windows.GridLength([math]::Max([double]$Total - $used, [double]0.0001), [System.Windows.GridUnitType]::Star)
    $inner.ColumnDefinitions.Add($rest)
    # cantos arredondados só por fora
    $clip = New-Object System.Windows.Controls.Border
    $clip.CornerRadius = 3; $clip.Child = $inner; $clip.ClipToBounds = $true
    [void]$g.Children.Add($clip)
    return $g
}

function New-FriasLegend($Items) {
    $wp = New-Object System.Windows.Controls.WrapPanel
    $wp.Margin = '0,8,0,0'
    foreach ($it in $Items) {
        $sp = New-Object System.Windows.Controls.StackPanel
        $sp.Orientation = 'Horizontal'; $sp.Margin = '0,0,18,2'
        if ($it.Color) {
            $sq = New-Object System.Windows.Controls.Border
            $sq.Width = 8; $sq.Height = 8; $sq.CornerRadius = 2; $sq.Margin = '0,0,6,0'; $sq.VerticalAlignment = 'Center'
            $sq.Background = ConvertTo-FriasBrush $it.Color
            [void]$sp.Children.Add($sq)
        }
        $t = New-FriasText $it.Text '#52525B' 12; $t.TextWrapping = 'NoWrap'
        [void]$sp.Children.Add($t)
        [void]$wp.Children.Add($sp)
    }
    return $wp
}

function New-FriasChartTitle([string]$Title, [string]$Note) {
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '0,0,0,12'
    $h = New-FriasText $Title '#215DC6' 14 'Bold'; $h.FontFamily = 'Trebuchet MS'; [void]$sp.Children.Add($h)
    if ($Note) { $n = New-FriasText $Note '#71717A' 12.5; $n.Margin = '0,3,0,0'; [void]$sp.Children.Add($n) }
    return $sp
}

# Linha "rótulo | barra | valor"
function New-FriasMeterRow([string]$Label, [double]$Frac, [string]$Value, [string]$Color = $global:FriasChartColors.Ink, [double]$LabelWidth = 170) {
    $g = New-Object System.Windows.Controls.Grid
    $g.Margin = '0,5'
    foreach ($w in $LabelWidth, '*', '170') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = "$w"; $g.ColumnDefinitions.Add($cd) }
    $l = New-FriasText $Label '#27272A' 13; $l.TextTrimming = 'CharacterEllipsis'; $l.TextWrapping = 'NoWrap'; $l.VerticalAlignment = 'Center'; $l.ToolTip = $Label
    [void]$g.Children.Add($l)
    $b = New-FriasBar $Frac $Color 8
    [System.Windows.Controls.Grid]::SetColumn($b, 1); [void]$g.Children.Add($b)
    $v = New-FriasText $Value '#52525B' 12.5; $v.TextWrapping = 'NoWrap'; $v.Margin = '14,0,0,0'; $v.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($v, 2); [void]$g.Children.Add($v)
    return $g
}

# Barras horizontais ordenadas: @{ Label; Value; Text }
function New-FriasBarsChart([string]$Title, [string]$Note, $Rows, [string]$Color = $global:FriasChartColors.Ink) {
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '0,0,0,24'
    [void]$sp.Children.Add((New-FriasChartTitle $Title $Note))
    $max = 0; foreach ($r in $Rows) { if ([double]$r.Value -gt $max) { $max = [double]$r.Value } }
    if (-not $max) { $max = 1 }
    foreach ($r in $Rows) { [void]$sp.Children.Add((New-FriasMeterRow $r.Label ($r.Value / $max) $r.Text $Color)) }
    return $sp
}

function Format-FriasSize([double]$MB) {
    if ($MB -ge 1024) { return ('{0:N1} GB' -f ($MB / 1024)) }
    return ('{0:N0} MB' -f $MB)
}

# ---------------------------------------------------------- antes/depois --

function Get-FriasCompareMetrics($Before, $After) {
    $m = @()
    if ($Before.LastBoot -and $After.LastBoot -and $Before.LastBoot -ne $After.LastBoot -and $Before.BootSec -and $After.BootSec) {
        $m += @{ Label = T 'Tempo de boot'; B = [double]$Before.BootSec; A = [double]$After.BootSec; Fmt = '{0:N0} s'; Lower = $true }
    }
    $m += @{ Label = T 'RAM em uso'; B = [double]$Before.RamUsedGB; A = [double]$After.RamUsedGB; Fmt = '{0:N1} GB'; Lower = $true }
    $m += @{ Label = T 'Apps que abrem com o Windows'; B = [double]$Before.StartupEnabled; A = [double]$After.StartupEnabled; Fmt = '{0:N0}'; Lower = $true }
    $m += @{ Label = T 'Processos rodando'; B = [double]$Before.Processes; A = [double]$After.Processes; Fmt = '{0:N0}'; Lower = $true }
    $m += @{ Label = T 'Serviços rodando'; B = [double]$Before.ServicesRunning; A = [double]$After.ServicesRunning; Fmt = '{0:N0}'; Lower = $true }
    $cb = @($Before.Disks) | Where-Object { $_.Drive -eq $env:SystemDrive } | Select-Object -First 1
    $ca = @($After.Disks) | Where-Object { $_.Drive -eq $env:SystemDrive } | Select-Object -First 1
    if ($cb -and $ca) { $m += @{ Label = (T 'Espaço livre no {0}') -f $env:SystemDrive; B = [double]$cb.FreeGB; A = [double]$ca.FreeGB; Fmt = '{0:N1} GB'; Lower = $false } }
    return $m
}

function New-FriasCompareChart($Data) {
    $c = $global:FriasChartColors
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '0,4,0,24'
    $when = ''
    try { $when = (T '{0} → {1}') -f ([datetime]$Data.Before.Taken).ToString('dd/MM HH:mm'), ([datetime]$Data.After.Taken).ToString('dd/MM HH:mm') } catch { }
    [void]$sp.Children.Add((New-FriasChartTitle (Convert-FriasText $Data.Title) $when))
    [void]$sp.Children.Add((New-FriasLegend @(@{ Color = $c.Before; Text = T 'antes' }, @{ Color = $c.Accent; Text = T 'depois' })))
    foreach ($m in (Get-FriasCompareMetrics $Data.Before $Data.After)) {
        $max = [math]::Max([math]::Max([double]$m.B, [double]$m.A), [double]0.0001)
        $blk = New-Object System.Windows.Controls.Grid
        $blk.Margin = '0,16,0,0'
        foreach ($w in '220', '*', '120') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $blk.ColumnDefinitions.Add($cd) }
        foreach ($i in 0, 1) { $rd = New-Object System.Windows.Controls.RowDefinition; $rd.Height = 'Auto'; $blk.RowDefinitions.Add($rd) }

        $lab = New-FriasText $m.Label '#27272A' 13; $lab.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetRowSpan($lab, 2); [void]$blk.Children.Add($lab)

        $rows = @(@{ V = $m.B; Col = $c.Before; Fg = '#71717A' }, @{ V = $m.A; Col = $c.Accent; Fg = '#18181B' })
        for ($i = 0; $i -lt 2; $i++) {
            $bar = New-FriasBar ($rows[$i].V / $max) $rows[$i].Col 10 'Transparent'
            $bar.Margin = '0,2'
            [System.Windows.Controls.Grid]::SetColumn($bar, 1); [System.Windows.Controls.Grid]::SetRow($bar, $i); [void]$blk.Children.Add($bar)
            $vt = New-FriasText ($m.Fmt -f $rows[$i].V) $rows[$i].Fg 12.5; $vt.Margin = '12,0,0,0'; $vt.TextWrapping = 'NoWrap'; $vt.VerticalAlignment = 'Center'
            if ($i -eq 1) {
                $d = $m.A - $m.B
                if ([math]::Abs($d) -ge 0.05) {
                    $good = if ($m.Lower) { $d -lt 0 } else { $d -gt 0 }
                    $sign = if ($d -gt 0) { '+' } else { '−' }
                    $vt.Inlines.Add((New-Object System.Windows.Documents.Run('  ')))
                    $run = New-Object System.Windows.Documents.Run($sign + ($m.Fmt -f [math]::Abs($d)))
                    $run.Foreground = ConvertTo-FriasBrush $(if ($good) { $c.Good } else { $c.Bad })
                    $vt.Inlines.Add($run)
                }
            }
            [System.Windows.Controls.Grid]::SetColumn($vt, 2); [System.Windows.Controls.Grid]::SetRow($vt, $i); [void]$blk.Children.Add($vt)
        }
        [void]$sp.Children.Add($blk)
    }
    return $sp
}

function Update-FriasReportChart($Data) {
    $ui = $global:FriasUi
    $ui.W.spReportChart.Children.Clear()
    if (-not $Data -or -not $Data.Before -or -not $Data.After) { return }
    [void]$ui.W.spReportChart.Children.Add((New-FriasCompareChart $Data))
}

# --------------------------------------------------------------- início --

function Build-FriasStats($Snap) {
    $ui = $global:FriasUi
    $ui.W.ugStats.Children.Clear()
    if (-not $Snap) { return }
    $c = @($Snap.Disks) | Where-Object { $_.Drive -eq $env:SystemDrive } | Select-Object -First 1
    $ink = $global:FriasChartColors.Ink
    $ram = New-FriasMeterRow (T 'Memória') ($Snap.RamUsedGB / [math]::Max($Snap.RamTotalGB, [double]1)) ((T '{0:N1} de {1:N0} GB em uso') -f $Snap.RamUsedGB, $Snap.RamTotalGB) $ink
    [void]$ui.W.ugStats.Children.Add($ram)
    if ($c) {
        $used = $c.SizeGB - $c.FreeGB
        [void]$ui.W.ugStats.Children.Add((New-FriasMeterRow ((T 'Disco {0}') -f $env:SystemDrive) ($used / [math]::Max($c.SizeGB, [double]1)) ((T '{0:N0} GB livres de {1:N0}') -f $c.FreeGB, $c.SizeGB) $ink))
    }
    [void]$ui.W.ugStats.Children.Add((New-FriasMeterRow (T 'Abrem com o Windows') ($Snap.StartupEnabled / [math]::Max($Snap.StartupTotal, [double]1)) ((T '{0} de {1} apps') -f $Snap.StartupEnabled, $Snap.StartupTotal) $ink))
    $wslTxt = if ($Snap.WslVmGB -gt 0) { (T 'usando {0:N1} GB') -f $Snap.WslVmGB } else { T 'parado' }
    if ($Snap.WslVmGB -gt 0 -or (Test-FriasWslInUse)) { [void]$ui.W.ugStats.Children.Add((New-FriasMeterRow (T 'WSL e Docker') ($Snap.WslVmGB / [math]::Max($Snap.RamTotalGB, [double]1)) $wslTxt $ink)) }
}

# ---------------------------------------------------------- diagnóstico --

function Build-FriasDiagChart($Snap) {
    $ui = $global:FriasUi
    $ui.W.spDiagChart.Children.Clear()
    if (-not $Snap -or -not $Snap.TopProcesses) { return }
    $rows = @($Snap.TopProcesses | Select-Object -First 8 | ForEach-Object { @{ Label = $_.Name; Value = [double]$_.MB; Text = Format-FriasSize $_.MB } })
    $note = (T '{0:N1} de {1:N0} GB em uso agora. Esses são os que mais pesam.') -f $Snap.RamUsedGB, $Snap.RamTotalGB
    [void]$ui.W.spDiagChart.Children.Add((New-FriasBarsChart (T 'Quem está usando a memória') $note $rows))
}

# -------------------------------------------------------- inicialização --

function Build-FriasStartupChart($Items, $Ram) {
    $ui = $global:FriasUi
    $ui.W.spStartupChart.Children.Clear()
    if (-not $Ram -or -not $Items) { return }
    $rows = @(foreach ($it in ($Items | Where-Object Enabled)) {
            $mb = $Ram["$($it.Scope)|$($it.Name)"]
            if ($mb -gt 0) { @{ Label = $it.Name; Value = [double]$mb; Text = Format-FriasSize $mb } }
        }) | Sort-Object { $_.Value } -Descending | Select-Object -First 8
    if (-not $rows) { return }
    $sum = 0; foreach ($r in $rows) { $sum += [double]$r.Value }
    $note = (T 'Juntos, ocupam {0} de RAM agora. Desligar aqui libera isso no próximo boot.') -f (Format-FriasSize $sum)
    [void]$ui.W.spStartupChart.Children.Add((New-FriasBarsChart (T 'Quanto cada um ocupa de memória') $note @($rows)))
}

# --------------------------------------------------------------- disco --

function Update-FriasDiskBar {
    $ui = $global:FriasUi
    if (-not $ui.Scan -or -not $ui.Scan.Snapshot) { return }
    $c = @($ui.Scan.Snapshot.Disks) | Where-Object { $_.Drive -eq $env:SystemDrive } | Select-Object -First 1
    if (-not $c) { return }
    $clean = 0; $measured = $false
    foreach ($id in $ui.CleanupChecks.Keys) {
        if ($ui.CleanupGB.ContainsKey($id)) { $measured = $true; if ($ui.CleanupChecks[$id].IsChecked) { $clean += $ui.CleanupGB[$id] } }
    }
    $sig = "$($c.FreeGB)|$clean|$measured"
    if ($ui.DiskSig -eq $sig) { return }
    $ui.DiskSig = $sig
    $k = $global:FriasChartColors
    $used = [math]::Max([double]$c.SizeGB - $c.FreeGB - $clean, [double]0)
    $ui.W.spDiskBar.Children.Clear()
    $t = New-FriasText ((T 'Disco {0}') -f $env:SystemDrive) '#27272A' 12.5 'SemiBold'; $t.Margin = '0,0,0,8'
    [void]$ui.W.spDiskBar.Children.Add($t)
    [void]$ui.W.spDiskBar.Children.Add((New-FriasStackBar @(@{ Value = $used; Color = $k.Ink }, @{ Value = $clean; Color = $k.Accent }) $c.SizeGB 12))
    $leg = @(@{ Color = $k.Ink; Text = (T 'usado {0:N0} GB') -f ($c.SizeGB - $c.FreeGB) })
    if ($measured) { $leg += @{ Color = $k.Accent; Text = (T 'dá para liberar {0:N1} GB') -f $clean } }
    $leg += @{ Color = '#E4E4E7'; Text = (T 'livre {0:N0} GB') -f $c.FreeGB }
    [void]$ui.W.spDiskBar.Children.Add((New-FriasLegend $leg))
    if (-not $measured) { $h = New-FriasText 'Clique em Medir tamanhos para ver quanto cada limpeza libera.' '#A1A1AA' 12; $h.Margin = '0,4,0,0'; [void]$ui.W.spDiskBar.Children.Add($h) }
}
