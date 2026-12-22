/*------------------------------------------|
| ::   BaBa Temporal Anti-Aliasing (TAA) :: |
|------------------------------------------*/

#pragma once

#include "bb_colorspace.fxh"
#include "bb_common.fxh"
#include "bb_normal.fxh"

float4 BaBa_Launcher_SamplePreviousNormalData(float2 uv)
{
    return BaBa_Launcher_FetchNormalHistory(BaBa_Launcher::sNormalHistory1, clamp(uv, 0.0, 1.0));
}

float TAA_GetStableDepth(float2 uv)
{
    return NM_SanitizeNormalData(BaBa_Launcher_SampleNormalData(uv)).a;
}

float4 TAA_Compress4(float4 color)
{
    float luma = max(color.r, max(color.g, color.b));
    return float4(color.rgb / (1.0 + luma), color.a);
}

float4 TAA_Resolve4(float4 color)
{
    float luma = max(color.r, max(color.g, color.b));
    return float4(color.rgb / max(1e-6, 1.0 - luma), color.a);
}

float3 TAA_ClipToAABB(float3 aabb_min, float3 aabb_max, float3 history_sample)
{
    float3 p_clip = 0.5 * (aabb_max + aabb_min);
    float3 e_clip = 0.5 * (aabb_max - aabb_min) + 1e-6;
    float3 v_clip = history_sample - p_clip;
    float3 v_unit = v_clip / e_clip;
    float3 a_unit = abs(v_unit);
    float ma_unit = max(a_unit.x, max(a_unit.y, a_unit.z));
    
    return (ma_unit > 1.0) ? (p_clip + v_clip / ma_unit) : history_sample;
}

void TAA_ComputeNeighborhoodVariance(sampler sInput, float2 texcoord, float4 current_raw, float2 pSize, out float4 color_min, out float4 color_max)
{
    float current_luma = max(current_raw.r, max(current_raw.g, current_raw.b));
    float current_w = 1.0 / (1.0 + current_luma);
    
    float4 current_c;
    current_c.rgb = RGBToYCoCg(TAA_Compress4(current_raw).rgb);
    current_c.a = current_raw.a;

    float4 m1 = current_c * current_w;
    float4 m2 = (current_c * current_c) * current_w;
    float weightSum = current_w;

    [unroll]
    for (int x = -1; x <= 1; x++)
    {
        [unroll]
        for (int y = -1; y <= 1; y++)
        {
            if (x == 0 && y == 0) continue;
            
            float4 c_raw = GetLod(sInput, texcoord + float2(x, y) * pSize);
            
            float luma = max(c_raw.r, max(c_raw.g, c_raw.b));
            float w = 1.0 / (1.0 + luma);
            
            float4 c;
            c.rgb = RGBToYCoCg(TAA_Compress4(c_raw).rgb);
            c.a = c_raw.a;
            
            m1 += c * w;
            m2 += c * c * w;
            weightSum += w;
        }
    }
    
    m1 /= weightSum;
    m2 /= weightSum;
    
    float4 sigma = sqrt(abs(m2 - m1 * m1));
    float gamma = 1.25;
    
    color_min = m1 - gamma * sigma;
    color_max = m1 + gamma * sigma;
}

float4 TAA_SampleHistoryCatmullRom(sampler sInput, float2 uv, float2 texSize)
{
    float2 samplePos = uv * texSize;
    float2 texPos1 = floor(samplePos - 0.5) + 0.5;
    float2 f = samplePos - texPos1;
    float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
    float2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
    float2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
    float2 w3 = f * f * (-0.5 + 0.5 * f);

    float2 w12 = w1 + w2;
    float2 offset12 = w2 / (w1 + w2);

    float2 texPos0 = texPos1 - 1.0;
    float2 texPos3 = texPos1 + 2.0;
    float2 texPos12 = texPos1 + offset12;

    texPos0 /= texSize;
    texPos3 /= texSize;
    texPos12 /= texSize;

    float4 result = 0.0;
    result += GetLod(sInput, float2(texPos0.x, texPos0.y)) * w0.x * w0.y;
    result += GetLod(sInput, float2(texPos12.x, texPos0.y)) * w12.x * w0.y;
    result += GetLod(sInput, float2(texPos3.x, texPos0.y)) * w3.x * w0.y;

    result += GetLod(sInput, float2(texPos0.x, texPos12.y)) * w0.x * w12.y;
    result += GetLod(sInput, float2(texPos12.x, texPos12.y)) * w12.x * w12.y;
    result += GetLod(sInput, float2(texPos3.x, texPos12.y)) * w3.x * w12.y;

    result += GetLod(sInput, float2(texPos0.x, texPos3.y)) * w0.x * w3.y;
    result += GetLod(sInput, float2(texPos12.x, texPos3.y)) * w12.x * w3.y;
    result += GetLod(sInput, float2(texPos3.x, texPos3.y)) * w3.x * w3.y;

    return max(result, 0.0);
}

float TAA_SampleHistoryCatmullRom1(sampler sInput, float2 uv, float2 texSize)
{
    return TAA_SampleHistoryCatmullRom(sInput, uv, texSize).r;
}

float TAA_CompareNormalHistory(float4 currentData, float2 historyUV, float motionConfidence)
{
    float currentDepth = currentData.a;
    float4 historyData = NM_SanitizeNormalData(BaBa_Launcher_SamplePreviousNormalData(historyUV));

    float3 currentNormal = NM_SafeNormalize(currentData.rgb);
    float3 historyNormal = NM_SafeNormalize(historyData.rgb);
    float normalAgreement = saturate(dot(currentNormal, historyNormal));
    float normalConfidence = smoothstep(0.60, 0.96, normalAgreement);

    float depthTolerance = 0.004 + 0.04 * max(currentDepth, historyData.a);
    float depthConfidence = exp(-abs(currentDepth - historyData.a) /
        max(depthTolerance, 1e-4));

    float safeMotionConfidence = (motionConfidence == motionConfidence) ?
        saturate(motionConfidence) : 0.0;
    return saturate(safeMotionConfidence * normalConfidence * depthConfidence);
}

float TAA_GetNormalHistoryConfidence(float2 currentUV, float2 historyUV, float motionConfidence)
{
    float4 currentData = NM_SanitizeNormalData(BaBa_Launcher_FetchNormalHistory(BaBa_Launcher::sNormalHistory0, clamp(currentUV, 0.0, 1.0)));
    return TAA_CompareNormalHistory(currentData, historyUV, motionConfidence);
}

float TAA_GetFullResHistoryConfidence(float2 currentUV, float2 historyUV, float motionConfidence)
{
    float4 currentData = NM_SanitizeNormalData(BaBa_Launcher_SampleGeometricNormal(currentUV));
    return TAA_CompareNormalHistory(currentData, historyUV, motionConfidence);
}

float4 TAA_JointBilateralUpsample(float2 uv, float renderScale, sampler sLowRes, sampler sNormal)
{
    float2 lowResUV = uv * renderScale;
    float3 highNormal = NM_SafeNormalize(GetLod(sNormal, uv).rgb);

    float4 result = GetLod(sLowRes, lowResUV);
    float4 sum = 0.0;
    float sumWeight = 0.0;

    float2 texelSize = bb::PixelSize;
    float2 baseUV = (floor(lowResUV / texelSize) + 0.5) * texelSize;

    float highDepth = TAA_GetStableDepth(uv);
    float depth_weight_factor = 1.0 / (max(0.1 * highDepth, 1e-6));

    [loop]
    for (int x = -1; x <= 1; x++)
    {
        [loop]
        for (int y = -1; y <= 1; y++)
        {
            float2 sampleUV = baseUV + float2(x, y) * texelSize;
            float4 lowData = GetLod(sLowRes, sampleUV);
            float2 normalUV = sampleUV / max(renderScale, 1e-6);
            float4 gbuffer = NM_SanitizeNormalData(GetLod(sNormal, normalUV));

            float3 lowNormal = gbuffer.rgb;
            float lowDepth = gbuffer.a;

            float wDepth = exp(-abs(highDepth - lowDepth) * depth_weight_factor);
            float dotN = max(0.0, dot(highNormal, lowNormal));
            float dotN2 = dotN * dotN;
            float dotN4 = dotN2 * dotN2;
            float dotN8 = dotN4 * dotN4;
            float wNormal = dotN8 * dotN8;
            float wSpatial = exp(-0.5 * float(x * x + y * y));

            float weight = wDepth * wNormal * wSpatial;
            sum += lowData * weight;
            sumWeight += weight;
        }
    }

    if (sumWeight >= 1e-6)
        result = sum / sumWeight;
    return result;
}

float2 TAA_LowResMaxUV(float renderScale)
{
    float2 size = float2(BUFFER_WIDTH, BUFFER_HEIGHT);
    return (floor(renderScale * size - 0.5) + 0.5) / size;
}

float4 TAA_AccumulateLowRes(sampler sCurrent, sampler sHistory, sampler sGBuf, float2 uv, float2 prevViewUV,
                            float renderScale, float maxFrames, float geometryConfidence, float2 velocity)
{
    float2 px = bb::PixelSize;
    float2 uvMin = 0.5 * px;
    float2 uvMax = TAA_LowResMaxUV(renderScale);
    float current = GetLod(sCurrent, uv).r;
    float z = GetLod(sGBuf, uv).w;

    float zl = GetLod(sGBuf, max(uv - float2(px.x, 0.0), uvMin)).w;
    float zr = GetLod(sGBuf, min(uv + float2(px.x, 0.0), uvMax)).w;
    float zu = GetLod(sGBuf, max(uv - float2(0.0, px.y), uvMin)).w;
    float zd = GetLod(sGBuf, min(uv + float2(0.0, px.y), uvMax)).w;
    float slope = max(min(abs(zl - z), abs(zr - z)), min(abs(zu - z), abs(zd - z)));
    float tolerance = max(0.05 * z + 2.0 * slope, 1e-6);

    float2 pos = prevViewUV * renderScale * bb::ScreenSize - 0.5;
    float2 base = floor(pos);
    float2 f = pos - base;
    float2 maxTexel = floor(uvMax * bb::ScreenSize);
    float2 acc = 0.0;
    float wsum = 0.0;
    float hmin = 1e9;
    float hmax = -1e9;
    [unroll]
    for (int i = 0; i < 4; i++)
    {
        float2 o = float2(fmod(float(i), 2.0), floor(float(i) * 0.5));
        float4 h = GetLod(sHistory, (clamp(base + o, 0.0, maxTexel) + 0.5) * px);
        float2 wb = lerp(1.0 - f, f, o);
        float w = wb.x * wb.y * saturate(2.0 - 2.0 * abs(h.y - z) / tolerance);
        acc += float2(h.x, h.z) * w;
        wsum += w;
        hmin = min(hmin, h.x);
        hmax = max(hmax, h.x);
    }

    float4 result = float4(current, z, 1.0, 0.0);
    if (wsum >= 1e-3)
    {
        float history = acc.x / wsum;
        if (wsum > 0.999)
            history = clamp(TAA_SampleHistoryCatmullRom1(sHistory, prevViewUV * renderScale, bb::ScreenSize), hmin, hmax);
        float frames = acc.y / wsum * saturate(2.0 * wsum) * saturate(geometryConfidence);

        float m1 = 0.0;
        float m2 = 0.0;
        [unroll]
        for (int x = -1; x <= 1; x++)
        {
            [unroll]
            for (int y = -1; y <= 1; y++)
            {
                float v = GetLod(sCurrent, clamp(uv + float2(x, y) * px, uvMin, uvMax)).r;
                m1 += v;
                m2 += v * v;
            }
        }
        m1 /= 9.0;
        m2 /= 9.0;
        float sigma = sqrt(abs(m2 - m1 * m1));
        float relax = 0.02 + 0.13 * saturate(1.0 - length(velocity * bb::ScreenSize));
        float clipped = clamp(history, min(m1 - 1.25 * sigma, current) - relax,
                              max(m1 + 1.25 * sigma, current) + relax);
        frames *= saturate(1.0 - 2.0 * abs(clipped - history));

        frames = min(frames, maxFrames - 1.0);
        result = float4(lerp(clipped, current, 1.0 / (frames + 1.0)), z, frames + 1.0, 0.0);
    }
    return result;
}

float4 TAA_AtrousFilter(float2 uv, sampler sInputTex, sampler sGBufLow, float stepWidth, float renderScale)
{
    if (any(uv > renderScale))
        discard;
    float4 c_data = GetLod(sInputTex, uv);
    float3 c_val = c_data.rgb;
    float c_ao = c_data.a;

    float4 c_gbuffer = GetLod(sGBufLow, uv);
    float3 c_norm = c_gbuffer.rgb;
    float c_depth = c_gbuffer.a;

    static const float kernel[3] = { 1.0, 2.0 / 3.0, 1.0 / 6.0 };
    hfloat4 sum = hfloat4(c_val, c_ao);
    hfloat cum_w = 1.0;

    float2 px = bb::PixelSize * stepWidth;
    float2 maxUV = TAA_LowResMaxUV(renderScale);
    float depth_weight_factor = ComputeDepthWeight(c_depth, 0.1);

    [loop]
    for (int x = -2; x <= 2; x++)
    {
        [loop]
        for (int y = -2; y <= 2; y++)
        {
            if (x == 0 && y == 0) continue;
            float2 uv_offset = min(uv + float2(x, y) * px, maxUV);
            float4 s_data = GetLod(sInputTex, uv_offset);
            float4 s_gbuffer = GetLod(sGBufLow, uv_offset);
            float3 s_norm = s_gbuffer.rgb;
            float s_depth = s_gbuffer.a;

            hfloat w_z = exp(-abs(c_depth - s_depth) * depth_weight_factor);
            hfloat dotN = max(0.0, dot(c_norm, s_norm));
            hfloat dotN2 = dotN * dotN;
            hfloat w_n = dotN2 * dotN2;

            hfloat k_w = kernel[abs(x)] * kernel[abs(y)];
            hfloat weight = w_z * w_n * k_w;

            sum += s_data * weight;
            cum_w += weight;
        }
    }
    return sum / max(cum_w, 0.0001);
}

float4 TAA_UpsampleGBuffer(float2 uv, float highDepth, float3 highNormal, float renderScale, sampler sLowRes, sampler sGBufLow)
{
    float2 lowResUV = uv * renderScale;
    float2 maxUV = TAA_LowResMaxUV(renderScale);
    float4 result = GetLod(sLowRes, min(lowResUV, maxUV));
    hfloat4 sum = 0.0;
    hfloat sumWeight = 0.0;

    float2 texelSize = bb::PixelSize;
    float2 baseUV = (floor(lowResUV / texelSize) + 0.5) * texelSize;

    float depth_weight_factor = ComputeDepthWeight(highDepth, 0.1);

    [loop]
    for (int x = -1; x <= 1; x++)
    {
        [loop]
        for (int y = -1; y <= 1; y++)
        {
            float2 sampleUV = min(baseUV + float2(x, y) * texelSize, maxUV);
            float4 lowData = GetLod(sLowRes, sampleUV);
            float4 gbuffer = GetLod(sGBufLow, sampleUV);

            float3 lowNormal = gbuffer.rgb;
            float lowDepth = gbuffer.a;

            hfloat wDepth = exp(-abs(highDepth - lowDepth) * depth_weight_factor);
            hfloat dotN = max(0.0, dot(highNormal, lowNormal));
            hfloat dotN2 = dotN * dotN;
            hfloat dotN4 = dotN2 * dotN2;
            hfloat dotN8 = dotN4 * dotN4;
            hfloat wNormal = dotN8 * dotN8;
            hfloat wSpatial = exp(-0.5 * float(x * x + y * y));

            hfloat weight = wDepth * wNormal * wSpatial;
            sum += lowData * weight;
            sumWeight += weight;
        }
    }

    if (sumWeight >= 1e-4)
        result = sum / sumWeight;

    return result;
}

float TAA_UpsampleOcclusion(float2 uv, float highDepth, float3 highNormal, float renderScale, sampler sLowRes, sampler sGBufLow)
{
    float2 lowPos = uv * renderScale * bb::ScreenSize - 0.5;
    float2 base = floor(lowPos);
    float2 f = lowPos - base;
    float2 maxTexel = floor(TAA_LowResMaxUV(renderScale) * bb::ScreenSize);
    float depth_weight_factor = ComputeDepthWeight(highDepth, 0.1);

    float sum = 0.0;
    float sumWeight = 0.0;
    [unroll]
    for (int i = 0; i < 4; i++)
    {
        float2 o = float2(fmod(float(i), 2.0), floor(float(i) * 0.5));
        float2 sampleUV = (clamp(base + o, 0.0, maxTexel) + 0.5) * bb::PixelSize;
        float4 lowGBuf = GetLod(sGBufLow, sampleUV);
        float2 wb = lerp(1.0 - f, f, o);
        float wDepth = exp(-abs(highDepth - lowGBuf.w) * depth_weight_factor);
        float wNormal = pow(saturate(dot(highNormal, lowGBuf.xyz)), 16.0);
        float weight = wb.x * wb.y * (wDepth * wNormal + 1e-3);
        sum += GetLod(sLowRes, sampleUV).r * weight;
        sumWeight += weight;
    }
    return sum / sumWeight;
}
