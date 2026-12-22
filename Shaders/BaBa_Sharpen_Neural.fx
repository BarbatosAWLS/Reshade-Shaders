/*----------------------------------------------|
| ::        Barbatos Neural Sharpening       :: |
|-----------------------------------------------|
| Version: 2.1                                  |
| Author: Barbatos                              |
| License: MIT                                  |
| 12-Channel Neural Network Ver 2.8             |
|----------------------------------------------*/

#include ".\Includes\bb_reshade.fxh"
#define _BABA_COLOR_CONTROLS 0
#include ".\Includes\bb_colorspace.fxh"

namespace BaBa_NeuralSharpen
{

#include ".\Includes\Sharpen_Neural\ModelAB_weights.fxh"

//----------|
// :: UI :: |
//----------|

uniform int ModelSelector <
    ui_type = "combo";
    ui_items = "Model A\0Model B\0";
    ui_label = "Neural Model";
    ui_tooltip = "Model A: Standard sharpening. Model B: Edge-enhanced.";
> = 0;

uniform float Intensity <
    ui_type = "drag";
    ui_min = 0.0;
    ui_max = 2.0;
    ui_step = 0.05;
    ui_label = "Intensity";
> = 1.0;

uniform int ViewMode <
    ui_type = "combo";
    ui_items = "Normal\0Map Only\0Residual Map\0";
    ui_label = "Debug";
> = 0;

uniform float EdgeResponse <
    ui_type = "drag";
    ui_min = -1.0;
    ui_max = 1.0;
    ui_step = 0.05;
    ui_label = "Edge Response";
    ui_tooltip = "Controls how sharpening adapts to detected edges. Negative = smooth edges, Positive = enhance edges, 0 = uniform";
> = 0.0;

//----------------|
// :: Textures :: |
//----------------|

texture TexLuma { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = R16F; };
sampler sTexLuma { Texture = TexLuma; };

//----------------|
// :: Functions ::|
//----------------|

min16float RunNetGeneric(float2 uv,
    const float4 Local_W[27], const float4 Local_B[3], const float4 Local_A[3],
    const float4 Mix_W[36], const float4 Mix_B[3], const float4 Mix_A[3],
    const float4 Out_W[3], const float Out_Bias)
{
    const float2 pixel = bb::PixelSize;

    min16float4 L1_0 = (min16float4)Local_B[0];
    min16float4 L1_1 = (min16float4)Local_B[1];
    min16float4 L1_2 = (min16float4)Local_B[2];

    int w_idx = 0;
    [unroll]
    for (int y = -1; y <= 1; y++)
    {
        [unroll]
        for (int x = -1; x <= 1; x++)
        {
            const min16float val = (min16float)tex2D(sTexLuma, uv + float2(x, y) * pixel).r;
            L1_0 += val * (min16float4)Local_W[w_idx + 0];
            L1_1 += val * (min16float4)Local_W[w_idx + 1];
            L1_2 += val * (min16float4)Local_W[w_idx + 2];
            w_idx += 3;
        }
    }

    L1_0 = max(0.0, L1_0) + min(0.0, L1_0) * (min16float4)Local_A[0];
    L1_1 = max(0.0, L1_1) + min(0.0, L1_1) * (min16float4)Local_A[1];
    L1_2 = max(0.0, L1_2) + min(0.0, L1_2) * (min16float4)Local_A[2];

    min16float4 L2_0 = (min16float4)Mix_B[0];
    min16float4 L2_1 = (min16float4)Mix_B[1];
    min16float4 L2_2 = (min16float4)Mix_B[2];

    int m_idx = 0;
    L2_0.x += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_0.y += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_0.z += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_0.w += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_0.x += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_0.y += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_0.z += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_0.w += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_0.x += dot(L1_2, (min16float4)Mix_W[m_idx++]);
    L2_0.y += dot(L1_2, (min16float4)Mix_W[m_idx++]);
    L2_0.z += dot(L1_2, (min16float4)Mix_W[m_idx++]);
    L2_0.w += dot(L1_2, (min16float4)Mix_W[m_idx++]);
    L2_1.x += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_1.y += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_1.z += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_1.w += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_1.x += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_1.y += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_1.z += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_1.w += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_1.x += dot(L1_2, (min16float4)Mix_W[m_idx++]);
    L2_1.y += dot(L1_2, (min16float4)Mix_W[m_idx++]);
    L2_1.z += dot(L1_2, (min16float4)Mix_W[m_idx++]);
    L2_1.w += dot(L1_2, (min16float4)Mix_W[m_idx++]);
    L2_2.x += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_2.y += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_2.z += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_2.w += dot(L1_0, (min16float4)Mix_W[m_idx++]);
    L2_2.x += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_2.y += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_2.z += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_2.w += dot(L1_1, (min16float4)Mix_W[m_idx++]);
    L2_2.x += dot(L1_2, (min16float4)Mix_W[m_idx++]);
    L2_2.y += dot(L1_2, (min16float4)Mix_W[m_idx++]);
    L2_2.z += dot(L1_2, (min16float4)Mix_W[m_idx++]);
    L2_2.w += dot(L1_2, (min16float4)Mix_W[m_idx++]);

    L2_0 = max(0.0, L2_0) + min(0.0, L2_0) * (min16float4)Mix_A[0];
    L2_1 = max(0.0, L2_1) + min(0.0, L2_1) * (min16float4)Mix_A[1];
    L2_2 = max(0.0, L2_2) + min(0.0, L2_2) * (min16float4)Mix_A[2];

    min16float res = (min16float)Out_Bias;
    res += dot(L2_0, (min16float4)Out_W[0]);
    res += dot(L2_1, (min16float4)Out_W[1]);
    res += dot(L2_2, (min16float4)Out_W[2]);

    return res;
}

min16float RunNet(float2 uv)
{
    if (ModelSelector == 0)
    {
        return RunNetGeneric(uv, ModelA::Local_W, ModelA::Local_B, ModelA::Local_A,
            ModelA::Mix_W, ModelA::Mix_B, ModelA::Mix_A, ModelA::Out_W, ModelA::Out_Bias);
    }
    else
    {
        return RunNetGeneric(uv, ModelB::Local_W, ModelB::Local_B, ModelB::Local_A,
            ModelB::Mix_W, ModelB::Mix_B, ModelB::Mix_A, ModelB::Out_W, ModelB::Out_Bias);
    }
}

void PS_GetLuma(float4 vpos : SV_Position, float2 uv : TexCoord, out min16float outLuma : SV_Target)
{
    outLuma = (min16float)GetLuma(tex2D(bb::BackBuffer, uv).rgb);
}

void PS_Apply(float4 vpos : SV_Position, float2 uv : TexCoord, out float4 outColor : SV_Target)
{
    const float3 c = tex2D(bb::BackBuffer, uv).rgb;

    min16float residual = RunNet(uv);
    min16float rawResidual = residual;
    float residualMagnitude = abs((float)rawResidual);
    float normalizedResidual = saturate(residualMagnitude * 2.63);

    if (ViewMode == 2)
    {
        outColor = float4(normalizedResidual, normalizedResidual, normalizedResidual, 1.0);
        return;
    }

    residual = clamp(rawResidual, -0.5, 0.5);
    residual *= 0.22;

    float3 ycbcr = RGBToYCbCr(c);
    float adaptationMask;
    if (EdgeResponse < 0.0) {
        adaptationMask = lerp(1.0, 1.0 - normalizedResidual, abs(EdgeResponse));
    } else if (EdgeResponse > 0.0) {
        adaptationMask = lerp(1.0, 1.0 + normalizedResidual, EdgeResponse);
    } else {
        adaptationMask = 1.0;
    }

    if (abs(EdgeResponse) > 0.001)
    {
        residual *= (min16float)adaptationMask;
    }

    if (ViewMode == 1)
    {
        float debugRes = residual * Intensity;
        outColor = float4(0.5 + debugRes, 0.5 + debugRes, 0.5 + debugRes, 1.0);
        return;
    }

    {
        const float2 pixel = bb::PixelSize;
        float lumaC = ycbcr.x;

        float lumaN = tex2D(sTexLuma, uv + float2( 0.0,      -pixel.y)).r;
        float lumaS = tex2D(sTexLuma, uv + float2( 0.0,       pixel.y)).r;
        float lumaE = tex2D(sTexLuma, uv + float2( pixel.x,   0.0    )).r;
        float lumaW = tex2D(sTexLuma, uv + float2(-pixel.x,   0.0    )).r;

        float maxNeighbors = max(max(lumaN, lumaS), max(lumaE, lumaW));
        float minNeighbors = min(min(lumaN, lumaS), min(lumaE, lumaW));

        float localContrast  = maxNeighbors - minNeighbors;
        float aliasingSignal = saturate((localContrast - 0.25) * 4.0);

        float brightSpike     = max(0.0, lumaC - maxNeighbors);
        float darkSpike       = max(0.0, minNeighbors - lumaC);
        float spikeIntensity  = max(brightSpike, darkSpike);
        float fireflySignal   = saturate((spikeIntensity - 0.1) * 6.0);

        float artifactSignal  = saturate(aliasingSignal + fireflySignal);
        float suppressionMask = 1.0 - artifactSignal;
        residual *= (min16float)suppressionMask;
    }

    float sharpenedLuma = max(0.0, ycbcr.x + (residual * Intensity));
    ycbcr.x = sharpenedLuma;
    float3 finalColor = max(0.0, YCbCrToRGB(ycbcr));

    outColor = float4(finalColor, 1.0);
}

//-----------------|
// :: Techniques ::|
//-----------------|

technique BaBa_NeuralSharpen_28
<
    ui_label = "BaBa: Neural Sharpen 2.8 Preview";
>
{
    pass
    {
        VertexShader = PostProcessVS;
        PixelShader  = PS_GetLuma;
        RenderTarget = TexLuma;
    }
    pass
    {
        VertexShader = PostProcessVS;
        PixelShader  = PS_Apply;
    }
}

}
