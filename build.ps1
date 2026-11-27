# Junta setup/src/*.ps1 (em ordem) num único setup/frias-setup.ps1 com BOM,
# para rodar com -File ou ser baixado pelo install.ps1.
param([string]$Version = (Get-Date -Format 'yyyy.MM.dd'))

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$out = Join-Path $root 'frias-setup.ps1'
$parts = Get-ChildItem (Join-Path $root 'src') -Filter *.ps1 | Sort-Object Name

$sb = New-Object Text.StringBuilder
foreach ($p in $parts) {
    $text = [IO.File]::ReadAllText($p.FullName, [Text.Encoding]::UTF8).TrimStart([char]0xFEFF)
    if ($p.Name -ne $parts[0].Name) { [void]$sb.AppendLine("#region $($p.Name)") }
    [void]$sb.AppendLine($text.TrimEnd())
    if ($p.Name -ne $parts[0].Name) { [void]$sb.AppendLine("#endregion") }
    [void]$sb.AppendLine()
}
$final = $sb.ToString().Replace('__FRIAS_VERSION__', $Version) -replace "`r?`n", "`r`n"

# confere sintaxe antes de gravar
$errors = $null
[void][Management.Automation.Language.Parser]::ParseInput($final, [ref]$null, [ref]$errors)
if ($errors) {
    $errors | ForEach-Object { Write-Host ("{0}:{1} {2}" -f $_.Extent.StartLineNumber, $_.Extent.StartColumnNumber, $_.Message) -ForegroundColor Red }
    throw "Build falhou: $($errors.Count) erro(s) de sintaxe."
}
[IO.File]::WriteAllText($out, $final, (New-Object Text.UTF8Encoding $true))
Write-Host ("OK: {0} ({1:N0} linhas, versão {2})" -f $out, ($final -split "`n").Count, $Version) -ForegroundColor Green
