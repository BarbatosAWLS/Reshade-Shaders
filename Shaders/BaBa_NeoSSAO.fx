/*----------------------------------------------|
| ::                NeoSSAO                  :: |
|-----------------------------------------------|
| Version: 3.0.0                                |
| Author: Barbatos                              |
| License: MIT                                  |
|                                               |
| Credits:                                      |
| GT-VBAO by Mirko Salm (TinyTexel)             |
|   shadertoy.com/view/XXGSDd, wc2SzR           |
|   License: CC0 1.0 or MIT                     |
| Visibility Bitmask by Therrien et al. (2023)  |
|   arxiv.org/abs/2301.11376                    |
|----------------------------------------------*/

#include ".\Includes\bb_reshade.fxh"
#include ".\Includes\bb_common.fxh"
#define _BABA_COLOR_CONTROLS 1
#include ".\Includes\bb_colorspace.fxh"
#include ".\Includes\bb_depth.fxh"
#include ".\Includes\bb_normal.fxh"
#include ".\Includes\bb_mv.fxh"
#include ".\Includes\bb_taa.fxh"
#include ".\Includes\bb_noise.fxh"
#include ".\Includes\bb_vertex.fxh"

//----------|
// :: UI :: |
//----------|

uniform float Intensity <
    ui_category = "Ambient Occlusion";
    ui_label = "Intensity";
    ui_tooltip = "Strength of the shadows. 1 = physically measured.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 5.0; ui_step = 0.01;
> = 1.5;

uniform float AORadius <
    ui_category = "Ambient Occlusion";
    ui_label = "Radius";
    ui_tooltip = "How far objects cast occlusion.";
    ui_type = "drag";
    ui_min = 0.1; ui_max = 50.0; ui_step = 0.01;
> = 10.0;

uniform float Thickness <
    ui_category = "Ambient Occlusion";
    ui_label = "Thickness";
    ui_tooltip = "Assumed thickness of objects.\nLower lets light pass behind thin things.";
    ui_type = "drag";
    ui_min = 0.1; ui_max = 10.0; ui_step = 0.01;
> = 2.0;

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
    ui_items = "Low (1 direction, 8 steps)\0Medium (2 directions, 8 steps)\0High (4 directions, 8 steps)\0Ultra (4 directions, 16 steps)\0";
> = 1;

uniform float RenderScale <
    ui_category = "Ambient Occlusion";
    ui_label = "Resolution";
    ui_tooltip = "Internal resolution of the occlusion. Lower = faster.";
    ui_type = "drag";
    ui_min = 0.25; ui_max = 1.0; ui_step = 0.05;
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

uniform bool EnableTAA <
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

namespace NeoSSAO
{
    static const float HALF_PI_F = 1.5707963267948966;
    static const float MAX_MARCH_PX = 512.0;
    static const float MAX_HISTORY_FRAMES = 32.0;
    static const float SKY_DEPTH = 0.999;
#if __RENDERER__ >= 0xa000
    #define _BABA_NEOSSAO_BITMASK 1
    static const float SECTOR_COUNT = 32.0;
#else
    #define _BABA_NEOSSAO_BITMASK 0
    static const float SECTOR_COUNT = 16.0;
    static const float4 SECTORS = float4(0.0, 1.0, 2.0, 3.0);
#endif

//----------------|
// :: Textures :: |
//----------------|

    sampler sNormal
    {
        Texture = BaBa_Launcher::NormalMap;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
    };

#include ".\Includes\bb_bluenoise.fxh"

    texture2D AO { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = R16F; };
    sampler2D sAO { Texture = AO; };

    texture2D GBufLow { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
    sampler2D sGBufLow { Texture = GBufLow; MagFilter = POINT; MinFilter = POINT; AddressU = Clamp; AddressV = Clamp; };

    texture2D History0 { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
    sampler2D sHistory0 { Texture = History0; };
    texture2D History1 { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
    sampler2D sHistory1 { Texture = History1; };

    texture2D Denoised { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = R16F; };
    sampler2D sDenoised { Texture = Denoised; AddressU = Clamp; AddressV = Clamp; };

    texture2D RS_Prev { Width = 1; Height = 1; Format = R16F; };
    sampler2D sRS_Prev { Texture = RS_Prev; MagFilter = POINT; MinFilter = POINT; };

//----------------|
// :: Functions ::|
//----------------|

    float3 SampleNeoNormal(float2 uv, float3 viewPos)
    {
        float3 n = NM_SampleNormal(sNormal, uv);
        return dot(n, -viewPos) < 0.0 ? -n : n;
    }

    float2 ACos(float2 x)
    {
        float2 ax = min(abs(x), 1.0);
        float2 u = (HALF_PI_F + (-0.20491203466059038 + 0.04832927023878897 * ax) * ax) * sqrt(1.0 - ax);
        return x >= 0.0 ? u : PI - u;
    }

    float ViewDepthAtSPos(float2 spos)
    {
        float2 px = floor(float2(spos.x, BUFFER_HEIGHT - spos.y)) + 0.5;
        return GetDepthPoint(px * bb::PixelSize) * FAR_PLANE;
    }

    float4 GetQuaternion(float3 to)
    {
        float3 xyz = float3(to.y, -to.x, 0.0);
        float s = -to.z;
        float u = rsqrt(max(1e-8, s * 0.5 + 0.5));
        return float4(xyz * (u * 0.5), 1.0 / u);
    }

    float3 Transform_Qz0(float3 v, float4 q)
    {
        float k = v.y * q.x - v.x * q.y;
        float g = 2.0 * (v.z * q.w + k);
        float3 r;
        r.xy = v.xy + q.yx * float2(g, -g);
        r.z = v.z + 2.0 * (q.w * k - v.z * dot(q.xy, q.xy));
        return r;
    }

    float3 Transform_Vz0Qz0(float2 v, float4 q)
    {
        float o = q.x * v.y;
        float c = q.y * v.x;
        float3 b = float3(o - c, -o + c, o - c);
        return float3(v, 0.0) + 2.0 * (b * q.yxw);
    }

    float2 SampleSliceDir(float3 vvsN, float rnd01)
    {
        float ang0 = rnd01 * PI;
        float2 dir0 = float2(cos(ang0), sin(ang0));
        float l = length(vvsN.xy);
        float2 result = dir0;
        if (l > 1e-6)
        {
            dir0 *= dot(dir0, vvsN.xy) < 0.0 ? -1.0 : 1.0;
            float2 n = vvsN.xy / l;
            float x = dir0.x * n.y - dir0.y * n.x;
            float s = l + (l - l * l) * 0.15;

            const float k = 0.21545;
            float a = 0.5 + 0.5 / k;
            float b = 0.5 - 0.5 / k;
            float d = b * b;
            float c = 4.0 / k;
            float xs = 0.5 - 0.5 * s;
            xs = a - sqrt(d + c * (xs * xs));
            x *= xs;

            float v = x > 0.0 ? 2.0 : 0.0;
            float g = -k - 1.0;
            float u = (abs(x) * k + g) * abs(x) + 1.0;
            float y = abs(v - sqrt(saturate(u)));

            float ys = 1.0 / s;
            float2 dir;
            dir.y = ys - ys * y;
            dir.x = sqrt(saturate(1.0 - dir.y * dir.y));
            result = float2(dir.x * n.x - dir.y * n.y, dir.y * n.x + dir.x * n.y);
        }
        return result;
    }

    float4 SliceRelCDF_Cos_Map(float angN, float cosN, float sinN)
    {
        float a = sinN * angN + cosN;
        float b = cosN * 0.25;
        float d = 1.0 / a;
        return float4(d * 0.25, d * -0.25, (sinN * (PI * 0.25) + float2(b, a - b)) * d);
    }

#if _BABA_NEOSSAO_BITMASK
    uint ArcBits(float2 hor01)
    {
        uint2 horInt = uint2(floor(hor01 * SECTOR_COUNT));
        uint mX = horInt.x < 32u ? (0xFFFFFFFFu << horInt.x) : 0u;
        uint mY = horInt.y != 0u ? (0xFFFFFFFFu >> (32u - horInt.y)) : 0u;
        return mX & mY;
    }
#endif

    float GTVBAO(int2 home, float lin, float3 normalOurs, float2 pScale, float4 rnd)
    {
        float2 rayStart = float2(home.x + 0.5, BUFFER_HEIGHT - (home.y + 0.5));
        float2 ndcScale = 2.0 * bb::PixelSize * pScale;
        float3 startRay = float3(rayStart * ndcScale - pScale, -1.0);
        float3 normalVS = float3(normalOurs.xy, -normalOurs.z);
        float3 positionVS = startRay * lin + normalVS * (lin * 0.0005);
        float3 V = -normalize(positionVS);

        float4 Q_toV = GetQuaternion(V);
        float4 Q_fromV = Q_toV * float4(-1.0, -1.0, -1.0, 1.0);
        float3 normalVVS = Transform_Qz0(normalVS, Q_fromV);

        int sliceCount = (QualityLevel == 0) ? 1 : ((QualityLevel == 1) ? 2 : 4);
        int raySteps = (QualityLevel == 3) ? 16 : 8;
        float widthPx = clamp(AORadius / (lin * ndcScale.y), 2.0, MAX_MARCH_PX);
        float logStep = log2(widthPx) / float(raySteps);

        float visibility = 0.0;
        [loop]
        for (int i = 0; i < sliceCount; i++)
        {
            float4 r = frac(rnd + float(i) * float4(0.8566748838545, 0.7338918566271, 0.6287067210378, 0.5385972572236));

            float3 smplDirVS = Transform_Vz0Qz0(SampleSliceDir(normalVVS, r.x), Q_toV);
            float3 rayEnd = positionVS + smplDirVS * (lin * 0.01);
            float2 rayDir = normalize((rayEnd.xy / -rayEnd.z + pScale) / ndcScale - rayStart);

            float3 sliceN = cross(V, smplDirVS);
            float3 projN = normalVS - sliceN * dot(normalVS, sliceN);
            float cosN = min(dot(projN, V) * rsqrt(max(dot(projN, projN), 1e-12)), 1.0);
            float side = dot(V, cross(sliceN, projN)) < 0.0 ? -1.0 : 1.0;
            float angN = side * ACos(cosN.xx).x;
            float sinN = side * sqrt(max(0.0, 1.0 - cosN * cosN));
            float4 cdf = SliceRelCDF_Cos_Map(angN, cosN, sinN);

#if _BABA_NEOSSAO_BITMASK
            uint occBits = 0u;
#else
            float4 occ0 = 0.0, occ1 = 0.0, occ2 = 0.0, occ3 = 0.0;
#endif
            [loop]
            for (int j = 0; j < 2 * raySteps; j++)
            {
                bool secondSide = j >= raySteps;
                float d = secondSide ? 1.0 : -1.0;
                float t = exp2(logStep * (secondSide ? 1.0 - r.z + float(j - raySteps) : r.z + float(j)));
                float2 samplePos = rayStart + rayDir * (d * t);
                float onScreen = all(samplePos >= 0.0) && all(samplePos < bb::ScreenSize) ? 1.0 : 0.0;

                float sampleDepth = ViewDepthAtSPos(samplePos);
                float3 ray = float3(samplePos * ndcScale - pScale, -1.0);
                float3 front = ray * sampleDepth - positionVS;
                float3 back = front + ray * Thickness;

                float2 horCos = float2(dot(front, V), dot(back, V)) * rsqrt(float2(dot(front, front), dot(back, back)));
                float2 phi2 = clamp(2.0 * (ACos(horCos) * d + angN), -PI, PI);
                float2 map = secondSide ? cdf.yw : cdf.xz;
                float2 hor01 = (sinN * phi2 + cos(angN - phi2)) * map.x + map.y;
                hor01 = secondSide ? hor01 : hor01.yx;
                hor01 = saturate(hor01 + r.w * (1.0 / SECTOR_COUNT)) * onScreen;
#if _BABA_NEOSSAO_BITMASK
                occBits = occBits | ArcBits(hor01);
#else
                float2 arc = floor(hor01 * SECTOR_COUNT);
                occ0 = max(occ0, step(arc.x, SECTORS) * step(SECTORS + 1.0, arc.y));
                occ1 = max(occ1, step(arc.x, SECTORS + 4.0) * step(SECTORS + 5.0, arc.y));
                occ2 = max(occ2, step(arc.x, SECTORS + 8.0) * step(SECTORS + 9.0, arc.y));
                occ3 = max(occ3, step(arc.x, SECTORS + 12.0) * step(SECTORS + 13.0, arc.y));
#endif
            }
#if _BABA_NEOSSAO_BITMASK
            visibility += 1.0 - float(countbits(occBits)) / SECTOR_COUNT;
#else
            visibility += 1.0 - dot(occ0 + occ1 + occ2 + occ3, 1.0) / SECTOR_COUNT;
#endif
        }
        return visibility / float(sliceCount);
    }

/*--------------------.
| :: Vertex Shaders :: |
'--------------------*/

    void VS_NeoSSAO(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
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


    void PS_SSAO(VS_OUTPUT input, out float outAO : SV_Target0, out float4 outGBuf : SV_Target1)
    {
        outAO = 1.0;
        outGBuf = 0.0;
        if (any(input.uv > RenderScale))
            discard;

        int2 home = int2(input.vpos.xy / RenderScale);
        float2 uv = (float2(home) + 0.5) * bb::PixelSize;
        float depth = GetDepth(uv);
        float lin = depth * FAR_PLANE;
        float3 normal = SampleNeoNormal(uv, UVToViewPos(uv, lin, input.pScale));
        outGBuf = float4(normal, lin);

        float fade = smoothstep(FadeDistance, 0.0, depth);
        [branch]
        if (depth < SKY_DEPTH && fade > 0.0)
        {
            float4 rnd = N_GetSpatialTemporalNoise4(input.vpos.xy, sTexBlueNoise, EnableTAA ? FRAME_COUNT : 0);
            float visibility = GTVBAO(home, lin, normal, input.pScale, rnd);
            outAO = lerp(1.0, pow(saturate(visibility), Intensity), fade);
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
        if (EnableTAA && FRAME_COUNT > 1 && abs(RenderScale - prevRenderScale) <= 0.001 && rawDepth < SKY_DEPTH &&
            all(saturate(reprojected_view_uv) == reprojected_view_uv))
        {
            float geometry_confidence = TAA_GetNormalHistoryConfidence(viewUV, reprojected_view_uv, 1.0);
            result = TAA_AccumulateLowRes(sAO, sHistoryParams, sGBufLow, input.uv, reprojected_view_uv, RenderScale,
                MAX_HISTORY_FRAMES, geometry_confidence, velocity);
        }
        return result;
    }

    void PS_Temporal0(VS_OUTPUT input, out float4 outHistory : SV_Target)
    {
        outHistory = 1.0;
        if (any(input.uv > RenderScale))
            discard;
        outHistory = ComputeTAA(input, sHistory1);
    }

    void PS_Temporal1(VS_OUTPUT input, out float4 outHistory : SV_Target)
    {
        outHistory = 1.0;
        if (any(input.uv > RenderScale))
            discard;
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
        float ao = 1.0;
        [branch]
        if (depth < SKY_DEPTH)
        {
            float lin = depth * FAR_PLANE;
            float3 normal = SampleNeoNormal(input.uv, UVToViewPos(input.uv, lin, input.pScale));
            ao = TAA_UpsampleOcclusion(input.uv, lin, normal, RenderScale, sDenoised, sGBufLow);
        }

        if (ViewMode == 1)
            return float4(ao.xxx, 1.0);
        return float4(ApplyOcclusion(color.rgb, ao, OcclusionColor), color.a);
    }

    technique NeoSSAO
    <
        ui_label = "BaBa: NeoSSAO";
        ui_tooltip = "Requires 'BaBa: Launcher' enabled ABOVE this effect in the list.\n"
                     "Without it, depth/normals will be invalid and the effect won't work correctly.";
    >
    {
        pass SSAOPass
        {
            PrimitiveTopology = TRIANGLESTRIP;
            VertexCount = 4;
            VertexShader = VS_LowRes;
            PixelShader = PS_SSAO;
            RenderTarget0 = AO;
            RenderTarget1 = GBufLow;
        }
        pass Temporal0
        {
            PrimitiveTopology = TRIANGLESTRIP;
            VertexCount = 4;
            VertexShader = VS_Even;
            PixelShader = PS_Temporal0;
            RenderTarget = History0;
        }
        pass Temporal1
        {
            PrimitiveTopology = TRIANGLESTRIP;
            VertexCount = 4;
            VertexShader = VS_Odd;
            PixelShader = PS_Temporal1;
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
            VertexShader = VS_NeoSSAO;
            PixelShader = PS_SaveScale;
            RenderTarget = RS_Prev;
        }
        pass OutputPass
        {
            VertexShader = VS_NeoSSAO;
            PixelShader = PS_Output;
        }
    }
}
