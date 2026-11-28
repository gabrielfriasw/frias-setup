# ---------------------------------------------------------------------------
# Ícones da interface (Tango, estilo dos anos 2000). Os PNG ficam em base64
# em 07-icons-data.ps1; aqui viram imagens do WPF, com cache.
# ---------------------------------------------------------------------------

function Get-FriasIcon([string]$Name, [int]$Size = 16) {
    if (-not $global:FriasIconCache) { $global:FriasIconCache = @{} }
    $key = "$Name/$Size"
    if ($global:FriasIconCache.ContainsKey($key)) { return $global:FriasIconCache[$key] }
    if (-not $global:FriasIconB64) { $global:FriasIconB64 = Get-FriasIconData }
    $b64 = $global:FriasIconB64[$key]
    if (-not $b64) { return $null }
    $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
    $bmp.BeginInit()
    $bmp.StreamSource = New-Object IO.MemoryStream(, [Convert]::FromBase64String($b64))
    $bmp.CacheOption = 'OnLoad'
    $bmp.EndInit(); $bmp.Freeze()
    $global:FriasIconCache[$key] = $bmp
    return $bmp
}

# Image pronto para pôr na tela (nítido: tamanho nativo do PNG)
function New-FriasIconImage([string]$Name, [int]$Size = 16) {
    $img = New-Object System.Windows.Controls.Image
    $img.Source = Get-FriasIcon $Name $Size
    $img.Width = $Size; $img.Height = $Size
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'NearestNeighbor')
    return $img
}

# Título com ícone na frente (para seções montadas por código)
function New-FriasIconHeading([string]$Text, [string]$Icon, [int]$Size = 22, [string]$Color = '#215DC6', [double]$FontSize = 14) {
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Orientation = 'Horizontal'
    if ($Icon) { $i = New-FriasIconImage $Icon $Size; $i.Margin = '0,0,8,0'; $i.VerticalAlignment = 'Center'; [void]$sp.Children.Add($i) }
    $t = New-FriasText $Text $Color $FontSize 'Bold'
    $t.FontFamily = 'Trebuchet MS'; $t.VerticalAlignment = 'Center'; $t.TextWrapping = 'NoWrap'
    [void]$sp.Children.Add($t)
    return $sp
}

# Ícones dos títulos fixos do XAML (H1 de cada tela e H2 das seções).
# A chave é o texto em português; em inglês compara com a tradução.
function Get-FriasHeadingIcons {
    [ordered]@{
        'Apps' = 'package-x-generic'; 'Ajustes' = 'preferences-system'; 'Apps de fábrica' = 'user-trash-full'
        'Inicialização' = 'preferences-system-session'; 'Sistema' = 'computer'; 'Pra dev' = 'utilities-terminal'
        'Diagnóstico' = 'utilities-system-monitor'; 'Antes e depois' = 'x-office-presentation'; 'Desfazer' = 'edit-undo'
        'Log' = 'text-x-generic'; 'Configurações' = 'preferences-desktop'
        'Esse PC agora' = 'computer'; 'Compartilhar o setup' = 'network-workgroup'; 'Kits prontos' = 'package-x-generic'
        'Com o que você programa?' = 'applications-development'; 'Limpeza' = 'edit-clear'
        'Pastas que o antivírus ignora' = 'folder'; 'Discos do Docker e do WSL' = 'drive-harddisk'
        'Windows Update' = 'system-software-update'; 'DNS' = 'network-server'; 'Reparos' = 'applications-system'
        'Recursos do Windows' = 'system-installer'; 'Atalhos do Windows' = 'folder'; 'Os de sempre' = 'user-trash-full'
        'Outros apps da Store nesse PC' = 'package-x-generic'; 'Nunca remover' = 'emblem-readonly'; 'Detalhes' = 'text-x-generic'
        'Instalar apps com' = 'package-x-generic'; 'Onde ficam os arquivos' = 'folder-open'
    }
}

function Add-FriasHeadingIcons($Root) {
    $map = @{}
    foreach ($k in (Get-FriasHeadingIcons).GetEnumerator()) { $map[(T $k.Key)] = $k.Value }
    $h1 = $global:FriasUi.Win.FindResource('H1'); $h2 = $global:FriasUi.Win.FindResource('H2')
    $stack = New-Object System.Collections.Stack
    $stack.Push($Root)
    while ($stack.Count) {
        $o = $stack.Pop()
        if ($o -is [System.Windows.Controls.TextBlock] -and ($o.Style -eq $h1 -or $o.Style -eq $h2) -and $map.ContainsKey($o.Text) -and -not $o.Name) {
            $size = if ($o.Style -eq $h1) { 32 } else { 22 }
            $img = New-FriasIconImage $map[$o.Text] $size
            $img.Margin = $(if ($size -eq 32) { '0,0,10,-6' } else { '0,0,7,-4' })
            $c = New-Object System.Windows.Documents.InlineUIContainer($img)
            $c.BaselineAlignment = 'Bottom'
            $o.Inlines.InsertBefore($o.Inlines.FirstInline, $c)
            continue
        }
        if ($o -is [System.Windows.DependencyObject]) {
            foreach ($ch in [System.Windows.LogicalTreeHelper]::GetChildren($o)) { if ($ch -is [System.Windows.DependencyObject]) { $stack.Push($ch) } }
        }
    }
}
