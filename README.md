# Barbatos ReShade Shaders

ReShade effects for lighting, reflections, sharpening, tone, motion, and anti-aliasing.

Author: **Barbatos**

---

## Contents

File names and in-game names differ in a few places, so both are listed.

The sharpening and anti-aliasing images are zoomed in 2x to 3x.

### Shared pipeline

| Shader | In the ReShade menu | What it does |
|---|---|---|
| **BaBa_Launcher.fx** | BaBa: Launcher | Builds depth, surface normals, and motion vectors once and shares them with every effect below. Enable it **first**. |

What the Launcher shares with the other effects. On its own it does not change the image.

![Depth, normals and motion from the Launcher](images/launcher.jpg)

A small neural network also estimates where that motion can be trusted (green) and where it cannot (red). The effects use it to avoid trails. It needs DirectX 11, DirectX 12, OpenGL or Vulkan.

![Game frame and motion confidence from the Launcher](images/launcher-confidence.jpg)

### Global illumination and ambient occlusion

| Shader | In the ReShade menu | What it does |
|---|---|---|
| **BaBa_GI.fx** | BaBa: GI | Screen-space global illumination with optional AO and directional shadows. |
| **BaBa_XeGTAO.fx** | BaBa: XeGTAO | Ambient occlusion based on Intel XeGTAO. |
| **BaBa_NeoSSAO.fx** | BaBa: NeoSSAO | Screen-space ambient occlusion with visibility bitmask (GT-VBAO). |
| **BaBa_MiAO.fx** | BaBa: MiAO | Lighter ambient occlusion (FidelityFX CACAO–inspired). |

**GI**

![GI, off and on](images/gi.jpg)

![GI, off and on](images/gi-2.jpg)

**XeGTAO**

![XeGTAO, off and on](images/xegtao.jpg)

![XeGTAO, off and on](images/xegtao-2.jpg)

![XeGTAO, off and on](images/xegtao-3.jpg)

**NeoSSAO**

![NeoSSAO, off and on](images/neossao.jpg)

**MiAO**

![MiAO, off and on](images/miao.jpg)

### Screen-space reflections

| Shader | In the ReShade menu | What it does |
|---|---|---|
| **BaBa_SSR.fx** | BaBa: SSR | Full SSR with material controls, glossy sampling, temporal stability, and color grading. |
| **BaBa_SSR_Lite.fx** | BaBa: SSR Lite | Lighter SSR with multi-ray tracing, temporal accumulation, masking, and color grading. |

**SSR**

![SSR, off and on](images/ssr.jpg)

![SSR, off and on](images/ssr-2.jpg)

**SSR Lite**

![SSR Lite, off and on](images/ssr-lite.jpg)

### Sharpening, anti-aliasing, and cleanup

| Shader | In the ReShade menu | What it does |
|---|---|---|
| **BaBa_Sharpen_NIS.fx** | BaBa: NVSharpen | Adaptive sharpening based on NVIDIA Image Scaling (NIS). |
| **BaBa_Sharpen_Neural.fx** | BaBa: Neural Sharpen | Neural-network-based sharpening with selectable models. |
| **BaBa_Deband.fx** | BaBa: Deband | Reduces color banding in gradients (skies, soft lighting, etc.). |
| **BaBa_DLAA-T.fx** | BaBa: DTLAA | Directionally Localized Anti-Aliasing, with optional temporal accumulation. |

**NVSharpen**

![NVSharpen, off and on](images/nvsharpen.jpg)

**Neural Sharpen**

![Neural Sharpen, off and on](images/neural-sharpen.jpg)

**DTLAA**

![DTLAA, off and on](images/dtlaa.jpg)

Deband has no comparison here: these captures have no visible color banding to remove.

### Tone and color

| Shader | In the ReShade menu | What it does |
|---|---|---|
| **BaBa_PHDR.fx** | BaBa: PHDR | Luminance balancing and highlight/shadow control for SDR displays. Not true HDR. |
| **BaBa_VividTone.fx** | BaBa: Vivid Tone | Exposure, contrast, and related tone controls. |
| **BaBa_FakeHDR.fx** | BaBa: Fake HDR | Contrast / saturation / luminance look using LUT-based grading. |

**PHDR**

![PHDR, off and on](images/phdr.jpg)

**Vivid Tone**

![Vivid Tone, off and on](images/vivid-tone.jpg)

**Fake HDR**

![Fake HDR, off and on](images/fake-hdr.jpg)

### Stylized

| Shader | In the ReShade menu | What it does |
|---|---|---|
| **BaBa_Outline.fx** | BaBa: S Outline | Depth and/or color outlines, with an optional wobble animation. |

**S Outline**

![S Outline, off and on](images/outline.jpg)

---

## Suggested preset order

1. `BaBa_Launcher.fx` — always first
2. Lighting / AO / SSR
3. Anti-aliasing (`BaBa_DLAA-T.fx`)
4. Tone / color
5. Sharpen, deband, outline last

Exact order depends on the look you want.

---

## Motion vectors

`BaBa_Launcher.fx` is the motion vector provider, and it also prepares the shared depth and normal buffers. Enable it above GI / SSR / AO / DTLAA / S Outline and you are done — no preprocessor setup required.

Do not run another motion provider alongside it. That includes Marty Launchpad, Vort, and Lumenite Kernel / QuantMotion.

---

## Depth buffer

GI, AO, SSR, and outlines need a correct depth buffer. In ReShade → **Edit global preprocessor definitions**, set as needed for your game:

- `RESHADE_DEPTH_LINEARIZATION_FAR_PLANE`
- `RESHADE_DEPTH_INPUT_IS_UPSIDE_DOWN`
- `RESHADE_DEPTH_INPUT_IS_REVERSED`
- `RESHADE_DEPTH_INPUT_IS_LOGARITHMIC`

### Field of view

GI, SSR, SSR Lite, NeoSSAO, XeGTAO and MiAO have a FOV slider. It is the **vertical** FOV, and many games show the horizontal one: 80° horizontal on a 16:9 screen is about 50° vertical. Match it to your game.

If reflections look out of place or disappear near the bottom of the screen, the FOV is usually too high.

### Depth setup guide

Guide: [ReShade Depth Guide — Marty's Mods](https://guides.martysmods.com/reshade/depth/)

---

## Credits

- **Barbatos Bachiko** — development and adaptation
- **Intel Corporation** — XeGTAO (MIT)
- **Mirko Salm (TinyTexel)** — [GT-VBAO](https://www.shadertoy.com/view/XXGSDd), used by NeoSSAO (CC0 1.0 or MIT)
- **Therrien et al. (2023)** — [Visibility Bitmask](https://arxiv.org/abs/2301.11376), the technique behind NeoSSAO
- **AMD** — FidelityFX CACAO, used by MiAO (MIT)
- **NVIDIA Corporation** — NIS sharpen (MIT)
- **Umar-afzaal (Kaidô)** — [LumaFlow](https://github.com/umar-afzaal/LumeniteFX), the original optical flow. The dense optical flow in `BaBa_Launcher.fx` is derived from it.

**Discord:** [https://discord.gg/7Cq5jvSamu](https://discord.gg/7Cq5jvSamu)
