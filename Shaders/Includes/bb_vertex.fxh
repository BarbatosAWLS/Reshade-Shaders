/*----------------------------------------|
| ::        BaBa Vertex Shaders        :: |
|----------------------------------------*/

#pragma once

#include "bb_reshade.fxh"
#include "bb_common.fxh"

struct VS_OUTPUT
{
    float4 vpos : SV_Position;
    float2 uv : TEXCOORD0;
    float2 pScale : TEXCOORD1;
};

void VS_Barbatos_FullScreen(in uint id : SV_VertexID, out VS_OUTPUT outStruct, float fovDegrees)
{
    PostProcessVS(id, outStruct.vpos, outStruct.uv);

    float y = tan(max(0.01, fovDegrees) * DEG2RAD * 0.5);
    outStruct.pScale = float2(y * bb::AspectRatio, y);
}

void VS_Barbatos_LowRes(in uint id : SV_VertexID, out VS_OUTPUT outStruct, float fovDegrees, float scale)
{
    VS_Barbatos_FullScreen(0, outStruct, fovDegrees);

    float2 area = (scale > 0.0) ? min(1.0, scale + 4.0 * bb::PixelSize) : 0.0;
    outStruct.uv = float2((id == 1 || id == 3) ? area.x : 0.0, (id > 1) ? area.y : 0.0);
    outStruct.vpos = float4(outStruct.uv * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0);
}

void VS_Accumulate0(in uint id : SV_VertexID, out VS_OUTPUT outStruct, float fovDegrees)
{
    VS_Barbatos_FullScreen(id, outStruct, fovDegrees);
    if (fmod((float) FRAME_COUNT, 2.0) > 0.5)
    {
        outStruct.vpos = float4(-10000.0, -10000.0, 0.0, 0.0);
    }
}

void VS_Accumulate1(in uint id : SV_VertexID, out VS_OUTPUT outStruct, float fovDegrees)
{
    VS_Barbatos_FullScreen(id, outStruct, fovDegrees);
    if (fmod((float) FRAME_COUNT, 2.0) < 0.5)
    {
        outStruct.vpos = float4(-10000.0, -10000.0, 0.0, 0.0);
    }
}
