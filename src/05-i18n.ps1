# ---------------------------------------------------------------------------
# Idioma (pt-BR / English).
# O texto de referência fica em português no próprio código. Em inglês, T
# procura a tradução no dicionário Get-FriasEnStrings (06-i18n-en.ps1); se não
# achar, devolve o original. Uso: T 'texto' ou T 'já instalado: {0}' $nome
# ---------------------------------------------------------------------------

function T {
    param([string]$Text)
    $out = $Text
    if ($global:FriasCtx.Lang -eq 'en' -and $Text) {
        if (-not $global:FriasEnCache) { $global:FriasEnCache = Get-FriasEnStrings }
        $e = $global:FriasEnCache[$Text]
        if ($e) { $out = $e }
    }
    if ($args.Count) { try { return ($out -f $args) } catch { return $out } }
    return $out
}

# Como T, mas também traduz texto montado com variáveis (log, diagnóstico,
# diálogos): chaves com {0}, {1}... viram padrões. Ex.: a chave
# 'já está ok: {0}' traduz 'já está ok: HKCU:\...\X'.
function Convert-FriasText {
    param([string]$Text)
    if ($global:FriasCtx.Lang -ne 'en' -or -not $Text) { return $Text }
    if (-not $global:FriasEnCache) { $global:FriasEnCache = Get-FriasEnStrings }
    $e = $global:FriasEnCache[$Text]
    if ($e) { return $e }
    $tr = $Text.Trim()
    if ($tr -ne $Text -and $global:FriasEnCache[$tr]) { return $Text.Replace($tr, $global:FriasEnCache[$tr]) }
    if (-not $global:FriasEnPatterns) {
        $global:FriasEnPatterns = @(foreach ($k in ($global:FriasEnCache.Keys | Where-Object { $_ -match '\{\d(:[^}]*)?\}' } | Sort-Object Length -Descending)) {
                # {0} e {0:N1} viram grupos; cada marcador só uma vez por padrão
                $rx = '^' + ([regex]::Escape($k) -replace '\\\{(\d)(?::[^}]*)?\}', '(?<p$1>.*?)') + '$'
                [pscustomobject]@{ Rx = New-Object regex($rx, 'Singleline'); En = $global:FriasEnCache[$k] }
            })
    }
    foreach ($p in $global:FriasEnPatterns) {
        $m = $p.Rx.Match($Text)
        if ($m.Success) {
            $out = $p.En
            for ($i = 0; $i -lt 10; $i++) {
                $g = $m.Groups["p$i"]
                if (-not $g.Success) { continue }
                $val = Convert-FriasText $g.Value
                # troca {i} e {i:formato} pelo valor já formatado
                $out = [regex]::Replace($out, "\{$i(:[^}]*)?\}", $val.Replace('$', '$$'))
            }
            return $out
        }
    }
    return $Text
}

function Get-FriasSettingsPath { Join-Path $global:FriasCtx.StateDir 'settings.json' }

function Get-FriasSetting([string]$Name) {
    $p = Get-FriasSettingsPath
    if (Test-Path $p) { try { return (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json).$Name } catch { } }
    return $null
}

function Set-FriasSetting([string]$Name, $Value) {
    $p = Get-FriasSettingsPath
    $o = @{}
    if (Test-Path $p) { try { (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $o[$_.Name] = $_.Value } } catch { } }
    $o[$Name] = $Value
    $dir = Split-Path $p
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $o | ConvertTo-Json | Set-Content -LiteralPath $p -Encoding UTF8
}

# Ordem: parâmetro -Lang > escolha salva > idioma do Windows
function Resolve-FriasLang([string]$Requested) {
    if ($Requested -in 'pt', 'en') { return $Requested }
    $saved = Get-FriasSetting 'lang'
    if ($saved -in 'pt', 'en') { return $saved }
    if ((Get-UICulture).Name -like 'pt*') { return 'pt' }
    return 'en'
}
