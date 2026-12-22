/*------------------------------------------------|
| | :: Barbatos SSR (Screen-Space Reflections) :: |
| |-----------------------------------------------|
| | Version: 1.6.0                                |
| | Author: Barbatos                              |
| | License: MIT                                  |
| |----------------------------------------------*/

#include ".\Includes\bb_reshade.fxh"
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
> = 4;

BLENDING_COMBO(BlendMode, "Blend Mode", SSR_BLEND_TOOLTIP, "Reflections", false, 0, 0)

uniform int RayTraceQuality <
    ui_category = "Reflections";
    ui_label = "Quality";
    ui_tooltip = "Higher catches thinner objects, but costs more. It does not reach farther.";
    ui_type = "combo";
    ui_items = "Normal - 12 steps, 3 samples\0High - 32 steps, 6 samples\0Extreme - 128 steps, 9 samples\0";
> = 0;

uniform float RenderResolution <
    ui_category = "Reflections";
    ui_label = "Resolution";
    ui_tooltip = "Internal resolution of the reflections. Lower = faster.";
    ui_type = "drag";
    ui_min = 0.3; ui_max = 1.0; ui_step = 0.05;
> = 0.8;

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
> = 0.30;

uniform float DIELECTRIC_REFLECTANCE <
    ui_category = "Material";
    ui_label = "Reflectance (F0)";
    ui_tooltip = "Reflectivity seen head-on. 0.04 is typical of non-metals.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.5;

uniform float Metallic <
    ui_category = "Material";
    ui_label = "Metallic";
    ui_tooltip = "Tints the reflection with the surface color.\n0 = Plastic, 1 = Metal";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.0;

uniform float SurfaceDetails <
    ui_category = "Material";
    ui_label = "Texture Bumps";
    ui_tooltip = "Adds bumps from the image to the reflections.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 5.0; ui_step = 0.01;
> = 0.3;

uniform float GeoCorrectionIntensity <
    ui_category = "Material";
    ui_label = "Oily Surface";
    ui_tooltip = "Bends the reflections along the texture for a wet, oily look on skin and clothes.\n0 = Off, strongest near 0.8";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 5.0; ui_step = 0.01;
> = 0.0;

uniform float RoughnessDetection <
    ui_category = "Material";
    ui_label = "Texture Roughness";
    ui_tooltip = "Makes detailed textures look rougher.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 2.0; ui_step = 0.01;
> = 0.0;

uniform float Anisotropy <
    ui_category = "Material";
    ui_label = "Anisotropic Stretching";
    ui_tooltip = "Stretches highlights like brushed metal. Only with VNDF Sampling off.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 0.4; ui_step = 0.01;
> = 0.0;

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

uniform float SobelEdgeThreshold <
    ui_category = "Advanced";
    ui_label = "Texture Bumps Threshold";
    ui_tooltip = "Higher = bumps only on strong texture edges.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.001;
> = 0.0;

uniform bool EnableVNDF <
    ui_category = "Advanced";
    ui_label = "VNDF Sampling";
    ui_tooltip = "GGX sampling of the glossy rays instead of a cone.";
> = false;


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

namespace BaBa_SSR
{
    texture NormalMaterial
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };

    sampler sNormal
    {
        Texture = NormalMaterial;
        MipFilter = LINEAR;
    };


    texture RayData
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16;
    };
    sampler sRayData
    {
        Texture = RayData;
        AddressU = Clamp;
        AddressV = Clamp;
        MipFilter = POINT;
        MagFilter = POINT;
        MinFilter = POINT;
    };

    texture Reflection
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };
    sampler sReflection
    {
        Texture = Reflection;
        AddressU = Clamp;
        AddressV = Clamp;
        MipFilter = LINEAR;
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
    };

    texture TexColorCopy
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
#if BUFFER_COLOR_BIT_DEPTH == 8
        Format = RGBA8;
#else
        Format = RGBA16F;
#endif
        MipLevels = 5;
    };
    sampler sTexColorCopy
    {
        Texture = TexColorCopy;
        AddressU = Clamp;
        AddressV = Clamp;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
        MipFilter = LINEAR;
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

    //-------------|
    // :: Utility::|
    //-------------|

    void VS_Barbatos_SSR(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_FullScreen(id, outStruct, VERTICAL_FOV);
    }

    void VS_LowRes(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, VERTICAL_FOV, RenderResolution);
    }

    void VS_Accumulate0(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, VERTICAL_FOV, ((uint(FRAME_COUNT) % 2u) == 0u) ? RenderResolution : 0.0);
    }

    void VS_Accumulate1(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
    {
        VS_Barbatos_LowRes(id, outStruct, VERTICAL_FOV, ((uint(FRAME_COUNT) % 2u) != 0u) ? RenderResolution : 0.0);
    }

    //------------------------------------|
    // :: View Space & Normal Functions ::|
    //------------------------------------|


    //---------------|
    // :: Glossy  :: |
    //---------------|

    int GetGlossySampleCount()
    {
        return (RayTraceQuality == 2) ? 9 : ((RayTraceQuality == 1) ? 6 : 3);
    }

    float2 Rotate(float2 v, float angle)
    {
        float s, c;
        sincos(angle, s, c);
        return float2(v.x * c - v.y * s, v.x * s + v.y * c);
    }

    float3 GetGlossySampleSingle(float2 sample_uv, float2 pixel_uv, float local_roughness, float3 n, float2 pScale, int sampleIndex)
    {
        float netRoughness = saturate(SurfaceGlossiness + (local_roughness * RoughnessDetection));
        static const float2 GOLDEN = float2(0.61803398875, 0.73205080757);
        float2 screen_size = float2(BUFFER_WIDTH, BUFFER_HEIGHT);
        float2 virtual_vpos = pixel_uv * screen_size;
        float2 bn_uv = virtual_vpos / 1024.0;
        float frame = fmod((float)FRAME_COUNT, 64.0);
        float2 offset = 0.0;
        float mipLevel = 0.0;

        [branch]
        if (netRoughness > 0.001 && EnableVNDF)
        {
            float sampleSeed = float(sampleIndex) * 0.1732 + 0.419;
            float2 noise = tex2Dlod(sTexBlueNoise, float4(bn_uv + GOLDEN * (frame + sampleSeed), 0, 0)).rg;
            offset = N_ConcentricSquareMapping(frac(noise + sampleSeed)) * (netRoughness * netRoughness * 8.0 * bb::PixelSize.x);
            mipLevel = netRoughness * 4.0;
        }
        else if (netRoughness > 0.001)
        {
            float specularPower = exp2(10.0 * (1.0 - netRoughness) + 1.0);
            float coneTheta = RT_SpecularPowerToConeAngle(specularPower) * 0.5;
            float adjacentLength = length((sample_uv - pixel_uv) * screen_size);
            float oppositeLength = RT_IsoscelesTriangleOpposite(adjacentLength, coneTheta);
            float incircleSize = RT_IsoscelesTriangleInRadius(oppositeLength, adjacentLength);
            mipLevel = clamp(log2(max(1.0, incircleSize)) - 1.5, 0.0, 4.0);

            uint pixelIndex = uint(virtual_vpos.y * BUFFER_WIDTH + virtual_vpos.x);
            uint frameSeed = uint(FRAME_COUNT) + uint(sampleIndex) * 7919u;
            float2 pixelSeed = frac(pixelIndex * float2(0.1031, 0.11369) + float(sampleIndex) * float2(0.0173, 0.0291));
            float2 sequence = float2(3242174889u * frameSeed, 2447445414u * frameSeed) / 4294967296.0;
            float scramble = tex2Dlod(sTexBlueNoise, float4(bn_uv + GOLDEN * frame, 0, 0)).r + float(sampleIndex) * GOLDEN.x;

            offset = N_ConcentricSquareMapping(2.0 * abs(frac(sequence + pixelSeed) - 0.5));
            offset = Rotate(offset, scramble * 2.0 * PI);

            [branch]
            if (Anisotropy > 0.01)
            {
                float3 tangentUp = normalize(float3(0, 0, 1) - n * n.z);
                float2 screenTangent = float2(tangentUp.x, -tangentUp.y) / max(pScale, 1e-6);
                offset *= float2(1.0 + Anisotropy * 15.0, 1.0 / (1.0 + Anisotropy * 2.0));
                offset = Rotate(offset, atan2(screenTangent.y, screenTangent.x));
            }
            offset *= incircleSize * bb::PixelSize;
        }

        return tex2Dlod(sTexColorCopy, float4(sample_uv + offset, 0, mipLevel)).rgb;
    }

    float3 GetGlossySample(float2 sample_uv, float2 pixel_uv, float local_roughness, float3 n, float2 pScale)
    {
        int sampleCount = GetGlossySampleCount();
        float3 accum = 0.0;
        [loop]
        for (int s = 0; s < 9; s++)
        {
            if (s >= sampleCount)
                break;
            accum += GetGlossySampleSingle(sample_uv, pixel_uv, local_roughness, n, pScale, s);
        }
        return accum / (float)sampleCount;
    }

    //------------|
    // :: TAA  :: |
    //------------|

    float4 GetActiveHistory(float2 uv)
    {
        return (fmod((float) FRAME_COUNT, 2.0) < 0.5) ?
            GetLod(sHistory0, uv) : GetLod(sHistory1, uv);
    }

    float4 JointBilateralUpsample(float2 uv)
    {
        float4 result;
        if ((uint(FRAME_COUNT) % 2u) == 0u)
            result = TAA_JointBilateralUpsample(uv, RenderResolution, sHistory0, sNormal);
        else
            result = TAA_JointBilateralUpsample(uv, RenderResolution, sHistory1, sNormal);
        return result;
    }

    float4 ComputeTAA(VS_OUTPUT input, sampler sHistoryParams, sampler sLength, out float historyLength)
    {
        historyLength = 1.0;

        if (any(input.uv > RenderResolution))
            return 0.0;

        float2 viewUV = input.uv / RenderResolution;
        float depth = TAA_GetStableDepth(viewUV);
        if (depth >= 0.999)
            return 0.0;

        float4 current_reflection = GetLod(sReflection, input.uv);

        if (!EnableSmoothing)
            return current_reflection;

        float4 color_min, color_max;
        TAA_ComputeNeighborhoodVariance(sReflection, input.uv, current_reflection, bb::PixelSize, color_min, color_max);

        [branch]
        if (color_max.a <= 0.0)
            return 0.0;

        float2 velocity = MV_GetVelocity(viewUV);
        float2 reprojected_view_uv = viewUV + velocity;

        if (any(saturate(reprojected_view_uv) != reprojected_view_uv) || FRAME_COUNT <= 1)
            return current_reflection;

        float2 reprojected_buffer_uv = reprojected_view_uv * RenderResolution;

        float4 history_reflection = TAA_SampleHistoryCatmullRom(sHistoryParams, reprojected_buffer_uv, float2(BUFFER_WIDTH, BUFFER_HEIGHT));

        float3 current_compressed = TAA_Compress4(current_reflection).rgb;
        float3 current_ycocg = RGBToYCoCg(current_compressed);
        float4 current_c = float4(current_ycocg, current_reflection.a);

        float3 history_compressed = TAA_Compress4(history_reflection).rgb;
        float3 history_ycocg = RGBToYCoCg(history_compressed);

        float still = 1.0 - saturate(length(velocity * float2(BUFFER_WIDTH, BUFFER_HEIGHT)) * 2.0);
        float4 slack = 0.25 * still * (color_max - color_min);
        color_min -= slack;
        color_max += slack;

        float raw_confidence = saturate(MV_GetConfidence(viewUV));
        float normal_confidence = TAA_GetNormalHistoryConfidence(
            viewUV, reprojected_view_uv, raw_confidence);

        float3 clipped_history_ycocg = TAA_ClipToAABB(color_min.rgb, color_max.rgb, history_ycocg);

        float clamp_distance = length(clipped_history_ycocg - history_ycocg);
        float blend_adapt = saturate(1.0 - clamp_distance * 2.0);

        float previousLength = min(tex2Dlod(sLength, float4(reprojected_buffer_uv, 0, 0)).r, SSR_MAX_HISTORY) * normal_confidence;
        float final_feedback = previousLength / (previousLength + 1.0) * lerp(0.8, 1.0, blend_adapt);

        if (EnableAntiSmear)
        {
            float motion_factor = saturate(length(velocity) * 100.0);
            final_feedback *= 1.0 - motion_factor * 0.5;
        }

        float prevRenderResolution = tex2Dlod(sRS_Prev, float4(0, 0, 0, 0)).x;
        if (abs(RenderResolution - prevRenderResolution) > 0.001)
            final_feedback = 0.0;

        historyLength = 1.0 / (1.0 - final_feedback);

        float4 mean_c = 0.5 * (color_min + color_max);
        float calm = 0.5 * (1.0 - final_feedback);
        current_ycocg = lerp(current_ycocg, mean_c.rgb, calm);
        current_reflection.a = lerp(current_reflection.a, mean_c.a, calm);

        float3 result_ycocg = lerp(current_ycocg, clipped_history_ycocg, final_feedback);
        float3 result_compressed = YCoCgToRGB(result_ycocg);

        float result_alpha = lerp(current_reflection.a, clamp(history_reflection.a, color_min.a, color_max.a), final_feedback);

        return float4(TAA_Resolve4(float4(result_compressed, 0.0)).rgb, result_alpha);
    }

    //--------------------|
    // :: Pixel Shaders ::|
    //--------------------|


    void PS_MaterialResolve(VS_OUTPUT input, out float4 outNormal : SV_Target0, out float4 outColor : SV_Target1)
    {
        float3 baseColor = GetColor(input.uv).rgb;
        float4 centerNormal = BaBa_Launcher_SampleGeometricNormal(input.uv);
        float4 smoothed = centerNormal;


        float depth = smoothed.a;
        float3 normal = smoothed.rgb;
        float roughness = 0.0;

        [branch]
        if (depth < 1.0 && (SurfaceDetails > 0.0 || GeoCorrectionIntensity > 0.0 || RoughnessDetection > 0.0))
        {
            float4 pTL = tex2DgatherG(bb::BackBuffer, input.uv - bb::PixelSize * 0.5);
            float4 pTR = tex2DgatherG(bb::BackBuffer, input.uv + float2(bb::PixelSize.x, -bb::PixelSize.y) * 0.5);
            float4 pBL = tex2DgatherG(bb::BackBuffer, input.uv + float2(-bb::PixelSize.x, bb::PixelSize.y) * 0.5);
            float4 pBR = tex2DgatherG(bb::BackBuffer, input.uv + bb::PixelSize * 0.5);

            float Gx = (3.0 * pTR.z + 10.0 * pBR.z + 3.0 * pBR.y) - (3.0 * pTL.w + 10.0 * pTL.x + 3.0 * pBL.x);
            float Gy = (3.0 * pBL.x + 10.0 * pBL.y + 3.0 * pBR.y) - (3.0 * pTL.w + 10.0 * pTL.z + 3.0 * pTR.z);

            Gx *= 0.25;
            Gy *= 0.25;

            if (RoughnessDetection > 0.0)
            {
                float gradientMagnitude = sqrt(Gx * Gx + Gy * Gy);
                roughness = saturate(gradientMagnitude * max(SurfaceDetails, 0.5) * 5.0);
            }

            if (SurfaceDetails > 0.0 && (Gx * Gx + Gy * Gy) >= (SobelEdgeThreshold * SobelEdgeThreshold))
            {
                float2 slope = float2(Gx, Gy) * SurfaceDetails;
                float3 up = abs(normal.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
                float3 T = normalize(cross(up, normal));
                float3 B = cross(normal, T);
                normal = normalize(normal + T * slope.x - B * slope.y);
            }

            if (GeoCorrectionIntensity > 0.0)
            {
                float3 bumpNormal = normalize(float3(Gx, Gy, 1.0));
                normal = NM_SafeNormalize(normal + bumpNormal * GeoCorrectionIntensity);
            }
        }

        outNormal = float4(normal, depth);
        outColor  = float4(baseColor, roughness);
    }

    void PS_TraceRays(VS_OUTPUT input, out float4 outRayData : SV_Target)
    {
        float2 scaled_uv = input.uv / RenderResolution;
        float depth = GetDepth(scaled_uv);

        if (any(scaled_uv < 0.001) || any(scaled_uv > 0.999) || depth >= 1.0)
        {
            outRayData = 0.0;
            return;
        }

        float4 gbuffer = GetLod(sNormal, scaled_uv);
        float2 pScale = input.pScale;
        float3 normal = normalize(gbuffer.rgb);
        float3 viewPos = UVToViewPos(scaled_uv, depth, pScale);
        float3 viewDir = -normalize(viewPos);

        if (!SSR_IsReflectiveSurface(normal, ReflectionMode, OrientationThreshold))
        {
            outRayData = 0.0;
            return;
        }

        float2 bn_uv = input.vpos.xy / (RenderResolution * 1024.0);
        float frame = fmod((float)FRAME_COUNT, 64.0);

        Ray r;
        r.origin = viewPos;

        [branch]
        if (EnableVNDF)
        {
            float estimatedRoughness = GetLod(sTexColorCopy, scaled_uv).a;
            float netRoughness = saturate(SurfaceGlossiness + (estimatedRoughness * RoughnessDetection)) * 0.5;
            float2 golden_offset = float2(0.61803398875, 0.73205080757) * frame;
            float3 stbn_noise = tex2Dlod(sTexBlueNoise, float4(bn_uv + golden_offset, 0, 0)).rgb;
            float2 Xi = frac(stbn_noise.gb + frac(sin(dot(scaled_uv ,float2(12.9898,78.233))) * 43758.5453));
            float3 H = RT_ImportanceSampleGGX_VNDF(Xi, normal, viewDir, netRoughness);
            float3 reflectDir = reflect(-viewDir, H);
            if (dot(reflectDir, normal) < 0.0) reflectDir = reflectDir - 2.0 * dot(reflectDir, normal) * normal;
            r.direction = normalize(reflectDir);
        }
        else
        {
            r.direction = normalize(reflect(-viewDir, normal));
        }

        r.origin += r.direction * (0.0005 + (depth * 0.02));

        float fresnelFade = max(0.0, dot(-viewDir, r.direction));
        fresnelFade *= fresnelFade;

        if (dot(viewDir, normal) > 0.9 || r.direction.z < 0.0 || fresnelFade <= 0.001)
        {
            outRayData = 0.0;
            return;
        }

        float geoThickness = RT_GetThickness(scaled_uv, normal, normalize(viewPos), depth, THICKNESS_THRESHOLD);
        float rayJitter = EnableRayJitter ?
            frac(tex2Dlod(sTexBlueNoise, float4(bn_uv, 0, 0)).b + 0.51248584407 * frame) : 0.0;
        int raySteps = (RayTraceQuality == 2) ? 128 : ((RayTraceQuality == 1) ? 32 : 12);
        HitResult hit = RT_TraceRay2D(r, raySteps, SSR_MAX_DIST, pScale, rayJitter, geoThickness);

        float reflectionAlpha = 0.0;
        float2 finalUV = 0.0;

        if (hit.found)
        {
            finalUV = hit.uv;
            float distFactor = saturate(1.0 - length(hit.viewPos - viewPos) / SSR_DIST_FADE);
            float2 edgeDist = min(hit.uv, 1.0 - hit.uv);
            float screenFade = smoothstep(0.0, 0.001, min(edgeDist.x, edgeDist.y));
            reflectionAlpha = distFactor * SSR_DepthFade(depth, FadeDistance) * screenFade;

            float3 nR = GetLod(sNormal, scaled_uv + float2(bb::PixelSize.x, 0)).rgb;
            float3 nD = GetLod(sNormal, scaled_uv + float2(0, bb::PixelSize.y)).rgb;
            float geoMask = 1.0 - smoothstep(0.05, EDGE_MASK_THRESHOLD, length(normal - nR) + length(normal - nD));
            reflectionAlpha *= geoMask;
        }
        else if (EnableRayFallback && r.direction.y > 0.0)
        {
            reflectionAlpha = SSR_SkyFallback(viewPos, r.direction, depth, scaled_uv, pScale, finalUV);
        }

        outRayData = float4(finalUV, 0.0, reflectionAlpha * fresnelFade);
    }

    void PS_ResolveColor(VS_OUTPUT input, out float4 outReflection : SV_Target)
    {
        if (any(input.uv > RenderResolution))
        {
            outReflection = 0.0;
            return;
        }

        float2 scaled_uv = input.uv / RenderResolution;
        float4 rayData = GetLod(sRayData, input.uv);

        float mask = rayData.w;
        if (mask <= 0.001)
        {
            outReflection = 0.0;
            return;
        }

        float estimatedRoughness = GetLod(sTexColorCopy, scaled_uv).a;
        float netRoughness = saturate(SurfaceGlossiness + (estimatedRoughness * RoughnessDetection));

        float2 hitUV = rayData.xy;

        float3 normal = normalize(GetLod(sNormal, scaled_uv).rgb);
        float3 reflectionColor = GetGlossySample(hitUV, scaled_uv, estimatedRoughness, normal, input.pScale);

        if (netRoughness > 0.1 && EnableRayJitter)
        {
            static const float2 around[4] = { float2(0, -1), float2(0, 1), float2(-1, 0), float2(1, 0) };
            float weightSum = 1.0;
            [unroll]
            for (int i = 0; i < 4; i++)
            {
                float2 offset = around[i] * bb::PixelSize;
                float4 ray = GetLod(sRayData, input.uv + offset);
                float3 n = GetLod(sNormal, scaled_uv + offset / RenderResolution).rgb;
                float w = ray.w * smoothstep(0.9, 1.0, dot(n, normal));
                reflectionColor += w * GetGlossySampleSingle(ray.xy, scaled_uv, estimatedRoughness, normal, input.pScale, i);
                weightSum += w;
            }
            reflectionColor /= weightSum;
        }

        outReflection = float4(Input2Linear(reflectionColor), mask);
    }

    void PS_Accumulate0(VS_OUTPUT input, out float4 outBlended : SV_Target0, out float outLength : SV_Target1)
    {
        outBlended = ComputeTAA(input, sHistory1, sHistoryLength1, outLength);
    }

    void PS_Accumulate1(VS_OUTPUT input, out float4 outBlended : SV_Target0, out float outLength : SV_Target1)
    {
        outBlended = ComputeTAA(input, sHistory0, sHistoryLength0, outLength);
    }

    void PS_Output(VS_OUTPUT input, out float4 outColor : SV_Target)
    {
        if (ViewMode != 0)
        {
            outColor = float4(Linear2Output(GetActiveHistory(input.uv * RenderResolution).rgb), 1.0);
            return;
        }

        float3 rawScene = GetColor(input.uv).rgb;
        float depth = BaBa_Launcher_SampleNormalData(input.uv).a;
        [branch]
        if (depth >= 1.0)
        {
            outColor = float4(rawScene, 1.0);
            return;
        }

        float4 reflectionSample = JointBilateralUpsample(input.uv);
        float3 reflectionColor = reflectionSample.rgb;
        float reflectionMask = reflectionSample.a;

        [branch]
        if (reflectionMask <= 0.0 && BlendMode != SSR_BLEND_WET)
        {
            outColor = float4(rawScene, 1.0);
            return;
        }

        float3 scene = Input2Linear(rawScene);
        float3 normal = GetLod(sNormal, input.uv).rgb;

        reflectionColor *= SSR_Tint;
        [branch]
        if (Color_Temperature != 6500.0)
            reflectionColor *= KelvinToRGB(Color_Temperature);

        float paper_white_norm = GetPaperWhite();
        float mid_gray = paper_white_norm * 0.18;

        reflectionColor = max(0.0, (reflectionColor - mid_gray) * SSR_Contrast + mid_gray);

        float reflLum = GetLuminance(reflectionColor);
        reflectionColor = lerp(reflLum.xxx, reflectionColor, SSR_Vibrance);
        float luma_normalized = saturate(reflLum / (paper_white_norm * 3.0));
        float highlightCurve = smoothstep(SSR_Split_Balance - 0.2, SSR_Split_Balance + 0.2, luma_normalized);

        float3 splitTint = lerp(SSR_Shadow_Tint, SSR_Highlight_Tint, highlightCurve);
        reflectionColor *= splitTint;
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

    void PS_SaveResolution(VS_OUTPUT input, out float4 outRes : SV_Target)
    {
        outRes = float4(RenderResolution, 0.0, 0.0, 1.0);
    }

    technique BaBa_SSR
    <
    ui_label = "BaBa: SSR";
    ui_tooltip = "Requires 'BaBa: Launcher' enabled ABOVE this effect in the list.\n"
                 "Without it, depth/normals will be invalid and the effect won't work correctly.";
    >
    {
        pass MaterialResolve
        {
            VertexShader = VS_Barbatos_SSR;
            PixelShader = PS_MaterialResolve;
            RenderTarget0 = NormalMaterial;
            RenderTarget1 = TexColorCopy;
        }
        pass TraceRays
        {
            VertexCount = 4;
            PrimitiveTopology = TRIANGLESTRIP;
            VertexShader = VS_LowRes;
            PixelShader = PS_TraceRays;
            RenderTarget = RayData;
        }
        pass ResolveColor
        {
            VertexCount = 4;
            PrimitiveTopology = TRIANGLESTRIP;
            VertexShader = VS_LowRes;
            PixelShader = PS_ResolveColor;
            RenderTarget = Reflection;
        }
        pass Accumulate0
        {
            VertexCount = 4;
            PrimitiveTopology = TRIANGLESTRIP;
            VertexShader = VS_Accumulate0;
            PixelShader = PS_Accumulate0;
            RenderTarget0 = History0;
            RenderTarget1 = HistoryLength0;
        }
        pass Accumulate1
        {
            VertexCount = 4;
            PrimitiveTopology = TRIANGLESTRIP;
            VertexShader = VS_Accumulate1;
            PixelShader = PS_Accumulate1;
            RenderTarget0 = History1;
            RenderTarget1 = HistoryLength1;
        }
        pass Output
        {
            VertexShader = VS_Barbatos_SSR;
            PixelShader = PS_Output;
        }
        pass SaveResolution
        {
            VertexShader = VS_Barbatos_SSR;
            PixelShader = PS_SaveResolution;
            RenderTarget = RS_Prev;
        }
    }
}
