# ---------------------------------------------------------------------------
# Hardware de quem joga: placa de vídeo e driver certo, monitores (Hz e em
# qual saída estão ligados), pacote de runtimes e ativação do Windows.
# Tudo só leitura. Quem aplica é o fluxo normal (Apps, Ajustes...).
# ---------------------------------------------------------------------------

# IDs do pacote "pra jogo abrir": tudo que jogo antigo e mod costumam pedir
function Get-FriasRuntimeIds {
    @(foreach ($y in '2005', '2008', '2010', '2012', '2013', '2015+') { "Microsoft.VCRedist.$y.x86"; "Microsoft.VCRedist.$y.x64" }) +
    @('Microsoft.DirectX', 'Microsoft.XNARedist', 'CreativeTechnology.OpenAL', 'Microsoft.DotNet.DesktopRuntime.8', 'Microsoft.DotNet.DesktopRuntime.10')
}

# O que falta do pacote (olhando registro e arquivos, sem chamar o winget)
function Get-FriasRuntimesMissing {
    $miss = @()
    foreach ($arch in 'x64', 'x86') {
        $k = if ($arch -eq 'x64') { 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64' } else { 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x86' }
        if ([int](Get-FriasReg $k 'Installed') -ne 1) { $miss += "Visual C++ 2015-2022 ($arch)" }
    }
    if (-not (Test-Path (Join-Path $env:SystemRoot 'System32\d3dx9_43.dll'))) { $miss += 'DirectX 9' }
    if (-not (Test-Path 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\XNA\Framework\v4.0')) { $miss += 'XNA 4.0' }
    if (-not (Test-Path (Join-Path $env:SystemRoot 'System32\OpenAL32.dll'))) { $miss += 'OpenAL' }
    return $miss
}

function Test-FriasLaptop {
    if (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) { return $true }
    $ch = @((Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue).ChassisTypes)
    return [bool]@($ch | Where-Object { $_ -in 8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32 }).Count
}

function Get-FriasGpuInfo {
    @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch 'Remote|Virtual|Hyper-V|Parsec|Citrix|DisplayLink|Meta Virtual|Mirage|Indirect|VMware|VirtualBox|QXL' } | ForEach-Object {
            $n = "$($_.Name)"
            $vendor = if ($n -match 'NVIDIA') { 'nvidia' } elseif ($n -match 'AMD|Radeon') { 'amd' } elseif ($n -match 'Intel') { 'intel' } elseif ($n -match 'Basic Display|Básico') { 'none' } else { 'other' }
            $integrated = ($vendor -eq 'intel' -and $n -notmatch 'Arc') -or ($vendor -eq 'amd' -and $n -match 'Radeon\(TM\) Graphics|Radeon Graphics|Vega \d+ Graphics|Radeon \d{3}M')
            [pscustomobject]@{
                Name = $n; Vendor = $vendor; Integrated = [bool]$integrated
                DriverVersion = "$($_.DriverVersion)"; DriverDate = $_.DriverDate
                VramGB = $(if ($_.AdapterRAM -gt 0) { [math]::Round($_.AdapterRAM / 1GB) } else { $null })
            }
        })
}

# A placa principal: a dedicada, se tiver; senão a integrada
function Get-FriasMainGpu {
    $g = @(Get-FriasGpuInfo)
    $d = $g | Where-Object { -not $_.Integrated -and $_.Vendor -in 'nvidia', 'amd', 'intel' } | Select-Object -First 1
    if ($d) { return $d }
    return ($g | Select-Object -First 1)
}

# Onde baixar o driver de cada fabricante. NVIDIA tem app no catálogo (Microsoft Store).
function Get-FriasGpuDriverTarget($Gpu) {
    switch ($Gpu.Vendor) {
        'nvidia' { @{ AppId = 'XP8CLZL93F5Z4P'; AppName = 'NVIDIA App'; Url = 'https://www.nvidia.com/pt-br/software/nvidia-app/' } }
        'amd' { @{ AppId = $null; AppName = 'AMD Software: Adrenalin'; Url = 'https://www.amd.com/pt/support/download/drivers.html' } }
        'intel' { @{ AppId = $null; AppName = 'Intel Driver & Support Assistant'; Url = 'https://www.intel.com.br/content/www/br/pt/support/detect.html' } }
        default { $null }
    }
}

# Monitores ligados: adaptador, resolução, Hz atual e o máximo na mesma resolução
function Get-FriasDisplays {
    if (-not ('FriasDisplay' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class FriasDisplay {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public int dmFields, dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
        public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DISPLAY_DEVICE {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevices(string dev, uint i, ref DISPLAY_DEVICE dd, uint flags);
    public static List<object[]> Scan() {
        var list = new List<object[]>();
        for (uint i = 0; i < 16; i++) {
            var dd = new DISPLAY_DEVICE(); dd.cb = Marshal.SizeOf(dd);
            if (!EnumDisplayDevices(null, i, ref dd, 0)) break;
            if ((dd.StateFlags & 1) == 0) continue;   // não está na área de trabalho
            var cur = new DEVMODE(); cur.dmSize = (short)Marshal.SizeOf(cur);
            if (!EnumDisplaySettings(dd.DeviceName, -1, ref cur)) continue;
            int max = cur.dmDisplayFrequency;
            var m = new DEVMODE(); m.dmSize = (short)Marshal.SizeOf(m);
            for (int j = 0; EnumDisplaySettings(dd.DeviceName, j, ref m); j++) {
                if (m.dmPelsWidth == cur.dmPelsWidth && m.dmPelsHeight == cur.dmPelsHeight && m.dmDisplayFrequency > max) max = m.dmDisplayFrequency;
            }
            var mon = new DISPLAY_DEVICE(); mon.cb = Marshal.SizeOf(mon);
            string monName = EnumDisplayDevices(dd.DeviceName, 0, ref mon, 0) ? mon.DeviceString : "";
            list.Add(new object[] { dd.DeviceName, dd.DeviceString, monName, cur.dmPelsWidth, cur.dmPelsHeight, cur.dmDisplayFrequency, max });
        }
        return list;
    }
}
'@
    }
    @([FriasDisplay]::Scan() | ForEach-Object {
            [pscustomobject]@{ Device = $_[0]; Adapter = $_[1]; Monitor = $_[2]; Width = $_[3]; Height = $_[4]; Hz = $_[5]; MaxHz = $_[6] }
        })
}

function Get-FriasWindowsActivated {
    try {
        $p = Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -ErrorAction Stop
        return [bool](@($p | Where-Object LicenseStatus -eq 1).Count)
    } catch { return $null }
}

# WSL/Docker em uso neste PC (tem distro instalada ou o Docker Desktop)
function Test-FriasWslInUse {
    [bool](Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -ErrorAction SilentlyContinue) -or
    (Test-Path (Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'))
}
