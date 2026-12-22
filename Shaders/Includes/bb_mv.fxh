/*----------------------------------------------|
| ::      BaBa Motion Vectors Utils          :: |
|----------------------------------------------*/

#pragma once

    #include "bb_launcher_resources.fxh"

#include "bb_depth.fxh"

#ifndef _BABA_MV_CONFIDENCE_SENSITIVITY
    #if defined(MV_CONFIDENCE_SENSITIVITY)
        #define _BABA_MV_CONFIDENCE_SENSITIVITY MV_CONFIDENCE_SENSITIVITY
    #else
        #define _BABA_MV_CONFIDENCE_SENSITIVITY 1.0
    #endif
#endif

//----------------|
// :: Textures :: |
//----------------|


float2 SampleMotionVectors(float2 texcoord)
{
    return tex2Dlod(BaBa_Launcher::sMotionVectors, float4(texcoord, 0, 0)).rg;
}

float2 MV_GetVelocity(float2 texcoord)
{
    float2 pixel_size    = bb::PixelSize;
    float  closest_depth = 1.0;
    float2 closest_vel   = 0.0;

    static const float2 offsets[5] = {
        float2( 0,  0),
        float2( 0, -1), float2(-1,  0),
        float2( 1,  0), float2( 0,  1)
    };
    [unroll]
    for (int i = 0; i < 5; i++)
    {
        float2 s = texcoord + offsets[i] * pixel_size;
        float  d = GetDepth(s);
        if (d < closest_depth)
        {
            closest_depth = d;
            closest_vel   = SampleMotionVectors(s);
        }
    }
    return closest_vel;
}

float MV_GetConfidence(float2 texcoord)
{
#if __RENDERER__ >= 0xb000
    return saturate(tex2Dlod(BaBa_Launcher::sMotionConfidence, float4(texcoord, 0, 0)).r);
#else
    float2 velocity = MV_GetVelocity(texcoord);
    float2 prev_uv  = texcoord + velocity;

    if (any(saturate(prev_uv) != prev_uv))
        return 0.0;

    float2 resolution = float2(BUFFER_WIDTH, BUFFER_HEIGHT);
    float flow_magnitude = length(velocity * resolution);

    float consistency_conf = 1.0;
    if (flow_magnitude > 0.5)
    {
        float2 dest_velocity = SampleMotionVectors(prev_uv);
        float error = length(velocity - dest_velocity);
        float normalized_error = (error * _BABA_MV_CONFIDENCE_SENSITIVITY * 1.25) / (length(velocity) + 1e-6);
        consistency_conf = rcp(normalized_error + 1.0);
    }

    float length_conf = rcp(flow_magnitude * 0.02 + 1.0);

    float curr_depth = GetDepth(texcoord);
    float dest_depth = GetDepth(prev_uv);
    float depth_conf = exp(-abs(curr_depth - dest_depth) * 100.0);

    return saturate(consistency_conf * length_conf * depth_conf);
#endif
}

