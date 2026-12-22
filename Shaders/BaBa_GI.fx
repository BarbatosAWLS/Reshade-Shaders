/*----------------------------------------------|
| | ::             Barbatos GI               :: |
| |---------------------------------------------|
| Version: 1.7.0                                |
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

//----------|
// :: UI :: |
//----------|

uniform float Intensity <
    ui_category = "Global Illumination";
    ui_label = "Intensity";
    ui_tooltip = "Strength of the light bounced off nearby surfaces.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 5.0; ui_step = 0.01;
> = 1.0;

uniform int GI_BlendMode <
    ui_category = "Global Illumination";
    ui_label = "Blend Mode";
    ui_tooltip = "How the light mixes with the scene. Additive is physically based.\n"
                 "Reflectance = follows the texture, dark details get less\n"
                 "Screen = softer, never clips\n"
                 "Soft Light = gentle contrast\n"
                 "Overlay = strong contrast\n"
                 "Color = only tints\n"
                 "Luminosity = only brightens\n"
                 "Warm / Cool = warm light, cool shadows\n"
                 "Pigment = mixes like paint, blue + yellow = green\n"
                 "Toon = light in flat bands";
    ui_type = "combo";
    ui_items = "Additive\0Reflectance\0Screen\0Soft Light\0Overlay\0Color\0Luminosity\0Warm / Cool\0Pigment\0Toon\0";
> = 0;

uniform int RaySteps <
    ui_category = "Global Illumination";
    ui_label = "Ray Steps";
    ui_tooltip = "Higher finds more of the surrounding light, but costs more.";
    ui_type = "drag";
    ui_min = 2; ui_max = 16; ui_step = 1;
> = 12;

uniform int RayCount <
    ui_category = "Global Illumination";
    ui_label = "Rays per Pixel";
    ui_tooltip = "Higher = less noise, but costs more.";
    ui_type = "drag";
    ui_min = 1; ui_max = 16; ui_step = 1;
> = 2;

uniform float RenderScale <
    ui_category = "Global Illumination";
    ui_label = "Resolution";
    ui_tooltip = "Internal resolution of the lighting. Lower = faster.";
    ui_type = "drag";
    ui_min = 0.1; ui_max = 1.0; ui_step = 0.001;
> = 0.333;

uniform float MaxRayDistance <
    ui_category = "Global Illumination";
    ui_label = "Bounce Distance";
    ui_tooltip = "How far the light travels between surfaces.";
    ui_type = "drag";
    ui_min = 0.001; ui_max = 0.5; ui_step = 0.001;
> = 0.020;

uniform float GI_RenderDistance <
    ui_category = "Global Illumination";
    ui_label = "Fade Distance";
    ui_tooltip = "How far into the background the lighting fades out.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.001;
> = 1.0;

uniform float Near_Intensity <
    ui_category = "Global Illumination";
    ui_label = "Near Camera Strength";
    ui_tooltip = "Strength right in front of the camera, such as hands and weapons.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 2.0; ui_step = 0.01;
> = 0.8;

uniform float VERTICAL_FOV <
    ui_category = "Global Illumination";
    ui_label = "Game FOV";
    ui_tooltip = "Must match the vertical FOV of the game.";
    ui_type = "drag";
    ui_min = 15.0; ui_max = 120.0; ui_step = 0.1;
> = 60.0;

uniform float AO_Intensity <
    ui_category = "Ambient Occlusion";
    ui_label = "AO Intensity";
    ui_tooltip = "Strength of the shadows in corners and contacts.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 2.0; ui_step = 0.01;
> = 1.0;

uniform int AO_BlendMode <
    ui_category = "Ambient Occlusion";
    ui_label = "AO Blend Mode";
    ui_tooltip = "Multiplicative = darkens everything equally\n"
                 "Luminance Masked = spares lit surfaces\n"
                 "Multi-Bounce = lighter and tinted on bright surfaces";
    ui_type = "combo";
    ui_items = "Multiplicative\0Luminance Masked\0Multi-Bounce\0";
> = 0;

uniform float AO_Radius <
    ui_category = "Ambient Occlusion";
    ui_label = "AO Radius";
    ui_tooltip = "Distance where objects stop casting occlusion.\nLimited by Bounce Distance.";
    ui_type = "drag";
    ui_min = 0.001; ui_max = 0.5; ui_step = 0.001;
> = 0.1;

uniform float GI_Bounce_Energy <
    ui_category = "Light Bounce";
    ui_label = "Bounce Energy";
    ui_tooltip = "How much light each surface sends back. Also feeds Infinite Bounces.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 5.0; ui_step = 0.01;
> = 1.5;

uniform float MultiBounce_Weight <
    ui_category = "Light Bounce";
    ui_label = "Infinite Bounces";
    ui_tooltip = "Lets the light bounce again. Too high may glow.\n0 = Off";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 10.0; ui_step = 1.0;
> = 0.0;

uniform float Roughness <
    ui_category = "Light Bounce";
    ui_label = "Roughness";
    ui_tooltip = "Lower pulls the light toward the mirror direction.\n1 = Matte";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 1.0;

uniform float GI_Color_Bleed <
    ui_category = "Color";
    ui_category_closed = true;
    ui_label = "Surface Color";
    ui_tooltip = "How much each surface tints the light it receives.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.8;

uniform float GI_Bounce_Saturation <
    ui_category = "Color";
    ui_label = "Source Saturation";
    ui_tooltip = "Color of the light as it leaves each surface.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 5.0; ui_step = 0.01;
> = 1.5;

uniform float GI_Vibrance <
    ui_category = "Color";
    ui_label = "Vibrance";
    ui_tooltip = "Color saturation of the final light.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 10.0; ui_step = 0.1;
> = 2.0;

uniform float GI_Contrast <
    ui_category = "Color";
    ui_label = "Contrast";
    ui_tooltip = "Contrast of the light.";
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

uniform float3 GI_Color <
    ui_category = "Color";
    ui_label = "Tint";
    ui_tooltip = "Color multiplied over the light.";
    ui_type = "color";
> = float3(1.0, 1.0, 1.0);

uniform float3 GI_Shadow_Tint <
    ui_category = "Color";
    ui_label = "Shadow Tint";
    ui_tooltip = "Tint of the dark areas. Black = no light there.";
    ui_type = "color";
> = float3(0.5, 0.5, 0.5);

uniform float3 GI_Highlight_Tint <
    ui_category = "Color";
    ui_label = "Highlight Tint";
    ui_tooltip = "Tint of the bright areas. Black = no light there.";
    ui_type = "color";
> = float3(1.0, 1.0, 1.0);

uniform float GI_Split_Balance <
    ui_category = "Color";
    ui_label = "Split Tint Balance";
    ui_tooltip = "Point between Shadow Tint and Highlight Tint.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.5;

uniform bool Manual_Sun_Enabled <
    ui_category = "Sun";
    ui_category_closed = true;
    ui_label = "Manual Sun";
    ui_tooltip = "Replaces the bounced light with a sun you aim yourself.";
> = false;

uniform bool SSS_Enabled <
    ui_category = "Sun";
    ui_label = "Sun Shadows";
    ui_tooltip = "Adds shadows cast by the sun over the normal light.";
> = false;

uniform float Sun_Azimuth <
    ui_category = "Sun";
    ui_label = "Rotation";
    ui_tooltip = "Horizontal direction of the sun.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 360.0; ui_step = 1.0;
> = 175.0;

uniform float Sun_Elevation <
    ui_category = "Sun";
    ui_label = "Height";
    ui_tooltip = "Height of the sun above the horizon.";
    ui_type = "drag";
    ui_min = -15.0; ui_max = 90.0; ui_step = 1.0;
> = 22.0;

uniform float Shadow_Softness <
    ui_category = "Sun";
    ui_label = "Shadow Softness";
    ui_tooltip = "Higher = blurrier shadow edges.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.1;

uniform float SSS_Intensity <
    ui_category = "Sun";
    ui_label = "Sun Shadows Strength";
    ui_tooltip = "Only for Sun Shadows.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 1.0;

uniform float Sun_Shadow_Fill <
    ui_category = "Sun";
    ui_label = "Manual Sun Fill";
    ui_tooltip = "Light left inside the shadows. Only for Manual Sun.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.0;

uniform bool Show_Sun_Widget <
    ui_category = "Sun";
    ui_label = "Show Widget";
    ui_tooltip = "Draws a small compass with the direction of the sun.";
> = true;

uniform float2 Sun_Widget_Pos <
    ui_category = "Sun";
    ui_label = "Widget Position";
    ui_tooltip = "Place of the compass on the screen.";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.001;
> = float2(0.88, 0.15);

uniform float Sun_Widget_Scale <
    ui_category = "Sun";
    ui_label = "Widget Size";
    ui_tooltip = "Size of the compass.";
    ui_type = "drag";
    ui_min = 0.05; ui_max = 0.5; ui_step = 0.001;
> = 0.100;

uniform float ZThickness <
    ui_category = "Advanced";
    ui_category_closed = true;
    ui_label = "Thickness";
    ui_tooltip = "Assumed thickness of objects.\nHigher finds more light, too high leaks from behind.";
    ui_type = "drag";
    ui_min = 0.001; ui_max = 0.5; ui_step = 0.001;
> = 0.004;


uniform int ViewMode <
    ui_category = "Advanced";
    ui_label = "Debug View";
    ui_tooltip = "Shows an internal pass instead of the final image.";
    ui_type = "combo";
    ui_items = "Off\0GI Only\0AO Only\0White World\0Luminance\0";
> = 0;

namespace BaBa_GI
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

    texture HistAux0
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };
    sampler sHistAux0
    {
        Texture = HistAux0;
        AddressU = Clamp;
        AddressV = Clamp;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
    };

    texture HistAux1
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };
    sampler sHistAux1
    {
        Texture = HistAux1;
        AddressU = Clamp;
        AddressV = Clamp;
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

    texture TexColorCopy
    {
        Width = BUFFER_WIDTH / 2;
        Height = BUFFER_HEIGHT / 2;
        Format = R11G11B10F;
        MipLevels = 3;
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

    //---------------------|
    // :: Vertex Shaders ::|
    //---------------------|

    void VS_Barbatos_PTGI(in uint id : SV_VertexID, out VS_OUTPUT outStruct)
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

    //----------------|
    // :: Functions ::|
    //----------------|

    float3 GetFalseColor(float luminance)
    {
        float3 color = float3(0.0, 0.0, 0.0);
        if (luminance < 0.25)
            color = lerp(float3(0, 0, 1), float3(0, 1, 1), luminance * 4.0);
        else if (luminance < 0.5)
            color = lerp(float3(0, 1, 1), float3(0, 1, 0), (luminance - 0.25) * 4.0);
        else if (luminance < 0.75)
            color = lerp(float3(0, 1, 0), float3(1, 1, 0), (luminance - 0.5) * 4.0);
        else
            color = lerp(float3(1, 1, 0), float3(1, 0, 0), (luminance - 0.75) * 4.0);
        return color;
    }

    float3 GetSunVector()
    {
        float az = radians(Sun_Azimuth);
        float el = radians(Sun_Elevation);
        float x = sin(az) * cos(el);
        float y = sin(el);
        float z = cos(az) * cos(el);
        return normalize(float3(x, y, z));
    }

    float GetDepth(float2 xy)
    {
        float depth = tex2Dlod(BaBa_Launcher::sLinearDepth, float4(clamp(xy, 0.0, 1.0), 0.0, 0.0)).r;
        return depth;
    }

    //---------------------------|
    // :: View Space & Normal :: |
    //---------------------------|


    //--------------------|
    // :: Pixel Shaders ::|
    //--------------------|

    void PS_CopyColor(VS_OUTPUT input, out float4 outColor : SV_Target)
    {
        int2 base = int2(input.vpos.xy) * 2;
        int2 last = int2(BUFFER_WIDTH, BUFFER_HEIGHT) - 1;
        float3 sum = 0.0;
        [unroll]
        for (int k = 0; k < 4; k++)
            sum += GetStrictLinearAlbedo(tex2Dfetch(bb::BackBuffer, min(base + int2(k % 2, k / 2), last), 0).rgb);
        outColor = float4(clamp(sum * 0.25, 0.0, 10000.0), 1.0);
    }


    void PS_Trace(VS_OUTPUT input, out float4 outGI : SV_Target0, out float4 outGBuf : SV_Target1)
    {
        outGI = 0.0;
        outGBuf = 0.0;
        if (any(input.uv > RenderScale))
            discard;
        float2 viewUV = input.uv / RenderScale;

        float4 gbuffer = GetLod(sNormal, viewUV);
        outGBuf = gbuffer;
        float depth = gbuffer.a;
        if (depth >= 0.999 || depth > GI_RenderDistance)
        {
            outGI = float4(0.0, 0.0, 0.0, 1.0);
            return;
        }

        float3 normal = gbuffer.rgb;
        float3 viewPos = UVToViewPos(viewUV, depth, input.pScale);
        float3 totalRadiance = 0.0;
        float totalVisibility = 0.0;

        uint perFrameSeedBase = uint(FRAME_COUNT) * RayCount;

        float4 bn = N_GetSpatialTemporalNoise4(input.vpos.xy / RenderScale, sTexBlueNoise, FRAME_COUNT);
        float3 blueNoiseSeed = bn.rgb;
        float bias = (depth * 0.002) + 0.0005;
        float3 rayOrigin = viewPos + normal * bias;
        float3 sunDir = float3(0, 1, 0);

        float3 V = normalize(-viewPos);
        float NdotV = dot(normal, V);
        if (Manual_Sun_Enabled || SSS_Enabled)
            sunDir = GetSunVector();

        [loop]
        for (int s = 0; s < RayCount; s++)
        {
            uint currentSeed = perFrameSeedBase + s;
            float3 rand = N_ToroidalJitter(N_Sequence3D(currentSeed), blueNoiseSeed);
            float3 rayDir;

            if (Manual_Sun_Enabled)
            {
                float3 jitter = (rand - 0.5) * Shadow_Softness;
                rayDir = normalize(sunDir + jitter);
                if (dot(normal, rayDir) <= 0.0)
                {
                    totalVisibility += Sun_Shadow_Fill;
                    continue;
                }
            }
            else if (Roughness >= 0.999)
            {
                rayDir = RT_CosineSample(normal, rand.xy);
            }
            else
            {
                float3 H = RT_ImportanceSampleGGX_VNDF(rand.xy, normal, V, Roughness);
                rayDir = reflect(-V, H);

                if (dot(normal, rayDir) <= 0.0)
                    rayDir = RT_CosineSample(normal, rand.xy);
            }

            float2 hitUV;
            float3 hitPos;
            float hitDist;

            if (RT_TraceRayGI(rayOrigin, rayDir, input.pScale, RaySteps, rand.z, MaxRayDistance, ZThickness, hitUV, hitPos, hitDist))
            {
                float4 hitGbuffer = GetLod(sNormal, hitUV);
                float3 hitNormal = hitGbuffer.rgb;
                float hitBufferDepth = hitGbuffer.a;

                float zDistance = abs(hitPos.z - hitBufferDepth);
                bool validZThickness = (zDistance <= ZThickness);

                float facing = Manual_Sun_Enabled ? 1.0 : saturate((0.1 - dot(rayDir, hitNormal)) * 5.0);
                bool validHit = validZThickness && facing > 0.0;

                if (validHit)
                {
                    float3 linearAlbedo = tex2Dlod(sTexColorCopy, float4(hitUV, 0, 2.0)).rgb;

                    float albedoLuma = GetLuminance(linearAlbedo);
                    float3 chroma = linearAlbedo - albedoLuma;
                    linearAlbedo = max(albedoLuma + chroma * GI_Bounce_Saturation, 0.0);
                    linearAlbedo *= GI_Bounce_Energy * facing;

                    if (MultiBounce_Weight > 0.0)
                    {
                        float2 prevHitUV = hitUV + SampleMotionVectors(hitUV);
                        if (all(prevHitUV >= 0.0) && all(prevHitUV <= 1.0))
                        {
                            float3 prevGI = (uint(FRAME_COUNT) % 2u == 0u) ?
                                GetLod(sHistory1, prevHitUV * RenderScale).rgb :
                                GetLod(sHistory0, prevHitUV * RenderScale).rgb;
                            float3 bounce = prevGI * (MultiBounce_Weight * MV_GetConfidence(hitUV));
                            linearAlbedo *= 1.0 + bounce / (1.0 + bounce);
                        }
                    }

                    if (!Manual_Sun_Enabled)
                        totalRadiance += linearAlbedo;
                    else
                        totalRadiance += linearAlbedo * Sun_Shadow_Fill;
                }

                float distFactor = saturate(hitDist / max(0.001, AO_Radius));
                float weight_falloff = saturate(1.0 - distFactor * distFactor);
                float weight = Manual_Sun_Enabled ?
                    Sun_Shadow_Fill : weight_falloff;

                totalVisibility += weight;
            }
            else
            {
                if (Manual_Sun_Enabled)
                {
                    totalVisibility += 1.0;
                    totalRadiance += 0.1;
                }
            }
        }

        float invRays = 1.0 / float(max(1, RayCount));
        float finalVisibility;

        if (Manual_Sun_Enabled)
        {
            finalVisibility = totalVisibility * invRays;
            finalVisibility = lerp(1.0, finalVisibility, AO_Intensity);
        }
        else
        {
            finalVisibility = 1.0 - saturate(totalVisibility * invRays * AO_Intensity);
            if (SSS_Enabled)
            {
                float3 rand = N_ToroidalJitter(N_Sequence3D(perFrameSeedBase), blueNoiseSeed);
                float3 jitter = (rand - 0.5) * Shadow_Softness;
                float3 shadowRayDir = normalize(sunDir + jitter);
                if (dot(normal, shadowRayDir) > 0.0)
                {
                    float2 sUV;
                    float3 sPos;
                    float sDist;

                    if (RT_TraceRayGI(rayOrigin, shadowRayDir, input.pScale, RaySteps, rand.z, MaxRayDistance, ZThickness, sUV, sPos, sDist))
                    {
                        float2 edgeFade = smoothstep(0.0, 0.05, sUV) * (1.0 - smoothstep(0.95, 1.0, sUV));
                        float screenFade = edgeFade.x * edgeFade.y;
                        finalVisibility *= lerp(1.0, (1.0 - SSS_Intensity), screenFade);
                    }
                }
            }
        }

        outGI = float4(totalRadiance * invRays * saturate(NdotV * 8.0), finalVisibility);
    }

    //------------|
    // :: TAA  :: |
    //------------|

    static const float GI_DISOCCLUSION_THRESHOLD = 0.02;

    float GI_FetchHistory(sampler sHist, sampler sAuxPrev, float2 bufferUV, float3 N, float3 viewPos,
                          float2 pScale, out float4 hist, out float4 aux)
    {
        float2 texSize = float2(BUFFER_WIDTH, BUFFER_HEIGHT);
        float2 pos = bufferUV * texSize - 0.5;
        float2 origin = floor(pos);
        float2 f = pos - origin;

        float dist = length(viewPos);
        float frustumSize = viewPos.z * 2.0 * pScale.y;
        float threshold = frustumSize * saturate(GI_DISOCCLUSION_THRESHOLD / max(0.05, abs(dot(N, viewPos / dist))));
        hist = 0.0;
        aux = 0.0;
        float wSum = 0.0;
        float valid = 0.0;
        [unroll]
        for (int i = 0; i < 4; i++)
        {
            float2 o = float2(i % 2, i / 2);
            float2 tapUV = (origin + o + 0.5) / texSize;
            float4 tapAux = GetLod(sAuxPrev, tapUV);
            float same = 1.0;
            float tapDist = length(UVToViewPos(tapUV / RenderScale, tapAux.a, pScale));
            same = (all(tapUV >= 0.0) && all(tapUV <= RenderScale) && tapAux.a < 0.999 && abs(tapDist - dist) <= threshold) ? 1.0 : 0.0;
            float2 wb = lerp(1.0 - f, f, o);
            float w = wb.x * wb.y * same;
            hist += GetLod(sHist, tapUV) * w;
            aux += tapAux * w;
            wSum += w;
            valid += same;
        }

        float quality = 0.0;
        [branch]
        if (wSum > 1e-4)
        {
            hist /= wSum;
            aux /= wSum;
            quality = sqrt(saturate(wSum));
            if (valid > 3.5)
                hist = TAA_SampleHistoryCatmullRom(sHist, bufferUV, texSize);
        }
        return quality;
    }

    static const float GI_MAX_HISTORY = 48.0;
    static const float GI_MIN_CAPPED_HISTORY = 8.0;
    static const float GI_MAX_FAST_HISTORY = 4.0;
    static const float GI_FAST_CLAMP_SIGMA = 2.0;
    static const int GI_FAST_CLAMP_RADIUS = 2;

    float4 ComputeTAA(VS_OUTPUT input, sampler sHistoryParams, sampler sAuxPrev, out float4 aux)
    {
        aux = 0.0;
        if (any(input.uv > RenderScale))
            discard;
        float2 viewUV = input.uv / RenderScale;
        float depth = TAA_GetStableDepth(viewUV);
        if (depth >= 0.999)
            return float4(0.0, 0.0, 0.0, 1.0);

        float4 current_gi = GetLod(sAccum, input.uv);
        float current_luma = GetLuminance(current_gi.rgb);
        aux = float4(1.0, current_luma, current_gi.a, depth);
        if (FRAME_COUNT <= 1)
            return current_gi;

        float2 velocity = MV_GetVelocity(viewUV);
        float2 reprojected_view_uv = viewUV + velocity;
        if (any(reprojected_view_uv < 0.0) || any(reprojected_view_uv > 1.0))
            return current_gi;
        float2 reprojected_buffer_uv = reprojected_view_uv * RenderScale;

        float3 N = NM_SafeNormalize(GetLod(sGBufLow, input.uv).rgb);
        float4 history_gi, prevAux;
        float footprint = GI_FetchHistory(sHistoryParams, sAuxPrev, reprojected_buffer_uv, N, UVToViewPos(viewUV, depth, input.pScale), input.pScale, history_gi, prevAux);
        if (footprint <= 0.0)
            return current_gi;
        float prevLen = prevAux.r;

        float raw_confidence = saturate(MV_GetConfidence(viewUV));
        prevLen *= lerp(footprint, 1.0, rcp(1.0 + prevLen));
        float geo_confidence = TAA_GetNormalHistoryConfidence(viewUV, reprojected_view_uv, 1.0);
        prevLen *= lerp(geo_confidence, 1.0, rcp(1.0 + prevLen));
        prevLen = min(prevLen, lerp(GI_MIN_CAPPED_HISTORY, GI_MAX_HISTORY, raw_confidence));

        float prevRenderScale = tex2Dlod(sRS_Prev, float4(0, 0, 0, 0)).x;
        if (abs(RenderScale - prevRenderScale) > 0.001)
            prevLen = 0.0;

        float histLen = min(prevLen + 1.0, GI_MAX_HISTORY);
        float fastLen = min(histLen, GI_MAX_FAST_HISTORY);

        float4 slow = lerp(history_gi, current_gi, rcp(histLen));
        float2 fast = lerp(prevAux.gb, float2(current_luma, current_gi.a), rcp(fastLen));

        float2 m1 = fast;
        float2 m2 = fast * fast;
        float2 maxUV = TAA_LowResMaxUV(RenderScale);
        [unroll]
        for (int y = -GI_FAST_CLAMP_RADIUS; y <= GI_FAST_CLAMP_RADIUS; y++)
        {
            [unroll]
            for (int x = -GI_FAST_CLAMP_RADIUS; x <= GI_FAST_CLAMP_RADIUS; x++)
            {
                if (x == 0 && y == 0) continue;
                float2 f = GetLod(sAuxPrev, min(reprojected_buffer_uv + float2(x, y) * bb::PixelSize, maxUV)).gb;
                m1 += f;
                m2 += f * f;
            }
        }
        float invTaps = 1.0 / float((GI_FAST_CLAMP_RADIUS * 2 + 1) * (GI_FAST_CLAMP_RADIUS * 2 + 1));
        m1 *= invTaps;
        m2 *= invTaps;
        float2 sigma = sqrt(abs(m2 - m1 * m1)) * GI_FAST_CLAMP_SIGMA;

        float slow_luma = GetLuminance(slow.rgb);
        float2 clamped = clamp(float2(slow_luma, slow.a), m1 - sigma, m1 + sigma);
        clamped = lerp(clamped, float2(slow_luma, slow.a), rcp(1.0 + (histLen - 1.0) * 2.0));
        slow.rgb *= (clamped.x + 1e-6) / (slow_luma + 1e-6);
        slow.a = clamped.y;

        aux = float4(histLen, fast, depth);
        return slow;
    }

    void PS_Accumulate0(VS_OUTPUT input, out float4 outAccum : SV_Target0, out float4 outAux : SV_Target1)
    {
        outAccum = 0.0;
        outAux = 0.0;
        if (uint(FRAME_COUNT) % 2u != 0u)
            discard;
        outAccum = ComputeTAA(input, sHistory1, sHistAux1, outAux);
    }

    void PS_Accumulate1(VS_OUTPUT input, out float4 outAccum : SV_Target0, out float4 outAux : SV_Target1)
    {
        outAccum = 0.0;
        outAux = 0.0;
        if (uint(FRAME_COUNT) % 2u == 0u)
            discard;
        outAccum = ComputeTAA(input, sHistory0, sHistAux0, outAux);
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

    float GetBit(int n, int b)
    {
        return fmod(floor(float(n) / exp2(float(b))), 2.0);
    }

    float GetDigit(float2 uv, int d)
    {
        int font[10] =
        {
            31599,
            9362,
            29671,
            29391,
            23497,
            31183,
            31215,
            29257,
            31727,
            31695
        };
        int2 ip = int2(floor(uv * float2(3.0, 5.0)));
        if (ip.x < 0 || ip.x > 2 || ip.y < 0 || ip.y > 4)
            return 0.0;
        int bit = (4 - ip.y) * 3 + (2 - ip.x);
        return GetBit(font[d], bit);
    }

    float PrintNumber(float2 uv, float2 pos, float size, int number)
    {
        float2 localUV = (uv - pos) / size;
        if (localUV.y < 0.0 || localUV.y > 1.0)
            return 0.0;

        float res = 0.0;
        uint unumber = uint(abs(number));
        int d1 = int(unumber / 100u);
        int d2 = int((unumber / 10u) % 10u);
        int d3 = int(unumber % 10u);

        float spacing = 0.4;

        float2 digitUV = localUV;
        digitUV.x = (localUV.x) * 2.0;
        if (number >= 100)
            if (digitUV.x >= 0.0 && digitUV.x <= 1.0)
                res += GetDigit(digitUV, d1);

        digitUV.x = (localUV.x - 0.6) * 2.0;
        if (number >= 10)
            if (digitUV.x >= 0.0 && digitUV.x <= 1.0)
                res += GetDigit(digitUV, d2);

        digitUV.x = (localUV.x - 1.2) * 2.0;
        if (digitUV.x >= 0.0 && digitUV.x <= 1.0)
            res += GetDigit(digitUV, d3);

        return res;
    }

    float4 DrawSunWidget(float2 texcoord, float3 sunDir, float4 sceneColorLinear)
    {
        float2 uv = texcoord - Sun_Widget_Pos;
        uv.x *= bb::AspectRatio;
        uv /= Sun_Widget_Scale;

        float distCenter = length(uv);
        if (distCenter > 2.0)
            return sceneColorLinear;

        float3 ro = float3(0, 0, -3.5);
        float3 rd = normalize(float3(uv.x, -uv.y, 2.0));

        float thV = radians(30.0);
        float cV = cos(thV);
        float sV = sin(thV);
        float3x3 mTilt = float3x3(1, 0, 0, 0, cV, -sV, 0, sV, cV);
        ro = mul(mTilt, ro);
        rd = mul(mTilt, rd);

        float3 p = ro;
        float t = 0.0;
        bool hit = false;
        int objID = 0;
        float glowAcc = 0.0;

        float radAz = radians(Sun_Azimuth);
        float radEl = radians(Sun_Elevation);

        float3 sunPos = float3(
            sin(radAz) * cos(radEl),
            sin(radEl),
            cos(radAz) * cos(radEl)
        ) * 1.2;

        [loop]
        for (int i = 0; i < 60; i++)
        {
            p = ro + rd * t;

            float dCross = min(length(p.xy), min(length(p.xz), length(p.yz))) - 0.01;
            float dAnchor = max(length(p) - 0.2, dCross);

            float dCompass = abs(length(p.xz) - 1.2) - 0.02;
            dCompass = max(dCompass, abs(p.y) - 0.01);

            float3 pElv = p;
            float cA = cos(radAz);
            float sA = sin(radAz);
            pElv.xz = float2(pElv.x * cA - pElv.z * sA, pElv.x * sA + pElv.z * cA);
            float dElvRing = length(float2(length(pElv.zy) - 1.2, pElv.x)) - 0.015;

            float dSun = length(p - sunPos) - 0.15;
            float dScene = min(dAnchor, min(dCompass, min(dElvRing, dSun)));

            glowAcc += 1.0 / (1.0 + dSun * dSun * 100.0);

            if (dScene < 0.002)
            {
                hit = true;
                if (dScene == dSun)
                    objID = 1;
                else if (dScene == dCompass)
                    objID = 2;
                else if (dScene == dElvRing)
                    objID = 3;
                else
                    objID = 4;
                break;
            }
            t += dScene * 0.8;
            if (t > 8.0)
                break;
        }

        float shadowMask = smoothstep(1.8, 0.4, distCenter) * 0.6;
        float3 finalColor = sceneColorLinear.rgb * (1.0 - shadowMask);

        if (hit)
        {
            float3 objColor = float3(0, 0, 0);
            if (objID == 1)
                objColor = float3(1.0, 0.9, 0.5) * 4.0;
            else if (objID == 2)
                objColor = float3(1.0, 0.5, 0.0);
            else if (objID == 3)
                objColor = float3(0.0, 0.8, 1.0);
            else if (objID == 4)
                objColor = float3(0.5, 0.5, 0.5);

            finalColor = objColor;
        }

        float3 glowColor = float3(1.0, 0.6, 0.2) * glowAcc * 0.05;
        finalColor += glowColor;

        float numMask = PrintNumber(uv, float2(0.0, -1.2), 0.15, int(Sun_Azimuth));
        numMask += PrintNumber(uv, float2(0.0, 1.2), 0.15, int(Sun_Elevation));

        finalColor = lerp(finalColor, float3(1.0, 1.0, 1.0), numMask);

        float edgeFade = 1.0 - smoothstep(1.4, 1.6, distCenter);
        return lerp(sceneColorLinear, float4(finalColor, 1.0), edgeFade);
    }

    //-----------------|
    // :: Blend Modes ::|
    //-----------------|

    float GetLocalLuminance(float2 uv)
    {
        float2 o = bb::PixelSize * 12.0;
        float3 local = tex2Dlod(sTexColorCopy, float4(uv, 0, 2.0)).rgb * 2.0;
        local += tex2Dlod(sTexColorCopy, float4(uv + float2( o.x,  o.y), 0, 2.0)).rgb;
        local += tex2Dlod(sTexColorCopy, float4(uv + float2(-o.x,  o.y), 0, 2.0)).rgb;
        local += tex2Dlod(sTexColorCopy, float4(uv + float2( o.x, -o.y), 0, 2.0)).rgb;
        local += tex2Dlod(sTexColorCopy, float4(uv + float2(-o.x, -o.y), 0, 2.0)).rgb;
        return max(GetLuminance(local) / 6.0, 0.01 * GetPaperWhite());
    }

    float3 GTAOMultiBounce(float visibility, float3 albedo)
    {
        float3 a =  2.0404 * albedo - 0.3324;
        float3 b = -4.7951 * albedo + 0.6417;
        float3 c =  2.7552 * albedo + 0.6903;
        return max(visibility, ((visibility * a + b) * visibility + c) * visibility);
    }

    static const float GI_MEAN_ALBEDO = 0.3;
    static const float GI_REFLECTANCE_MAX = 1.5;

    float3 GIB_SetLum(float3 c, float l)
    {
        return c * (l / max(GetLuminance(c), 1e-6));
    }

    float3 GIB_Encode(float3 x)
    {
        return (x < 0.0031308) ? (12.92 * x) : (1.055 * pow(abs(x), 1.0 / 2.4) - 0.055);
    }

    float3 GIB_Decode(float3 x)
    {
        return (x < 0.04045) ? (x / 12.92) : pow(abs((x + 0.055) / 1.055), 2.4);
    }

    float3 GIB_SoftLight(float3 cb, float3 cs)
    {
        float3 d = (cb <= 0.25) ? (((16.0 * cb - 12.0) * cb + 4.0) * cb) : sqrt(cb);
        return (cs <= 0.5) ? (cb - (1.0 - 2.0 * cs) * cb * (1.0 - cb))
                           : (cb + (2.0 * cs - 1.0) * (d - cb));
    }

    float3 GIB_HardLight(float3 cb, float3 cs)
    {
        float3 s = 2.0 * cs - 1.0;
        return (cs <= 0.5) ? (cb * 2.0 * cs) : (cb + s - cb * s);
    }

    float3 GIB_Contrast(float3 scene, float3 lit, float pw, bool overlay)
    {
        float eps = 0.02 * pw;
        float3 r = (lit + eps) / (scene + eps);
        float3 cs = r / (1.0 + r);
        float3 base = min(scene / pw, 1.0);
        float3 over = scene / pw - base;
        float3 cb = GIB_Encode(base);
        float3 b = overlay ? GIB_HardLight(cs, cb) : GIB_SoftLight(cb, cs);
        return (GIB_Decode(saturate(b)) + over * r) * pw;
    }

    static const float GOOCH_B = 0.4;
    static const float GOOCH_Y = 0.4;
    static const float GOOCH_ALPHA = 0.2;
    static const float GOOCH_BETA = 0.6;

    float3 GIB_WarmCool(float3 lit, float3 kd, float shading)
    {
        float w = saturate(0.5 + 0.5 * log2(max(shading, 1e-3)));
        float3 kCool = float3(0.0, 0.0, GOOCH_B) + GOOCH_ALPHA * kd;
        float3 kWarm = float3(GOOCH_Y, GOOCH_Y, 0.0) + GOOCH_BETA * kd;
        float3 tone = lerp(kCool, kWarm, w) / max(0.5 * (kCool + kWarm), 1e-4);
        return GIB_SetLum(lit * tone, GetLuminance(lit));
    }

    float3 GIB_KS(float3 r)
    {
        r = clamp(r, 1e-3, 1.0);
        return (1.0 - r) * (1.0 - r) / (2.0 * r);
    }

    float3 GIB_KM(float3 ks)
    {
        return 1.0 + ks - sqrt(ks * ks + 2.0 * ks);
    }

    float3 GIB_Pigment(float3 occluded, float3 light, float3 reflected, float3 lit)
    {
        light = max(light, 0.0);
        float lo = GetLuminance(occluded);
        float lg = GetLuminance(reflected);
        float c = lg / max(lo + lg, 1e-6);
        float3 rs = occluded / max(max(occluded.r, max(occluded.g, occluded.b)), 1e-6);
        float3 rg = light / max(max(light.r, max(light.g, light.b)), 1e-6);
        rg = lerp(1.0, rg, c);
        float3 rLinear = lerp(rs, rg, c);
        float3 rPaint = GIB_KM(lerp(GIB_KS(rs), GIB_KS(rg), c));
        float k = GetLuminance(lit) / max(GetLuminance(rLinear), 1e-6);
        return lit + (rPaint - rLinear) * k;
    }

    static const float TOON_STOPS = 1.0;
    static const float TOON_EDGE = 0.08;

    float3 GIB_Toon(float3 lit, float shading)
    {
        float s = log2(max(shading, 1e-3)) / TOON_STOPS;
        float q = floor(s) + smoothstep(0.5 - TOON_EDGE, 0.5 + TOON_EDGE, frac(s));
        return lit * exp2((q - s) * TOON_STOPS);
    }

    float3 ComposeGI(int mode, float3 scene, float3 occluded, float3 light, float3 reflected,
                     float3 lit, float3 kd, float shading, float pw)
    {
        float3 result = lit;
        if (mode == 2)
        {
            float3 x = occluded / pw;
            result = (x + (reflected / pw) * saturate(1.0 - x)) * pw;
        }
        else if (mode == 3)
            result = GIB_Contrast(scene, lit, pw, false);
        else if (mode == 4)
            result = GIB_Contrast(scene, lit, pw, true);
        else if (mode == 5)
            result = GIB_SetLum(lit, GetLuminance(occluded));
        else if (mode == 6)
            result = GIB_SetLum(occluded + 1e-3 * pw, GetLuminance(lit));
        else if (mode == 7)
            result = GIB_WarmCool(lit, kd, shading);
        else if (mode == 8)
            result = GIB_Pigment(occluded, light, reflected, lit);
        else if (mode == 9)
            result = GIB_Toon(lit, shading);
        return max(result, 0.0);
    }

    float4 JointBilateralUpsample(float2 uv, float highDepth)
    {
        float3 highNormal = GetLod(sNormal, uv).rgb;
        return TAA_UpsampleGBuffer(uv, highDepth, highNormal, RenderScale, sDNB, sGBufLow);
    }

    void PS_Output(VS_OUTPUT input, out float4 outColor : SV_Target)
    {
        float depth = BaBa_Launcher_SampleNormalData(input.uv).a;
        float3 rawScene = GetColor(input.uv).rgb;
        float3 scene = Input2Linear(rawScene);
        float3 finalColor = scene;

        if (depth < 0.99)
        {
            float4 giData = JointBilateralUpsample(input.uv, depth);

            float3 n = GetLod(sNormal, input.uv).rgb;
            float3 vp = UVToViewPos(input.uv, depth, input.pScale);
            float backNdotV = dot(n, normalize(-vp));
            giData.rgb *= saturate(backNdotV * 8.0);

            float3 processedGI = giData.rgb * GI_Color;
            [branch]
            if (Color_Temperature != 6500.0)
                processedGI *= KelvinToRGB(Color_Temperature);

            float paper_white_norm = GetPaperWhite();
            float mid_gray = paper_white_norm * 0.18;
            processedGI = (processedGI - mid_gray) * GI_Contrast + mid_gray;
            processedGI = max(0.0, processedGI);

            float lum = GetLuminance(processedGI);
            float3 chroma = processedGI - lum;
            float gap = lum - min(processedGI.r, min(processedGI.g, processedGI.b));
            processedGI = max(lum + chroma * min(1.0 + GI_Vibrance, lum / max(gap, 1e-6)), 0.0);

            float fadeStart = GI_RenderDistance * 0.9;
            float fade = 1.0 - smoothstep(fadeStart, GI_RenderDistance, depth);
            float depthWeight = lerp(Near_Intensity, 1.0, saturate(depth * 10.0));

            float localLum = 1.0;
            float3 reflectance = 1.0;
            [branch]
            if (GI_BlendMode == 1 || GI_BlendMode == 7 || GI_BlendMode == 9 || AO_BlendMode == 2)
            {
                localLum = GetLocalLuminance(input.uv);
                reflectance = GetStrictLinearAlbedo(rawScene) / localLum;
            }

            float sceneLuma = GetLuminance(scene);
            float rawAO = saturate(giData.a);
            float3 finalAO;
            if (AO_BlendMode == 2)
                finalAO = GTAOMultiBounce(saturate(lerp(1.0, rawAO, AO_Intensity)), saturate(reflectance * GI_MEAN_ALBEDO));
            else if (AO_BlendMode == 1)
                finalAO = lerp(1.0, lerp(rawAO, 1.0, saturate(sceneLuma / paper_white_norm)), AO_Intensity);
            else
                finalAO = lerp(1.0, rawAO, AO_Intensity);

            finalAO = lerp(1.0, finalAO, depthWeight);
            finalAO = lerp(1.0, finalAO, fade);

            float3 occludedScene = scene * finalAO;
            float3 bouncedLight = processedGI * Intensity * depthWeight * fade;

            if (ViewMode != 0)
            {
                if (ViewMode == 1)
                    outColor = float4(Linear2Output(processedGI), 1.0);
                else if (ViewMode == 2)
                    outColor = float4(finalAO, 1.0);
                else if (ViewMode == 3)
                    outColor = float4(Linear2Output(0.5 * finalAO + bouncedLight), 1.0);
                else
                    outColor = float4(GetFalseColor(saturate(GetLuminance(processedGI))), 1.0);

                if ((Manual_Sun_Enabled || SSS_Enabled) && Show_Sun_Widget)
                {
                    float3 debugLinear = Input2Linear(outColor.rgb);
                    float4 widgetRes = DrawSunWidget(input.uv, GetSunVector(), float4(debugLinear, 1.0));
                    outColor = float4(Linear2Output(widgetRes.rgb), 1.0);
                }

                return;
            }

            float3 approxAlbedo = saturate(scene / max(sceneLuma, 0.05 * paper_white_norm));

            float luma_normalized = saturate(sceneLuma / (paper_white_norm * 3.0));
            float transition_width = 0.45;
            float lower_bound = saturate(GI_Split_Balance - transition_width);
            float upper_bound = saturate(GI_Split_Balance + transition_width);

            float shadowCurve = 1.0 - smoothstep(lower_bound, upper_bound, luma_normalized);
            float highlightCurve = smoothstep(lower_bound, upper_bound, luma_normalized);

            float3 bleedAlbedo = (GI_BlendMode == 1) ? min(reflectance, GI_REFLECTANCE_MAX) : approxAlbedo;
            float3 surfaceIntegration = lerp(float3(1.0, 1.0, 1.0), bleedAlbedo, GI_Color_Bleed);

            float3 shadowLight = bouncedLight * surfaceIntegration * shadowCurve * GI_Shadow_Tint;
            float3 litLight = bouncedLight * surfaceIntegration * highlightCurve * GI_Highlight_Tint;

            finalColor = occludedScene + shadowLight + litLight;

            [branch]
            if (GI_BlendMode >= 2)
            {
                float3 light = bouncedLight * (shadowCurve * GI_Shadow_Tint + highlightCurve * GI_Highlight_Tint);
                float shading = GetLuminance(finalAO) + GetLuminance(light) / localLum;
                finalColor = ComposeGI(GI_BlendMode, scene, occludedScene, light, shadowLight + litLight,
                                       finalColor, approxAlbedo, shading, paper_white_norm);
            }
        }

        if ((Manual_Sun_Enabled || SSS_Enabled) && Show_Sun_Widget && ViewMode == 0)
        {
            float4 widgetRes = DrawSunWidget(input.uv, GetSunVector(), float4(finalColor, 1.0));
            finalColor = widgetRes.rgb;
        }

        outColor = float4(Linear2Output(finalColor), 1.0);
    }

    void PS_SaveScale(VS_OUTPUT input, out float4 outScale : SV_Target)
    {
        outScale = float4(RenderScale, 0.0, 0.0, 1.0);
    }

    technique BaBa_GI
    <
    ui_label = "BaBa: GI";
    ui_tooltip = "GI, AO and Shadows\n\n"
                 "Requires 'BaBa: Launcher' enabled ABOVE this effect in the list.\n"
                 "Without it, depth/normals will be invalid and the effect won't work correctly.";
    >
    {
        pass CopyColorGenMips
        {
            VertexShader = VS_Barbatos_PTGI;
            PixelShader = PS_CopyColor;
            RenderTarget = TexColorCopy;
        }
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
            RenderTarget1 = HistAux0;
        }
        pass Accumulate1
        {
            VertexCount = 4;
            PrimitiveTopology = TRIANGLESTRIP;
            VertexShader = VS_LowResOdd;
            PixelShader = PS_Accumulate1;
            RenderTarget0 = History1;
            RenderTarget1 = HistAux1;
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
            VertexShader = VS_Barbatos_PTGI;
            PixelShader = PS_SaveScale;
            RenderTarget = RS_Prev;
        }
        pass Output
        {
            VertexShader = VS_Barbatos_PTGI;
            PixelShader = PS_Output;
        }
    }
}
