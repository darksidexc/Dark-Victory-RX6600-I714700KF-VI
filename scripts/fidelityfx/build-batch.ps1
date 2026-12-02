# Builds and installs the AMD analytical batch provider for Dark VIctory.
# -SdkRoot points to a clean extraction of the public FidelityFX SDK v2.4.0.
param(
    [Parameter(Mandatory)][string]$SdkRoot,
    [string]$Dxc,
    [string]$CMake,
    [string]$OutputDirectory = (Join-Path $env:LOCALAPPDATA 'victory')
)
$ErrorActionPreference = 'Stop'
function Invoke-Native([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program exited with code $LASTEXITCODE" }
}

if (!$Dxc) {
    $sdkHome = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots' -Name KitsRoot10 -ErrorAction SilentlyContinue).KitsRoot10
    if ($sdkHome) {
        $Dxc = Get-ChildItem -Path (Join-Path $sdkHome 'bin\*\x64\dxc.exe') -File |
            Where-Object { $_.Directory.Parent.Name -as [version] } |
            Sort-Object { [version]$_.Directory.Parent.Name } -Descending |
            Select-Object -First 1 -ExpandProperty FullName
    }
    if (!$Dxc) { throw 'Install the Windows SDK with DXC, or pass -Dxc with the full path.' }
}
if (!$CMake) {
    $CMake = (Get-Command cmake.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (!$CMake) {
        $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
        if (Test-Path -LiteralPath $vswhere) {
            $CMake = & $vswhere -products '*' -version '[17.0,18.0)' -latest -find 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe' |
                Select-Object -First 1
        }
    }
    if (!$CMake) { throw 'Install the Visual Studio C++ CMake tools or pass -CMake with the full path.' }
}

$victory = $OutputDirectory
$work = Join-Path ([IO.Path]::GetTempPath()) ('vfg-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
$sdk = Join-Path $work 'sdk'
$kit = Join-Path $sdk 'Kits\FidelityFX'
$original = Join-Path (Resolve-Path -LiteralPath $SdkRoot).Path 'Kits\FidelityFX'
$generated = Join-Path $work 'generated'
$build = Join-Path $work 'build'

New-Item -ItemType Directory -Path $kit -Force | Out-Null
foreach ($folder in 'api', 'backend', 'framegeneration', 'upscalers') {
    Copy-Item -LiteralPath (Join-Path $original $folder) -Destination $kit -Recurse
}
foreach ($patch in 'frame-interpolation-phase.patch', 'frame-interpolation-batch.patch', 'standalone-provider.patch', 'frame-interpolation-geometry-history.patch') {
    Invoke-Native 'git' @('-C', $sdk, 'apply', (Join-Path $PSScriptRoot $patch))
}
$dxcPath = (Resolve-Path -LiteralPath $Dxc).Path
$fg = Join-Path $kit 'framegeneration\fsr3'
Invoke-Native 'py' @('-3', (Join-Path $PSScriptRoot 'build-shaders.py'), $dxcPath, $fg, $generated)
Invoke-Native $CMake @('-S', $PSScriptRoot, '-B', $build, '-G', 'Visual Studio 17 2022', '-A', 'x64', "-DFIDELITYFX=$kit", "-DGENERATED=$generated")
Invoke-Native $CMake @('--build', $build, '--config', 'Release', '--parallel', '6')
$bin = Join-Path $build 'Release'
Invoke-Native (Join-Path $bin 'victory_fidelityfx_batch_smoke.exe') @()
$dll = Join-Path $bin 'victory_fidelityfx_batch_dx12.dll'
New-Item -ItemType Directory -Path $victory -Force | Out-Null
Copy-Item -LiteralPath $dll -Destination $victory -Force
Get-FileHash -LiteralPath (Join-Path $victory 'victory_fidelityfx_batch_dx12.dll')
