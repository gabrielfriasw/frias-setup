# Gera src/06-i18n-en.ps1 a partir de tools/i18n-en.json ({ "texto pt": "english text" }).
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
# ConvertFrom-Json do PS 5.1 recusa chaves que só mudam maiúsculas ("CONFIGURAR" e "Configurar");
# o serializer do .NET aceita e devolve um dicionário que diferencia maiúsculas.
Add-Type -AssemblyName System.Web.Extensions
$ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$ser.MaxJsonLength = 67108864
$json = $ser.DeserializeObject([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'i18n-en.json'), [Text.Encoding]::UTF8))

$q = { param($s) "'" + ($s -replace "'", "''") + "'" }
$sb = New-Object Text.StringBuilder
[void]$sb.AppendLine('# Dicionário pt-BR -> English. GERADO por tools/build-i18n.ps1 a partir de')
[void]$sb.AppendLine('# tools/i18n-en.json: edite o JSON, não este arquivo.')
[void]$sb.AppendLine('function Get-FriasEnStrings {')
[void]$sb.AppendLine('    $h = New-Object System.Collections.Hashtable   # diferencia maiúsculas')
$n = 0; $skipped = 0
foreach ($k in @($json.Keys)) {
    $v = "$($json[$k])"
    # padrões genéricos demais ("{0} {1}") traduziriam pedaços aleatórios
    if (-not $v -or ($k -replace '\{\d[^}]*\}', '' -replace '[^\p{L}]', '').Length -lt 3) { $skipped++; continue }
    [void]$sb.AppendLine("    `$h[$(& $q $k)] = $(& $q $v)")
    $n++
}
[void]$sb.AppendLine('    $h')
[void]$sb.AppendLine('}')
$out = Join-Path $root 'src\06-i18n-en.ps1'
[IO.File]::WriteAllText($out, $sb.ToString(), (New-Object Text.UTF8Encoding $false))
Write-Host "$n traduções -> $out ($skipped ignoradas)"
