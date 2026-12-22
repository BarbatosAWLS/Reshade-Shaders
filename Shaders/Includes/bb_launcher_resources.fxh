/*----------------------------------------------|
| ::       BaBa Launcher Resources            :: |
|----------------------------------------------*/

#pragma once

namespace BaBa_Launcher
{
    texture2D LinearDepth
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = R32F;
    };
    sampler2D sLinearDepth
    {
        Texture = LinearDepth;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
        MipFilter = LINEAR;
        AddressU = CLAMP;
        AddressV = CLAMP;
    };

    sampler2D sLinearDepthPoint
    {
        Texture = LinearDepth;
        MagFilter = POINT;
        MinFilter = POINT;
        MipFilter = POINT;
        AddressU = CLAMP;
        AddressV = CLAMP;
    };

    texture2D NormalGeometric
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };
    sampler2D sNormalGeometric
    {
        Texture = NormalGeometric;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
        MipFilter = POINT;
        AddressU = CLAMP;
        AddressV = CLAMP;
    };

    texture2D NormalTextured
    {
        Width = 1;
        Height = 1;
        Format = R8;
    };
    sampler2D sNormalTextured
    {
        Texture = NormalTextured;
        MagFilter = POINT;
        MinFilter = POINT;
        MipFilter = POINT;
    };

    texture2D NormalMap
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RGBA16F;
    };
    sampler2D sNormalMap
    {
        Texture = NormalMap;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
        MipFilter = LINEAR;
        AddressU = CLAMP;
        AddressV = CLAMP;
    };

    texture2D NormalHistory0
    {
        Width = (BUFFER_WIDTH + 1) / 2;
        Height = (BUFFER_HEIGHT + 1) / 2;
        Format = RGBA16F;
    };
    sampler2D sNormalHistory0
    {
        Texture = NormalHistory0;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
        MipFilter = POINT;
        AddressU = CLAMP;
        AddressV = CLAMP;
    };

    texture2D NormalHistory1
    {
        Width = (BUFFER_WIDTH + 1) / 2;
        Height = (BUFFER_HEIGHT + 1) / 2;
        Format = RGBA16F;
    };
    sampler2D sNormalHistory1
    {
        Texture = NormalHistory1;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
        MipFilter = POINT;
        AddressU = CLAMP;
        AddressV = CLAMP;
    };

    texture2D MotionVectors
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = RG16F;
    };
    sampler2D sMotionVectors
    {
        Texture = MotionVectors;
        MagFilter = POINT;
        MinFilter = POINT;
        MipFilter = POINT;
        AddressU = CLAMP;
        AddressV = CLAMP;
    };

    texture2D MotionConfidence
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = R16F;
    };
    sampler2D sMotionConfidence
    {
        Texture = MotionConfidence;
        MagFilter = POINT;
        MinFilter = POINT;
        MipFilter = POINT;
        AddressU = CLAMP;
        AddressV = CLAMP;
    };
}

float4 BaBa_Launcher_FetchNormalHistory(sampler2D sHistory, float2 uv)
{
    float2 size = float2((BUFFER_WIDTH + 1) / 2, (BUFFER_HEIGHT + 1) / 2);
    return tex2Dlod(sHistory, float4((uv * float2(BUFFER_WIDTH, BUFFER_HEIGHT) + 0.5) * 0.5 / size, 0.0, 0.0));
}

float4 BaBa_Launcher_SampleNormalData(float2 uv)
{
    return tex2Dlod(BaBa_Launcher::sNormalMap,
        float4(clamp(uv, 0.0, 1.0), 0.0, 0.0));
}

float4 BaBa_Launcher_SampleGeometricNormal(float2 uv)
{
    float4 at = float4(clamp(uv, 0.0, 1.0), 0.0, 0.0);
    float4 data;
    [branch]
    if (tex2Dfetch(BaBa_Launcher::sNormalTextured, int2(0, 0), 0).r > 0.5)
        data = tex2Dlod(BaBa_Launcher::sNormalGeometric, at);
    else
        data = tex2Dlod(BaBa_Launcher::sNormalMap, at);
    return data;
}

