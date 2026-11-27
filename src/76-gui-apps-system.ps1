# ---------------------------------------------------------------------------
# GUI: tela de Apps (catálogo grande, filtros, kits, status) e tela Sistema.
# Tarefas leves de leitura (atualizações disponíveis, estado do sistema)
# rodam em "side jobs", que não bloqueiam a janela nem o botão Aplicar.
# ---------------------------------------------------------------------------

function Start-FriasSideJob {
    param([string]$Name, [scriptblock]$Script, $Arg, [scriptblock]$OnDone)
    $ui = $global:FriasUi
    if ($ui.SideJobs.ContainsKey($Name)) { return }   # já rodando
    $ctx = $global:FriasCtx.Clone(); $ctx.Sync = $null
    $ps = New-FriasRunspacePS
    [void]$ps.AddScript({
            param($ctx, $code, $arg, $out, $name)
            $global:FriasCtx = $ctx
            try { $out[$name] = & ([scriptblock]::Create($code)) $arg } catch { $out[$name] = $null }
            finally { $out["$name.done"] = $true }
        }).AddArgument($ctx).AddArgument($Script.ToString()).AddArgument($Arg).AddArgument($ui.SideOut).AddArgument($Name)
    $ui.SideJobs[$Name] = @{ PS = $ps; Handle = $ps.BeginInvoke(); OnDone = $OnDone }
}

function Receive-FriasSideJobs {
    $ui = $global:FriasUi
    foreach ($name in @($ui.SideJobs.Keys)) {
        if (-not $ui.SideOut["$name.done"]) { continue }
        $job = $ui.SideJobs[$name]
        $res = $ui.SideOut[$name]
        $ui.SideOut.Remove($name); $ui.SideOut.Remove("$name.done"); $ui.SideJobs.Remove($name)
        try { $rs = $job.PS.Runspace; $job.PS.Dispose(); $rs.Close(); $rs.Dispose() } catch { }
        if ($job.OnDone) { try { & $job.OnDone $res } catch { } }
    }
}

# ------------------------------------------------------------------- APPS --

function Build-FriasAppsTab {
    $ui = $global:FriasUi
    $ui.W.spApps.Children.Clear(); $ui.AppChecks = @{}; $ui.AppTiles = @{}; $ui.AppSections = @()
    $cats = Get-FriasAppCategories
    $catalog = @(Get-FriasAppCatalog)
    $ui.AppCatalog = @{}; foreach ($a in $catalog) { $ui.AppCatalog[$a.Id] = $a }

    # chips de categoria
    $ui.W.wpAppCats.Children.Clear()
    $mk = {
        param($key, $label, $count)
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $ui.Win.FindResource('Chip'); $rb.GroupName = 'appcat'; $rb.Tag = $key
        $rb.Content = "$label  $count"
        $rb.Add_Checked({ param($s) $global:FriasUi.AppCat = "$($s.Tag)"; Update-FriasAppFilter })
        [void]$ui.W.wpAppCats.Children.Add($rb)
        $rb
    }
    $all = & $mk '' (T 'Todos') $catalog.Count
    foreach ($k in $cats.Keys) {
        $n = @($catalog | Where-Object Category -eq $k).Count
        if ($n) { $null = & $mk $k $cats[$k] $n }
    }
    $ui.AppCat = ''; $all.IsChecked = $true

    # kits
    $ui.W.wpKits.Children.Clear()
    foreach ($kit in Get-FriasAppKits) {
        if (-not $kit.Ids) { continue }
        $b = New-Object System.Windows.Controls.Button
        $b.Content = $kit.Name; $b.Tag = $kit.Ids; $b.Padding = '12,4'; $b.Margin = '0,0,8,8'
        $b.ToolTip = (($kit.Ids | ForEach-Object { $ui.AppCatalog[$_].Name }) -join ', ')
        $b.Add_Click({
                param($s)
                $ui = $global:FriasUi
                foreach ($id in $s.Tag) { if ($ui.AppChecks[$id]) { $ui.AppChecks[$id].IsChecked = $true } }
                $ui.W.txtStatus.Text = (T 'Kit "{0}" marcado: {1} apps.') -f $s.Content, @($s.Tag).Count
            })
        [void]$ui.W.wpKits.Children.Add($b)
    }

    foreach ($k in $cats.Keys) {
        $group = @($catalog | Where-Object Category -eq $k | Sort-Object Name)
        if (-not $group) { continue }
        $h = New-FriasText $cats[$k] '#F4F4F5' 14.5 'SemiBold'; $h.Margin = '2,4,0,12'
        [void]$ui.W.spApps.Children.Add($h)
        $wrap = New-Object System.Windows.Controls.WrapPanel; $wrap.Margin = '0,0,0,18'
        [void]$ui.W.spApps.Children.Add($wrap)
        $ui.AppSections += , @($h, $wrap, $k)
        foreach ($app in $group) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Style = $ui.Win.FindResource('Tile'); $cb.Tag = $app.Id
            $cb.Width = 244; $cb.Height = 64; $cb.Margin = '0,0,10,10'
            $tip = "$($app.Name)`n$($app.Desc)`n`nwinget: $($app.Id)$(if ($app.Choco) { "`nchoco: $($app.Choco)" })$(if ($app.Foss) { "`n" + (T 'código aberto') })"
            $cb.ToolTip = $tip

            $grid = New-Object System.Windows.Controls.Grid
            $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = '34'
            $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = '*'
            $grid.ColumnDefinitions.Add($c0); $grid.ColumnDefinitions.Add($c1)

            $box = New-Object System.Windows.Controls.Border
            $box.Width = 34; $box.Height = 34; $box.CornerRadius = 9
            $col = Get-FriasAvatarColor $app.Name
            $box.Background = ConvertTo-FriasBrush ('#26' + $col.TrimStart('#'))
            $ig = New-Object System.Windows.Controls.Grid
            $letter = New-Object System.Windows.Controls.TextBlock
            $letter.Text = $app.Name.Substring(0, 1).ToUpper(); $letter.FontSize = 15; $letter.FontWeight = 'SemiBold'
            $letter.Foreground = ConvertTo-FriasBrush $col; $letter.HorizontalAlignment = 'Center'; $letter.VerticalAlignment = 'Center'
            $img = New-Object System.Windows.Controls.Image
            $img.Width = 28; $img.Height = 28; $img.Visibility = 'Collapsed'
            [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'HighQuality')
            [void]$ig.Children.Add($letter); [void]$ig.Children.Add($img)
            $box.Child = $ig
            [void]$grid.Children.Add($box)

            $txt = New-Object System.Windows.Controls.StackPanel
            $txt.Margin = '12,0,24,0'; $txt.VerticalAlignment = 'Center'
            [System.Windows.Controls.Grid]::SetColumn($txt, 1)
            $nameRow = New-Object System.Windows.Controls.StackPanel; $nameRow.Orientation = 'Horizontal'
            $dot = New-Object System.Windows.Shapes.Ellipse
            $dot.Width = 7; $dot.Height = 7; $dot.Margin = '0,1,7,0'; $dot.Visibility = 'Collapsed'; $dot.VerticalAlignment = 'Center'
            $n = New-Object System.Windows.Controls.TextBlock
            $n.Text = $app.Name; $n.FontSize = 13; $n.FontWeight = 'SemiBold'; $n.Foreground = ConvertTo-FriasBrush '#F4F4F5'
            $n.TextTrimming = 'CharacterEllipsis'; $n.MaxWidth = 150
            [void]$nameRow.Children.Add($dot); [void]$nameRow.Children.Add($n)
            $sub = New-Object System.Windows.Controls.TextBlock
            $sub.Text = $app.Desc; $sub.FontSize = 11; $sub.Foreground = ConvertTo-FriasBrush '#6B6B76'
            $sub.TextTrimming = 'CharacterEllipsis'; $sub.Margin = '0,3,0,0'
            [void]$txt.Children.Add($nameRow); [void]$txt.Children.Add($sub)
            [void]$grid.Children.Add($txt)

            $cb.Content = $grid
            [void]$wrap.Children.Add($cb)
            $ui.AppChecks[$app.Id] = $cb
            $ui.AppTiles[$app.Id] = @{ Img = $img; Letter = $letter; IconBox = $box; Sub = $sub; Dot = $dot; Name = $app.Name; Choco = $app.Choco; Foss = $app.Foss; Desc = $app.Desc; Category = $app.Category; Installed = $false; Update = $false }
            $cached = Get-FriasIconPath $app.Id
            if (Test-Path $cached) { Set-FriasTileIcon $app.Id $cached; $ui.IconApplied[$app.Id] = $true }
        }
    }
}

function Update-FriasAppFilter {
    $ui = $global:FriasUi
    if (-not $ui.AppTiles) { return }
    $q = "$($ui.W.txtAppSearch.Text)".Trim()
    $foss = [bool]$ui.W.chkFossOnly.IsChecked
    $inst = [bool]$ui.W.chkInstalledOnly.IsChecked
    foreach ($id in $ui.AppChecks.Keys) {
        $t = $ui.AppTiles[$id]
        $show = (-not $ui.AppCat -or $t.Category -eq $ui.AppCat) -and
        (-not $q -or "$($t.Name) $id $($t.Choco) $($t.Desc)" -like "*$q*") -and
        (-not $foss -or $t.Foss) -and (-not $inst -or $t.Installed)
        $ui.AppChecks[$id].Visibility = $(if ($show) { 'Visible' } else { 'Collapsed' })
    }
    foreach ($sec in $ui.AppSections) {
        $any = @($sec[1].Children | Where-Object { $_.Visibility -eq 'Visible' }).Count -gt 0
        $sec[0].Visibility = $(if ($any) { 'Visible' } else { 'Collapsed' }); $sec[1].Visibility = $sec[0].Visibility
    }
}

function Update-FriasAppsInstalled($Scan) {
    $ui = $global:FriasUi
    $n = 0
    foreach ($id in $ui.AppTiles.Keys) {
        $t = $ui.AppTiles[$id]
        $t.Installed = ($Scan.Installed -contains $id) -or ($t.Choco -and ($Scan.Choco -contains $t.Choco.ToLower()))
        if ($t.Installed) { $n++ }
        Set-FriasTileStatus $id
    }
    $mgr = @()
    $mgr += $(if ($Scan.HasWinget) { T 'winget ok' } else { T 'sem winget' })
    $mgr += $(if ($Scan.HasChoco) { T 'Chocolatey ok' } else { T 'Chocolatey não instalado (instala sozinho se precisar)' })
    $ui.W.txtAppsSub.Text = (T '{0} apps no catálogo, {1} instalados aqui. {2}.') -f $ui.AppTiles.Count, $n, ($mgr -join ' · ')
    Update-FriasAppFilter
}

function Update-FriasAppsUpgradable($Ids) {
    $ui = $global:FriasUi
    $set = @{}; foreach ($i in @($Ids)) { $set["$i".ToLower()] = $true }
    $n = 0
    foreach ($id in $ui.AppTiles.Keys) {
        $t = $ui.AppTiles[$id]
        $t.Update = $t.Installed -and ($set.ContainsKey($id.ToLower()) -or ($t.Choco -and $set.ContainsKey("choco:$($t.Choco.ToLower())")))
        if ($t.Update) { $n++ }
        Set-FriasTileStatus $id
    }
    $ui.UpdatesCount = $n
    if ($n) { $ui.W.btnAppsSelectUpdates.Visibility = 'Visible'; $ui.W.btnAppsSelectUpdates.Content = (T '{0} com atualização: marcar') -f $n }
    else { $ui.W.btnAppsSelectUpdates.Visibility = 'Collapsed' }
}

function Set-FriasTileStatus([string]$Id) {
    $t = $global:FriasUi.AppTiles[$Id]
    if ($t.Update) {
        $t.Dot.Fill = ConvertTo-FriasBrush '#60A5FA'; $t.Dot.Visibility = 'Visible'
        $t.Sub.Text = T 'atualização disponível'; $t.Sub.Foreground = ConvertTo-FriasBrush '#60A5FA'
    } elseif ($t.Installed) {
        $t.Dot.Fill = ConvertTo-FriasBrush '#22C55E'; $t.Dot.Visibility = 'Visible'
        $t.Sub.Text = T 'instalado'; $t.Sub.Foreground = ConvertTo-FriasBrush '#4ADE80'
    } else {
        $t.Dot.Visibility = 'Collapsed'; $t.Sub.Text = $t.Desc; $t.Sub.Foreground = ConvertTo-FriasBrush '#6B6B76'
    }
}

function Start-FriasUpgradeCheck {
    $global:FriasUi.W.txtAppsUpdInfo.Text = T 'procurando atualizações...'
    Start-FriasSideJob -Name 'upgrades' -Script { @(Get-FriasUpgradable) } -OnDone {
        param($r)
        Update-FriasAppsUpgradable $r
        $global:FriasUi.W.txtAppsUpdInfo.Text = ''
    }
}

# ---------------------------------------------------------------- SISTEMA --

function Build-FriasSystemPage {
    $ui = $global:FriasUi
    # correções
    $ui.W.spFixes.Children.Clear()
    $i = 0
    foreach ($f in Get-FriasFixCatalog) {
        if ($i++) { [void]$ui.W.spFixes.Children.Add((New-FriasDivider)) }
        $g = New-Object System.Windows.Controls.Grid; $g.Margin = '0,12'
        foreach ($w in '*', 'Auto') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
        $sp = New-Object System.Windows.Controls.StackPanel
        $head = New-Object System.Windows.Controls.WrapPanel
        [void]$head.Children.Add((New-FriasText $f.Name '#F4F4F5' 13.5 'SemiBold'))
        [void]$head.Children.Add((New-FriasChip ((T '~{0} min') -f $f.Minutes) '#A1A1AA'))
        if ($f.Restart) { [void]$head.Children.Add((New-FriasChip (T 'pede reinício') '#71717A')) }
        [void]$sp.Children.Add($head)
        $d = New-FriasText $f.Desc '#8A8A96' 12.5; $d.Margin = '0,4,0,0'; [void]$sp.Children.Add($d)
        [void]$g.Children.Add($sp)
        $b = New-Object System.Windows.Controls.Button
        $b.Content = T 'Rodar'; $b.Tag = $f; $b.Padding = '14,5'; $b.Margin = '16,0,0,0'; $b.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($b, 1)
        $b.Add_Click({
                param($s)
                $f = $s.Tag
                $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'fix' -Arg $global:FriasTmpFix -OnDone { } }
                $global:FriasTmpFix = $f.Id
                if ($global:FriasUi.W.chkDryRun.IsChecked) { & $go; return }
                Show-FriasDialog $f.Name ("$($f.Desc)`n`n" + (T 'Leva uns {0} minuto(s). Continuar?') -f $f.Minutes) -OkText (T 'Rodar') -OnOk $go
            })
        [void]$g.Children.Add($b)
        [void]$ui.W.spFixes.Children.Add($g)
    }
    # painéis
    $ui.W.wpPanels.Children.Clear()
    foreach ($p in Get-FriasPanels) {
        $b = New-Object System.Windows.Controls.Button
        $b.Width = 186; $b.Margin = '0,0,10,10'; $b.Padding = '12,10'; $b.HorizontalContentAlignment = 'Left'; $b.Tag = $p.Cmd
        $sp = New-Object System.Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'
        $g = New-Object System.Windows.Controls.TextBlock; $g.Text = [string][char]$p.Glyph; $g.FontFamily = $ui.Win.FindResource('Icons'); $g.FontSize = 15; $g.Width = 26; $g.VerticalAlignment = 'Center'
        $t = New-Object System.Windows.Controls.TextBlock; $t.Text = $p.Name; $t.TextTrimming = 'CharacterEllipsis'; $t.MaxWidth = 130; $t.VerticalAlignment = 'Center'
        [void]$sp.Children.Add($g); [void]$sp.Children.Add($t)
        $b.Content = $sp
        $b.Add_Click({
                param($s)
                $parts = "$($s.Tag)" -split ' ', 2
                try { if ($parts.Count -gt 1) { Start-Process $parts[0] -ArgumentList $parts[1] } else { Start-Process $parts[0] } }
                catch { $global:FriasUi.W.txtStatus.Text = (T 'Não deu para abrir: {0}') -f $s.Tag }
            })
        [void]$ui.W.wpPanels.Children.Add($b)
    }
    # DNS
    $ui.W.wpDns.Children.Clear(); $ui.DnsButtons = @{}
    $prov = Get-FriasDnsProviders
    foreach ($k in $prov.Keys) {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $ui.Win.FindResource('Chip'); $rb.GroupName = 'dns'; $rb.Tag = $k
        $rb.Content = T $prov[$k].Name
        $rb.Add_Checked({
                param($s)
                $p = (Get-FriasDnsProviders)["$($s.Tag)"]
                $global:FriasUi.W.txtDnsDesc.Text = "$(T $p.Desc)$(if ($p.Servers) { '  ·  ' + ($p.Servers -join ', ') })"
            })
        [void]$ui.W.wpDns.Children.Add($rb)
        $ui.DnsButtons[$k] = $rb
    }
    $ui.DnsButtons['auto'].IsChecked = $true
    Update-FriasUpdateDesc
}

function Update-FriasUpdateDesc {
    $ui = $global:FriasUi
    $ui.W.txtUpdDesc.Text = $(if ($ui.W.rbUpdSecurity.IsChecked) { T 'Correções de segurança com 4 dias de atraso e versões novas do Windows só depois de 1 ano. É o que o WinUtil chama de "Security".' }
        elseif ($ui.W.rbUpdPause.IsChecked) { T 'Nenhuma atualização por 35 dias (o máximo do Windows). Bom antes de uma viagem, prova ou campeonato.' }
        else { T 'Como o Windows vem de fábrica. Também desfaz o que esta ferramenta mudou aqui.' })
}

function Start-FriasSystemScan {
    $global:FriasUi.W.txtSysState.Text = T 'lendo o estado do sistema...'
    Start-FriasSideJob -Name 'system' -Script {
        @{ Features = @(Get-FriasFeatureStates); Update = (Get-FriasUpdatePolicy); Dns = (Get-FriasDnsState) }
    } -OnDone { param($r) if ($r) { Update-FriasSystemState $r } }
}

function Update-FriasSystemState($S) {
    $ui = $global:FriasUi
    $ui.W.txtSysState.Text = ''
    # atualizações
    $u = $S.Update
    $ui.W.txtUpdState.Text = switch ($u.Mode) {
        'pause' { (T 'Agora: pausadas até {0}') -f ([datetime]$u.Until).ToString('dd/MM/yyyy') }
        'security' { T 'Agora: só segurança' }
        default { T 'Agora: padrão do Windows' }
    }
    # DNS
    $d = $S.Dns
    $name = if ($d.Provider -eq 'custom') { T 'personalizado' } else { T (Get-FriasDnsProviders)[$d.Provider].Name }
    $ui.W.txtDnsState.Text = (T 'Agora: {0}{1}') -f $name, $(if ($d.Servers) { "  ·  " + (@($d.Servers) -join ', ') } else { '' })
    if ($ui.DnsButtons[$d.Provider]) { $ui.DnsButtons[$d.Provider].IsChecked = $true }
    # recursos
    $ui.W.spFeatures.Children.Clear()
    $states = @{}; foreach ($f in $S.Features) { $states[$f.Id] = $f.State }
    $i = 0
    foreach ($f in Get-FriasFeatureCatalog) {
        $st = $states[$f.Id]
        if ($i++) { [void]$ui.W.spFeatures.Children.Add((New-FriasDivider)) }
        $g = New-Object System.Windows.Controls.Grid; $g.Margin = '0,11'
        foreach ($w in '*', 'Auto') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
        $sp = New-Object System.Windows.Controls.StackPanel
        $head = New-Object System.Windows.Controls.WrapPanel
        [void]$head.Children.Add((New-FriasText $f.Name '#F4F4F5' 13.5 'SemiBold'))
        $chip = switch ($st) {
            'on' { New-FriasChip (T 'ativo') '#22C55E' }
            'pending' { New-FriasChip (T 'reinicie para terminar') '#F59E0B' }
            'missing' { New-FriasChip (T 'não disponível nesta edição') '#71717A' }
            'unknown' { New-FriasChip (T 'precisa de admin') '#71717A' }
            default { New-FriasChip (T 'desligado') '#A1A1AA' }
        }
        [void]$head.Children.Add($chip)
        [void]$sp.Children.Add($head)
        $dd = New-FriasText $f.Desc '#8A8A96' 12.5; $dd.Margin = '0,3,0,0'; [void]$sp.Children.Add($dd)
        [void]$g.Children.Add($sp)
        if ($st -in 'on', 'off') {
            $b = New-Object System.Windows.Controls.Button
            $b.Content = $(if ($st -eq 'on') { T 'Desativar' } else { T 'Ativar' })
            $b.Tag = @{ Id = $f.Id; Enable = ($st -ne 'on'); Name = $f.Name }
            $b.Padding = '14,5'; $b.Margin = '16,0,0,0'; $b.VerticalAlignment = 'Center'
            [System.Windows.Controls.Grid]::SetColumn($b, 1)
            $b.Add_Click({
                    param($s)
                    $global:FriasTmpFeat = $s.Tag
                    $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'feature' -Arg $global:FriasTmpFeat -OnDone { Start-FriasSystemScan } }
                    if ($global:FriasUi.W.chkDryRun.IsChecked) { & $go; return }
                    Show-FriasDialog $s.Tag.Name $(if ($s.Tag.Enable) { T 'Ativar este recurso? Depois é preciso reiniciar o PC.' } else { T 'Desativar este recurso? Depois é preciso reiniciar o PC.' }) -OkText $s.Content -OnOk $go
                })
            [void]$g.Children.Add($b)
        }
        [void]$ui.W.spFeatures.Children.Add($g)
    }
}
