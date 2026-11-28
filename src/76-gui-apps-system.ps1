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
    $ui.W.spApps.Children.Clear(); $ui.AppChecks = @{}; $ui.AppTiles = @{}; $ui.AppSections = @(); $ui.TileW = $null
    $cats = Get-FriasAppCategories
    $catalog = @(Get-FriasAppCatalog)
    $ui.AppCatalog = @{}; foreach ($a in $catalog) { $ui.AppCatalog[$a.Id] = $a }

    # abas de categoria
    $ui.W.wpAppCats.Children.Clear()
    $mk = {
        param($key, $label, $count)
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $ui.Win.FindResource('Tab'); $rb.GroupName = 'appcat'; $rb.Tag = $key
        $rb.Content = $label; $rb.ToolTip = (T '{0} apps') -f $count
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

    # kits: pílulas que dá para marcar várias; o estado reflete os apps marcados
    $ui.W.wpKits.Children.Clear(); $ui.KitChecks = @{}
    foreach ($kit in Get-FriasAppKits) {
        if (-not $kit.Ids) { continue }
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Pill')
        $cb.Content = "$($kit.Name) · $(@($kit.Ids).Count)"; $cb.Tag = $kit.Id
        $cb.ToolTip = (($kit.Ids | ForEach-Object { $ui.AppCatalog[$_].Name }) -join ', ')
        $cb.Add_Click({ param($x) Set-FriasKitSelection "$($x.Tag)" ([bool]$x.IsChecked) })
        [void]$ui.W.wpKits.Children.Add($cb)
        $ui.KitChecks[$kit.Id] = @{ Cb = $cb; Ids = @($kit.Ids); Name = $kit.Name }
    }
    foreach ($k in $cats.Keys) {
        $group = @($catalog | Where-Object Category -eq $k | Sort-Object Name)
        if (-not $group) { continue }
        $catIcons = @{ browsers = 'internet-web-browser'; communication = 'internet-group-chat'; development = 'applications-development'; documents = 'x-office-document'; games = 'applications-games'; microsoft = 'applications-system'; multimedia = 'applications-multimedia'; creative = 'applications-graphics'; protools = 'preferences-system'; selfhosted = 'network-server'; utilities = 'applications-accessories'; security = 'emblem-readonly' }
        $h = New-FriasIconHeading $cats[$k] $catIcons[$k] 22; $h.Margin = '2,18,0,10'
        [void]$ui.W.spApps.Children.Add($h)
        $list = New-Object System.Windows.Controls.WrapPanel
        [void]$ui.W.spApps.Children.Add($list)
        $ui.AppSections += , @($h, $list, $k)
        foreach ($app in $group) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Style = $ui.Win.FindResource('Tile'); $cb.Tag = $app.Id
            $cb.Width = 244; $cb.Height = 64; $cb.Margin = '0,0,10,10'
            $tip = "$($app.Name)`n$($app.Desc)`n`nwinget: $($app.Id)$(if ($app.Choco) { "`nchoco: $($app.Choco)" })$(if ($app.Foss) { "`n" + (T 'código aberto') })"
            $cb.ToolTip = $tip

            $grid = New-Object System.Windows.Controls.Grid
            foreach ($w in '34', '*') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $grid.ColumnDefinitions.Add($cd) }

            # ícone (a imagem do app; sem ícone, a inicial)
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
            $n.Text = $app.Name; $n.FontSize = 13; $n.FontWeight = 'SemiBold'; $n.Foreground = ConvertTo-FriasBrush '#18181B'
            $n.TextTrimming = 'CharacterEllipsis'; $n.MaxWidth = 150
            [void]$nameRow.Children.Add($dot); [void]$nameRow.Children.Add($n)
            $sub = New-Object System.Windows.Controls.TextBlock
            $sub.Text = $app.Desc; $sub.FontSize = 11.5; $sub.Foreground = ConvertTo-FriasBrush '#71717A'
            $sub.TextTrimming = 'CharacterEllipsis'; $sub.Margin = '0,3,0,0'
            [void]$txt.Children.Add($nameRow); [void]$txt.Children.Add($sub)
            [void]$grid.Children.Add($txt)
            $st = $null
            $cb.Content = $grid
            [void]$list.Children.Add($cb)
            $ui.AppChecks[$app.Id] = $cb
            $ui.AppTiles[$app.Id] = @{ Img = $img; Letter = $letter; IconBox = $box; Sub = $sub; Dot = $dot; Status = $st; Name = $app.Name; Choco = $app.Choco; Foss = $app.Foss; Desc = $app.Desc; Category = $app.Category; Installed = $false; Update = $false }
            $cached = Get-FriasIconPath $app.Id
            if (Test-Path $cached) { Set-FriasTileIcon $app.Id $cached; $ui.IconApplied[$app.Id] = $true }
        }
    }
}
# Placa de vídeo do PC e onde vem o driver dela
function Update-FriasGpuBanner($Gpu) {
    $ui = $global:FriasUi
    if (-not $Gpu) { $ui.W.bdGpu.Visibility = 'Collapsed'; return }
    $ui.GpuTarget = Get-FriasGpuDriverTarget $Gpu
    $tgt = $ui.GpuTarget
    if ($Gpu.Vendor -eq 'none') {
        $ui.W.txtGpu.Text = T 'Placa de vídeo sem driver'
        $ui.W.txtGpuSub.Text = T 'O Windows está usando o driver genérico. Descubra o modelo da placa e baixe o driver no site do fabricante.'
        $ui.W.btnGpu.Visibility = 'Collapsed'
    } else {
        $ui.W.txtGpu.Text = (T 'Sua placa de vídeo: {0}') -f $Gpu.Name
        $ui.W.btnGpu.Visibility = $(if ($tgt) { 'Visible' } else { 'Collapsed' })
        if ($tgt -and $tgt.AppId -and $ui.AppTiles[$tgt.AppId]) {
            $inst = $ui.AppTiles[$tgt.AppId].Installed
            $ui.W.txtGpuSub.Text = $(if ($inst) { (T 'O {0} já está instalado e mantém o driver em dia.') -f $tgt.AppName } else { (T 'O driver e as atualizações dela vêm pelo {0}.') -f $tgt.AppName })
            $ui.W.btnGpu.Content = $(if ($inst) { (T '{0} instalado') -f $tgt.AppName } else { (T 'Marcar o {0}') -f $tgt.AppName })
            $ui.W.btnGpu.IsEnabled = -not $inst
        } elseif ($tgt) {
            $ui.W.txtGpuSub.Text = (T 'O driver dela não está no winget. O site oficial ({0}) reconhece a placa e baixa o certo.') -f $tgt.AppName
            $ui.W.btnGpu.Content = T 'Abrir o site do driver'
            $ui.W.btnGpu.IsEnabled = $true
        }
    }
    $ui.W.bdGpu.Visibility = 'Visible'
}
function Set-FriasKitSelection([string]$Id, [bool]$On) {
    $ui = $global:FriasUi
    $k = $ui.KitChecks[$Id]; if (-not $k) { return }
    if ($On) {
        foreach ($id in $k.Ids) { if ($ui.AppChecks[$id]) { $ui.AppChecks[$id].IsChecked = $true } }
        $ui.W.txtStatus.Text = (T 'Kit "{0}" marcado: {1} apps.') -f $k.Name, $k.Ids.Count
    } else {
        # tira só o que não é de outro kit que continua marcado
        $keep = @($ui.KitChecks.Keys | Where-Object { $_ -ne $Id -and $ui.KitChecks[$_].Cb.IsChecked } | ForEach-Object { $ui.KitChecks[$_].Ids })
        foreach ($id in $k.Ids) { if ($ui.AppChecks[$id] -and $keep -notcontains $id) { $ui.AppChecks[$id].IsChecked = $false } }
        $ui.W.txtStatus.Text = (T 'Kit "{0}" desmarcado.') -f $k.Name
    }
    Update-FriasKitStates
}

# Kit aparece marcado quando todos os apps dele estão marcados
function Update-FriasKitStates {
    $ui = $global:FriasUi
    if (-not $ui.KitChecks) { return }
    $n = 0
    foreach ($k in $ui.KitChecks.Values) {
        $all = @($k.Ids | Where-Object { $ui.AppChecks[$_] -and -not $ui.AppChecks[$_].IsChecked }).Count -eq 0
        if ($k.Cb.IsChecked -ne $all) { $k.Cb.IsChecked = $all }
        if ($all) { $n++ }
    }
    $ui.W.txtKitsSel.Text = $(if ($n -eq 1) { T '1 kit marcado' } elseif ($n) { (T '{0} kits marcados') -f $n } else { '' })
}
# Blocos de app esticam para ocupar a largura toda (sem sobra na direita)
function Update-FriasTileWidths {
    $ui = $global:FriasUi
    $w = $ui.W.spApps.ActualWidth
    if ($w -lt 300 -or -not $ui.AppChecks) { return }
    $w = $w - 2   # folga de arredondamento
    $n = [math]::Max(1, [math]::Floor($w / 254))
    $tw = [math]::Floor($w / $n) - 10
    if ($ui.TileW -eq $tw) { return }
    $ui.TileW = $tw
    foreach ($cb in $ui.AppChecks.Values) { $cb.Width = $tw }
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
    $ui.W.txtAppsSub.Text = (T '{0} apps para escolher, {1} já instalados nesse PC.') -f $ui.AppTiles.Count, $n
    if (-not $Scan.HasWinget) { $ui.W.txtAppsSub.Text += ' ' + (T 'O winget não foi encontrado, então vai pelo Chocolatey.') }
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
    if ($n) { $ui.W.btnAppsSelectUpdates.Visibility = 'Visible'; $ui.W.btnAppsSelectUpdates.Content = (T 'Marcar os {0} com atualização') -f $n }
    else { $ui.W.btnAppsSelectUpdates.Visibility = 'Collapsed' }
}

function Set-FriasTileStatus([string]$Id) {
    $t = $global:FriasUi.AppTiles[$Id]
    if ($t.Update) {
        $t.Dot.Fill = ConvertTo-FriasBrush '#2563EB'; $t.Dot.Visibility = 'Visible'
        $t.Sub.Text = T 'tem atualização'; $t.Sub.Foreground = ConvertTo-FriasBrush '#2563EB'
    } elseif ($t.Installed) {
        $t.Dot.Fill = ConvertTo-FriasBrush '#16A34A'; $t.Dot.Visibility = 'Visible'
        $t.Sub.Text = T 'instalado'; $t.Sub.Foreground = ConvertTo-FriasBrush '#16A34A'
    } else {
        $t.Dot.Visibility = 'Collapsed'; $t.Sub.Text = $t.Desc; $t.Sub.Foreground = ConvertTo-FriasBrush '#71717A'
    }
}
function Start-FriasUpgradeCheck {
    $global:FriasUi.W.txtAppsUpdInfo.Text = T 'procurando atualizações…'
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
        [void]$head.Children.Add((New-FriasText $f.Name '#18181B' 13.5 'SemiBold'))
        [void]$head.Children.Add((New-FriasChip ((T '~{0} min') -f $f.Minutes) '#52525B'))
        if ($f.Restart) { [void]$head.Children.Add((New-FriasChip (T 'pede reinício') '#71717A')) }
        [void]$sp.Children.Add($head)
        $d = New-FriasText $f.Desc '#71717A' 12.5; $d.Margin = '0,4,0,0'; [void]$sp.Children.Add($d)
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
        $b.Width = 176; $b.Margin = '0,0,8,8'; $b.Padding = '10,7'; $b.HorizontalContentAlignment = 'Left'; $b.Tag = $p.Cmd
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
        $rb.Style = $ui.Win.FindResource('Option'); $rb.GroupName = 'dns'; $rb.Tag = $k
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
    $ui.W.txtUpdDesc.Text = $(if ($ui.W.rbUpdSecurity.IsChecked) { T 'Recebe as correções de segurança (com 4 dias de folga) e só pega versão nova do Windows depois de um ano.' }
        elseif ($ui.W.rbUpdPause.IsChecked) { T 'Nada de atualização por 35 dias, o máximo que o Windows deixa. Bom antes de viagem, prova ou campeonato.' }
        else { T 'Do jeito que o Windows vem. Também desfaz o que a ferramenta tiver mudado aqui.' })
}

function Start-FriasSystemScan {
    $global:FriasUi.W.txtSysState.Text = T 'lendo…'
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
        'pause' { (T 'pausado até {0}') -f ([datetime]$u.Until).ToString('dd/MM/yyyy') }
        'security' { T 'hoje: só segurança' }
        default { T 'hoje: normal' }
    }
    # DNS
    $d = $S.Dns
    $name = if ($d.Provider -eq 'custom') { T 'personalizado' } else { T (Get-FriasDnsProviders)[$d.Provider].Name }
    $ui.W.txtDnsState.Text = (T 'hoje: {0}') -f $name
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
        [void]$head.Children.Add((New-FriasText $f.Name '#18181B' 13.5 'SemiBold'))
        $chip = switch ($st) {
            'on' { New-FriasChip (T 'ativo') '#16A34A' }
            'pending' { New-FriasChip (T 'reinicie para terminar') '#D97706' }
            'missing' { New-FriasChip (T 'não disponível nesta edição') '#71717A' }
            'unknown' { $null }
            default { New-FriasChip (T 'desligado') '#52525B' }
        }
        if ($chip) { [void]$head.Children.Add($chip) }
        [void]$sp.Children.Add($head)
        $dd = New-FriasText $f.Desc '#71717A' 12.5; $dd.Margin = '0,3,0,0'; [void]$sp.Children.Add($dd)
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
    if (@($S.Features | Where-Object State -eq 'unknown').Count) {
        $w = New-FriasText 'Sem admin não dá para ver nem mudar esses recursos. Abra a ferramenta como administrador.' '#B45309' 12.5; $w.Margin = '0,8,0,4'
        $ui.W.spFeatures.Children.Insert(0, $w)
    }
}
