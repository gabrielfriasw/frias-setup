<#
  Frias.dev PC Setup
  Setup e otimização do Windows 11 com GUI: apps via winget, tweaks em níveis,
  remoção de bloatware, perfil de dev, dry-run, relatório antes/depois e desfazer.

  Uso rápido (admin):  irm frias.dev/setup | iex
  Uso local:           powershell -ExecutionPolicy Bypass -File .\frias-setup.ps1 [-DryRun] [-Preset dev]

  Parâmetros:
    -Preset <essencial|dev|gamer|criador>  pré-seleciona um perfil embutido
    -Config <arquivo|código|link>      abre com um perfil marcado (arquivo .json, código fs1.… ou link)
    -Run                               aplica sem abrir a GUI (usa -Preset/-Config)
    -DryRun                            só simula e mostra o que faria
    -Export <arquivo.json>             exporta o perfil escolhido e sai
    -Undo <id|all>                     desfaz um tweak (ou todos) pelo journal
    -Report                            mostra o snapshot atual vs. a linha de base e sai
    -NoElevate                         não pede admin (útil para dry-run e testes)
    -ContinueWithoutRestorePoint       aplica mesmo se o ponto de restauração falhar
    -PackageManager <winget|choco|auto> como instalar os apps (padrão: o do perfil, ou auto)
    -Diagnose                          diagnóstico de desempenho (só leitura) e sai
    -Focus <on|off>                    liga/desliga o Modo Foco (fecha WSL, Docker e apps de fundo)
    -PostReboot                        uso interno: medição agendada depois do reinício
    -Lang <pt|en>                      idioma (padrão: o último escolhido, ou o do Windows)
#>
param(
    [string]$Preset,
    [string]$Config,
    [switch]$Run,
    [switch]$DryRun,
    [string]$Export,
    [string]$Undo,
    [switch]$Report,
    [switch]$NoElevate,
    [switch]$ContinueWithoutRestorePoint,
    [ValidateSet('winget', 'choco', 'auto')][string]$PackageManager,
    [switch]$Diagnose,
    [ValidateSet('on', 'off')][string]$Focus,
    [switch]$PostReboot,
    [ValidateSet('pt', 'en')][string]$Lang
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Off

$global:FriasCtx = @{
    Version       = '__FRIAS_VERSION__'
    BootstrapUrl  = 'https://frias.dev/setup'
    ProfileBaseUrl = 'https://frias.dev/p/'
    StateDir      = Join-Path $env:ProgramData 'FriasSetup'
    DryRun        = [bool]$DryRun
    IsAdmin       = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    Sync          = $null     # hashtable sincronizada com a GUI (log/progresso)
    Journal       = $null     # entradas de undo do tweak em andamento
    JournalId     = $null
    LogFile       = $null
    ScriptPath    = $PSCommandPath   # vazio quando veio por "irm | iex"
    Lang          = 'pt'
}
