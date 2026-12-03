# Starts the title with the settings this fork is played with (README.md, "How to run it").
#   scripts\play.ps1 -Exe <path of your own copy's executable>
# -Safe         without the newer, faster ways (the first thing to try when something is wrong)
# -RayTracing   the title's own ray-traced indirect light: lit interiors, about a third slower
# -Build        diag or release; the speed profile prefers the validated target/fg-paced build
# -Binary       use the specified executable for this session
# -Fullscreen   request DXGI exclusive fullscreen
# -Windowed     use a decorated window up to 1600x900
# -Native       use the original presentation and upscaling path
# -NoFrameGeneration   keep FidelityFX upscaling and disable interpolation
# -FrameLog   the per-frame log lines, for when something has to be read out of
#             a play; off by default because they cost milliseconds in the loop
# -FidelityFxDir       AMD SDK 2.4 signedbin folder if installed elsewhere
# -WarmShaders  warm up to 128 previously used pipelines before running
# -SettingsFile apply Medium and FSR Quality to the supplied session settings.xml
# -UltraLow     use Ultra Low instead when applying -SettingsFile
# -More         other settings: -More @{VICTORY_PANEL='1'}
# Run it from a normal window, not as administrator: the driver then keeps its shader cache elsewhere.
#
# -ConsoleProfile is what the console says about itself and nothing more: the
# memory figure the title is given, the model name in its analytics, and the
# device type it reads (0x64 for a Series X, 0x60 for a Series S). It decides no
# optimization of ours: which of the promoted levers, the upscaler and the frame
# generation run is decided by -Native and -Safe alone, so a Series X run keeps
# all of them and only sees a bigger machine (and a title that may use it).
param(
    [Parameter(Mandatory)][string]$Exe,
    [switch]$Safe,
    [switch]$RayTracing,
    [ValidateSet('series-s', 'series-x')][string]$ConsoleProfile = 'series-s',
    [switch]$Fullscreen,
    [switch]$Windowed,
    [switch]$WarmShaders = $true,
    [switch]$Native,
    [switch]$NoFrameGeneration,
    [switch]$FrameLog,
    [switch]$PrepareOnly,
    [ValidateSet('auto', 'fsr3', 'fsr4')][string]$Upscaler = 'fsr4',
    [string]$FidelityFxDir,
    [string]$SettingsFile,
    [switch]$UltraLow,
    [ValidateSet('diag', 'release')][string]$Build = 'diag',
    [string]$Binary,
    [hashtable]$More = @{}
)
$performanceProfile = !$Native -and !$Safe
$settings = @{
    VICTORY_DISPLAY_MODE = '1920x1080'
    VICTORY_BORDERLESS = if ($Fullscreen -or $Windowed) { '0' } else { '1' }
    VICTORY_TEXTURE_NO_WAIT = '1'; VICTORY_RELAY = '2'; VICTORY_WIDE_BACK = '1'; VICTORY_CARD_REHASH_RUNS = '1'
    VICTORY_JOIN_COPIES = '1'; VICTORY_INDIRECT_WINDOW = '1'; VICTORY_RELAY_COPY = '1'; VICTORY_CARD_STEPS = '2'
    VICTORY_INDIRECT_BATCH = '2'; VICTORY_MAP_THREADS = '1'; VICTORY_TITLE_PRIORITIES = '0'; VICTORY_CARD_AWAKE = '1'
    VICTORY_SHOW_AFTER = '1'; VICTORY_AMBIENT = '0.8'; VICTORY_SKIP_PIPELINES = 'none'
    # The faulting address and the allocation it lies in, and nothing else: no
    # breadcrumbs, no markers, no texts, so it costs next to nothing and stays on
    # while the title is played (`VICTORY_D3D12_DRED=faults`; `light` adds the
    # breadcrumbs and is what to ask for when a command has to be named).
    VICTORY_D3D12_DRED = 'faults'
}
if (!$performanceProfile) { $settings.VICTORY_AMBIENT_HISTORY_LIMIT = '0' }
# Only the levels a texture changed in go up through the PCIe, and only the levels
# the title wrote to are read out of title memory. A texture whose levels the card
# had no room for is told apart the same way: the levels that are not the title's
# are zeros of ours, and they go up once instead of at every list. All three are on
# in the code; the slower ways are what -Safe and -Native fall back to, and the
# first thing to try when a texture looks stale (the resource log's
# incremental_texture_upload_* and texture refreshes lines say how much they carry).
if (!$performanceProfile) {
    $settings.VICTORY_PARTIAL_TEXTURE_UPLOADS = '0'
    $settings.VICTORY_TEXTURE_DIRTY_SPANS = '0'
    $settings.VICTORY_TEXTURE_HELD_LEVELS = '0'
}
if ($Windowed) { $settings.VICTORY_WINDOW_MAX = '1600x900' }
if ($Safe) {
    $settings.VICTORY_GPU_UPLOAD_CONSTANTS = '0'
    $settings.VICTORY_UNDER_WIDE = '0'
    $settings.VICTORY_LAND_ECHO = '0'
} else {
    $settings.VICTORY_JOIN_PARTS = '4'
    $settings.VICTORY_TEXTURE_STAGE_MS = '16'
    $settings.VICTORY_PORT_DESCRIPTORS = '1'
    $settings.VICTORY_PORT_GUARD = '1'
    $settings.VICTORY_PORT_JOURNAL = '1'
    $settings.VICTORY_PORT_CONSTANTS = '1'
}
if ($Fullscreen) { $settings.VICTORY_FULLSCREEN = '1' }
if ($RayTracing) { $settings.VICTORY_BVH_BUILDER = '1' }
if ($performanceProfile) {
    $settings.VICTORY_CARD_AWAKE = '0'
    $settings.VICTORY_FRAMEGEN_MULTIPLIER = '4'
    $settings.VICTORY_SMALL_BUFFER_POOL = '0'
    $settings.VICTORY_PRESSURE_COUNT = '1'
    $settings.VICTORY_LATE_WAIT = '3'
    $settings.VICTORY_ASYNC_PRESENT_COPY = '1'
    $settings.VICTORY_INPLACE = '2'
    # LITE Steel ports validated together on the stable Series S profile.
    $settings.VICTORY_ROOT_CBV_GPU = '1'
    $settings.VICTORY_GATHER = '1'
    $settings.VICTORY_RECORDED_BUFFERS = '1'
    $settings.VICTORY_UAV_WRITE_PROOF = '1'
    # Faulting stores run beside the guard through the vectored handler: A/B on this machine showed
    # pages written down ~72% and median frame time ~3% better with a smoother tail (2026-11-30).
    $settings.VICTORY_STORE_BESIDE = '1'
    # VICTORY_OPEN_ONE_VIEW is a toggled default-on gate; two isolated in-run A/B on this RX 6600
    # showed opening only the written view costs ~19-22% us/draw (the page's other views stay
    # read-only and fault again when the title writes through them). Forcing it off - opening all
    # the page's views, the pre-optimization path - was the faster arm both times (2026-11-30).
    $settings.VICTORY_OPEN_ONE_VIEW = '0'
    $settings.VICTORY_UPLOAD_AHEAD = '1'
    $settings.VICTORY_PASS_TIMING = '0'
    $settings.VICTORY_FRAME_SAMPLES = '0'
    $settings.VICTORY_PIPELINE_BOOK = '0'
    $settings.VICTORY_MEMORY_MAP = '0'
    # The frame line is read out of the loop it measures: the run this profile
    # leaves it off for normal play. `-FrameLog` enables detailed measurements.
    $settings.VICTORY_LOG = if ($FrameLog) {
        'warn,victory_gpu::host=info,victory_gpu::resource_usage=info,victory_gpu::pipeline_completeness=info,victory_gpu::framegen=info,victory_gpu::framegen::external=info,victory_gpu::upscale=info,victory_gpu::ffx=info'
    } else {
        'off'
    }
    $settings.VICTORY_CARD_BUFFERS_MB = '768'
    $settings.VICTORY_CARD_BUFFERS_MIN_KB = '4096'
    $settings.VICTORY_CARD_SMALL_MB = '256'
    $settings.VICTORY_UNDER_WIDE = '0'
    $settings.VICTORY_LAND_ECHO = '0'
    $settings.VICTORY_LAND_THREADS = '6'
    if (-not $FidelityFxDir) { $FidelityFxDir = $env:VICTORY_FFX_DIR }
    if (-not $FidelityFxDir -and $env:LOCALAPPDATA) {
        $FidelityFxDir = Join-Path $env:LOCALAPPDATA 'victory\fidelityfx-sdk-2.4.0\FidelityFX-SDK-2.4.0\Kits\FidelityFX\signedbin'
    }
    $sdk = if ($FidelityFxDir) { Resolve-Path -LiteralPath $FidelityFxDir -ErrorAction SilentlyContinue }
    $frameGeneration = -not ($NoFrameGeneration -or $Fullscreen)
    $names = @('amd_fidelityfx_loader_dx12.dll', 'amd_fidelityfx_upscaler_dx12.dll')
    if ($frameGeneration) { $names += 'amd_fidelityfx_framegeneration_dx12.dll' }
    if ($sdk) {
        foreach ($name in $names) {
            $file = Join-Path $sdk.Path $name
            $signature = if (Test-Path -LiteralPath $file -PathType Leaf) {
                Get-AuthenticodeSignature -LiteralPath $file
            }
            if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'CN=Advanced Micro Devices') {
                $sdk = $null
                break
            }
        }
    }
    if ($sdk) {
        $settings.VICTORY_FFX_DIR = $sdk.Path
        $settings.VICTORY_FFX_UPSCALER = $Upscaler
        $settings.VICTORY_FRAMEGEN = if ($frameGeneration) { '1' } else { '0' }
        if ($WarmShaders -and $Upscaler -eq 'fsr4') { $settings.VICTORY_FFX_WARM = '1' }
    } else {
        Write-Warning 'AMD-signed FidelityFX SDK 2.4 DLLs were not found. Starting with the original presentation path.'
    }
}
foreach ($k in $More.Keys) { $settings[$k] = $More[$k] }

$victory = Join-Path $PSScriptRoot "..\target\$Build\victory.exe"
$validatedBuild = Join-Path $PSScriptRoot "..\target\series-s-coherence\$Build\victory.exe"
$pacedBuild = Join-Path $PSScriptRoot "..\target\fg-paced\$Build\victory.exe"
if ($performanceProfile -and (Test-Path -LiteralPath $pacedBuild -PathType Leaf)) { $validatedBuild = $pacedBuild }
if (($performanceProfile -or !(Test-Path -LiteralPath $victory -PathType Leaf)) -and
    (Test-Path -LiteralPath $validatedBuild -PathType Leaf)) {
    $victory = $validatedBuild
}
$visualBuild = Join-Path $PSScriptRoot "..\target\fg-visual\$Build\victory.exe"
if ($performanceProfile -and (Test-Path -LiteralPath $visualBuild -PathType Leaf)) {
    $victory = $visualBuild
}
if ($Binary) { $victory = (Resolve-Path -LiteralPath $Binary -ErrorAction Stop).Path }
if (-not (Test-Path $victory)) { Write-Host "No $victory. Build it first (README.md)."; return }
if (-not (Test-Path $Exe)) { Write-Host "No $Exe."; return }
if ($SettingsFile) { $SettingsFile = (Resolve-Path -LiteralPath $SettingsFile -ErrorAction Stop).Path }
if ($PrepareOnly) {
    [pscustomobject]@{
        executable = (Resolve-Path -LiteralPath $victory).Path
        upscaler = $settings.VICTORY_FFX_UPSCALER
        sdk = $settings.VICTORY_FFX_DIR
        frame_generation = $settings.VICTORY_FRAMEGEN -eq '1'
        frame_generation_multiplier_requested = $(if ($settings.VICTORY_FRAMEGEN -eq '1') {
            # The requested multiplier can fall back to the AMD swapchain if
            # the standalone batch DLL or paced presentation is unavailable.
            $asked = "$($settings.VICTORY_FRAMEGEN_MULTIPLIER)"
            if ($asked -match '^[34]$') { [int]$asked } else { 2 }
        } else { $null })
        frame_generation_batch_dll = $(if ($settings.VICTORY_FRAMEGEN -eq '1' -and $settings.VICTORY_FRAMEGEN_MULTIPLIER -eq '4') {
            $batch = $settings.VICTORY_FFX_BATCH_DLL
            if (!$batch) { $batch = Join-Path $env:LOCALAPPDATA 'victory/victory_fidelityfx_batch_dx12.dll' }
            if (Test-Path -LiteralPath $batch -PathType Leaf) { $batch }
        })
        card_awake = $settings.VICTORY_CARD_AWAKE
        warm_shaders = [bool]$WarmShaders
        display_mode = $settings.VICTORY_DISPLAY_MODE
        window_max = $settings.VICTORY_WINDOW_MAX
        memory_window_kib = $settings.VICTORY_WINDOW_KB
        compact_tails = $settings.VICTORY_WINDOW_TAILS -eq '1'
        gpu_root_constants = $settings.VICTORY_ROOT_CBV_GPU -eq '1'
        safe_gathering = $settings.VICTORY_GATHER -eq '1'
        late_wait = $settings.VICTORY_LATE_WAIT
        in_place = $settings.VICTORY_INPLACE
        recorded_buffers = $settings.VICTORY_RECORDED_BUFFERS -eq '1'
        upload_ahead = $settings.VICTORY_UPLOAD_AHEAD -eq '1'
        partial_texture_uploads = $settings.VICTORY_PARTIAL_TEXTURE_UPLOADS -ne '0'
        settings_file = $SettingsFile
        graphics_preset = $(if ($performanceProfile -and $SettingsFile) {
            if ($UltraLow) { 'ultra-low' } else { 'medium' }
        })
        ultra_low = [bool]($performanceProfile -and $SettingsFile -and $UltraLow)
        borderless = $settings.VICTORY_BORDERLESS -eq '1' -and $settings.VICTORY_FULLSCREEN -ne '1'
    } | ConvertTo-Json
    return
}
if ($performanceProfile -and $SettingsFile) {
    if ($UltraLow) {
        & (Join-Path $PSScriptRoot 'set-low-graphics.ps1') -SettingsFile $SettingsFile -ReduceSceneDetail -FsrQuality
    } else {
        & (Join-Path $PSScriptRoot 'set-quality-graphics.ps1') -SettingsFile $SettingsFile
    }
}

# (Other settings left over in this window go; where your files are stays.)
$paths = 'VICTORY_CONFIG', 'VICTORY_GAME_DIR', 'VICTORY_CACHE_DIR', 'VICTORY_DATA_DIR'
Get-ChildItem Env:VICTORY_* | Where-Object { $_.Name -notin $paths } | ForEach-Object { Remove-Item "Env:$($_.Name)" }
foreach ($k in $settings.Keys) { Set-Item "Env:$k" $settings[$k] }
$Exe = (Resolve-Path $Exe).Path
Push-Location (Join-Path $PSScriptRoot '..')   # victory.toml is looked for here
try {
    if ($WarmShaders) {
        & $victory warm --used --jobs 2 --limit 128
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
    & $victory run $Exe --execute --console $ConsoleProfile
} finally {
    Pop-Location
}
