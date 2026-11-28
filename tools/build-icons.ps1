# Gera src/07-icons-data.ps1 com os ícones de assets/tango (PNG 16/22/32) em base64,
# para o script continuar sendo um arquivo só. Ícones: Tango Icon Library 0.8.90
# (domínio público, ver assets/tango/COPYING).
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$dir = Join-Path $root 'assets\tango'
$sb = New-Object Text.StringBuilder
[void]$sb.AppendLine('# Ícones (Tango Icon Library 0.8.90, domínio público). GERADO por tools/build-icons.ps1.')
[void]$sb.AppendLine('function Get-FriasIconData {')
[void]$sb.AppendLine('    $h = @{}')
$n = 0
foreach ($sz in '16', '22', '32') {
    foreach ($f in Get-ChildItem (Join-Path $dir "${sz}x$sz") -Filter *.png | Sort-Object Name) {
        $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($f.FullName))
        [void]$sb.AppendLine("    `$h['$($f.BaseName)/$sz'] = '$b64'")
        $n++
    }
}
[void]$sb.AppendLine('    $h')
[void]$sb.AppendLine('}')
$out = Join-Path $root 'src\07-icons-data.ps1'
[IO.File]::WriteAllText($out, $sb.ToString(), (New-Object Text.UTF8Encoding $true))
Write-Host "$n ícones -> $out"
