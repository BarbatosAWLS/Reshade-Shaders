/*-------------------------------------------------|
| ::                BaBa_FakeHDR                :: |
| Version: 3.2                                     |
| Author: Barbatos                                 |
| License: CC0                                     |
'-------------------------------------------------*/

#include ".\Includes\bb_reshade.fxh"
#include ".\Includes\bb_noise.fxh"

namespace BaBa_FakeHDR
{
    static const int LUT_COUNT = 3;
    static const float LUT_SIZE = 64.0;
    static const float LUT_SCALE = (LUT_SIZE - 1.0) / LUT_SIZE;
    static const float LUT_OFFSET = 0.5 / LUT_SIZE;
    static const float INV_LUT_SIZE = 1.0 / LUT_SIZE;
    static const float INV_LUT_COUNT = 1.0 / float(LUT_COUNT);
    static const float LUT_SIZE_MINUS_ONE = LUT_SIZE - 1.0;
    static const float DITHER_INTENSITY = 0.00392156862;
    
//----------|
// :: UI :: |
//----------|
    
    uniform int Preset <
        ui_label = "Color Grade";
        ui_type  = "combo";
        ui_items = "Natural\0Vivid\0FakeHDR\0";
    > = 2;

    uniform float Strength <
        ui_label = "INTENSITY";
        ui_type  = "slider";
        ui_min   = 0.0;
        ui_max   = 2.0;
    > = 1.0; 

//----------------|
// :: Textures :: |
//----------------|
    
    texture texLUTAtlas < source = "Barbatos_LUT_Atlas.png"; >
    {
        Width = 4096;
        Height = 192;
        Format = RGBA8;
    };

    sampler SamplerLUT
    {
        Texture = texLUTAtlas;
        AddressU = CLAMP;
        AddressV = CLAMP;
        MinFilter = LINEAR;
        MagFilter = LINEAR;
    };

//----------------|
// :: Functions ::|
//----------------|

    float3 ApplyDither(const float3 color, const float2 pixelPos)
    {
        return color + (N_GetTriangleNoise(pixelPos) * DITHER_INTENSITY);
    }

    float3 ApplyLUT(sampler s, const float3 color, const int presetIndex)
    {
        const float3 clampedColor = saturate(color);
        const float3 uvw = clampedColor * LUT_SCALE + LUT_OFFSET;
        
        const float slice = clampedColor.b * LUT_SIZE_MINUS_ONE;
        const float slice0 = floor(slice);
        const float sliceFrac = frac(slice);
        
        const float u0 = (slice0 + uvw.r) * INV_LUT_SIZE;
        const float u1 = (min(slice0 + 1.0, LUT_SIZE_MINUS_ONE) + uvw.r) * INV_LUT_SIZE;

        const float v_atlas = (uvw.g + float(presetIndex)) * INV_LUT_COUNT;
        
        const float3 col0 = tex2D(s, float2(u0, v_atlas)).rgb;
        const float3 col1 = tex2D(s, float2(u1, v_atlas)).rgb;

        return lerp(col0, col1, sliceFrac);
    }

    float3 MainPS(float4 vpos : SV_Position, float2 texcoord : TEXCOORD) : SV_Target
    {
        const float3 color = tex2D(bb::BackBuffer, texcoord).rgb;
        const float3 lut_output = ApplyLUT(SamplerLUT, color, Preset);
        const float3 final_color = lerp(color, lut_output, Strength);
        
        return ApplyDither(final_color, vpos.xy);
    }

    technique BaBa_FakeHDR
    <
    ui_label = "BaBa: Fake HDR";
    >
    {
        pass
        {
            VertexShader = PostProcessVS;
            PixelShader = MainPS;
        }
    }
}