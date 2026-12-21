DXMT (https://github.com/3Shain/dxmt), LGPL-2.1-or-later (LICENSE, COPYING.LIB; LICENSE.OLD for code from before the
licence change).

This engine's Direct3D-to-Metal libraries are built from Alloy's fork of DXMT: DXMT main at commit f0f9000 plus
Alloy's changes (a Direct3D 12 layer, MetalFX upscaling and frame generation, memory management, frame pacing, HDR
and stand-ins for the FidelityFX, Streamline and NGX interfaces). The complete source of the fork, at the commit this
engine was built from, is published with each engine release at https://github.com/FlakeIdea/alloy-engine
(alloy-engine-sources-<engine id>.tar.gz), with Alloy's Wine patches and build scripts.

- From the fork: d3d12.dll, dxgi.dll, nvngx.dll, nvapi64.dll, sl.interposer.dll, amd_fidelityfx_dx12.dll (64-bit) and
  winemetal.so.
- d3d11.dll (64- and 32-bit): DXMT at f0f9000 with three of Alloy's patches (a frame queue option, the engine's name in the performance display and the fullscreen
  size under Wine's display mode emulation); they are in the source archive.
- d3d10core.dll, winemetal.dll and the 32-bit dxgi.dll: DXMT's own build of f0f9000, unchanged.

Wine is CodeWeavers' CrossOver 26.3 source release with the patches in the source archive (licenses/wine).
