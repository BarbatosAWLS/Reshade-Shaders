/*Copyright (c) 2020-2021 Advanced Micro Devices, Inc. All rights reserved.
Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
/*-------------------------------------------------|
| ::                   MiAO                     :: |
'--------------------------------------------------|
| Version: 1.6.0                                   |
| Author: Barbatos                                 |
| License: MIT                                     |
| Description: Simple ambient occlusion with repur-|
| posed content from FidelityFX CACAO              |
'-------------------------------------------------*/

#include ".\Includes\bb_reshade.fxh"
#include ".\Includes\bb_common.fxh"
#define _BABA_COLOR_CONTROLS 1
#include ".\Includes\bb_colorspace.fxh"
#include ".\Includes\bb_depth.fxh"
#include ".\Includes\bb_normal.fxh"
#include ".\Includes\bb_mv.fxh"
#include ".\Includes\bb_taa.fxh"
#include ".\Includes\bb_vertex.fxh"

//--------------------|
// :: Preprocessor :: |
//--------------------|
static const float2 BUFFER_RCP = float2(BUFFER_RCP_WIDTH, BUFFER_RCP_HEIGHT);
static const float MAX_HISTORY_FRAMES = 50.0;
static const float2 R2 = float2(0.75487766624669276005, 0.5698402909980532659114);
#define TWO_PI 6.2831854

//----------|
// :: UI :: |
//----------|
uniform float ShadowPow <
    ui_category = "Ambient Occlusion";
    ui_label = "Intensity";
    ui_tooltip = "Strength of the shadows.";
    ui_type = "drag";
    ui_min = 0.1; ui_max = 8.0; ui_step = 0.01;
> = 1.5;

uniform float Radius <
    ui_category = "Ambient Occlusion";
    ui_label = "Radius";
    ui_tooltip = "How far objects cast occlusion.";
    ui_type = "drag";
    ui_min = 0.1; ui_max = 10.0; ui_step = 0.01;
> = 5.0;

uniform int QualityPreset <
    ui_category = "Ambient Occlusion";
    ui_label = "Quality";
    ui_tooltip = "Higher = less noise, but costs more.";
    ui_type = "combo";
    ui_items = "Low (5 taps)\0Medium (12 taps)\0High (20 taps)\0Ultra (31 taps)\0";
> = 1;

uniform float RenderScale <
    ui_category = "Ambient Occlusion";
    ui_label = "Resolution";
    ui_tooltip = "Internal resolution of the occlusion. Lower = faster.";
    ui_type = "drag";
    ui_min = 0.3; ui_max = 1.0; ui_step = 0.01;
> = 0.5;

uniform float FadeDistance <
    ui_category = "Ambient Occlusion";
    ui_label = "Fade Distance";
    ui_tooltip = "Distance where the occlusion is gone.\nLower it if fog in the distance gets dark.";
    ui_type = "drag";
    ui_min = 0.01; ui_max = 1.0; ui_step = 0.01;
> = 1.0;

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

uniform int DebugView <
    ui_category = "Advanced";
    ui_category_closed = true;
    ui_label = "Debug View";
    ui_tooltip = "Shows an internal pass instead of the final image.";
    ui_type = "combo";
    ui_items = "Off\0AO Only\0";
> = 0;

static const int g_TapCounts[4] = { 5, 12, 20, 31 };

//----------------|
// :: Textures :: |
//----------------|
#ifndef _BABA_USE_HILBERT_LUT
    #if defined(USE_HILBERT_LUT) && !USE_HILBERT_LUT
        #define _BABA_USE_HILBERT_LUT 0
    #else
        #define _BABA_USE_HILBERT_LUT 1
    #endif
#endif

namespace MiAO
{
    sampler sDEPTH
    {
        Texture = BaBa_Launcher::LinearDepth;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
    };

    sampler sNORMALS
    {
        Texture = BaBa_Launcher::NormalMap;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
    };

    float SampleViewDepth(float2 uv)
    {
        return GetLod(sDEPTH, uv).r * RESHADE_DEPTH_LINEARIZATION_FAR_PLANE;
    }

    float3 SampleMiAONormal(float2 uv, float3 viewPosition)
    {
        float3 normal = NM_SampleNormal(sNORMALS, uv);

        if (dot(normal, -viewPosition) < 0.0)
            normal = -normal;
        return normal;
    }

    texture AO
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = R16F;
    };
    sampler sAO
    {
        Texture = AO;
    };

    texture DepthHalf
    {
        Width = BUFFER_WIDTH / 2;
        Height = BUFFER_HEIGHT / 2;
        Format = R32F;
    };
    sampler sDepthHalf
    {
        Texture = DepthHalf;
        MagFilter = POINT;
        MinFilter = POINT;
    };
    texture DepthQuarter
    {
        Width = BUFFER_WIDTH / 4;
        Height = BUFFER_HEIGHT / 4;
        Format = R32F;
    };
    sampler sDepthQuarter
    {
        Texture = DepthQuarter;
        MagFilter = POINT;
        MinFilter = POINT;
    };
    texture GBufLow
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };
    sampler sGBufLow
    {
        Texture = GBufLow;
        MagFilter = POINT;
        MinFilter = POINT;
        AddressU = Clamp;
        AddressV = Clamp;
    };

    texture History0
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };
    sampler sHistory0
    {
        Texture = History0;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
    };

    texture History1
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };
    sampler sHistory1
    {
        Texture = History1;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
    };
    
    texture Denoised
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = R16F;
    };
    sampler sDenoised
    {
        Texture = Denoised;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
        AddressU = Clamp;
        AddressV = Clamp;
    };

    texture RS_Prev
    {
        Width = 1;
        Height = 1;
        Format = R16F;
    };
    sampler sRS_Prev
    {
        Texture = RS_Prev;
        MagFilter = POINT;
        MinFilter = POINT;
    };

#include ".\Includes\bb_hilbert.fxh"

//----------------|
// :: Functions ::|
//----------------|

    float ScreenSpaceToViewSpaceDepth(float screenDepth)
    {
        return screenDepth * RESHADE_DEPTH_LINEARIZATION_FAR_PLANE;
    }

    float3 DepthBufferUVToViewSpace(float2 pos, float viewspaceDepth, float2 pScale)
    {
        float3 ret;
        float2 ndc = pos * 2.0 - 1.0;
        ndc.y = -ndc.y;
        
        ret.xy = (pScale * ndc) * viewspaceDepth;
        ret.z = viewspaceDepth;
        return ret;
    }

    static const float CACAO_SHADOW_STRENGTH = 4.3;
    static const float CACAO_LOOKUP_RADIUS = 0.85;
    static const float CACAO_NEAR_LIMIT = 1.2;
    static const float CACAO_HALO_REDUCTION = 0.6;
    static const float CACAO_DETAIL_STRENGTH = 0.5;
    static const float CACAO_DEPTH_PRECISION = 0.9992;
    static const float CACAO_HORIZON_THRESHOLD = 0.04;
    static const float CACAO_SHADOW_CLAMP = 0.98;

    float2 GetSamplePattern(int index, float2 noise)
    {
        float2 offset = frac(R2 * float(index) + noise);
        float2 dir;
        sincos(offset.y * TWO_PI, dir.y, dir.x);
        return dir * sqrt(offset.x);
    }

    float CalculatePixelObscurance(float3 pixelNormal, float3 hitDelta, float falloffCalcMulSq)
    {
        float lengthSq = dot(hitDelta, hitDelta);
        float invLength = rsqrt(lengthSq);
        float NdotD = dot(pixelNormal, hitDelta) * invLength;
    
        float falloffMult = max(0.0, lengthSq * falloffCalcMulSq + 1.0);
        return max(0, NdotD - CACAO_HORIZON_THRESHOLD) * falloffMult;
    }

    float ViewDepthAt(int2 px)
    {
        return SampleViewDepth((float2(clamp(px, int2(0, 0), int2(BUFFER_WIDTH, BUFFER_HEIGHT) - 1)) + 0.5) * BUFFER_RCP);
    }

    float3 ViewPositionAt(int2 px, float viewZ, float2 pScale)
    {
        return DepthBufferUVToViewSpace((float2(px) + 0.5) * BUFFER_RCP, viewZ, pScale);
    }

    float MipSmartAverage(float4 depths)
    {
        float closest = min(min(depths.x, depths.y), min(depths.z, depths.w));
        float4 dists = depths - closest;
        float4 weights = saturate(dists * dists * (-1.0 / (Radius * Radius)) + 1.0);
        return dot(weights, depths) / dot(weights, 1.0);
    }
    void SSAOTapInner(inout float obscuranceSum, inout float weightSum, int2 home, float2 offsetPx,
                      float3 pixCenterPos, float3 pixelNormal, float falloffCalcMulSq, float negRecRadius, float2 pScale)
    {
        int2 px = home + int2(round(offsetPx));
        float scale = 2.0;
        int2 texel = int2(floor(float2(px) * 0.5));
        float z;
        [branch]
        if (dot(offsetPx, offsetPx) > 80.0 * 80.0)
        {
            scale = 4.0;
            texel = int2(floor(float2(px) * 0.25));
            z = tex2Dfetch(sDepthQuarter, clamp(texel, int2(0, 0), int2(BUFFER_WIDTH / 4, BUFFER_HEIGHT / 4) - 1)).r;
        }
        else
        {
            z = tex2Dfetch(sDepthHalf, clamp(texel, int2(0, 0), int2(BUFFER_WIDTH / 2, BUFFER_HEIGHT / 2) - 1)).r;
        }
        float2 uv = (float2(texel) + 0.5) * scale * BUFFER_RCP;
        float3 hitDelta = DepthBufferUVToViewSpace(uv, z, pScale) - pixCenterPos;
        float obscurance = CalculatePixelObscurance(pixelNormal, hitDelta, falloffCalcMulSq);
        float reduct = saturate(max(0.0, -hitDelta.z) * negRecRadius + 2.0);
        float weight = CACAO_HALO_REDUCTION * reduct + (1.0 - CACAO_HALO_REDUCTION);

        obscuranceSum += obscurance * weight;
        weightSum += weight;
    }

/*--------------------.
| :: Vertex Shader :: |
'--------------------*/

    void VS_MiAO(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_FullScreen(id, outStruct, FOV);
    }

    void VS_MiAO_LowRes(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, FOV, RenderScale);
    }

    void VS_MiAO_Even(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, FOV, ((uint(FRAME_COUNT) % 2u) == 0u) ? RenderScale : 0.0);
    }

    void VS_MiAO_Odd(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, FOV, ((uint(FRAME_COUNT) % 2u) != 0u) ? RenderScale : 0.0);
    }

/*--------------------.
| :: Pixel Shaders :: |
'--------------------*/


    float PS_DepthHalf(VS_OUTPUT input) : SV_Target
    {
        int2 p = int2(input.vpos.xy) * 2;
        return MipSmartAverage(float4(ViewDepthAt(p), ViewDepthAt(p + int2(1, 0)), ViewDepthAt(p + int2(0, 1)), ViewDepthAt(p + int2(1, 1))));
    }

    float PS_DepthQuarter(VS_OUTPUT input) : SV_Target
    {
        int2 p = int2(input.vpos.xy) * 2;
        int2 m = int2(BUFFER_WIDTH / 2, BUFFER_HEIGHT / 2) - 1;
        return MipSmartAverage(float4(tex2Dfetch(sDepthHalf, min(p, m)).r, tex2Dfetch(sDepthHalf, min(p + int2(1, 0), m)).r,
                                      tex2Dfetch(sDepthHalf, min(p + int2(0, 1), m)).r, tex2Dfetch(sDepthHalf, min(p + int2(1, 1), m)).r));
    }

    float GenerateSSAO(VS_OUTPUT input, out float4 outGBuf)
    {
        int2 home = int2(input.vpos.xy / RenderScale);
        float2 scaled_uv = (float2(home) + 0.5) * BUFFER_RCP;
        float pixZ = ViewDepthAt(home);
        float3 pixCenterPos = DepthBufferUVToViewSpace(scaled_uv, pixZ, input.pScale);
        float3 pixelNormal = SampleMiAONormal(scaled_uv, pixCenterPos);
        outGBuf = float4(pixelNormal, pixZ);
        if (pixZ >= RESHADE_DEPTH_LINEARIZATION_FAR_PLANE * 0.999) return 1.0;

        float pixLZ = ViewDepthAt(home + int2(-1, 0));
        float pixRZ = ViewDepthAt(home + int2( 1, 0));
        float pixTZ = ViewDepthAt(home + int2( 0, -1));
        float pixBZ = ViewDepthAt(home + int2( 0, 1));
        float effectRadius = Radius * (saturate(length(pixCenterPos) * input.pScale.y / (Radius * CACAO_NEAR_LIMIT)) * 0.8 + 0.2);
        float pixelSizeAtZ = pixZ * 2.0 * input.pScale.y * BUFFER_RCP.y;
        float pixLookupRadius = CACAO_LOOKUP_RADIUS * effectRadius / pixelSizeAtZ;
        float nearScreenBorder = min(min(scaled_uv.x, 1.0 - scaled_uv.x), min(scaled_uv.y, 1.0 - scaled_uv.y));
        pixLookupRadius *= saturate(10.0 * nearScreenBorder + 0.6);
        float falloffCalcMulSq = -1.0 / (effectRadius * effectRadius);
        float negRecRadius = -1.0 / effectRadius;

        uint2 random_coord = uint2(input.vpos.xy);
        uint pseudoRandomIndex = (random_coord.y * 2u + random_coord.x) % 5u;
        float angle = (pseudoRandomIndex / 5.0) * 2.0 * PI;
        float2 noise = SpatioTemporalNoise(random_coord, EnableTemporal ? FRAME_COUNT : 0);
        angle += noise.x * 2.0 * PI;

        float s, c;
        sincos(angle, s, c);
        float2 rs = float2(c, s) * pixLookupRadius;
        float2x2 rotScale = float2x2(rs.x, rs.y, -rs.y, rs.x);
        pixCenterPos *= CACAO_DEPTH_PRECISION;

        float obscuranceSum = 0.0;
        float weightSum = 0.0;
        float4 edgesLRTB = NM_CalculateDepthEdges(pixZ, pixLZ, pixRZ, pixTZ, pixBZ);
        {
            float detailFalloff = 4.0 * falloffCalcMulSq;
            float4 detail;
            detail.x = CalculatePixelObscurance(pixelNormal, ViewPositionAt(home + int2(-1, 0), pixLZ, input.pScale) - pixCenterPos, detailFalloff);
            detail.y = CalculatePixelObscurance(pixelNormal, ViewPositionAt(home + int2( 1, 0), pixRZ, input.pScale) - pixCenterPos, detailFalloff);
            detail.z = CalculatePixelObscurance(pixelNormal, ViewPositionAt(home + int2( 0, -1), pixTZ, input.pScale) - pixCenterPos, detailFalloff);
            detail.w = CalculatePixelObscurance(pixelNormal, ViewPositionAt(home + int2( 0, 1), pixBZ, input.pScale) - pixCenterPos, detailFalloff);
            obscuranceSum += CACAO_DETAIL_STRENGTH * dot(detail, edgesLRTB);
        }

        const int numberOfTaps = g_TapCounts[clamp(QualityPreset, 0, 3)];
        [loop]
        for (int i = 0; i < numberOfTaps; i++)
        {
            float2 sampleOffset = mul(rotScale, GetSamplePattern(i, noise));
            SSAOTapInner(obscuranceSum, weightSum, home, sampleOffset, pixCenterPos, pixelNormal, falloffCalcMulSq, negRecRadius, input.pScale);
            SSAOTapInner(obscuranceSum, weightSum, home, -sampleOffset, pixCenterPos, pixelNormal, falloffCalcMulSq, negRecRadius, input.pScale);
        }

        float obscurance = obscuranceSum / max(weightSum, 1e-4);
        float fadeOut = 1.0 - smoothstep(0.5 * FadeDistance, FadeDistance, pixZ / RESHADE_DEPTH_LINEARIZATION_FAR_PLANE);
        float edgeFadeoutFactor = saturate((1.0 - edgesLRTB.x - edgesLRTB.y) * 0.35) + saturate((1.0 - edgesLRTB.z - edgesLRTB.w) * 0.35);
        fadeOut *= saturate(1.0 - edgeFadeoutFactor);

        obscurance = min(CACAO_SHADOW_STRENGTH * obscurance, CACAO_SHADOW_CLAMP);
        obscurance *= fadeOut;
        float occlusion = 1.0 - obscurance;
        occlusion = pow(saturate(occlusion), ShadowPow);

        return occlusion;
    }

    void PS_GenerateSSAO(VS_OUTPUT input, out float outAO : SV_Target0, out float4 outGBuf : SV_Target1)
    {
        outAO = 1.0;
        outGBuf = 0.0;
        if (any(input.uv > RenderScale)) discard;
        outAO = GenerateSSAO(input, outGBuf);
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
        if (EnableTemporal && FRAME_COUNT > 1 && abs(RenderScale - prevRenderScale) <= 0.001 && rawDepth < 0.999 &&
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
        if (any(input.uv > RenderScale))
            discard;
        outHistory = ComputeTAA(input, sHistory1);
    }

    void PS_SpatioTemporal1(VS_OUTPUT input, out float4 outHistory : SV_Target)
    {
        outHistory = 1.0;
        if (any(input.uv > RenderScale))
            discard;
        outHistory = ComputeTAA(input, sHistory0);
    }

    void PS_Denoise(VS_OUTPUT input, out float outAO : SV_Target)
    {
        if (uint(FRAME_COUNT) % 2u == 0u)
            outAO = TAA_AtrousFilter(input.uv, sHistory0, sGBufLow, 1.0, RenderScale).r;
        else
            outAO = TAA_AtrousFilter(input.uv, sHistory1, sGBufLow, 1.0, RenderScale).r;
    }

    float4 PS_Apply(VS_OUTPUT input) : SV_Target
    {
        float4 color = GetColor(input.uv);
        float linear_depth = GetDepth(input.uv);

        if (linear_depth >= 0.999) return color;

        float view_depth = ScreenSpaceToViewSpaceDepth(linear_depth);
        float3 normal = SampleMiAONormal(input.uv, DepthBufferUVToViewSpace(input.uv, view_depth, input.pScale));
        float ao = TAA_UpsampleOcclusion(input.uv, view_depth, normal, RenderScale, sDenoised, sGBufLow);

        if (DebugView == 1)
            return float4(ao.xxx, 1.0);
        return float4(ApplyOcclusion(color.rgb, ao, 0.0), color.a);
    }

    void PS_SaveScale(VS_OUTPUT input, out float outScale : SV_Target)
    {
        outScale = RenderScale;
    }
    
    technique MiAO
    <
    ui_label = "BaBa: MiAO";
    ui_tooltip = "Requires 'BaBa: Launcher' enabled ABOVE this effect in the list.\n"
                 "Without it, depth/normals will be invalid and the effect won't work correctly.";
    >
    {
        pass DepthHalf
        {
            VertexShader = VS_MiAO;
            PixelShader = PS_DepthHalf;
            RenderTarget = DepthHalf;
        }
        pass DepthQuarter
        {
            VertexShader = VS_MiAO;
            PixelShader = PS_DepthQuarter;
            RenderTarget = DepthQuarter;
        }
        pass GenerateAO
        {
            PrimitiveTopology = TRIANGLESTRIP;
            VertexCount = 4;
            VertexShader = VS_MiAO_LowRes;
            PixelShader = PS_GenerateSSAO;
            RenderTarget0 = AO;
            RenderTarget1 = GBufLow;
        }
        pass SpatioTemporal0
        {
            PrimitiveTopology = TRIANGLESTRIP;
            VertexCount = 4;
            VertexShader = VS_MiAO_Even;
            PixelShader = PS_SpatioTemporal0;
            RenderTarget = History0;
        }
        pass SpatioTemporal1
        {
            PrimitiveTopology = TRIANGLESTRIP;
            VertexCount = 4;
            VertexShader = VS_MiAO_Odd;
            PixelShader = PS_SpatioTemporal1;
            RenderTarget = History1;
        }
        pass Denoise
        {
            PrimitiveTopology = TRIANGLESTRIP;
            VertexCount = 4;
            VertexShader = VS_MiAO_LowRes;
            PixelShader = PS_Denoise;
            RenderTarget = Denoised;
        }
        pass SaveScale
        {
            VertexShader = VS_MiAO;
            PixelShader = PS_SaveScale;
            RenderTarget = RS_Prev;
        }
        pass Apply
        {
            VertexShader = VS_MiAO;
            PixelShader = PS_Apply;
        }
    }
}
