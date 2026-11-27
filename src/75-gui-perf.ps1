# ---------------------------------------------------------------------------
# GUI: tela de Diagnóstico e card do Modo Foco (usados por 80-gui.ps1).
# ---------------------------------------------------------------------------

function Get-FriasStatusColor([string]$Status) {
    @{ ok = '#22C55E'; warn = '#F59E0B'; bad = '#EF4444'; info = '#60A5FA' }[$Status]
}

function New-FriasDiagRow($Check, [switch]$Compact) {
    $ui = $global:FriasUi
    $g = New-Object System.Windows.Controls.Grid
    $g.Margin = $(if ($Compact) { '0,9' } else { '0,14' })
    foreach ($w in 'Auto', '*', 'Auto') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }

    $dot = New-Object System.Windows.Shapes.Ellipse
    $dot.Width = 8; $dot.Height = 8; $dot.Margin = '0,6,14,0'; $dot.VerticalAlignment = 'Top'
    $dot.Fill = ConvertTo-FriasBrush (Get-FriasStatusColor $Check.Status)
    [void]$g.Children.Add($dot)

    $mid = New-Object System.Windows.Controls.StackPanel
    [System.Windows.Controls.Grid]::SetColumn($mid, 1)
    $head = New-Object System.Windows.Controls.WrapPanel
    [void]$head.Children.Add((New-FriasText $Check.Title '#F4F4F5' 13.5 'SemiBold'))
    $v = New-FriasText $Check.Value '#A1A1AA' 12.5; $v.Margin = '10,1,0,0'; $v.TextWrapping = 'NoWrap'
    [void]$head.Children.Add($v)
    [void]$mid.Children.Add($head)
    if (-not $Compact -and $Check.Detail) { $d = New-FriasText $Check.Detail '#8A8A96' 12.5; $d.Margin = '0,4,0,0'; [void]$mid.Children.Add($d) }
    [void]$g.Children.Add($mid)

    if ($Check.FixKind) {
        $b = New-Object System.Windows.Controls.Button
        $b.Content = $Check.FixLabel; $b.Tag = $Check; $b.Padding = '12,5'; $b.Margin = '16,0,0,0'; $b.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($b, 2)
        if ($Check.FixKind -eq 'tweak' -and $ui.TweakChecks[$Check.FixArg] -and $ui.TweakChecks[$Check.FixArg].IsChecked) { $b.Content = 'Marcado ✓'; $b.IsEnabled = $false }
        $b.Add_Click({
                param($s)
                $c = $s.Tag; $ui = $global:FriasUi
                switch ($c.FixKind) {
                    'tweak' {
                        $cb = $ui.TweakChecks[$c.FixArg]
                        if ($cb) { $cb.IsChecked = $true; $s.Content = 'Marcado ✓'; $s.IsEnabled = $false; $ui.W.txtStatus.Text = "Tweak marcado na tela Tweaks. Clique em $($ui.W.txtApply.Text) quando quiser." }
                    }
                    'nav' { & $global:FriasGoTo $c.FixArg }
                    'open' { try { Start-Process $c.FixArg } catch { $ui.W.txtStatus.Text = "Não deu para abrir: $($c.FixArg)" } }
                }
            })
        [void]$g.Children.Add($b)
    }
    return $g
}

function Build-FriasDiag($Checks) {
    $ui = $global:FriasUi
    $ui.W.spDiag.Children.Clear(); $ui.W.wpDiagSummary.Children.Clear()
    $labels = @{ bad = @('problema', 'problemas'); warn = @('ponto de atenção', 'pontos de atenção'); info = @('dica', 'dicas'); ok = @('ok', 'ok') }
    $first = $true
    foreach ($s in 'bad', 'warn', 'info', 'ok') {
        $n = @($Checks | Where-Object Status -eq $s).Count
        if (-not $n) { continue }
        $chip = New-FriasChip ("{0} {1}" -f $n, (T $labels[$s][[int]($n -gt 1)])) (Get-FriasStatusColor $s)
        if ($first) { $chip.Margin = '0'; $first = $false }
        [void]$ui.W.wpDiagSummary.Children.Add($chip)
    }

    $order = @{ bad = 0; warn = 1; info = 2 }
    $att = @($Checks | Where-Object Status -ne 'ok' | Sort-Object { $order[$_.Status] })
    $card = New-FriasCardBorder; $card.Padding = '22,16,22,8'
    $sp = New-Object System.Windows.Controls.StackPanel
    $h = New-FriasText $(if ($att) { 'Vale a pena olhar' } else { 'Nada para corrigir' }) '#FAFAFA' 15 'SemiBold'; $h.Margin = '0,0,0,4'
    [void]$sp.Children.Add($h)
    if (-not $att) { $e = New-FriasText 'Tudo que dá para medir daqui está em ordem.'; $e.Margin = '0,0,0,10'; [void]$sp.Children.Add($e) }
    $i = 0
    foreach ($c in $att) { if ($i++) { [void]$sp.Children.Add((New-FriasDivider)) }; [void]$sp.Children.Add((New-FriasDiagRow $c)) }
    $card.Child = $sp
    [void]$ui.W.spDiag.Children.Add($card)

    $ok = @($Checks | Where-Object Status -eq 'ok')
    if ($ok) {
        $card2 = New-FriasCardBorder; $card2.Padding = '22,16,22,8'
        $sp2 = New-Object System.Windows.Controls.StackPanel
        $h2 = New-FriasText 'Em ordem' '#FAFAFA' 15 'SemiBold'; $h2.Margin = '0,0,0,4'
        [void]$sp2.Children.Add($h2)
        $i = 0
        foreach ($c in $ok) { if ($i++) { [void]$sp2.Children.Add((New-FriasDivider)) }; [void]$sp2.Children.Add((New-FriasDiagRow $c -Compact)) }
        $card2.Child = $sp2
        [void]$ui.W.spDiag.Children.Add($card2)
    }

    $n = @($Checks | Where-Object { $_.Status -in 'bad', 'warn' }).Count
    $ui.W.btnHomeDiag.Visibility = 'Visible'
    $ui.W.btnHomeDiag.Content = $(if ($n -eq 1) { T 'Diagnóstico: 1 ponto de atenção  →' } elseif ($n) { (T 'Diagnóstico: {0} pontos de atenção  →') -f $n } else { T 'Diagnóstico: tudo em ordem  →' })
}

function Build-FriasFocusOpts {
    $ui = $global:FriasUi
    $ui.W.wpFocusOpts.Children.Clear(); $ui.FocusChecks = @{}
    foreach ($o in Get-FriasFocusCatalog) {
        $cb = New-FriasSmallCheck $o.Name $o.Id $null
        $cb.Width = 290; $cb.ToolTip = $o.Desc; $cb.IsChecked = [bool]$o.Default
        [void]$ui.W.wpFocusOpts.Children.Add($cb)
        $ui.FocusChecks[$o.Id] = $cb
    }
}

function Update-FriasFocusUi($State) {
    $ui = $global:FriasUi
    $on = [bool]$State
    $ui.W.chkFocus.IsChecked = $on
    foreach ($cb in $ui.FocusChecks.Values) { $cb.IsEnabled = -not $on }
    if ($on) {
        $since = try { ([datetime]$State.Started).ToString('HH:mm') } catch { '?' }
        $ui.W.txtFocusTitle.Text = T 'Modo Foco ligado'
        $ui.W.txtFocusSub.Text = ((T 'Desde as {0} · ~{1:N1} GB de RAM liberados. Desligue para reabrir tudo e voltar o plano de energia.') -f $since, ([double]$State.FreedMB / 1024))
        $ui.W.txtFocusSub.Foreground = ConvertTo-FriasBrush '#4ADE80'
    } else {
        $ui.W.txtFocusTitle.Text = T 'Liberar o PC para jogar ou renderizar'
        $ui.W.txtFocusSub.Text = T 'Temporário: ao desligar, tudo volta como estava. Não precisa reiniciar.'
        $ui.W.txtFocusSub.Foreground = ConvertTo-FriasBrush '#8A8A96'
    }
}
