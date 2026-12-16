# DXMT main patches (Alloy Game Engine DirectX 1–12, test engine only)

Alloy Game Engine DirectX 1–12, the test engine, uses DXMT's main branch at f0f9000 (https://github.com/3Shain/dxmt, LGPL-2.1 since the
licence change; `LICENSE.OLD` covers the older code) instead of the v0.80 release, with DXMT's experimental Direct3D 12
built in (`-Denable_d3d12=true`). Its `d3d12.dll` replaces Wine's (vkd3d over MoltenVK) in that engine only. Nothing
here is published: the released engines keep DXMT v0.80 and `patches/dxmt`.

- `0001-dxgi-max-frame-latency-option.patch`: `patches/dxmt/0001` moved onto main (the same `dxgi.maxFrameLatency`
  option; main's `CommandQueue` constructor changed around it). D3D11 only: DXMT's D3D12 queue doesn't use it.
- `0003-fullscreen-size-with-wine-mode-emulation.patch`: `patches/dxmt/0003`, unchanged; it applies to main as is.
- `0004-d3d12-log-device-creation.patch`: `D3D12CreateDevice` writes `D3D12CreateDevice: Created a Direct3D 12 device`
  to the log when DXMT's Direct3D 12 makes a device, or `Failed to create a device: <code>` when it can't. Alloy
  reads the first as evidence that DXMT runs the game's DirectX 12, and explains the second.
- `0005-d3d12-command-list-4-render-passes.patch`: DXMT's device answers for `ID3D12Device5`, which Windows always
  pairs with `ID3D12GraphicsCommandList4`, but its command lists stopped at version 2, so Unreal Engine 4.27 games
  (Hogwarts Legacy) stopped at start with `E_NOINTERFACE`. Command lists now answer versions 3 and 4: render passes
  are emulated (the targets are bound, then cleared and resolved as asked), ray tracing and meta commands are refused
  with an error in the log, and `CheckFeatureSupport(D3D12_FEATURE_D3D12_OPTIONS5)` says so (render pass tier 0, no
  ray tracing).
- `0006-d3d12-no-pipeline-library.patch`: `CreatePipelineLibrary` returned `E_NOTIMPL`, which Unreal Engine 4.27
  treats as fatal. It now returns `DXGI_ERROR_UNSUPPORTED`, what a driver without pipeline libraries returns (and what
  `D3D12_FEATURE_SHADER_CACHE` already says), so the game carries on without one. `GetCachedBlob` on a pipeline
  stopped the process; it now returns `E_NOTIMPL` and no blob.
- `0007-d3d12-queue-clock.patch`: command queues report a 1 GHz timestamp frequency (nanoseconds, like DXMT's D3D11
  timestamps) and answer `GetClockCalibration` from the CPU's performance counter. Both returned `E_NOTIMPL`, which
  Unreal Engine 4.27 also treats as fatal.
- `0008-d3d12-log-presented-frames.patch`: the swap chain writes `D3D12 swap chain: N frames presented` to the log
  after the 1st and 60th frames and every 3600th: evidence that the game draws through DXMT's Direct3D 12.

- `0012-presenter-10-bit-layer-shown-directly.patch`: a swap chain whose back buffer is R10G10B10A2 (most Unreal
  Engine games) got an RGB10A2Unorm layer, which macOS never shows directly: it composited every frame (Apple's HUD:
  "Composited"). The layer is now BGR10A2Unorm, the same ten bits in the order macOS presents directly ("Direct"); the
  present pass draws the back buffer into it, so nothing else changes. Alloy's Direct3D 12 had this since 9 December;
  the D3D11 build didn't. Hello Neighbor (DirectX 11), 16 December 2026: Composited before, Direct after, measured in
  the game with `displayCompositingInternalStatus` (0) and Apple's HUD.

`patches/dxmt/0002` (a header for GCC 16) is already on main.

## Building Alloy Game Engine DirectX 1–12

1. `scripts/test-engine/wine-implibs.sh`: the Wine libraries DXMT links against (winecrt0, ntdll, dbghelp) and
   winebuild, from CodeWeavers' CrossOver 26.3 sources with `patches/wine`. A partial build: about 30 seconds.
2. `scripts/test-engine/build-dxmt-main.sh`: applies these patches to a DXMT main checkout and builds `d3d12.dll`
   (64-bit) and `d3d11.dll` (64- and 32-bit).
3. `scripts/test-engine/make-test-engine.sh`: Alloy Game Engine DirectX 1–12, an APFS clone of a released engine with DXMT main's files in place of
   v0.80's: the two DLLs above, and DXMT's own CI build of the same commit for the rest (d3d10core, dxgi, winemetal,
   nvapi64, nvngx).
4. `ALLOY_TEST_BUILD=1 scripts/build-app.sh release` builds "Alloy Test", which keeps its own data folder
   (`~/Library/Application Support/Alloy Test`) and never updates itself. `scripts/test-engine/copy-library.sh` gives
   it a copy of the regular Alloy's library, environments and settings (APFS clones), pointed at the test engine.

## Measured

On an M4 at 120 Hz with Alloy Game Engine DirectX 1–12, a Direct3D 12 test program (64-bit): `D3D12CreateDevice` succeeded at
feature level 11_1 with shader model 6.0 and resource binding tier 2; a compute shader and a draw read back exactly;
a 120 FPS swap chain held 120 FPS, also with 3000 draws a frame. The 32- and 64-bit D3D11 tests ran as on engine -10.
Not measured: DXIL shaders from real games (shader model 6), and the frame-rate cap with the window on screen.
Ray tracing isn't offered: `CheckFeatureSupport(D3D12_FEATURE_D3D12_OPTIONS5)` reports
`D3D12_RAYTRACING_TIER_NOT_SUPPORTED`.
