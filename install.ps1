# Frias.dev PC Setup - bootstrap
# Este e o arquivo servido em https://frias.dev/setup (uso: irm frias.dev/setup | iex).
# Ele baixa o script completo como bytes (para nao estragar os acentos),
# salva com BOM e abre como administrador.
# Mantido em ASCII puro de proposito.

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$urls = @(
    'https://frias.dev/setup/frias-setup.ps1',
    'https://raw.githubusercontent.com/gabrielfriasw/friasdev/main/setup/frias-setup.ps1'
)
$dir = Join-Path $env:TEMP 'FriasSetup'
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$file = Join-Path $dir 'frias-setup.ps1'

$bytes = $null
foreach ($u in $urls) {
    try { $bytes = (New-Object Net.WebClient).DownloadData($u); if ($bytes.Length -gt 10000) { break } } catch { $bytes = $null }
}
if (-not $bytes) { Write-Host 'Nao consegui baixar o Frias.dev PC Setup. Verifique a internet.' -ForegroundColor Red; return }

$text = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF)
[IO.File]::WriteAllText($file, $text, (New-Object Text.UTF8Encoding $true))

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$argLine = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$file`""
if ($isAdmin) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File $file
} else {
    Write-Host 'Abrindo o Frias.dev PC Setup como administrador...' -ForegroundColor Cyan
    Start-Process powershell.exe -ArgumentList $argLine -Verb RunAs
}
