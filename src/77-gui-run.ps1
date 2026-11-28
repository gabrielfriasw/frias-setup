# ---------------------------------------------------------------------------
# GUI: tela de instalação (etapas e apps andando) e tela de conclusão
# (o que deu certo, o que falhou, reiniciar e apps padrão).
# O worker grava o andamento em Sync.Steps e Sync.Items; o timer lê aqui.
# ---------------------------------------------------------------------------

function Get-FriasRunLook([string]$Status, [switch]$App) {
    switch ($Status) {
        'queue' { @{ G = '○'; C = '#8C8C8C'; T = $(if ($App) { T 'na fila' } else { T 'esperando' }) } }
        'running' { @{ G = '►'; C = '#215DC6'; T = T 'fazendo agora…' } }
        'installing' { @{ G = '►'; C = '#215DC6'; T = T 'instalando…' } }
        'ok' { @{ G = '✓'; C = '#21A121'; T = $(if ($App) { T 'instalado' } else { T 'pronto' }) } }
        'fail' { @{ G = '✗'; C = '#D22F1E'; T = T 'falhou' } }
        'skip' { @{ G = '–'; C = '#8C8C8C'; T = $(if ($App) { T 'já tinha' } else { T 'nada a fazer' }) } }
        'sim' { @{ G = '○'; C = '#8C8C8C'; T = T 'simulado' } }
        default { @{ G = '○'; C = '#8C8C8C'; T = '' } }
    }
}

function New-FriasRunRow([string]$Name, $IconSource, [double]$Width) {
    $g = New-Object System.Windows.Controls.Grid
    $g.Margin = '0,3,12,3'; if ($Width) { $g.Width = $Width }
    foreach ($w in '20', 'Auto', '*', 'Auto') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
    $mark = New-FriasText '○' '#8C8C8C' 13 'Bold'; $mark.VerticalAlignment = 'Center'
    [void]$g.Children.Add($mark)
    if ($IconSource) {
        $img = New-Object System.Windows.Controls.Image; $img.Source = $IconSource; $img.Width = 18; $img.Height = 18; $img.Margin = '0,0,6,0'
        [System.Windows.Controls.Grid]::SetColumn($img, 1); [void]$g.Children.Add($img)
    }
    $n = New-FriasText $Name '#000000' 12.5; $n.TextTrimming = 'CharacterEllipsis'; $n.TextWrapping = 'NoWrap'; $n.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($n, 2); [void]$g.Children.Add($n)
    $st = New-FriasText '' '#8C8C8C' 11.5; $st.Margin = '8,0,0,0'; $st.TextWrapping = 'NoWrap'; $st.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($st, 3); [void]$g.Children.Add($st)
    return @{ Row = $g; Mark = $mark; Status = $st; Last = ''; Name = $Name }
}

function Set-FriasRunRow($Row, [string]$Status, [switch]$App) {
    if ($Row.Last -eq $Status) { return }
    $Row.Last = $Status
    $l = Get-FriasRunLook $Status -App:$App
    $Row.Mark.Text = $l.G; $Row.Mark.Foreground = ConvertTo-FriasBrush $l.C
    $Row.Status.Text = $l.T; $Row.Status.Foreground = ConvertTo-FriasBrush $l.C
}

# Monta a tela. -AppsOnly: só a lista de apps (instalar/tentar de novo).
function Start-FriasRunView {
    param([string[]]$AppIds, [switch]$AppsOnly, [string]$Title)
    $ui = $global:FriasUi
    $ui.RunSteps = @{}; $ui.RunApps = @{}; $ui.RunActive = $true; $ui.RunAppIds = @($AppIds)
    $ui.W.spRunSteps.Children.Clear(); $ui.W.wpRunApps.Children.Clear()
    $ui.W.bdRunDone.Visibility = 'Collapsed'
    $ui.W.txtRunTitle.Text = $(if ($Title) { $Title } else { T 'Aplicando...' })
    $ui.W.txtRunSub.Text = T 'Pode deixar rodando. Dá para acompanhar cada etapa e cada app aqui.'; $ui.W.txtRunSub.Visibility = 'Visible'
    $ui.W.spRunSteps.Parent.Parent.Visibility = $(if ($AppsOnly) { 'Collapsed' } else { 'Visible' })
    if (-not $AppsOnly) {
        foreach ($s in Get-FriasRunSteps) {
            $r = New-FriasRunRow $s.Name $null 0
            [void]$ui.W.spRunSteps.Children.Add($r.Row); $ui.RunSteps[$s.Id] = $r
            Set-FriasRunRow $r 'queue'
        }
    }
    foreach ($id in $AppIds) {
        $t = $ui.AppTiles[$id]
        $src = if ($t -and $t.Img.Visibility -eq 'Visible') { $t.Img.Source } else { $null }
        $r = New-FriasRunRow $(if ($t) { $t.Name } else { $id }) $src 250
        [void]$ui.W.wpRunApps.Children.Add($r.Row); $ui.RunApps[$id] = $r
        Set-FriasRunRow $r 'queue' -App
    }
    if (-not $AppIds) { [void]$ui.W.wpRunApps.Children.Add((New-FriasText 'Nenhum app marcado.' '#8C8C8C' 12.5)) }
    $ui.W.txtRunAppsCount.Text = ''
    Show-FriasRunPage
}

function Show-FriasRunPage {
    $ui = $global:FriasUi
    foreach ($k in $ui.Pages.Keys) { $ui.W[$ui.Pages[$k]].Visibility = 'Collapsed'; $ui.W[$k].IsChecked = $false }
    $ui.W.navMaint.IsChecked = $false
    $ui.W.pageRun.Visibility = 'Visible'
    $ui.W.pageRun.ScrollToTop()
}

function Update-FriasRunView {
    $ui = $global:FriasUi
    if (-not $ui.RunActive) { return }
    $sync = $ui.Sync
    if ($sync.Steps) { foreach ($k in @($sync.Steps.Keys)) { if ($ui.RunSteps[$k]) { Set-FriasRunRow $ui.RunSteps[$k] $sync.Steps[$k] } } }
    if ($sync.Items) {
        foreach ($k in @($sync.Items.Keys)) { if ($ui.RunApps[$k]) { Set-FriasRunRow $ui.RunApps[$k] $sync.Items[$k] -App } }
        $done = @($ui.RunApps.Values | Where-Object { $_.Last -in 'ok', 'skip', 'fail', 'sim' }).Count
        if ($ui.RunApps.Count) { $ui.W.txtRunAppsCount.Text = (T '{0} de {1}') -f $done, $ui.RunApps.Count }
    }
}

# Conclusão: o que deu certo, o que falhou e o que fazer agora
function Show-FriasRunDone([bool]$Dry) {
    $ui = $global:FriasUi
    Update-FriasRunView
    $ui.RunActive = $false
    $sync = $ui.Sync
    $fails = @($ui.RunApps.Keys | Where-Object { $ui.RunApps[$_].Last -eq 'fail' })
    $okApps = @($ui.RunApps.Keys | Where-Object { $ui.RunApps[$_].Last -eq 'ok' })
    $stepFails = @($ui.RunSteps.Keys | Where-Object { $ui.RunSteps[$_].Last -eq 'fail' })
    # o que ficou "esperando" (cancelado no meio) vira pulado
    foreach ($r in @($ui.RunSteps.Values) + @($ui.RunApps.Values)) { if ($r.Last -in 'queue', 'running', 'installing') { Set-FriasRunRow $r 'skip' } }
    $ui.RunFails = $fails
    $ui.W.txtRunSub.Text = ''; $ui.W.txtRunSub.Visibility = 'Collapsed'
    if ($Dry) { foreach ($r in @($ui.RunSteps.Values)) { if ($r.Last -eq 'ok') { Set-FriasRunRow $r 'sim' } } }
    if ($Dry) {
        $ui.W.txtRunTitle.Text = T 'Teste concluído'
        $ui.W.txtRunDone.Text = T 'Modo teste: nada foi mudado no PC.'
        $ui.W.txtRunDoneSub.Text = T 'O Log mostra cada coisa que seria feita. Para aplicar de verdade, desligue o modo teste em Configurações.'
    } elseif ($sync.Cancel) {
        $ui.W.txtRunTitle.Text = T 'Parado no meio'
        $ui.W.txtRunDone.Text = T 'Você parou a execução. O que já foi feito ficou feito, e dá para desfazer em Desfazer.'
        $ui.W.txtRunDoneSub.Text = ''
    } elseif ($fails -or $stepFails) {
        $ui.W.txtRunTitle.Text = T 'Pronto, com alguns problemas'
        $ui.W.txtRunDone.Text = $(if ($fails) { (T '{0} app(s) instalado(s), {1} falharam: {2}.') -f $okApps.Count, $fails.Count, (($fails | ForEach-Object { $ui.RunApps[$_].Name }) -join ', ') } else { T 'Alguma etapa deu erro. O Log mostra o motivo.' })
        $ui.W.txtRunDoneSub.Text = T 'Às vezes é só a internet ou o instalador do fabricante fora do ar. Tente de novo; se continuar, o Log mostra o erro.'
    } else {
        $ui.W.txtRunTitle.Text = T 'Pronto!'
        $ui.W.txtRunDone.Text = $(if ($ui.RunApps.Count) { (T 'Tudo certo: {0} app(s) instalado(s).') -f $okApps.Count } else { T 'Tudo certo.' })
        $ui.W.txtRunDoneSub.Text = T 'O que foi mudado está em Desfazer, com o valor de antes guardado.'
    }
    if ($sync.NeedsRestart -and -not $Dry) {
        $ui.W.txtRunDoneSub.Text = ("$($ui.W.txtRunDoneSub.Text) " + ((T 'Falta reiniciar para terminar ({0}).') -f (@($sync.RestartWhy) -join ', '))).Trim()
    }
    $ui.W.btnRunRestart.Visibility = $(if ($sync.NeedsRestart -and -not $Dry) { 'Visible' } else { 'Collapsed' })
    $ui.W.btnRunRetry.Visibility = $(if ($fails -and -not $Dry) { 'Visible' } else { 'Collapsed' })
    $ui.W.btnRunDefaults.Visibility = $(if ($okApps -and -not $Dry) { 'Visible' } else { 'Collapsed' })
    $ui.W.bdRunDone.Visibility = 'Visible'
    $ui.W.pageRun.ScrollToTop()
}
