
/*
///////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
// Copyright (C) 2016-2021, Intel Corporation
//
// SPDX-License-Identifier: MIT
//
// XeGTAO is based on GTAO/GTSO "Jimenez et al. / Practical Real-Time Strategies for Accurate Indirect Occlusion",
// https://www.activision.com/cdn/research/Practical_Real_Time_Strategies_for_Accurate_Indirect_Occlusion_NEW%20VERSION_COLOR.pdf
//
// Implementation: Filip Strugar (filip.strugar@intel.com), Steve Mccalla <stephen.mccalla@intel.com>               (\_/)
// Version:        (see XeGTAO.h)                                                                                   (='.'=)
// Details:        https://github.com/GameTechDev/XeGTAO                                                            (")_(")
//
///////////////////////////////////////////////////////////////////////////////////////////////////////////////////////

/*----------------------------------------------|
| ::           Barbatos XeGTAO               :: |
|-----------------------------------------------|
| Version: 1.6.0                                |
| Author: Barbatos                              |
'----------------------------------------------*/

#include ".\Includes\bb_reshade.fxh"
#include ".\Includes\bb_common.fxh"
#define _BABA_COLOR_CONTROLS 1
#include ".\Includes\bb_colorspace.fxh"
#include ".\Includes\bb_normal.fxh"
#include ".\Includes\bb_mv.fxh"
#include ".\Includes\bb_taa.fxh"
#include ".\Includes\bb_vertex.fxh"

#ifndef _BABA_USE_HILBERT_LUT
    #if defined(USE_HILBERT_LUT) && !USE_HILBERT_LUT
        #define _BABA_USE_HILBERT_LUT 0
    #else
        #define _BABA_USE_HILBERT_LUT 1
    #endif
#endif

static const float PI_HALF = 1.5707963267948966192313216916398;

#define S_PC MagFilter=POINT;MinFilter=POINT;MipFilter=POINT;AddressU=Clamp;AddressV=Clamp;
#define S_LC MagFilter=LINEAR;MinFilter=LINEAR;MipFilter=LINEAR;AddressU=Clamp;AddressV=Clamp;

//----------|
// :: UI :: |
//----------|

uniform float Intensity <
    ui_category = "Ambient Occlusion";
    ui_label = "Intensity";
    ui_tooltip = "Strength of the shadows.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 2.0; ui_step = 0.01;
> = 1.0;

uniform float EffectRadius <
    ui_category = "Ambient Occlusion";
    ui_label = "Radius";
    ui_tooltip = "How far objects cast occlusion.";
    ui_type = "drag";
    ui_min = 0.1; ui_max = 50.0; ui_step = 0.01;
> = 2.0;

uniform bool EnableDistantRadius <
    ui_category = "Ambient Occlusion";
    ui_label = "Large Shadows";
    ui_tooltip = "Grows the radius with distance.\nShades whole rooms and far objects, much darker.";
> = false;

uniform float3 OcclusionColor <
    ui_category = "Ambient Occlusion";
    ui_label = "Occlusion Color";
    ui_tooltip = "Color of the occluded areas.";
    ui_type = "color";
> = float3(0.0, 0.0, 0.0);

uniform int QualityLevel <
    ui_category = "Ambient Occlusion";
    ui_label = "Quality";
    ui_tooltip = "Higher = less noise, but costs more.\nUltra also catches thinner objects, so it looks darker.";
    ui_type = "combo";
    ui_items = "Low (2 directions, 2 steps)\0Medium (3 directions, 3 steps)\0High (9 directions, 3 steps)\0Ultra (9 directions, 9 steps)\0";
> = 2;

uniform float RenderScale <
    ui_category = "Ambient Occlusion";
    ui_label = "Resolution";
    ui_tooltip = "Internal resolution of the occlusion. Lower = faster.";
    ui_type = "drag";
    ui_min = 0.3; ui_max = 1.0; ui_step = 0.01;
> = 0.5;

uniform float FOV <
    ui_category = "Ambient Occlusion";
    ui_label = "Game FOV";
    ui_tooltip = "Must match the vertical FOV of the game.";
    ui_type = "drag";
    ui_min = 15.0; ui_max = 120.0; ui_step = 0.1;
> = 60.0;

uniform bool EnableTemporal <
    ui_category = "Ambient Occlusion";
    ui_label = "Temporal Denoiser";
    ui_tooltip = "Cleans the noise with previous frames.";
> = true;


uniform int ViewMode <
    ui_category = "Advanced";
    ui_category_closed = true;
    ui_label = "Debug View";
    ui_tooltip = "Shows an internal pass instead of the final image.";
    ui_type = "combo";
    ui_items = "Off\0AO Only\0";
> = 0;

//----------------|
// :: Textures :: |
//----------------|
namespace BaBa_XeGTAO
{
    static const float DEPTH_SCALE = 100.0;
    static const float DEPTH_PRECISION = 0.99920;
    static const float DEPTH_MIP_OFFSET = 5.3;
    static const float SKY_DEPTH = 0.999;
    static const float FALLOFF_RANGE = 0.6;
    static const float FINAL_POWER = 0.8;
    static const float MAX_HISTORY_FRAMES = 32.0;

    sampler sNormal
    {
        Texture = BaBa_Launcher::NormalMap;
        S_LC
    };

    texture DepthMip1 { Width = BUFFER_WIDTH / 2; Height = BUFFER_HEIGHT / 2; Format = R32F; };
    sampler sDepthMip1 { Texture = DepthMip1; S_PC };
    texture DepthMip2 { Width = BUFFER_WIDTH / 4; Height = BUFFER_HEIGHT / 4; Format = R32F; };
    sampler sDepthMip2 { Texture = DepthMip2; S_PC };
    texture DepthMip3 { Width = BUFFER_WIDTH / 8; Height = BUFFER_HEIGHT / 8; Format = R32F; };
    sampler sDepthMip3 { Texture = DepthMip3; S_PC };

    texture AO { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = R16F; };
    sampler sAO { Texture = AO; S_LC };

    texture GBufLow { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
    sampler sGBufLow { Texture = GBufLow; S_PC };

    texture History0 { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
    sampler sHistory0 { Texture = History0; S_LC };
    texture History1 { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
    sampler sHistory1 { Texture = History1; S_LC };

    texture Denoised { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = R16F; };
    sampler sDenoised { Texture = Denoised; S_LC };

    texture RS_Prev { Width = 1; Height = 1; Format = R16F; };
    sampler sRS_Prev { Texture = RS_Prev; S_PC };

#define BB_HILBERT_TEMPORAL_AND 1
#include ".\Includes\bb_hilbert.fxh"

    //----------------|
    // :: Functions ::|
    //----------------|

    float XeGTAO_FastSqrt(float x)
    {
#if __RENDERER__ >= 0xa000
        return asfloat(0x1fbd1df5 + (asint(x) >> 1));
#else
        return sqrt(x);
#endif
    }

    float XeGTAO_FastACos(float inX)
    {
        float x = abs(inX);
        float res = (-0.156583 * x + PI_HALF) * XeGTAO_FastSqrt(1.0 - x);
        return (inX >= 0.0) ? res : PI - res;
    }

    float XeGTAO_DepthMIPFilter(float4 depths)
    {
        float maxDepth = max(max(depths.x, depths.y), max(depths.z, depths.w));
        float effectRadius = 0.75 * EffectRadius;
        float falloffRange = FALLOFF_RANGE * effectRadius;
        float falloffFrom = effectRadius * (1.0 - FALLOFF_RANGE);
        float4 weights = saturate((maxDepth - depths) * (-1.0 / falloffRange) + falloffFrom / falloffRange + 1.0);
        return dot(weights, depths) / dot(weights, 1.0);
    }

    float XeGTAO_DepthMIP(sampler sInput, float2 vpos, int divisor)
    {
        int2 p = int2(vpos) * 2;
        int2 m = int2(BUFFER_WIDTH, BUFFER_HEIGHT) / divisor - 1;
        return XeGTAO_DepthMIPFilter(float4(tex2Dfetch(sInput, min(p, m)).r, tex2Dfetch(sInput, min(p + int2(1, 0), m)).r,
                                            tex2Dfetch(sInput, min(p + int2(0, 1), m)).r, tex2Dfetch(sInput, min(p + int2(1, 1), m)).r));
    }

    float DepthAt(float2 uv, float level)
    {
        float z;
        [branch]
        if (level < 0.5)
            z = GetDepthPoint(uv) * DEPTH_SCALE;
        else if (level < 1.5)
            z = tex2Dlod(sDepthMip1, float4(uv, 0.0, 0.0)).r;
        else if (level < 2.5)
            z = tex2Dlod(sDepthMip2, float4(uv, 0.0, 0.0)).r;
        else
            z = tex2Dlod(sDepthMip3, float4(uv, 0.0, 0.0)).r;
        return z;
    }

    float XeGTAO_HorizonArc(float h, float n, float cosNorm)
    {
        return (cosNorm + 2.0 * h * sin(n) - cos(2.0 * h - n)) * 0.25;
    }

    float XeGTAO_MainPass(float2 uv, float viewspaceZ, float3 viewspaceNormal, float2 pScale, float2 localNoise)
    {
        float3 pixCenterPos = UVToViewPos(uv, viewspaceZ, pScale);
        float3 viewVec = normalize(-pixCenterPos);

        float sliceCount = 9.0;
        float stepsPerSlice = 3.0;
        if (QualityLevel == 0) { sliceCount = 2.0; stepsPerSlice = 2.0; }
        else if (QualityLevel == 1) { sliceCount = 3.0; }
        else if (QualityLevel == 3) { stepsPerSlice = 9.0; }

        float effectRadius = EffectRadius + (EnableDistantRadius ? viewspaceZ : 0.0);
        float falloffRange = FALLOFF_RANGE * effectRadius;
        float falloffMul = -1.0 / falloffRange;
        float falloffAdd = effectRadius * (1.0 - FALLOFF_RANGE) / falloffRange + 1.0;

        float screenspaceRadius = effectRadius / (viewspaceZ * 2.0 * pScale.x * bb::PixelSize.x);
        float minS = 1.3 / screenspaceRadius;
        float visibility = saturate((10.0 - screenspaceRadius) * 0.01) * 0.5;

        [loop]
        for (float slice = 0.0; slice < sliceCount; slice += 1.0)
        {
            float sinPhi, cosPhi;
            sincos((slice + localNoise.x) / sliceCount * PI, sinPhi, cosPhi);

            float2 omega = float2(cosPhi, -sinPhi) * screenspaceRadius;
            float3 directionVec = float3(cosPhi, sinPhi, 0.0);
            float3 orthoDirectionVec = directionVec - dot(directionVec, viewVec) * viewVec;
            float3 axisVec = normalize(cross(orthoDirectionVec, viewVec));
            float3 projectedNormalVec = viewspaceNormal - axisVec * dot(viewspaceNormal, axisVec);

            float projectedNormalVecLength = length(projectedNormalVec);
            float cosNorm = saturate(dot(projectedNormalVec, viewVec) / projectedNormalVecLength);
            float n = sign(dot(orthoDirectionVec, projectedNormalVec)) * XeGTAO_FastACos(cosNorm);

            float2 lowHorizonCos = float2(-sin(n), sin(n));
            float2 horizonCos = lowHorizonCos;

            [loop]
            for (float step = 0.0; step < stepsPerSlice; step += 1.0)
            {
                float stepNoise = frac(localNoise.y + (slice + step * stepsPerSlice) * 0.6180339887498948482);
                float s = (step + stepNoise) / stepsPerSlice;
                s = s * s + minS;

                float2 offsetPx = round(s * omega);
                float2 sampleOffset = offsetPx * bb::PixelSize;
                float level = clamp(0.5 * log2(max(dot(offsetPx, offsetPx), 1.0)) - DEPTH_MIP_OFFSET, 0.0, 3.0);

                float2 uv0 = uv + sampleOffset;
                float2 uv1 = uv - sampleOffset;
                float3 sampleDelta0 = UVToViewPos(uv0, DepthAt(uv0, level), pScale) - pixCenterPos;
                float3 sampleDelta1 = UVToViewPos(uv1, DepthAt(uv1, level), pScale) - pixCenterPos;

                float2 sampleDist = float2(length(sampleDelta0), length(sampleDelta1));
                float2 weight = saturate(sampleDist * falloffMul + falloffAdd);
                float2 shc = float2(dot(sampleDelta0, viewVec), dot(sampleDelta1, viewVec)) / sampleDist;
                horizonCos = max(horizonCos, lerp(lowHorizonCos, shc, weight));
            }

            float h0 = -XeGTAO_FastACos(horizonCos.y);
            float h1 = XeGTAO_FastACos(horizonCos.x);
            visibility += lerp(projectedNormalVecLength, 1.0, 0.05) *
                (XeGTAO_HorizonArc(h0, n, cosNorm) + XeGTAO_HorizonArc(h1, n, cosNorm)) / sliceCount * 1.0;
        }
        return saturate(max(0.03, pow(max(1e-5, visibility), FINAL_POWER)));
    }

/*--------------------.
| :: Vertex Shaders :: |
'--------------------*/

    void VS_GTAO(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_FullScreen(id, outStruct, FOV);
    }

    void VS_LowRes(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, FOV, RenderScale);
    }

    void VS_Even(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, FOV, ((uint(FRAME_COUNT) % 2u) == 0u) ? RenderScale : 0.0);
    }

    void VS_Odd(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, FOV, ((uint(FRAME_COUNT) % 2u) != 0u) ? RenderScale : 0.0);
    }

/*--------------------.
| :: Pixel Shaders :: |
'--------------------*/


    float PS_DepthMip1(VS_OUTPUT input) : SV_Target
    {
        float2 p = floor(input.vpos.xy) * 2.0 + 0.5;
        float2 px = bb::PixelSize;
        return XeGTAO_DepthMIPFilter(float4(GetDepthPoint(p * px), GetDepthPoint((p + float2(1.0, 0.0)) * px),
                                            GetDepthPoint((p + float2(0.0, 1.0)) * px), GetDepthPoint((p + 1.0) * px)) * DEPTH_SCALE);
    }

    float PS_DepthMip2(VS_OUTPUT input) : SV_Target
    {
        return XeGTAO_DepthMIP(sDepthMip1, input.vpos.xy, 2);
    }

    float PS_DepthMip3(VS_OUTPUT input) : SV_Target
    {
        return XeGTAO_DepthMIP(sDepthMip2, input.vpos.xy, 4);
    }

    void PS_GTAO_Main(VS_OUTPUT input, out float outAO : SV_Target0, out float4 outGBuf : SV_Target1)
    {
        outAO = 1.0;
        outGBuf = 0.0;
        if (any(input.uv > RenderScale)) discard;

        float2 uv = (floor(input.vpos.xy / RenderScale) + 0.5) * bb::PixelSize;
        float depth = GetDepthPoint(uv);
        float3 normal = NM_SampleNormal(sNormal, uv);
        outGBuf = float4(normal, depth * DEPTH_SCALE);

        [branch]
        if (depth < SKY_DEPTH)
        {
            float2 noise = SpatioTemporalNoise(uint2(input.vpos.xy), EnableTemporal ? FRAME_COUNT : 0);
            outAO = XeGTAO_MainPass(uv, depth * DEPTH_SCALE * DEPTH_PRECISION, normal, input.pScale, noise);
        }
    }

    float4 ComputeTAA(VS_OUTPUT input, sampler sHistoryParams)
    {
        float2 viewUV = input.uv / RenderScale;
        float prevRenderScale = tex2Dlod(sRS_Prev, float4(0, 0, 0, 0)).x;
        float4 result = float4(GetLod(sAO, input.uv).r, GetLod(sGBufLow, input.uv).w, 1.0, 0.0);

        float rawDepth = TAA_GetStableDepth(viewUV);
        float2 velocity = MV_GetVelocity(viewUV);
        float2 reprojected_view_uv = viewUV + velocity;

        [branch]
        if (EnableTemporal && FRAME_COUNT > 1 && abs(RenderScale - prevRenderScale) <= 0.001 && rawDepth < SKY_DEPTH &&
            all(saturate(reprojected_view_uv) == reprojected_view_uv))
        {
            float geometry_confidence = TAA_GetNormalHistoryConfidence(viewUV, reprojected_view_uv, 1.0);
            result = TAA_AccumulateLowRes(sAO, sHistoryParams, sGBufLow, input.uv, reprojected_view_uv, RenderScale,
                MAX_HISTORY_FRAMES, geometry_confidence, velocity);
        }
        return result;
    }

    void PS_SpatioTemporal0(VS_OUTPUT input, out float4 outHistory : SV_Target)
    {
        outHistory = 1.0;
        if (any(input.uv > RenderScale)) discard;
        outHistory = ComputeTAA(input, sHistory1);
    }

    void PS_SpatioTemporal1(VS_OUTPUT input, out float4 outHistory : SV_Target)
    {
        outHistory = 1.0;
        if (any(input.uv > RenderScale)) discard;
        outHistory = ComputeTAA(input, sHistory0);
    }

    void PS_Denoise(VS_OUTPUT input, out float outAO : SV_Target)
    {
        if ((uint(FRAME_COUNT) % 2u) == 0u)
            outAO = TAA_AtrousFilter(input.uv, sHistory0, sGBufLow, 1.0, RenderScale).r;
        else
            outAO = TAA_AtrousFilter(input.uv, sHistory1, sGBufLow, 1.0, RenderScale).r;
    }

    void PS_SaveScale(VS_OUTPUT input, out float outScale : SV_Target)
    {
        outScale = RenderScale;
    }

    float4 PS_Output(VS_OUTPUT input) : SV_Target
    {
        float4 color = GetColor(input.uv);
        float depth = GetDepth(input.uv);

        if (depth >= SKY_DEPTH || depth < 0.0001)
            return color;

        float3 normal = NM_SampleNormal(sNormal, input.uv);
        float visibility = TAA_UpsampleOcclusion(input.uv, depth * DEPTH_SCALE, normal, RenderScale, sDenoised, sGBufLow);
        float fade = 1.0 - smoothstep(0.95, 1.0, depth);
        float ao = 1.0 - saturate((1.0 - visibility) * Intensity) * fade;

        if (ViewMode == 1)
            return float4(ao.xxx, 1.0);
        return float4(ApplyOcclusion(color.rgb, ao, OcclusionColor), color.a);
    }

    technique BaBa_XeGTAO
    <
    ui_label = "BaBa: XeGTAO";
    ui_tooltip = "Requires 'BaBa: Launcher' enabled ABOVE this effect in the list.\n"
                 "Without it, depth/normals will be invalid and the effect won't work correctly.";
    >
    {
        pass DepthMip1
        {
            VertexShader = VS_GTAO;
            PixelShader = PS_DepthMip1;
            RenderTarget = DepthMip1;
        }
        pass DepthMip2
        {
            VertexShader = VS_GTAO;
            PixelShader = PS_DepthMip2;
            RenderTarget = DepthMip2;
        }
        pass DepthMip3
        {
            VertexShader = VS_GTAO;
            PixelShader = PS_DepthMip3;
            RenderTarget = DepthMip3;
        }
        pass GTAO_Main
        {
            PrimitiveTopology = TRIANGLESTRIP;
            VertexCount = 4;
            VertexShader = VS_LowRes;
            PixelShader = PS_GTAO_Main;
            RenderTarget0 = AO;
            RenderTarget1 = GBufLow;
        }
        pass SpatioTemporal0
        {
            PrimitiveTopology = TRIANGLESTRIP;
            VertexCount = 4;
            VertexShader = VS_Even;
            PixelShader = PS_SpatioTemporal0;
            RenderTarget = History0;
        }
        pass SpatioTemporal1
        {
            PrimitiveTopology = TRIANGLESTRIP;
            VertexCount = 4;
            VertexShader = VS_Odd;
            PixelShader = PS_SpatioTemporal1;
            RenderTarget = History1;
        }
        pass Denoise
        {
            PrimitiveTopology = TRIANGLESTRIP;
            VertexCount = 4;
            VertexShader = VS_LowRes;
            PixelShader = PS_Denoise;
            RenderTarget = Denoised;
        }
        pass SaveScale
        {
            VertexShader = VS_GTAO;
            PixelShader = PS_SaveScale;
            RenderTarget = RS_Prev;
        }
        pass Output
        {
            VertexShader = VS_GTAO;
            PixelShader = PS_Output;
        }
    }
}
