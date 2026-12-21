# DXMT main patches (Alloy Game Engine DirectX 1–12, test engine only)

Alloy Game Engine DirectX 1–12, the test engine, uses DXMT's main branch at f0f9000 (https://github.com/3Shain/dxmt, LGPL-2.1 since the
licence change; `LICENSE.OLD` covers the older code) instead of the v0.80 release, with DXMT's experimental Direct3D 12
built in (`-Denable_d3d12=true`). Its `d3d12.dll` replaces Wine's (vkd3d over MoltenVK) in that engine only. Nothing
here is published: the released engines keep DXMT v0.80 and `patches/dxmt`.

- `0001-dxgi-max-frame-latency-option.patch`: `patches/dxmt/0001` moved onto main (the same `dxgi.maxFrameLatency`
  option; main's `CommandQueue` constructor changed around it). D3D11 only: DXMT's D3D12 queue doesn't use it.
  The option is a ceiling: a game that calls `SetMaximumFrameLatency` with fewer frames (for less input delay) gets
  them (18 Dec; checked with helpers/input-test/framequeue.c: with the option at 2, asking for 1/2/5 gives 1/2/2).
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

- `0013-d3d11-texture-starting-data-rows.patch`: a texture's starting data is copied a whole row at a time, with a
  pitch used only as the step to the next row: a staging or dynamic 1D texture made with data stayed empty (D3D11
  ignores SysMemPitch for 1D, often 0), a dynamic texture whose data had a wider pitch than its row wrote into the next
  row and past the end, and a staging texture one row high with pitch 0 stayed empty. Found reading the code for Age of
  Empires II DE's cut text (18 Dec); Hello Neighbor checked after, unchanged. Revised 19 Dec with 0014.
- `0014-texture-starting-data-pitch-of-one-row.patch`: the same for DEFAULT and IMMUTABLE textures (DXMT's resource
  initializer): a texture one row high or one slice deep with a pitch of 0 there got none of its data (Age of Empires
  II DE's 256x1 UI gradient ramps, report 424). Tested with Tests/engine/texinit.cpp (12 cases, 64- and 32-bit): 6
  failed before, all pass after; Hello Neighbor's title screen unchanged.
- `0015-pixel-inputs-the-vertex-shader-doesnt-write-read-as-0.patch`: a pipeline whose pixel shader reads an input
  the vertex shader doesn't write is made once more, with those inputs reading as 0, after Metal refuses it ("not
  written by vertex shader"); Direct3D draws such pipelines. Needs the converter change in the D3D12 tree (5b679f3:
  option 13, in winemetal.so) shipped with it. Arctic Drive (report 466) and one more game's report. Tested with
  Tests/engine/psinputs.cpp, 64- and 32-bit: both mismatched draws were missing before, all three draw after.
- `0016-vertex-inputs-without-an-input-layout-read-as-0.patch`: a vertex shader with inputs drawn with no input
  layout bound gets an empty layout, so its inputs read as 0 (converter change e54566f in the D3D12 tree, in winemetal.so)
  instead of Metal refusing the pipeline ("no vertex descriptor"). Risk of Rain 2 had 8 such pipelines at start;
  after, none, main menu drawn in full. psinputs.cpp case "input, no input layout".
- `0017-pixel-outputs-written-as-the-render-targets-types.patch`: when Metal refuses a pipeline because a pixel
  shader output's type doesn't fit its render target (float into R8_UINT, report 224), the shader is compiled once
  more with each output typed by its target's format, so the register's bits are written as Direct3D writes them.
  Other pipelines are unchanged. outtypes.cpp tests both directions. Overlaps 0015's retry, so build-dxmt-main.sh
  now decides which patches a checkout has for the whole series.
- `0018-input-layouts-without-inputs-the-shader-never-reads.patch`: CreateInputLayout no longer refuses a layout
  that leaves out an input the vertex shader lists (shared signatures list inputs a shader never reads; Direct3D
  makes those layouts). Inputs the layout doesn't give read as 0 (with 0016), as in DXVK. Report 463 (Sekiro,
  "Certain graphics missing", 30 refused layouts). inlayout.cpp tests it.
- `0019-nearest-border-color.patch`: a sampler border colour Metal doesn't have becomes the nearest of its three
  instead of always opaque white, red first (shadow maps and other one-channel textures read only red), then alpha.
  Far Cry 5's (1, 1, 1, 0) stays white, Fallout's (-3.4e38, 0, 0, 0) is black, FromSoftware's (0.5, 0.5, 0.5, 0) is
  transparent black. The same for Direct3D 12 is in the D3D12 tree (85aa6ae, red first in 4f4c732),
  and 9ac1ab5 maps the static border colour OPAQUE_BLACK_UINT (newer headers; it fell to white) to opaque
  black. border.cpp and border12.cpp test them.
- `0020-pixel-inputs-read-as-0-only-where-nothing-is-written.patch`: 0015 reads a register as 0 only when the vertex
  shader writes none of the components the pixel shader reads there (each shader keeps its signatures' plain inputs
  and outputs per register). Metal gives the same message for an output written with another type, and two inputs
  can share a register, so 0015 alone could turn a written value into 0; such pipelines now stay as before 0015.
  psinputs.cpp's fifth case (uint written, float read) was drawn as 0 with 0015 alone; now not drawn, as in 3.0.2.
- `0021-pixel-inputs-read-as-0-by-input-not-by-register.patch`: found by a review of 0020. Two inputs packed in one
  register (TEXCOORD0 in .xy, TEXCOORD1 in .zw) with only TEXCOORD0 written: 0020 kept the register, so the pipeline
  stayed refused (with 0015 alone both read 0). The retry now finds the input Metal names (user(reg<n>_<first
  component>)) and only that input reads as 0, by converter option 14 (D3D12 tree 6dbf3c4); with an input Metal
  names that is written, there is no retry. psinputs.cpp's sixth case: not drawn before, now 64 191 with blue 0.5.
- `0022-draws-of-refused-pipelines-left-out.patch`: when Metal refused a pipeline, DXMT set none but still encoded
  the draws that use it, so Metal drew them with the pass's previous pipeline (another draw's shaders: stray shapes and
  colours), and when the refused draw came first in its pass, the draws after it in that pass were lost too. Each pass
  now remembers that the game's pipeline was refused, and every draw kind and dispatch is left out until a pipeline
  that works is set; a refused tessellation pipeline no longer leaves a division by 0 behind. refusedpso.cpp (64- and
  32-bit): before, refused draws came out in the previous draw's colour and a pass with a refused first draw lost
  every draw; after, only the refused draws are left out. Engine suite 26/26.
- `0023-pixel-inputs-read-as-the-vertex-shader-writes-them.patch`: the case 0020 left refused, an input the vertex
  shader writes in full but with another type (uint written, float read). Direct3D passes the register's bits on;
  Metal refuses the pipeline with the same message as an unwritten input. Each shader now keeps the component type of
  its plain inputs and outputs, and the retry declares such an input as the vertex shader writes it (converter option
  15, D3D12 tree 4acab86; an older winemetal.so skips the option and the pipeline stays refused, its draws left out by
  0022). Unwritten and differently typed inputs are handled in the same retry. psinputs.cpp's fifth case: not drawn
  before, now 64 191 (the vertex shader's bits), 64- and 32-bit; it now has to be drawn to pass. Engine suite 26/26.
- `0024-upscaled-picture-no-larger-than-the-display.patch`: Upscaling made the picture the chosen factor times the
  game's size whatever the display had (Deadlock at 3x: 5184x3351 on a 3456x2234 display). Alloy passes the largest
  display's pixels (`d3d11.metalSpatialMaxWidth/Height`), and the swapchain lowers the factor for each size so the
  picture fits (never below 1x), logging it once per size. upscalecap.cpp at 3x on a 3600x2338 mode: 1600x1000 is
  upscaled 2.25x (was 3x, 4800x3000), 640x400 keeps 3x; 64- and 32-bit. Engine suite 30/30.
- `0025-stream-output-bound-after-geometry-shader-draws.patch`: a draw with a real geometry shader while stream output
  targets were bound cleared their mark without binding them ("unimplemented stream output from geometry pipeline",
  1774 lines in 7 minutes in a KSP report), so the next emulated stream output draw in the pass wrote into the
  previous target, or through no binding at all. Only draws that write stream output now bind the targets and clear
  the mark. sotargets.cpp (64- and 32-bit): before, A held the second draw's values and B nothing; after, each holds
  its own.
- `0026-frame-without-drawable.patch`: a hidden or minimised window gets no drawable from macOS; the present pass
  was still made, with no render target, and a missing drawable "presented". Metal rejects such buffers and in the
  end ignores the queue ("Ignored (for causing prior/excessive GPU errors)", 397 lines in a Trailmakers report), so a
  game left with Cmd+Tab could stay frozen (Guild Wars 2, Grim Dawn reports). The pass now draws into a one-pixel
  texture and nothing is presented for that frame. Not reproduced in a test program; the suite passes with it.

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
