/*----------------------------------------------|
| ::          Barbatos SSR  LITE             :: |
'-----------------------------------------------|
| Version: 2.1.0                                |
| Author: Barbatos                              |
| License: MIT                                  |
'----------------------------------------------*/

#include ".\Includes\bb_reshade.fxh"
#define _BABA_USE_HALF 1
#include ".\Includes\bb_common.fxh"
#include ".\Includes\bb_colorspace.fxh"
#include ".\Includes\bb_depth.fxh"
#include ".\Includes\bb_normal.fxh"
#include ".\Includes\bb_noise.fxh"
#include ".\Includes\bb_raytracing.fxh"
#include ".\Includes\bb_mv.fxh"
#include ".\Includes\bb_taa.fxh"
#include ".\Includes\bb_vertex.fxh"
#include ".\Includes\bb_ssr.fxh"

//----------|
// :: UI :: |
//----------|

uniform float Intensity <
    ui_category = "Reflections";
    ui_label = "Intensity";
    ui_tooltip = "Overall strength of the reflections.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 2.0; ui_step = 0.01;
> = 1.0;

uniform int ReflectionMode <
    ui_category = "Reflections";
    ui_label = "Surfaces";
    ui_tooltip = "Which surfaces reflect.";
    ui_type = "combo";
    ui_items = "Floors Only\0Walls Only\0Ceilings Only\0Floors & Ceilings\0All Surfaces\0";
> = 0;

BLENDING_COMBO(BlendMode, "Blend Mode", SSR_BLEND_TOOLTIP, "Reflections", false, 0, 0)

uniform int RaySteps <
    ui_category = "Reflections";
    ui_label = "Ray Steps";
    ui_tooltip = "Higher catches thinner objects, but costs more. It does not reach farther.";
    ui_type = "drag";
    ui_min = 8; ui_max = 64; ui_step = 1;
> = 16;

uniform int RayCount <
    ui_category = "Reflections";
    ui_label = "Rays per Pixel";
    ui_tooltip = "Higher = less noise, but costs more.";
    ui_type = "drag";
    ui_min = 1; ui_max = 4; ui_step = 1;
> = 1;

uniform float RenderScale <
    ui_category = "Reflections";
    ui_label = "Resolution";
    ui_tooltip = "Internal resolution of the reflections. Lower = faster.";
    ui_type = "drag";
    ui_min = 0.3; ui_max = 1.0; ui_step = 0.05;
> = 0.5;

uniform float FadeDistance <
    ui_category = "Reflections";
    ui_label = "Fade Distance";
    ui_tooltip = "How far into the background reflections fade out.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 5.0; ui_step = 0.01;
> = 4.999;

uniform float VERTICAL_FOV <
    ui_category = "Reflections";
    ui_label = "Game FOV";
    ui_tooltip = "Must match the vertical FOV of the game.";
    ui_type = "drag";
    ui_min = 15.0; ui_max = 120.0; ui_step = 0.1;
> = 60.0;

uniform float SurfaceGlossiness <
    ui_category = "Material";
    ui_label = "Roughness";
    ui_tooltip = "0 = Mirror\n1 = Fully rough";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.0;

uniform float DIELECTRIC_REFLECTANCE <
    ui_category = "Material";
    ui_label = "Reflectance (F0)";
    ui_tooltip = "Reflectivity seen head-on. 0.04 is typical of non-metals.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.04;

uniform float Metallic <
    ui_category = "Material";
    ui_label = "Metallic";
    ui_tooltip = "Tints the reflection with the surface color.\n0 = Plastic, 1 = Metal";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.2;

uniform bool EnableSmoothing <
    ui_category = "Denoiser";
    ui_label = "Temporal Denoiser";
    ui_tooltip = "Cleans the noise with up to 32 previous frames, fewer in motion.";
> = true;

uniform bool EnableAntiSmear <
    ui_category = "Denoiser";
    ui_label = "Reduce Motion Smearing";
    ui_tooltip = "Less ghosting in motion, slightly more noise.";
> = false;

uniform bool EnableRayJitter <
    ui_category = "Denoiser";
    ui_label = "Ray Jitter";
    ui_tooltip = "Trades banding for noise, which the denoiser removes.";
> = true;

uniform float Preserve_Scene_Highlights <
    ui_category = "Color";
    ui_category_closed = true;
    ui_label = "Preserve Scene Highlights";
    ui_tooltip = "Keeps bright lights from being darkened by reflections.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.0;

uniform float SSR_Vibrance <
    ui_category = "Color";
    ui_label = "Vibrance";
    ui_tooltip = "Color saturation of the reflections.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 10.0; ui_step = 0.1;
> = 1.0;

uniform float SSR_Contrast <
    ui_category = "Color";
    ui_label = "Contrast";
    ui_tooltip = "Contrast of the reflections.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 2.0; ui_step = 0.01;
> = 1.0;

uniform float Color_Temperature <
    ui_category = "Color";
    ui_label = "Temperature (Kelvin)";
    ui_tooltip = "Lower = warm, higher = cool.\n6500 = Off";
    ui_type = "drag";
    ui_min = 1500.0; ui_max = 15000.0; ui_step = 10.0;
> = 6500.0;

uniform float3 SSR_Tint <
    ui_category = "Color";
    ui_label = "Tint";
    ui_tooltip = "Color multiplied over the reflections.";
    ui_type = "color";
> = float3(1.0, 1.0, 1.0);

uniform float3 SSR_Shadow_Tint <
    ui_category = "Color";
    ui_label = "Shadow Tint";
    ui_tooltip = "Tint of the dark areas.";
    ui_type = "color";
> = float3(1.0, 1.0, 1.0);

uniform float3 SSR_Highlight_Tint <
    ui_category = "Color";
    ui_label = "Highlight Tint";
    ui_tooltip = "Tint of the bright areas.";
    ui_type = "color";
> = float3(1.0, 1.0, 1.0);

uniform float SSR_Split_Balance <
    ui_category = "Color";
    ui_label = "Split Tint Balance";
    ui_tooltip = "Point between Shadow Tint and Highlight Tint.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.5;

uniform float THICKNESS_THRESHOLD <
    ui_category = "Advanced";
    ui_category_closed = true;
    ui_label = "Thickness";
    ui_tooltip = "Assumed thickness of objects.\nHigher fills missing reflections, too high reflects what is hidden behind.";
    ui_type = "drag";
    ui_min = 0.001; ui_max = 0.6; ui_step = 0.001;
> = 0.003;

uniform bool EnableRayFallback <
    ui_category = "Advanced";
    ui_label = "Sky Fallback";
    ui_tooltip = "Fills reflections of the sky that miss the geometry.";
> = true;

uniform float EDGE_MASK_THRESHOLD <
    ui_category = "Advanced";
    ui_label = "Edge Masking";
    ui_tooltip = "Fades reflections at the edges of objects.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 1.0;

uniform float OrientationThreshold <
    ui_category = "Advanced";
    ui_label = "Surface Angle";
    ui_tooltip = "Angle that separates walls from floors and ceilings.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.5;


uniform int ViewMode <
    ui_category = "Advanced";
    ui_label = "Debug View";
    ui_tooltip = "Shows an internal pass instead of the final image.";
    ui_type = "combo";
    ui_items = "Off\0Reflections Only\0";
> = 0;

//----------------|
// :: Textures :: |
//----------------|

namespace BaBa_SSR_Lite
{
    sampler sNormal
    {
        Texture = BaBa_Launcher::NormalMap;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
    };

    texture Accum
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };
    sampler sAccum
    {
        Texture = Accum;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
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
        AddressU = Clamp;
        AddressV = Clamp;
        MagFilter = POINT;
        MinFilter = POINT;
    };

    texture HistoryLength0
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = R16F;
    };
    sampler sHistoryLength0
    {
        Texture = HistoryLength0;
    };

    texture HistoryLength1
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = R16F;
    };
    sampler sHistoryLength1
    {
        Texture = HistoryLength1;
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

    texture DNA
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };
    sampler sDNA
    {
        Texture = DNA;
        AddressU = Clamp;
        AddressV = Clamp;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
    };

    texture DNB
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };
    sampler sDNB
    {
        Texture = DNB;
        AddressU = Clamp;
        AddressV = Clamp;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
    };

#include ".\Includes\bb_bluenoise.fxh"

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

    //---------------------|
    // :: Vertex Shaders ::|
    //---------------------|

    void VS_Barbatos_SSR_Lite(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_FullScreen(id, outStruct, VERTICAL_FOV);
    }

    void VS_LowRes(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, VERTICAL_FOV, RenderScale);
    }

    void VS_LowResEven(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, VERTICAL_FOV, ((uint(FRAME_COUNT) % 2u) == 0u) ? RenderScale : 0.0);
    }

    void VS_LowResOdd(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, VERTICAL_FOV, ((uint(FRAME_COUNT) % 2u) != 0u) ? RenderScale : 0.0);
    }

    //--------------------|
    // :: Pixel Shaders ::|
    //--------------------|


    void PS_Trace(VS_OUTPUT input, out float4 outSSR : SV_Target0, out float4 outGBuf : SV_Target1)
    {
        outSSR = 0.0;
        outGBuf = 0.0;
        if (any(input.uv > RenderScale))
            discard;
        float2 viewUV = input.uv / RenderScale;

        float4 gbuffer = GetLod(sNormal, viewUV);
        outGBuf = gbuffer;
        float depth = gbuffer.a;
        if (depth >= 0.999)
            return;

        float3 normal = NM_SafeNormalize(gbuffer.rgb);
        if (!SSR_IsReflectiveSurface(normal, ReflectionMode, OrientationThreshold))
            return;

        float3 viewPos = UVToViewPos(viewUV, depth, input.pScale);
        float3 viewDir = -normalize(viewPos);

        float2 bn_uv = input.vpos.xy / (RenderScale * 1024.0);
        float frame = fmod((float)FRAME_COUNT, 64.0);
        float4 bn = tex2Dlod(sTexBlueNoise, float4(bn_uv, 0, 0));
        float ray_jitter = EnableRayJitter ? frac(bn.b + 0.51248584407 * frame) : 0.0;

        float NdotV = abs(dot(normal, viewDir));
        float geoThickness = THICKNESS_THRESHOLD / max(NdotV, 0.2);

        float3 totalRadiance = 0.0;
        float totalMask = 0.0;
        float roughness = saturate(SurfaceGlossiness);

        float3 nR = GetLod(sNormal, viewUV + float2(bb::PixelSize.x, 0)).rgb;
        float3 nD = GetLod(sNormal, viewUV + float2(0, bb::PixelSize.y)).rgb;
        float geoMask = 1.0 - smoothstep(0.05, max(EDGE_MASK_THRESHOLD, 0.001), length(normal - nR) + length(normal - nD));

        [loop]
        for (int s = 0; s < RayCount; s++)
        {
            Ray r;
            r.origin = viewPos;

            if (roughness > 0.001)
            {
                float2 Xi = frac(bn.gb + float2(0.1732, 0.419) * float(s) +
                    frac(sin(dot(viewUV + float(s) * 0.11, float2(12.9898, 78.233))) * 43758.5453));
                float3 H = RT_ImportanceSampleGGX_VNDF(Xi, normal, viewDir, roughness);
                float3 reflectDir = reflect(-viewDir, H);
                if (dot(reflectDir, normal) < 0.0)
                    reflectDir = reflectDir - 2.0 * dot(reflectDir, normal) * normal;
                r.direction = normalize(reflectDir);
            }
            else
            {
                r.direction = normalize(reflect(-viewDir, normal));
            }

            r.origin += r.direction * (0.0005 + (depth * 0.02));

            if (dot(viewDir, normal) > 0.9 || r.direction.z < 0.0)
                continue;

            float stepJitter = EnableRayJitter ? frac(ray_jitter + float(s) * 0.61803398875) : 0.0;
            HitResult hit = RT_TraceRay2D(r, RaySteps, SSR_MAX_DIST, input.pScale, stepJitter, geoThickness);
            float2 sampleUV = 0.0;
            float mask = 0.0;
            if (hit.found)
            {
                sampleUV = hit.uv;
                float distFactor = saturate(1.0 - length(hit.viewPos - viewPos) / SSR_DIST_FADE);
                float2 edgeDist = min(hit.uv, 1.0 - hit.uv);
                float screenFade = smoothstep(0.0, 0.10, min(edgeDist.x, edgeDist.y));
                mask = distFactor * SSR_DepthFade(depth, FadeDistance) * screenFade * geoMask;
            }
            else if (EnableRayFallback && r.direction.y > 0.0)
            {
                mask = SSR_SkyFallback(viewPos, r.direction, depth, viewUV, input.pScale, sampleUV);
            }

            float fresnelFade = max(0.0, dot(-viewDir, r.direction));
            mask *= fresnelFade * fresnelFade;

            float3 sampleColor = tex2Dlod(bb::BackBuffer, float4(sampleUV, 0, 0)).rgb;
#if __RENDERER__ >= 0xa000
            sampleColor = Input2Linear(sampleColor);
#endif
            totalRadiance += sampleColor * mask;
            totalMask += mask;
        }

        float3 radiance = totalRadiance / max(totalMask, 1e-5);
#if __RENDERER__ < 0xa000
        radiance = Input2Linear(radiance);
#endif
        outSSR = float4(radiance, saturate(totalMask / float(max(1, RayCount))));
    }

    //------------|
    // :: TAA  :: |
    //------------|

    float4 ComputeTAA(VS_OUTPUT input, sampler sHistoryParams, sampler sLength, out float historyLength)
    {
        historyLength = 1.0;
        if (any(input.uv > RenderScale))
            discard;
        float2 viewUV = input.uv / RenderScale;
        float depth = TAA_GetStableDepth(viewUV);
        if (depth >= 0.999)
            return float4(0.0, 0.0, 0.0, 0.0);

        float4 current_ssr = GetLod(sAccum, input.uv);
        if (!EnableSmoothing)
            return current_ssr;

        float2 velocity = MV_GetVelocity(viewUV);
        float2 reprojected_view_uv = viewUV + velocity;
        if (any(saturate(reprojected_view_uv) != reprojected_view_uv) || FRAME_COUNT <= 1)
            return current_ssr;

        float2 reprojected_buffer_uv = reprojected_view_uv * RenderScale;

        float4 history_ssr = TAA_SampleHistoryCatmullRom(sHistoryParams, reprojected_buffer_uv, float2(BUFFER_WIDTH, BUFFER_HEIGHT));
        float3 current_compressed = TAA_Compress4(current_ssr).rgb;
        float3 current_ycocg = RGBToYCoCg(current_compressed);

        float3 history_compressed = TAA_Compress4(history_ssr).rgb;
        float3 history_ycocg = RGBToYCoCg(history_compressed);

        float raw_confidence = saturate(MV_GetConfidence(viewUV));
        float normal_confidence = TAA_GetNormalHistoryConfidence(
            viewUV, reprojected_view_uv, raw_confidence);
        float4 color_min, color_max;
        TAA_ComputeNeighborhoodVariance(sAccum, input.uv, current_ssr, bb::PixelSize, color_min, color_max);

        float3 clipped_history_ycocg = TAA_ClipToAABB(color_min.rgb, color_max.rgb, history_ycocg);
        float clipped_history_a = clamp(history_ssr.a, color_min.a, color_max.a);

        float clamp_distance = length(clipped_history_ycocg - history_ycocg);
        float blend_adapt = saturate(1.0 - clamp_distance * 2.0);

        float previousLength = min(tex2Dlod(sLength, float4(reprojected_buffer_uv, 0, 0)).r, SSR_MAX_HISTORY) * normal_confidence;
        float final_feedback = previousLength / (previousLength + 1.0) * lerp(0.8, 1.0, blend_adapt);

        if (EnableAntiSmear)
        {
            float motion_factor = saturate(length(velocity) * 100.0);
            final_feedback = lerp(final_feedback, 0.0, motion_factor * 0.5);
        }

        float prevRenderScale = tex2Dlod(sRS_Prev, float4(0, 0, 0, 0)).x;
        if (abs(RenderScale - prevRenderScale) > 0.001)
            final_feedback = 0.0;

        historyLength = 1.0 / (1.0 - final_feedback);

        float3 result_ycocg = lerp(current_ycocg, clipped_history_ycocg, final_feedback);
        float3 result_compressed = YCoCgToRGB(result_ycocg);
        float result_alpha = lerp(current_ssr.a, clipped_history_a, final_feedback);

        return float4(TAA_Resolve4(float4(result_compressed, 0.0)).rgb, result_alpha);
    }

    void PS_Accumulate0(VS_OUTPUT input, out float4 outAccum : SV_Target0, out float outLength : SV_Target1)
    {
        outAccum = 0.0;
        outLength = 1.0;
        if (uint(FRAME_COUNT) % 2u != 0u)
            discard;
        outAccum = ComputeTAA(input, sHistory1, sHistoryLength1, outLength);
    }

    void PS_Accumulate1(VS_OUTPUT input, out float4 outAccum : SV_Target0, out float outLength : SV_Target1)
    {
        outAccum = 0.0;
        outLength = 1.0;
        if (uint(FRAME_COUNT) % 2u == 0u)
            discard;
        outAccum = ComputeTAA(input, sHistory0, sHistoryLength0, outLength);
    }

    void PS_Atrous1(VS_OUTPUT input, out float4 outColor : SV_Target)
    {
        if (uint(FRAME_COUNT) % 2u == 0u)
            outColor = TAA_AtrousFilter(input.uv, sHistory0, sGBufLow, 1.0, RenderScale);
        else
            outColor = TAA_AtrousFilter(input.uv, sHistory1, sGBufLow, 1.0, RenderScale);
    }

    void PS_AtrousFinal(VS_OUTPUT input, out float4 outColor : SV_Target)
    {
        outColor = TAA_AtrousFilter(input.uv, sDNA, sGBufLow, 3.0, RenderScale);
    }

    float4 JointBilateralUpsample(float2 uv, float highDepth)
    {
        float3 highNormal = NM_SafeNormalize(GetLod(sNormal, uv).rgb);
        return TAA_UpsampleGBuffer(uv, highDepth, highNormal, RenderScale, sDNB, sGBufLow);
    }

    void PS_Output(VS_OUTPUT input, out float4 outColor : SV_Target)
    {
        float depth = BaBa_Launcher_SampleNormalData(input.uv).a;
        float3 rawScene = GetColor(input.uv).rgb;
        float3 scene = Input2Linear(rawScene);

        if (ViewMode != 0)
        {
            float4 ssr = JointBilateralUpsample(input.uv, depth);
            outColor = float4(Linear2Output(ssr.rgb * ssr.a), 1.0);
            return;
        }

        if (depth >= 1.0)
        {
            outColor = float4(rawScene, 1.0);
            return;
        }

        float4 reflectionSample = JointBilateralUpsample(input.uv, depth);
        float3 reflectionColor = reflectionSample.rgb;
        float reflectionMask = reflectionSample.a;

        float3 normal = GetLod(sNormal, input.uv).rgb;

        reflectionColor *= SSR_Tint;
        [branch]
        if (Color_Temperature != 6500.0)
            reflectionColor *= KelvinToRGB(Color_Temperature);

        float paper_white_norm = GetPaperWhite();
        float mid_gray = paper_white_norm * 0.18;

        reflectionColor = (reflectionColor - mid_gray) * SSR_Contrast + mid_gray;
        reflectionColor = max(0.0, reflectionColor);

        float reflLum = GetLuminance(reflectionColor);
        float3 chroma = reflectionColor - reflLum;
        reflectionColor = reflLum + chroma * SSR_Vibrance;

        float luma_normalized = saturate(reflLum / (paper_white_norm * 3.0));
        float shadowCurve = 1.0 - smoothstep(SSR_Split_Balance - 0.2, SSR_Split_Balance + 0.2, luma_normalized);
        float highlightCurve = smoothstep(SSR_Split_Balance - 0.2, SSR_Split_Balance + 0.2, luma_normalized);

        float3 splitTint = shadowCurve * SSR_Shadow_Tint + highlightCurve * SSR_Highlight_Tint;
        reflectionColor = reflectionColor * splitTint;
        float splitTintAlpha = max(splitTint.r, max(splitTint.g, splitTint.b));
        reflectionMask *= saturate(splitTintAlpha);

        float sceneLuma = GetLuminance(scene);
        float highlightProtectionMask = smoothstep(paper_white_norm, paper_white_norm * 4.0, sceneLuma);
        reflectionMask *= saturate(1.0 - (highlightProtectionMask * Preserve_Scene_Highlights));

        float3 viewDir = -normalize(UVToViewPos(input.uv, depth, input.pScale));
        float VdotN = saturate(dot(viewDir, normal));

        float3 F = saturate(RT_F_Schlick(VdotN, SSR_SurfaceF0(rawScene, DIELECTRIC_REFLECTANCE, Metallic)));

        float surface = SSR_IsReflectiveSurface(normal, ReflectionMode, OrientationThreshold) ?
            SSR_DepthFade(depth, FadeDistance) : 0.0;
        float3 finalColor = SSR_Composite(BlendMode, scene, reflectionColor, reflectionMask, F, Intensity, surface);

        outColor = float4(Linear2Output(finalColor), 1.0);
    }

    void PS_SaveScale(VS_OUTPUT input, out float4 outScale : SV_Target)
    {
        outScale = float4(RenderScale, 0.0, 0.0, 1.0);
    }

    technique BaBa_SSR_Lite
    <
        ui_label = "BaBa: SSR Lite";
        ui_tooltip = "Lightweight screen-space reflections (GI-style pipeline)\n\n"
                     "Requires 'BaBa: Launcher' enabled ABOVE this effect in the list.\n"
                     "Without it, depth/normals will be invalid and the effect won't work correctly.";
    >
    {
        pass Trace
        {
            VertexCount = 4;
            PrimitiveTopology = TRIANGLESTRIP;
            VertexShader = VS_LowRes;
            PixelShader = PS_Trace;
            RenderTarget0 = Accum;
            RenderTarget1 = GBufLow;
        }
        pass Accumulate0
        {
            VertexCount = 4;
            PrimitiveTopology = TRIANGLESTRIP;
            VertexShader = VS_LowResEven;
            PixelShader = PS_Accumulate0;
            RenderTarget0 = History0;
            RenderTarget1 = HistoryLength0;
        }
        pass Accumulate1
        {
            VertexCount = 4;
            PrimitiveTopology = TRIANGLESTRIP;
            VertexShader = VS_LowResOdd;
            PixelShader = PS_Accumulate1;
            RenderTarget0 = History1;
            RenderTarget1 = HistoryLength1;
        }
        pass DenoiseStep1
        {
            VertexCount = 4;
            PrimitiveTopology = TRIANGLESTRIP;
            VertexShader = VS_LowRes;
            PixelShader = PS_Atrous1;
            RenderTarget = DNA;
        }
        pass DenoiseStep2
        {
            VertexCount = 4;
            PrimitiveTopology = TRIANGLESTRIP;
            VertexShader = VS_LowRes;
            PixelShader = PS_AtrousFinal;
            RenderTarget = DNB;
        }
        pass SaveScale
        {
            VertexShader = VS_Barbatos_SSR_Lite;
            PixelShader = PS_SaveScale;
            RenderTarget = RS_Prev;
        }
        pass Output
        {
            VertexShader = VS_Barbatos_SSR_Lite;
            PixelShader = PS_Output;
        }
    }
}
