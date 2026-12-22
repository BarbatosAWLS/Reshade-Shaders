/*---------------------------------------|
| ::        BaBa SSR Shared           :: |
|---------------------------------------*/

#pragma once

#include "bb_colorspace.fxh"
#include "bb_depth.fxh"

#define SSR_BLEND_MIRROR 31
#define SSR_BLEND_WET 32
#define SSR_BLEND_ADDITIVE 33

#define SSR_BLEND_TOOLTIP \
    "How reflections mix with the scene. Normal is physically based.\n" \
    "Mirror = replaces the surface\nWet Surface = darker, under a film of water\nAdditive Reflection = only adds light"

static const float SSR_MAX_DIST = 4.0;
static const float SSR_DIST_FADE = 10.0;
static const float SSR_MAX_HISTORY = 32.0;
static const float SSR_WET_DARKENING = 0.6;
static const float SSR_SKY_EDGE_FADE = 0.06;

bool SSR_IsReflectiveSurface(float3 normal, int surfaces, float threshold)
{
    bool isFloor = normal.y > threshold;
    bool isCeiling = normal.y < -threshold;
    bool isWall = !isFloor && !isCeiling;
    return (isFloor && (surfaces == 0 || surfaces >= 3)) ||
        (isCeiling && surfaces >= 2) ||
        (isWall && (surfaces == 1 || surfaces == 4));
}

float SSR_DepthFade(float depth, float fadeDistance)
{
    float fade = saturate((fadeDistance - depth) / max(fadeDistance, 0.001));
    return fade * fade;
}

float SSR_SkyFallback(float3 viewPos, float3 direction, float depth, float2 uv, float2 pScale, out float2 skyUV)
{
    float skyDistance = min(depth * 1.2 + 0.012, 10.0);
    float2 projectedUV = ViewPosToUV(viewPos + direction * skyDistance, pScale).xy;
    skyUV = saturate(projectedUV);
    return smoothstep(0.0, 0.2, 1.0 - uv.y) * saturate(direction.y * 5.0) *
        smoothstep(0.0, SSR_SKY_EDGE_FADE, min(projectedUV.x, 1.0 - projectedUV.x));
}

float3 SSR_SurfaceF0(float3 rawScene, float dielectric, float metallic)
{
    float3 albedo = GetStrictLinearAlbedo(rawScene) / GetPaperWhite();
    albedo /= max(1.0, max(albedo.r, max(albedo.g, albedo.b)));
    float3 metalF0 = saturate(albedo * max(1.0, dielectric / max(GetLuminance(albedo), 1e-4)));
    return lerp(dielectric.xxx, metalF0, metallic);
}

float3 SSR_Composite(int mode, float3 scene, float3 reflection, float mask, float3 F, float intensity, float surface)
{
    float3 result;
    if (mode == 0)
    {
        float3 kD = saturate(1.0 - (F * (mask * saturate(intensity))));
        result = (scene * kD) + reflection * F * intensity * mask;
    }
    else if (mode == SSR_BLEND_MIRROR)
    {
        result = lerp(scene, reflection, saturate(mask * intensity));
    }
    else if (mode == SSR_BLEND_WET)
    {
        float3 film = F * mask;
        float3 soaked = scene * lerp(1.0, SSR_WET_DARKENING, surface * saturate(intensity));
        result = soaked * (1.0 - film) + reflection * film * intensity;
    }
    else if (mode == SSR_BLEND_ADDITIVE)
    {
        result = scene + reflection * F * intensity * mask;
    }
    else
    {
        float amount = saturate(dot(F, float3(0.333, 0.333, 0.334)) * mask * intensity);
        result = bb::Blending::Blend(mode, scene, reflection, amount);
    }
    return result;
}
