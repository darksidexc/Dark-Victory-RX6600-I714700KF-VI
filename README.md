# Dark VIctory

**A Dark fork of VIctory for Radeon RX 6600 and Intel Core i7-14700KF.**

Dark VIctory is a compatibility layer that runs an Xbox Series title on Windows
from files the user supplies. This fork focuses on making the translation layer
faster and more memory-efficient on mid-range AMD hardware, while keeping the
upstream architecture and credits intact.

**This repository contains no game files, code, or assets.** You need your own
copy of the game. This project is not affiliated with or endorsed by the game's
developer or publisher.

## Does it run?

Yes, through the prologue and into the playable map. The current Series S
baseline averaged **about 40 displayed FPS** on the RX 6600, with **50+ FPS**
in some parts of the map. The December 2, 2026 session used AMD analytical 4x
frame generation and finished without a crash.

The presenter logged 38.9 combined FPS on average across 265 roughly five-second
samples with interpolation active (10.3 native and 28.6 generated), with a
highest sample of 55.8 combined FPS. These are DXGI-accepted presents from one
session. The native rate and the displayed rate vary with the route and hardware.

## Verified reference machine

| Component | Tested configuration |
|---|---|
| OS | Windows 11 x64 |
| CPU | Intel Core i7-14700KF, 28 logical processors |
| GPU | AMD Radeon RX 6600, 8 GB, RDNA2 |
| RAM | 23.76 GB available to Windows |
| Output | 1920×1080, Full HD |
| Console profile | Xbox Series S |
| Ray tracing | Off by default |

## Current milestone

The December 2, 2026 baseline uses Full HD borderless, Series S, Ultra Low,
FSR 4 Quality, AMD analytical 4x frame generation and shader warm-up. Texture
uploads ahead of use and partial mip uploads are enabled. Compacted texture
array views now use the host texture's mip indices, and reserved textures
keep their full mip layout. GPU keep-awake and the small-buffer pool are off.

A controlled A/B with the same save and settings confirmed
`VICTORY_INPLACE=2` as the default: in-place title buffers produced **2–3 more
displayed FPS** than `VICTORY_INPLACE=0` with frame generation, with **no visual
artifacts**. Set `VICTORY_INPLACE=0` only when diagnosing the host-copy path.
The log separates native and generated rates in
`victory_gpu::framegen ... real_fps=... generated_fps=...` lines.

The November 30, 2026 playtest promoted two faulting-path switches to the Series S
performance profile after isolated in-run `VICTORY_AB` on this RX 6600:
`VICTORY_STORE_BESIDE=1` (faulting stores run beside the guard through the vectored
handler — pages written down ~72%, median frame time ~3% better, smoother tail) and
`VICTORY_OPEN_ONE_VIEW=0` (the toggled default-on fast path opened only the written
view and refaulted when the title wrote through the page's other views; forcing it
off was the faster arm in two isolated A/B, ~19–22% µs/draw better). This is the
validated stable baseline; `VICTORY_LIST_VIEWS` was left at its default (isolated A/B
was a median-vs-tail trade, not a clean win).

The December 1, 2026 playtest established the earlier 2x baseline: 33 minutes in the
map at 1920×1080 borderless, Series S, FSR 4 Quality, FidelityFX frame generation
at 2× through the SDK's own swap-chain proxy, the title's middle quality preset
applied, `VICTORY_PRESSURE_COUNT=1`, and `VICTORY_LOG=off` so nothing was
measured inside the frame loop. No crash, no device removal, and the picture was
kept on sight rather than on a number.

## Earlier descriptor and streaming fixes

The later runs of the same day broke twice over. The title was removed from the
device after 3 to 12 minutes — `device removed: O aplicativo fez uma chamada
inválida (0x887A0001)` — and the picture went with it: patches of the world and
of the character turned **black**, or showed **another texture's bytes, huge,
appearing and flicking away**.

It was the descriptor sweep, not memory. A submission asks for a round over the
shader-visible heaps, and the round used to mirror the records of every one of
them. The day's speed work capped the part of the round that covers the heaps
that submission does not bind at 2 ms (`VICTORY_HEAP_SYNC_TAIL`, 2 ms when
unset) and pushed the rest to a later round; with some 37 rounds a frame, the
later round hardly ever reached them. A slot then kept the descriptor it had
before, or had none at all: black where the host view was never made, another
texture's picture where it was made from the wrong record, and — which is what
removed the device — a descriptor range that was never initialized. The layer
names it: *"All descriptors of descriptor ranges declared STATIC
(not-DESCRIPTORS_VOLATILE) in a root signature must be initialized prior to being
set on the command list"*. The retail driver has no such courtesy.

The cap is off by default: every round sweeps every heap again, with the heaps a
submission binds done first, so the submitting thread still waits only for those
and the 3 to 13 ms it used to wait for records that had not changed do not come
back. `VICTORY_HEAP_SYNC_TAIL=<ms>` keeps the capped round available as an
experiment, and `=0` leaves the unbound heaps to the rounds that wait for nothing.

The run that says so is `dark-g2-hd-20261201-213246`: 2× frame generation, Full HD
borderless, Series S, the title's middle preset, `VICTORY_LOG=off`,
`VICTORY_D3D12_DRED=faults`, from `target/fg-paced` at SHA-256
`5274372173ad35d4`. Textures and the world were back to normal on sight, and the
play established the earlier 2x profile.

What that run changed is how the title's settings get applied, rather than which
switches are on. `scripts/set-quality-graphics.ps1` printed the settings it
intended to raise and never wrote them (no `SetAttribute` call anywhere), so every
Full HD run before it had been played at Ultra Low: preset 0, `manualMipBias`
−0.5, `lodScale` 0.85, no sharpening, no high-detail vehicles. The script now
writes and verifies 27 keys, and the profile it writes is the middle preset with
the detail that is cheap next to frame generation raised: `lodScale` 1.2,
`manualMipBias` 0, `ssroSampleCount` 2, `vehicleHDCount` 2, `anisotropicFiltering`
2, 512×256 water reflections, a 60 FPS ceiling, and the title's own full-screen
sharpen left off because two sharpening stages put the edge ringing back that
reads as pixelation. Two more things came out of the same look. The Series X
profile used to lose every promoted lever and the whole FidelityFX block, because
the launcher gated its speed profile on `-ConsoleProfile series-s`; it is gated on
`-Native`/`-Safe` now, since nothing in the runtime depends on the console except
the memory figure and the device type the title is told about. And the title's own
request is a 1280×720 render presented as 1920×1080 (`ffx: upscale context on the
host GPU render=[1280, 720] upscale=[1920, 1080]`), which no key in the settings
file changes — `graphics/fsrQuality=0` is the least-upscaled stop its menu
offers — so the picture stays an enlargement of a smaller render until that scale
is patched at the source.

Memory under that profile was sampled outside the game every 5 s and plateaued
instead of climbing: about 14 GiB resident, about 21.7 GiB private, about 3.3 GiB
of physical RAM free by the end. That is the four promoted donor levers doing what
they were ported for, and the reason the Full HD profile copies textures with one
mipmap level left out rather than two.

The FidelityFX profile uses the signed AMD SDK 2.4 directory. When
calling the low-level `_play-perf-lab.ps1` launcher directly, pass
`VICTORY_FFX_DIR` in `-More`; `scripts\play.ps1 -FidelityFxDir <path>` sets it for
the normal profile. Without it the runtime logs
`ffx: set VICTORY_FFX_DIR to load frame generation` and no generated frames are
produced.

| Metric | Result in the earlier 2x gameplay stretches |
|---|---:|
| Native frame rate | About 12–14 FPS |
| Generated frame rate | About 12–14 FPS |
| Combined frame rate | **24–28 FPS** |

Historical milestone-15 measurements from the final map segment:

| Metric | Result |
|---|---:|
| Frame rate | **9.5–10.7 FPS**, normally near 10 |
| CPU preparation | About 75 ms per frame |
| Buffer refresh checks | About 8,000–10,000 per frame |
| Worst descriptor synchronization stall | About 163 ms in one observed window |
| GPU-to-CPU readback/change traffic | About 50–53 MiB per frame |
| Private memory | About 19.5 GiB |
| Resident memory | About 15 GiB |
| Lowest Windows commit headroom during loading | About 224 MiB |
| VRAM headroom near the measured limit | About 200 MiB |

The next validation target is:

- Average native frame rate of at least **20 FPS**.
- 95% of native frames at or below **55 ms**.
- No crash during loading and at least 15 minutes in the map, including streaming.
- Better Windows commit headroom than milestone-15.
- Recorded RAM and VRAM peaks during loading.

## What Dark VIctory changes

The Dark fork keeps the upstream VIctory foundation and adds focused work on:

- Bounded freshness proofs for repeated buffer-refresh checks.
- Tracked 4 KiB descriptor synchronization with a full-scan fallback.
- Async-compatible D3D12 pass timestamps for render, copy, compare, and readback.
- Live render-target/depth dimension logging, separate from swap-chain size.
- Smaller known-size host-copy windows for root constant-buffer views.
- Snapshot and host-window memory diagnostics.
- Experimental upload-pool growth controls adapted from the Cool Fox fork.
- Full HD output/fullscreen support and reproducible run-local save profiles.

See [docs/findings.md](docs/findings.md) and the source comments for the detailed
implementation and the meaning of each `VICTORY_...` switch.

## Requirements

- Windows 10/11 x64.
- CPU with AVX2.
- Direct3D 12 GPU with shader model 6.6 and mesh shaders.
- Rust toolchain pinned by `rust-toolchain.toml`.
- MSVC build tools and Windows SDK.
- Your own dump of the title and its archives.
- 24 GB RAM was used for the RX 6600 baseline; **32 GB is recommended** for
  additional headroom during streaming and loading.

## Reproduce the AMD 4x run

Run these steps in PowerShell from the repository root. Install Rust with
rustup, Python 3 with the Windows `py` launcher, and Visual Studio 2022 Build
Tools with **Desktop development with C++**, the Windows SDK and CMake tools.

### 1. Configure your title and save paths

```powershell
git clone https://github.com/darksidexc/Dark-Victory-RX6600-I714700KF-VI.git
cd Dark-Victory-RX6600-I714700KF-VI
Copy-Item .\victory.example.toml .\victory.toml
notepad .\victory.toml
```

Set `game_dir` to the folder containing your title and its archives. Set
`data_dir` to a persistent folder for saves and settings. Keep both outside
the clone. You can leave `cache_dir` unset to use the default shader cache.

### 2. Build the AMD provider and VIctory

Download the **Minimal package** from the AMD release and extract it to a
folder of your choice. `$sdk` should point to the extracted folder containing
`Kits/FidelityFX`. The script compiles the 4x provider from the public SDK source,
checks all three generated surfaces on D3D12, and installs the DLL locally.
The default 4x provider uses the previous frame's depth and motion vectors
to reject occluded color samples at fast-moving edges. This reduces trails
behind objects such as vehicle bumpers without changing the real frames,
FSR 4 Quality, or the 4x multiplier. Rebuild the DLL with the command below
when upgrading from an earlier 4x provider.
[AMD FidelityFX SDK 2.4.0](https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/releases/tag/v2.4.0)

```powershell
$sdk = 'D:\SDKs\FidelityFX-SDK-2.4.0'
$signed = Join-Path $sdk 'Kits\FidelityFX\signedbin'
.\scripts\fidelityfx\build-batch.ps1 -SdkRoot $sdk
cargo build --locked --profile diag --features diagnostics -p victory --target-dir target/fg-visual
```

### 3. Select the save's settings and start

Set `$exe` to your own title executable. If this is your first run, launch
once without `-SettingsFile`, enter the title, and exit so it can write
`settings.xml`. Find the active file under the `data_dir` you configured.

```powershell
$exe = 'D:\victory-data\game\your-title.exe'
# First run only, if the title has no settings file yet
.\scripts\play.ps1 -Exe $exe -FidelityFxDir $signed
Get-ChildItem 'D:\victory-data\data' -Recurse -Filter settings.xml |
    Select-Object FullName, LastWriteTime
```

Use the file associated with the save you will play. The launcher applies
the Ultra Low settings and FSR Quality to that file. Back it up if you want
to keep your own graphics settings.

```powershell
$settings = 'D:\victory-data\data\<title-id>\storage\settings\settings.xml'
$play = @{
    Exe = $exe
    FidelityFxDir = $signed
    SettingsFile = $settings
}
.\scripts\play.ps1 @play -PrepareOnly
.\scripts\play.ps1 @play
```

`-PrepareOnly` should show `target\fg-visual\diag\victory.exe`,
`frame_generation_multiplier_requested: 4`, a path in
`frame_generation_batch_dll`, and `ultra_low`, `borderless` and
`warm_shaders` set to true. The performance profile also enables
`gpu_root_constants` and `safe_gathering`. The latter gathers physical pages
without moving active aliases or pages being written by DirectStorage.
A missing batch DLL selects the signed AMD 2x swapchain at runtime.

For an isolated comparison, pass `-More @{ VICTORY_ROOT_CBV_GPU = '0'; VICTORY_GATHER = '0' }`
to disable both LITE Steel ports.

To reproduce the reference session's capture, run the same command with the
following option. Once gameplay starts, look for
`FidelityFX analytical 4x recorded` and the separate `real_fps` and
`generated_fps` fields. Menus can present only native frames.

```powershell
.\scripts\play.ps1 @play -More @{
    VICTORY_D3D12_DRED = 'light'
    VICTORY_LOG = 'warn,victory_gpu::framegen=info,victory_gpu::host::multi=info,victory_gpu::upscale=info'
} *>&1 | Tee-Object -FilePath "$env:TEMP\victory-4x.log"
```

Normal launches default to fault-only DRED and keep frame logs off. Other
options include `-More @{VICTORY_FRAMEGEN_MULTIPLIER='2'}` for AMD 2x,
`-NoFrameGeneration` for FSR 4 without interpolation, `-Native` for the title's
original display path, and `-Safe` for troubleshooting. Exclusive fullscreen
is available with `-Fullscreen`. The reference uses borderless for frame
generation. See [FidelityFX setup](docs/fidelityfx.md) and the
[upstream command reference](docs/README-fxceless.md).

## Known limitations

- The translation layer remains memory-heavy; 24 GB is enough for the measured
  baseline but leaves limited commit headroom during loading.
- Heavy scenes and streaming can still reduce frame rate well below the target.
- Streamed textures can still appear late while the title loads them; they no
  longer flicker or show another texture's picture, which was the descriptor
  sweep leaving records unmirrored (December 1, 2026, above).
- Indoor areas can be too dark without the optional ray-tracing path.
- A new driver or build can stutter while pipelines are created.
- Full HD scene-buffer dimensions are logged because output size alone does not
  prove every internal 3D pass is rendering at 1920×1080.

## Credits

Dark VIctory is a tree of other people's work with more on top. Upstream history
and authorship remain acknowledged.

- **[VIctory](https://github.com/Marvisak/VIctory)** by Marvisak and contributors:
  loader, runtime services, Direct3D 12 back end, and shader recompiler.
- **[avatarmanz/VIctory-7900XTX](https://github.com/avatarmanz/VIctory-7900XTX)**:
  the high-performance AMD fork this tree builds on.
- **[fxceless/victory-fork](https://github.com/fxceless/victory-fork)** and its
  contributors.
- **[DexNom/VIctory](https://github.com/DexNom/VIctory)**: ray-tracing fixes,
  cube gradients, and sparse textures.
- **[Belobug/VIctory-Belobug-AMD](https://github.com/Belobug/VIctory-Belobug-AMD)**:
  ambient light, pipeline workers, and work by romainhedouin.
- **[FQY55kai/ZJOU-VICTORY](https://github.com/FQY55kai/ZJOU-VICTORY)**.
- **[myokex/victory-amd](https://github.com/myokex/victory-amd)**: page-view guards
  and title-memory reads, with Spexivus, joroyt, tightfall, and Joshua Odom.
- **Geckomacabre** and **cxy0072019-sketch**: texture read-back.
- **[codec-d/cool_fox](https://github.com/codec-d/cool_fox)**: upload-pool growth
  and memory-admission work adapted for the Dark experiments.
- **[XCL](https://github.com/ivall/xcl)** was studied for platform behavior; no XCL
  code is included here.
- Dark fork maintenance and RX 6600/i7-14700KF tuning: **darksidexc**.

## License

GPL-3.0-or-later, as VIctory. See [LICENSE](LICENSE). The repository asset policy
is documented in [docs/asset-policy.md](docs/asset-policy.md).
