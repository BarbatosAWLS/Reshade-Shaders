/*----------------------------------------------|
| ::       BaBa Launcher Sampling             :: |
|----------------------------------------------*/

#pragma once

#include "bb_launcher_resources.fxh"

float3 BaBa_Launcher_SampleNormal(float2 uv)
{
    float3 normal = BaBa_Launcher_SampleNormalData(uv).rgb;
    return NM_SafeNormalize(normal);
}
