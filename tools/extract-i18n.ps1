# Junta todos os textos em português do código (src/*.ps1) e do XAML em
# tools/i18n-pt.json. Textos com variáveis ("já instalado: $nome") viram
# padrões ("já instalado: {0}"). Depois: traduza para tools/i18n-en.json e
# rode tools/build-i18n.ps1.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$src = Join-Path $root 'src'
$skipFiles = '06-i18n-en.ps1', '07-icons-data.ps1', '21-app-data.ps1'
$ptWords = '\b(de|do|da|dos|das|para|com|sem|não|nao|já|só|um|uma|os|as|no|na|nos|nas|ou|que|se|mais|seu|sua|até|ao|aos|pelo|pela|este|esta|isso|quando|depois|antes|agora|aqui|tudo|nada|cada|ligar|desligar|desfazer|instalar|apps?|arquivos?|pasta|disco|rede|tela|ícones?)\b'
$set = New-Object 'System.Collections.Generic.HashSet[string]'

function Test-Pt([string]$s) {
    if (-not $s -or $s.Length -lt 2 -or $s.Length -gt 600) { return $false }
    if (($s.Split([char]124).Count) -gt 3) { return $false }   # linhas de tabela
    if ($s -match '^(HK(LM|CU)|[A-Z]:\\|https?://|\$|-|\.|/|\\)') { return $false }
    if ($s -match '^[\w\.\-]+$' -and $s -notmatch '[áàâãéêíóôõúç]') { return $false }   # ids, nomes de chaves
    $letters = ($s -replace '\{\d\}', '' -replace '[^\p{L}]', '').Length
    if ($letters -lt 3) { return $false }
    return ($s -match '[áàâãéêíóôõúçÁÉÍÓÚÇ]' -or $s -match $ptWords)
}

foreach ($f in Get-ChildItem $src -Filter *.ps1 | Where-Object { $skipFiles -notcontains $_.Name }) {
    $tokens = $null; $errs = $null
    $ast = [Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8), [ref]$tokens, [ref]$errs)
    foreach ($n in $ast.FindAll({ param($x) $x -is [Management.Automation.Language.StringConstantExpressionAst] -or $x -is [Management.Automation.Language.ExpandableStringExpressionAst] }, $true)) {
        if ($n -is [Management.Automation.Language.StringConstantExpressionAst] -and $n.Parent -is [Management.Automation.Language.ExpandableStringExpressionAst]) { continue }
        $v = $n.Value
        if ($n -is [Management.Automation.Language.ExpandableStringExpressionAst]) {
            # troca cada $var / $(...) por {n}, na ordem
            $text = $n.Extent.Text
            if ($text.StartsWith('@"')) { continue }
            $inner = $text.Substring(1, $text.Length - 2)
            $i = 0
            $parts = New-Object System.Text.StringBuilder
            $pos = 0
            foreach ($e in ($n.NestedExpressions | Sort-Object { $_.Extent.StartOffset })) {
                $start = $e.Extent.StartOffset - $n.Extent.StartOffset - 1
                if ($start -lt $pos) { continue }
                [void]$parts.Append($inner.Substring($pos, $start - $pos)); [void]$parts.Append("{$i}"); $i++
                $pos = $start + $e.Extent.Text.Length
            }
            [void]$parts.Append($inner.Substring($pos))
            $v = $parts.ToString() -replace '`n', "`n" -replace '`r', '' -replace '`t', "`t" -replace '``', '`' -replace '`"', '"' -replace '`\$', '$'
        }
        if ($v -like '*<Window*') {
            # o XAML: só os atributos de texto
            $xml = [xml]$v
            foreach ($node in $xml.SelectNodes('//*')) {
                foreach ($a in @($node.Attributes)) { if ($a.LocalName -in 'Text', 'Content', 'ToolTip', 'Title' -and $a.Value -match '\p{L}{2}' -and $a.Value -notmatch '^\{') { [void]$set.Add($a.Value) } }
            }
            continue
        }
        # texto em campo de nome/descrição ou passado para funções de texto: entra mesmo sem acento
        $forced = $false
        $par = $n.Parent
        if ($par -is [Management.Automation.Language.CommandExpressionAst]) { $par = $par.Parent }
        if ($par -is [Management.Automation.Language.PipelineAst]) { $par = $par.Parent }
        if ($par -is [Management.Automation.Language.HashtableAst]) {
            foreach ($kv in $par.KeyValuePairs) { if ($kv.Item2.Extent.Text -eq $n.Extent.Text -or $kv.Item2.Extent.StartOffset -le $n.Extent.StartOffset -and $kv.Item2.Extent.EndOffset -ge $n.Extent.EndOffset) { if ("$($kv.Item1.Extent.Text)" -in "Name", "Title", "Desc", "Restart", "Note", "FixLabel") { $forced = $true } } }
        }
        $cmd = $n.Parent; while ($cmd -and -not ($cmd -is [Management.Automation.Language.CommandAst])) { if ($cmd -is [Management.Automation.Language.StatementBlockAst]) { $cmd = $null; break }; $cmd = $cmd.Parent }
        if ($cmd -and "$($cmd.GetCommandName())" -in "T", "Convert-FriasText", "New-FriasText", "New-FriasChip", "Show-FriasDialog", "Write-FriasLog", "New-FriasCheck", "New-FriasSmallCheck") { $forced = $true }
        foreach ($line in ($v -split "`r?`n")) {
            $t = $line.Trim()
            if ((Test-Pt $t) -or ($forced -and $t -match "\p{L}{3}" -and $t -notmatch "^[\w\.\-]+\.[\w\.\-]+$" -and ($t.Split([char]124).Count) -le 3)) { [void]$set.Add($t) }
        }
        if ($v -match "`n" -and (Test-Pt $v)) { }   # textos de várias linhas são traduzidos linha a linha
    }
}
foreach ($x in "Desenvolvimento", "Ferramentas Microsoft", "Comunicação", "Multimídia", "Utilitários", "Criação", "{0} limpeza", "{0} limpezas", "{0} tweak", "{0} tweaks", "Seguro", "Agressivo", "Navegadores", "Jogos", "Documentos e PDF", "Ferramentas pro", "Self-hosted e streaming", "Todos", "Kits", "Básico", "Estudante", "Escritório", "Streamer", "Dev web", "Privacidade", "Essencial", "Do zero", "Disco", "Memória", "Segurança", "Navegador", "Sistema", "CONFIGURAR", "ACOMPANHAR", "Pessoas", "Mapas", "Dicas", "Clima (Bing Weather)", "Filmes e TV", "Obter Ajuda", "Ativar", "Desativar", "Rodar", "Pronto.", "Cancelado.", "Simular", "Aplicar", "Importar perfil", "Exportar perfil", "Padrão", "Trocar", "Ok", "Confirmar", "Cancelar", "Fechar") { [void]$set.Add($x) }
$list = @($set | Sort-Object)
$out = Join-Path $PSScriptRoot 'i18n-pt.json'
ConvertTo-Json -InputObject $list | Set-Content $out -Encoding UTF8
Write-Host "$($list.Count) textos -> $out"
