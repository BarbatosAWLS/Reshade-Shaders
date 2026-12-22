/*----------------------------------------------|
| ::              BaBa DTLAA                 :: |
|-----------------------------------------------|
| Version: 1.1.1                                |
| Author: Barbatos                              |
| License: MIT                                  |
| Description: Directionally Localized AA       |
| (Andreev GDC 2011) + optional temporal AA.    |
| Ref: http://and.intercon.ru/releases/talks/   |
|      dlaagdc2011/slides/                      |
'----------------------------------------------*/

#include ".\Includes\bb_reshade.fxh"
#include ".\Includes\bb_common.fxh"
#define _BABA_COLOR_CONTROLS 0
#include ".\Includes\bb_colorspace.fxh"
#include ".\Includes\bb_mv.fxh"
#include ".\Includes\bb_taa.fxh"

//----------|
// :: UI :: |
//----------|

uniform float Strength <
    ui_type = "slider";
    ui_label = "Strength";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 1.0;

uniform bool EnableTemporal <
    ui_label = "Enable Temporal AA";
    ui_tooltip = "TAA after the spatial pass. Uses the motion vectors of BaBa: Launcher.";
> = false;

uniform float TemporalStability <
    ui_type = "slider";
    ui_label = "Temporal Stability";
    ui_min = 0.0; ui_max = 0.99; ui_step = 0.01;
> = 0.90;

uniform float Lambda <
    ui_type = "slider";
    ui_label = "Short Edge Lambda";
    ui_tooltip = "Short-edge effectiveness (TFU2 used 3.0).";
    ui_min = 0.5; ui_max = 8.0; ui_step = 0.1;
> = 3.0;

uniform float Epsilon <
    ui_type = "slider";
    ui_label = "Short Edge Epsilon";
    ui_tooltip = "Bias subtracted in edge crush + short-edge gate. Visible in Edge Alpha debug.";
    ui_min = 0.0; ui_max = 0.5; ui_step = 0.005;
> = 0.05;

uniform float LongEdgeThreshold <
    ui_type = "slider";
    ui_label = "Long Edge Threshold";
    ui_tooltip = "Noise rejection: require abs(longH-longV) above this. Visible in Long Mask debug.";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
> = 0.35;

uniform float EdgeContrast <
    ui_type = "slider";
    ui_label = "Edge Contrast";
    ui_tooltip = "Prefilter high-pass gain. Visible in Edge Alpha / Long Mask debug.";
    ui_min = 0.5; ui_max = 8.0; ui_step = 0.1;
> = 2.0;

uniform int ViewMode <
    ui_type = "combo";
    ui_items = "Off\0Long Mask\0Short Mask\0Temporal Blend\0Edge Alpha\0";
    ui_label = "View Mode";
    ui_tooltip = "Long / Short Mask: overlay on color\nTemporal Blend: feedback amount\nEdge Alpha: prefilter edge (replace)\nDebug frames are never written to TAA history.";
> = 0;

//----------------|
// :: Textures :: |
//----------------|

#if BUFFER_COLOR_BIT_DEPTH == 8
    #define DLAAT_COLOR_FORMAT RGBA8
#else
    #define DLAAT_COLOR_FORMAT RGBA16F
#endif

texture TexPreFilter { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = DLAAT_COLOR_FORMAT; };
sampler sPreFilter { Texture = TexPreFilter; };

texture TexSpatial { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = DLAAT_COLOR_FORMAT; };
sampler sSpatial { Texture = TexSpatial; };

texture TexHistory { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = DLAAT_COLOR_FORMAT; };
sampler sHistory { Texture = TexHistory; };

//----------------|
// :: Functions ::|
//----------------|

float LI(float3 c)
{
    return c.g;
}

float4 LoadPF(float2 uv, float2 offset_px)
{
    return tex2Dlod(sPreFilter, float4(uv + offset_px * bb::PixelSize, 0, 0));
}

float4 LoadBB(float2 uv, float2 offset_px)
{
    return tex2Dlod(bb::BackBuffer, float4(uv + offset_px * bb::PixelSize, 0, 0));
}

float SafeLumaT(float blurred, float fromLum, float toLum)
{
    float denom = toLum - fromLum;
    if (abs(denom) < 1e-4)
        return 0.0;
    float t = (blurred - fromLum) / denom;
    return (t > 0.0 && t < 1.0) ? t : 0.0;
}

void ComputeShortEdgeMasks(float4 Center, float4 Left, float4 Right, float4 Up, float4 Down,
                            out float4 blurredH, out float4 blurredV,
                            out float satAmountH, out float satAmountV)
{
    float4 combH = 2.0 * (Left + Right);
    float4 combV = 2.0 * (Up + Down);

    float4 centerDiffH = abs(combH - 4.0 * Center) / 4.0;
    float4 centerDiffV = abs(combV - 4.0 * Center) / 4.0;

    blurredH = (combH + 2.0 * Center) / 6.0;
    blurredV = (combV + 2.0 * Center) / 6.0;

    float lumH  = LI(centerDiffH.rgb);
    float lumV  = LI(centerDiffV.rgb);
    float lumHB = max(LI(blurredH.rgb), 1e-4);
    float lumVB = max(LI(blurredV.rgb), 1e-4);

    satAmountH = saturate((Lambda * lumH - Epsilon) / lumVB);
    satAmountV = saturate((Lambda * lumV - Epsilon) / lumHB);
}

void ComputeLongEdgeMasks(float2 uv, float4 Left, float4 Right, float4 Up, float4 Down,
                           out float longMaskH, out float longMaskV,
                           out float longEdgeSep, out float longGate,
                           out float lbH, out float lbV)
{
    float4 HNegA = LoadPF(uv, float2(-3.5, 0));
    float4 HNegB = LoadPF(uv, float2(-5.5, 0));
    float4 HNegC = LoadPF(uv, float2(-7.5, 0));
    float4 HPosA = LoadPF(uv, float2( 3.5, 0));
    float4 HPosB = LoadPF(uv, float2( 5.5, 0));
    float4 HPosC = LoadPF(uv, float2( 7.5, 0));

    float4 VNegA = LoadPF(uv, float2(0, -3.5));
    float4 VNegB = LoadPF(uv, float2(0, -5.5));
    float4 VNegC = LoadPF(uv, float2(0, -7.5));
    float4 VPosA = LoadPF(uv, float2(0,  3.5));
    float4 VPosB = LoadPF(uv, float2(0,  5.5));
    float4 VPosC = LoadPF(uv, float2(0,  7.5));

    float4 avgBlurH = (Left + HNegA + HNegB + HNegC + Right + HPosA + HPosB + HPosC) / 8.0;
    float4 avgBlurV = (Up + VNegA + VNegB + VNegC + Down + VPosA + VPosB + VPosC) / 8.0;

    longMaskH = saturate(avgBlurH.a * 2.0 - 1.0);
    longMaskV = saturate(avgBlurV.a * 2.0 - 1.0);
    longEdgeSep = abs(longMaskH - longMaskV);
    longGate = longEdgeSep > LongEdgeThreshold ? 1.0 : 0.0;

    lbH = LI(avgBlurH.rgb);
    lbV = LI(avgBlurV.rgb);
}

//---------------------|
// :: Pixel Shaders :: |
//---------------------|

float4 PS_PreFilter(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float4 center = LoadBB(uv, float2(0, 0));
    float4 left   = LoadBB(uv, float2(-1, 0));
    float4 right  = LoadBB(uv, float2( 1, 0));
    float4 top    = LoadBB(uv, float2( 0,-1));
    float4 bottom = LoadBB(uv, float2( 0, 1));

    float4 edges = 4.0 * abs((left + right + top + bottom) - 4.0 * center);
    float edgesLum = LI(edges.rgb);
    float crushed = saturate(edgesLum * EdgeContrast - Epsilon);

    return float4(center.rgb, crushed);
}

float4 PS_Spatial(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float4 Center = LoadPF(uv, float2( 0,  0));
    float4 Left   = LoadPF(uv, float2(-1,  0));
    float4 Right  = LoadPF(uv, float2( 1,  0));
    float4 Up     = LoadPF(uv, float2( 0, -1));
    float4 Down   = LoadPF(uv, float2( 0,  1));

    float4 blurredH, blurredV;
    float satAmountH, satAmountV;
    ComputeShortEdgeMasks(Center, Left, Right, Up, Down, blurredH, blurredV, satAmountH, satAmountV);

    float4 dlaa = Center;
    dlaa = lerp(dlaa, blurredH, satAmountV);
    dlaa = lerp(dlaa, blurredV, satAmountH * 0.5);

    float longMaskH, longMaskV, longEdgeSep, longGate, lbH, lbV;
    ComputeLongEdgeMasks(uv, Left, Right, Up, Down, longMaskH, longMaskV, longEdgeSep, longGate, lbH, lbV);

    [branch]
    if (longGate > 0.0 && max(longMaskH, longMaskV) > 0.15)
    {
        float cL = LI(Center.rgb);
        float lL = LI(Left.rgb);
        float rL = LI(Right.rgb);
        float uL = LI(Up.rgb);
        float dL = LI(Down.rgb);

        float4 clrH = Center;
        float tUp = SafeLumaT(lbH, uL, cL);
        float tDn = SafeLumaT(lbH, cL, dL);
        if (tUp > 0.0)
            clrH = lerp(Up, Center, tUp);
        else if (tDn > 0.0)
            clrH = lerp(Center, Down, tDn);

        float4 clrV = Center;
        float tLf = SafeLumaT(lbV, lL, cL);
        float tRt = SafeLumaT(lbV, cL, rL);
        if (tLf > 0.0)
            clrV = lerp(Left, Center, tLf);
        else if (tRt > 0.0)
            clrV = lerp(Center, Right, tRt);

        if (longMaskH > longMaskV)
            dlaa = lerp(dlaa, clrH, longMaskH);
        else
            dlaa = lerp(dlaa, clrV, longMaskV);
    }

    float3 outRgb = lerp(Center.rgb, dlaa.rgb, Strength);
    return float4(outRgb, 1.0);
}

float4 PS_Resolve(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float3 spatial = tex2Dlod(sSpatial, float4(uv, 0, 0)).rgb;

    //--- Debug views
    if (ViewMode == 4)
    {
        float a = tex2Dlod(sPreFilter, float4(uv, 0, 0)).a;
        return float4(a.xxx, 1.0);
    }

    if (ViewMode == 1 || ViewMode == 2)
    {
        float4 Center = LoadPF(uv, float2( 0,  0));
        float4 Left   = LoadPF(uv, float2(-1,  0));
        float4 Right  = LoadPF(uv, float2( 1,  0));
        float4 Up     = LoadPF(uv, float2( 0, -1));
        float4 Down   = LoadPF(uv, float2( 0,  1));

        float3 overlay = 0.0;

        if (ViewMode == 2)
        {
            float4 blurredH, blurredV;
            float satH, satV;
            ComputeShortEdgeMasks(Center, Left, Right, Up, Down, blurredH, blurredV, satH, satV);
            overlay = float3(satH, satV, max(satH, satV));
        }
        else
        {
            float longMaskH, longMaskV, longEdgeSep, longGate, lbH, lbV;
            ComputeLongEdgeMasks(uv, Left, Right, Up, Down, longMaskH, longMaskV, longEdgeSep, longGate, lbH, lbV);
            overlay = float3(longMaskH * longGate, longMaskV * longGate, longEdgeSep);
        }

        float w = saturate(max(overlay.r, max(overlay.g, overlay.b)));
        return float4(lerp(spatial, overlay, w), 1.0);
    }

    if (!EnableTemporal || FRAME_COUNT <= 1)
        return float4(spatial, 1.0);

    float depth = TAA_GetStableDepth(uv);
    if (depth >= 0.98)
        return float4(spatial, 1.0);

    float2 velocity = MV_GetVelocity(uv);
    float2 histUV = uv + velocity;
    bool inside = all(saturate(histUV) == histUV);

    if (!inside)
        return float4(spatial, 1.0);

    float conf = saturate(MV_GetConfidence(uv));
    conf = TAA_GetFullResHistoryConfidence(uv, histUV, conf);
    if (conf < 0.05)
        return float4(spatial, 1.0);

    float3 history = TAA_SampleHistoryCatmullRom(sHistory, histUV, float2(BUFFER_WIDTH, BUFFER_HEIGHT)).rgb;

    float3 cur_c  = TAA_Compress4(float4(spatial, 1.0)).rgb;
    float3 hist_c = TAA_Compress4(float4(history, 1.0)).rgb;
    float3 cur_y  = RGBToYCoCg(cur_c);
    float3 hist_y = RGBToYCoCg(hist_c);

    float4 color_min, color_max;
    TAA_ComputeNeighborhoodVariance(sSpatial, uv, float4(spatial, 1.0), bb::PixelSize, color_min, color_max);

    float relax = 0.10 * conf;
    color_min -= relax;
    color_max += relax;

    float3 clipped = TAA_ClipToAABB(color_min.rgb, color_max.rgb, hist_y);

    float color_err = length(clipped - cur_y);
    float color_conf = saturate(1.0 - color_err * 4.0);

    float feedback = TemporalStability * lerp(0.55, 0.95, conf) * color_conf;

    if (ViewMode == 3)
        return float4(feedback.xxx, 1.0);

    float3 out_y = lerp(cur_y, clipped, feedback);
    float3 result = TAA_Resolve4(float4(YCoCgToRGB(out_y), 1.0)).rgb;
    return float4(result, 1.0);
}

float4 PS_UpdateHistory(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    if (ViewMode != 0)
        return tex2Dlod(sSpatial, float4(uv, 0, 0));

    return tex2Dlod(bb::BackBuffer, float4(uv, 0, 0));
}

//-----------------|
// :: Techniques ::|
//-----------------|

technique BaBa_DTLAA <
    ui_label = "BaBa: DTLAA";
    ui_tooltip = "Directionally Localized AA (Andreev) + optional TAA.\n\n"
                 "The TAA requires 'BaBa: Launcher' enabled ABOVE this effect in the list.";
>
{
    pass PreFilter
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_PreFilter;
        RenderTarget = TexPreFilter;
    }
    pass Spatial
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Spatial;
        RenderTarget = TexSpatial;
    }
    pass Resolve
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Resolve;
    }
    pass UpdateHistory
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_UpdateHistory;
        RenderTarget = TexHistory;
    }
}
