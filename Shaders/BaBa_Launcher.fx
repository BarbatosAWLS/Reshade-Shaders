/*----------------------------------------------|
| :: BaBa Launcher                           :: |
|-----------------------------------------------|
| Version: 1.1.1                                |
| Author: Barbatos                              |
| License: MIT                                  |
|-----------------------------------------------|
| Description:                                  |
| Shared prepass for linear depth, smoothed     |
| normals and dense optical flow.               |
'----------------------------------------------*/
// The dense real-time optical flow is derived from umar-afzaal's LumaFlow.

#define _BABA_LAUNCHER_PROVIDER 1

#include ".\Includes\bb_reshade.fxh"
#include ".\Includes\bb_common.fxh"
#include ".\Includes\bb_colorspace.fxh"
#include ".\Includes\bb_depth.fxh"
#include ".\Includes\bb_normal.fxh"
#include ".\Includes\bb_launcher.fxh"
#include ".\Includes\Launcher_Neural\Confidence_weights.fxh"

#define EPSILON 1e-6

#ifndef BABA_LAUNCHER_DEBUG
    #define BABA_LAUNCHER_DEBUG 0
#endif

#define _BABA_FLOW_SEARCH_ITER 10

#define _BABA_FLOW_WIDE_RADIUS 12
#define _BABA_FLOW_WIDE_SIDE (2 * _BABA_FLOW_WIDE_RADIUS + 1)

#if __RENDERER__ >= 0xb000
    #define _BABA_FLOW_COMPUTE 1
#else
    #define _BABA_FLOW_COMPUTE 0
#endif

uniform float ReconstructionFOV <
    hidden = true;
    ui_min = 1.0; ui_max = 120.0;
> = 60.0;

uniform int NORMAL_SMOOTHING <
    ui_type = "slider";
    ui_category = "Normals";
    ui_label = "Smoothing";
    ui_min = 0; ui_max = 3; ui_step = 1;
    ui_tooltip = "Cleans up the surfaces that AO, GI and reflections see. Edges stay sharp.\n\n"
                 "0 = Off\n"
                 "1 = Low\n"
                 "2 = Medium: also removes the steps of a coarse depth buffer\n"
                 "3 = High: also rounds the flat triangles of low-poly models";
> = 3;

uniform int NORMAL_STABILITY <
    ui_type = "slider";
    ui_category = "Normals";
    ui_label = "Stability";
    ui_min = 0; ui_max = 3; ui_step = 1;
    ui_tooltip = "Reuses previous frames to stop the normals and the edges of objects from flickering.\n\n"
                 "0 = Off\n"
                 "1 = Low\n"
                 "2 = Medium\n"
                 "3 = High: steadiest, slowest to react";
> = 2;

uniform int TEXTURED_NORMALS <
    ui_type = "slider";
    ui_category = "Normals";
    ui_label = "Texture Detail";
    ui_min = 0; ui_max = 3; ui_step = 1;
    ui_tooltip = "Adds relief from the game's textures to the normals.\n"
                 "BaBa: SSR ignores it and uses its own Micro-Surface Details.\n\n"
                 "0 = Off\n"
                 "1 = Low\n"
                 "2 = Medium\n"
                 "3 = High";
> = 0;

#if BABA_LAUNCHER_DEBUG
    uniform int DEBUG_VIEW <
        ui_type = "combo";
        ui_category = "Debug";
        ui_items = "Off\0"
                   "Optical Flow\0"
                   "Motion Vectors\0"
                   "Motion Confidence\0"
                   "Depth\0"
                   "Normals\0";
        ui_label = "Debug View";
    > = 0;
#endif

namespace Barbatos_Flow
{
    //---------------|
    // :: Textures ::|
    //---------------|
    texture2D tCurrLuma
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = R16F;
        MipLevels = 8;
    };
    sampler2D sCurrLuma
    {
        Texture = tCurrLuma;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
        MipFilter = LINEAR;
        AddressU = CLAMP;
        AddressV = CLAMP;
    };
    texture2D tPrevLuma
    {
        Width = BUFFER_WIDTH;
        Height = BUFFER_HEIGHT;
        Format = R16F;
        MipLevels = 8;
    };
    sampler2D sPrevLuma
    {
        Texture = tPrevLuma;
        MagFilter = LINEAR;
        MinFilter = LINEAR;
        MipFilter = LINEAR;
        AddressU = CLAMP;
        AddressV = CLAMP;
    };
    texture2D tCoarseFlowL4 { Width = BUFFER_WIDTH / 128; Height = BUFFER_HEIGHT / 128; Format = RG16F; };
    sampler2D sCoarseFlowL4 { Texture = tCoarseFlowL4; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };

#if !_BABA_FLOW_COMPUTE
    texture2D tTopNear { Width = BUFFER_WIDTH / 128; Height = BUFFER_HEIGHT / 128; Format = RGBA32F; };
    sampler2D sTopNear { Texture = tTopNear; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
    texture2D tTopWide { Width = (BUFFER_WIDTH / 128) * _BABA_FLOW_WIDE_SIDE; Height = (BUFFER_HEIGHT / 128) * _BABA_FLOW_WIDE_SIDE; Format = R32F; };
    sampler2D sTopWide { Texture = tTopWide; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
    texture2D tTopWideRow { Width = BUFFER_WIDTH / 128; Height = (BUFFER_HEIGHT / 128) * _BABA_FLOW_WIDE_SIDE; Format = RG32F; };
    sampler2D sTopWideRow { Texture = tTopWideRow; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
#endif

    texture2D tCoarseFlowL3_A { Width = BUFFER_WIDTH / 64; Height = BUFFER_HEIGHT / 64; Format = RG16F; };
    sampler2D sCoarseFlowL3_A { Texture = tCoarseFlowL3_A; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };

#if __RENDERER__ < 0xa000
    texture2D tCoarseFlowL3_B { Width = BUFFER_WIDTH / 64; Height = BUFFER_HEIGHT / 64; Format = RG16F; };
    sampler2D sCoarseFlowL3_B { Texture = tCoarseFlowL3_B; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
#endif

    texture2D tCoarseFlowL2_A { Width = BUFFER_WIDTH / 32; Height = BUFFER_HEIGHT / 32; Format = RG16F; };
    sampler2D sCoarseFlowL2_A { Texture = tCoarseFlowL2_A; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };

#if __RENDERER__ < 0xa000
    texture2D tCoarseFlowL2_B { Width = BUFFER_WIDTH / 32; Height = BUFFER_HEIGHT / 32; Format = RG16F; };
    sampler2D sCoarseFlowL2_B { Texture = tCoarseFlowL2_B; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
#endif

    texture2D tCoarseFlowL1_A { Width = BUFFER_WIDTH / 16; Height = BUFFER_HEIGHT / 16; Format = RG16F; };
    sampler2D sCoarseFlowL1_A { Texture = tCoarseFlowL1_A; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };

#if __RENDERER__ < 0xa000
    texture2D tCoarseFlowL1_B { Width = BUFFER_WIDTH / 16; Height = BUFFER_HEIGHT / 16; Format = RG16F; };
    sampler2D sCoarseFlowL1_B { Texture = tCoarseFlowL1_B; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
#endif

    texture2D tCoarseFlowL0_A { Width = BUFFER_WIDTH / 8; Height = BUFFER_HEIGHT / 8; Format = RG16F; };
    sampler2D sCoarseFlowL0_A { Texture = tCoarseFlowL0_A; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };

#if __RENDERER__ < 0xa000
    texture2D tCoarseFlowL0_B { Width = BUFFER_WIDTH / 8; Height = BUFFER_HEIGHT / 8; Format = RG16F; };
    sampler2D sCoarseFlowL0_B { Texture = tCoarseFlowL0_B; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
#endif

    texture2D tDenseFlow_A { Width = BUFFER_WIDTH / 4; Height = BUFFER_HEIGHT / 4; Format = RG16F; };
    sampler2D sDenseFlow_A { Texture = tDenseFlow_A; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
    texture2D tDenseFlow_M { Width = BUFFER_WIDTH / 4; Height = BUFFER_HEIGHT / 4; Format = RG16F; };
    sampler2D sDenseFlow_M { Texture = tDenseFlow_M; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };

    texture2D tDenseFlow_B { Width = BUFFER_WIDTH / 4; Height = BUFFER_HEIGHT / 4; Format = RG16F; };
    sampler2D sFinalFlow { Texture = tDenseFlow_B; MagFilter = LINEAR; MinFilter = LINEAR; AddressU = CLAMP; AddressV = CLAMP; };

    texture2D tGlobalFlow { Width = 1; Height = 1; Format = RG16F; };
    sampler2D sGlobalFlow { Texture = tGlobalFlow; };

    texture2D tPrevFlow { Width = BUFFER_WIDTH / 4; Height = BUFFER_HEIGHT / 4; Format = RG16F; };
    sampler2D sPrevFrameFlow { Texture = tPrevFlow; MagFilter = POINT; MinFilter = POINT; };
    texture2D tConfidence { Width = BUFFER_WIDTH / 4; Height = BUFFER_HEIGHT / 4; Format = RGBA16F; };
    sampler2D sConfidence { Texture = tConfidence; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
    texture2D tPrevConfidence { Width = BUFFER_WIDTH / 4; Height = BUFFER_HEIGHT / 4; Format = RG16F; };
    sampler2D sPrevConfidence { Texture = tPrevConfidence; MagFilter = LINEAR; MinFilter = LINEAR; AddressU = CLAMP; AddressV = CLAMP; };

    texture2D tEdge { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
    sampler2D sEdge { Texture = tEdge; MagFilter = POINT; MinFilter = POINT; MipFilter = POINT; };
    texture2D tPrevEdge { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
    sampler2D sPrevEdge { Texture = tPrevEdge; MagFilter = POINT; MinFilter = POINT; MipFilter = POINT; };

    texture2D tNormalHalfA { Width = (BUFFER_WIDTH + 1) / 2; Height = (BUFFER_HEIGHT + 1) / 2; Format = RGBA16F; };
    sampler2D sNormalHalfA { Texture = tNormalHalfA; MagFilter = POINT; MinFilter = POINT; MipFilter = POINT; };
    texture2D tNormalHalfB { Width = (BUFFER_WIDTH + 1) / 2; Height = (BUFFER_HEIGHT + 1) / 2; Format = RGBA16F; };
    sampler2D sNormalHalfB { Texture = tNormalHalfB; MagFilter = POINT; MinFilter = POINT; MipFilter = POINT; };

    sampler2D sFlowDepthPoint { Texture = BaBa_Launcher::LinearDepth; MagFilter = POINT; MinFilter = POINT; MipFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
    sampler2D sFlowDepthLinear { Texture = BaBa_Launcher::LinearDepth; MagFilter = LINEAR; MinFilter = LINEAR; MipFilter = LINEAR; AddressU = CLAMP; AddressV = CLAMP; };

#if _BABA_FLOW_COMPUTE
    #define _BABA_MODEL_Q_W (BUFFER_WIDTH / 4)
    #define _BABA_MODEL_Q_H (BUFFER_HEIGHT / 4)
    #define _BABA_MODEL_H_W (BUFFER_WIDTH / 2)
    #define _BABA_MODEL_H_H (BUFFER_HEIGHT / 2)
    #define _BABA_MODEL_GX_Q ((_BABA_MODEL_Q_W + 31) / 32)
    #define _BABA_MODEL_GY_Q ((_BABA_MODEL_Q_H + 31) / 32)
    #define _BABA_MODEL_GX_E ((_BABA_MODEL_Q_W + 63) / 64)
    #define _BABA_MODEL_GY_E ((_BABA_MODEL_Q_H + 63) / 64)
    #define _BABA_MODEL_ACC 20

    sampler2D sConfidenceLinear { Texture = tConfidence; MagFilter = LINEAR; MinFilter = LINEAR; AddressU = CLAMP; AddressV = CLAMP; };
    sampler2D sRefinedFlow { Texture = tDenseFlow_B; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };

    texture2D tStructQ { Width = _BABA_MODEL_Q_W; Height = _BABA_MODEL_Q_H; Format = RGBA32F; };
    sampler2D sStructQ { Texture = tStructQ; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
    storage2D stStructQ { Texture = tStructQ; };
    texture2D tModelPartials { Width = _BABA_MODEL_ACC; Height = _BABA_MODEL_GX_Q * _BABA_MODEL_GY_Q; Format = RGBA32F; };
    sampler2D sModelPartials { Texture = tModelPartials; MagFilter = POINT; MinFilter = POINT; };
    storage2D stModelPartials { Texture = tModelPartials; };
    texture2D tTheta { Width = 16; Height = 2; Format = R32F; };
    sampler2D sTheta { Texture = tTheta; MagFilter = POINT; MinFilter = POINT; };
    storage2D stTheta { Texture = tTheta; };
    texture2D tThetaPub { Width = 16; Height = 8; Format = R32F; };
    sampler2D sThetaPub { Texture = tThetaPub; MagFilter = POINT; MinFilter = POINT; };
    storage2D stThetaPub { Texture = tThetaPub; };
    texture2D tModelAlpha { Width = _BABA_MODEL_Q_W; Height = _BABA_MODEL_Q_H; Format = RGBA16F; };
    sampler2D sModelAlpha { Texture = tModelAlpha; MagFilter = LINEAR; MinFilter = LINEAR; AddressU = CLAMP; AddressV = CLAMP; };
    sampler2D sModelAlong { Texture = tModelAlpha; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
    texture2D tModelTrust { Width = _BABA_MODEL_Q_W; Height = _BABA_MODEL_Q_H; Format = R16F; };
    sampler2D sModelTrust { Texture = tModelTrust; MagFilter = LINEAR; MinFilter = LINEAR; AddressU = CLAMP; AddressV = CLAMP; };
    texture2D tModelGate { Width = _BABA_MODEL_Q_W; Height = _BABA_MODEL_Q_H; Format = RGBA16F; };
    sampler2D sModelGate { Texture = tModelGate; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
    texture2D tFlowHasDepth { Width = 1; Height = 1; Format = R8; };
    sampler2D sFlowHasDepth { Texture = tFlowHasDepth; MagFilter = POINT; MinFilter = POINT; };
    sampler2D sMotionLinear { Texture = BaBa_Launcher::MotionVectors; MagFilter = LINEAR; MinFilter = LINEAR; AddressU = CLAMP; AddressV = CLAMP; };

    texture2D tFlowSeed { Width = 2; Height = 1; Format = RG16F; };
    sampler2D sFlowSeed { Texture = tFlowSeed; MagFilter = POINT; MinFilter = POINT; };
    storage2D stFlowSeed { Texture = tFlowSeed; };
    storage2D stFlowHasDepth { Texture = tFlowHasDepth; };
    storage2D stGlobalFlow { Texture = tGlobalFlow; };
    storage2D stNormalTextured { Texture = BaBa_Launcher::NormalTextured; };
    storage2D stFinalFlow { Texture = tDenseFlow_B; };
    storage2D stCoarseFlowL4 { Texture = tCoarseFlowL4; };
    storage2D stModelGate { Texture = tModelGate; };
    storage2D stPrevFlow { Texture = tPrevFlow; };
    storage2D stPrevConfidence { Texture = tPrevConfidence; };

    texture2D tDfmEpi { Width = 4; Height = 1; Format = RGBA32F; };
    sampler2D sDfmEpi { Texture = tDfmEpi; MagFilter = POINT; MinFilter = POINT; };
    storage2D stDfmEpi { Texture = tDfmEpi; };
    texture2D tDfmAcc { Width = _BABA_MODEL_Q_W; Height = _BABA_MODEL_Q_H; Format = RGBA32F; };
    sampler2D sDfmAcc { Texture = tDfmAcc; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
    storage2D stDfmAcc { Texture = tDfmAcc; };
    texture2D tDfmDepth { Width = _BABA_MODEL_Q_W; Height = _BABA_MODEL_Q_H; Format = RGBA32F; };
    sampler2D sDfmDepthPoint { Texture = tDfmDepth; MagFilter = POINT; MinFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
    sampler2D sDfmDepthLinear { Texture = tDfmDepth; MagFilter = LINEAR; MinFilter = LINEAR; AddressU = CLAMP; AddressV = CLAMP; };
    storage2D stDfmDepth { Texture = tDfmDepth; };
#endif

    //----------------|
    // :: Functions ::|
    //----------------|
    float SpeedFall(float2 velocity, float fall)
    {
        return rcp(1.0 + fall * length(velocity * bb::ScreenSize) * (1080.0 / BUFFER_HEIGHT));
    }

    float4 FlowRho(float4 linear_depth)
    {
#if RESHADE_DEPTH_INPUT_IS_REVERSED
        return saturate((1.0 - linear_depth) / (1.0 + linear_depth * (RESHADE_DEPTH_LINEARIZATION_FAR_PLANE - 1.0)) * RESHADE_DEPTH_MULTIPLIER);
#else
        return saturate(1.0 - linear_depth * RESHADE_DEPTH_LINEARIZATION_FAR_PLANE /
            (1.0 + linear_depth * (RESHADE_DEPTH_LINEARIZATION_FAR_PLANE - 1.0)) * RESHADE_DEPTH_MULTIPLIER);
#endif
    }

    float FlowRho(float linear_depth)
    {
#if RESHADE_DEPTH_INPUT_IS_REVERSED
        return saturate((1.0 - linear_depth) / (1.0 + linear_depth * (RESHADE_DEPTH_LINEARIZATION_FAR_PLANE - 1.0)) * RESHADE_DEPTH_MULTIPLIER);
#else
        return saturate(1.0 - linear_depth * RESHADE_DEPTH_LINEARIZATION_FAR_PLANE /
            (1.0 + linear_depth * (RESHADE_DEPTH_LINEARIZATION_FAR_PLANE - 1.0)) * RESHADE_DEPTH_MULTIPLIER);
#endif
    }

    float FlowDepthAt(float2 uv) { return 1.0 - FlowRho(tex2Dlod(sFlowDepthLinear, float4(uv, 0, 0)).r); }
    float2 SparseScreen(uint i) { return float2(float(i % 8u) * 0.125 + 0.0625, float(i / 8u) * 0.25 + 0.125); }

    bool IsOOB(float2 uv) { return any(uv < 0.0) || any(uv > 1.0); }

    static const float FLOW_MAX_MAGNITUDE = 0.5;
    static const float MODEL_MAX_MAGNITUDE = 4.0;
    static const float FLOW_SEARCH_EARLY_OUT = 0.01;

    bool IsNaN2(float2 v)
    {
#if __RENDERER__ >= 0xa000
        return any((asuint(v) & 0x7fffffffu) > 0x7f800000u);
#else
        return any(v != v);
#endif
    }

    bool IsNaN1(float v) { return IsNaN2(v.xx); }

    bool IsInvalidFlow(float2 flow)
    {
        return IsNaN2(flow) || any(abs(flow) > FLOW_MAX_MAGNITUDE);
    }

    bool IsInvalidModel(float2 m)
    {
        return IsNaN2(m) || any(abs(m) > MODEL_MAX_MAGNITUDE);
    }

#if (__RENDERER__ < 0xA000)
    int ZAD_Ring8(int x) { return (x >= 8) ? (x - 8) : x; }
#else
    int ZAD_Ring8(int x) { return x & 7; }
#endif

    static const int2 ZAD_OFFS[9] = { int2(0,-3), int2(0,-1), int2(-3,0), int2(-1,0), int2(0,0),
                                      int2(1,0), int2(3,0), int2(0,1), int2(0,3) };

    void ZAD_BuildRef(sampler2D cur, float2 pos_a, float2 texel_size, int mip, out float refWindow[9])
    {
        float mean = 0.0;
        [unroll]
        for (int i = 0; i < 9; i++)
        {
            refWindow[i] = tex2Dlod(cur, float4(pos_a + float2(ZAD_OFFS[i]) * texel_size, 0, mip)).r;
            mean += refWindow[i];
        }
        mean /= 9.0;
        [unroll]
        for (int j = 0; j < 9; j++)
            refWindow[j] -= mean;
    }

    float ZAD_Cost(sampler2D prev, float2 pos_b, float2 texel_size, int mip, const float refWindow[9])
    {
        float samples[9];
        float mean = 0.0;
        [unroll]
        for (int i = 0; i < 9; i++)
        {
            samples[i] = tex2Dlod(prev, float4(pos_b + float2(ZAD_OFFS[i]) * texel_size, 0, mip)).r;
            mean += samples[i];
        }
        mean /= 9.0;
        float err = 0.0;
        [unroll]
        for (int j = 0; j < 9; j++)
            err += abs(refWindow[j] - (samples[j] - mean));
        return (err / 9.0) + EPSILON;
    }

    void ZAD_Consider(float2 candidate, float2 uv, float2 texel_size, int mip, const float refWindow[9],
                      inout float2 best, inout float best_cost)
    {
        float cost = ZAD_Cost(sPrevLuma, uv + candidate, texel_size, mip, refWindow);
        if (cost < best_cost)
        {
            best_cost = cost;
            best = candidate;
        }
    }

    static const float FLOW_FAST_PIXELS = 8.0;

    bool CameraFast(float2 global_flow)
    {
        return !IsInvalidFlow(global_flow) && length(global_flow * bb::ScreenSize) > FLOW_FAST_PIXELS;
    }

    float ModelFrameStamp(int frame) { return float(uint(frame) % 1048576u); }
    bool ModelHostCold(float last_stamp)
    {
        return FRAME_COUNT <= 1 || !(last_stamp == ModelFrameStamp(FRAME_COUNT - 1));
    }

#if _BABA_FLOW_COMPUTE
    //=== Turn guess
    static const float2 FLOW_TURN_NORM = float2(2.0 * BUFFER_WIDTH / BUFFER_HEIGHT, 2.0);

    static const float FLOW_TURN_FOCAL2 = 2.6;

    float4 TurnRotation(float2 h, float f2)
    {
        float f = sqrt(f2);
        float tb = h.y / f;
        float cb = rsqrt(1.0 + tb * tb);
        float ta = h.x * cb / f;
        float ca = rsqrt(1.0 + ta * ta);
        return float4(ta * ca, ca, tb * cb, cb);
    }

    float3 TurnApply(float4 r, float f, float2 x)
    {
        float x1 = x.x * r.y + f * r.x;
        float z1 = f * r.y - x.x * r.x;
        float y2 = x.y * r.w + z1 * r.z;
        float z2 = z1 * r.w - x.y * r.z;
        float iz = f / max(z2, 1e-4 * f);
        return float3(x1 * iz, y2 * iz, (z2 > 0.2 * f) ? 1.0 : 0.0);
    }

    float2 TurnVector(float2 s, float2 uv, float f2)
    {
        float2 x = (uv - 0.5) * FLOW_TURN_NORM;
        float3 q = TurnApply(TurnRotation(s * FLOW_TURN_NORM, f2), sqrt(f2), x);
        return (q.z > 0.5) ? (q.xy - x) / FLOW_TURN_NORM : float2(8.0, 8.0);
    }

    float SeedFocal2(float f2) { return (f2 >= 0.5 && f2 <= 16.0) ? f2 : FLOW_TURN_FOCAL2; }

    static const float FLOW_SEED_LEVEL_APART = 2.0;
    bool SeedGuess(float2 uv, float2 global_p, float2 texel, out float2 guess)
    {
        float2 su = tex2Dfetch(sFlowSeed, int2(1, 0), 0).xy;
        float2 ss = tex2Dfetch(sFlowSeed, int2(0, 0), 0).xy;
        guess = 0.0;
        bool ok = su.x > 0.5 && !IsInvalidFlow(ss);
        if (ok)
            guess = TurnVector(ss, uv, SeedFocal2(su.y));
        return ok && !IsInvalidFlow(guess) && any(abs(guess - global_p) > FLOW_SEED_LEVEL_APART * texel);
    }
#endif

    float ZAD_Dense(float2 pos_a, float2 pos_b, float2 texel_size, int mip)
    {
        float d[25];
        float mean = 0.0;
        [unroll]
        for (int y = 0; y < 5; y++)
        {
            [unroll]
            for (int x = 0; x < 5; x++)
            {
                float2 o = float2(x - 2, y - 2) * texel_size;
                d[y * 5 + x] = tex2Dlod(sCurrLuma, float4(pos_a + o, 0, mip)).r -
                               tex2Dlod(sPrevLuma, float4(pos_b + o, 0, mip)).r;
                mean += d[y * 5 + x];
            }
        }
        mean /= 25.0;
        float err = 0.0;
        [unroll]
        for (int i = 0; i < 25; i++)
            err += abs(d[i] - mean);
        return err / 25.0 + EPSILON;
    }

    float LocalContrast(float2 uv, float2 texel_size, int mip)
    {
        float s[9];
        float mean = 0.0;
        [unroll]
        for (int y = 0; y < 3; y++)
        {
            [unroll]
            for (int x = 0; x < 3; x++)
            {
                s[y * 3 + x] = tex2Dlod(sCurrLuma, float4(uv + float2(x - 1, y - 1) * texel_size, 0, mip)).r;
                mean += s[y * 3 + x];
            }
        }
        mean /= 9.0;
        float mad = 0.0;
        [unroll]
        for (int i = 0; i < 9; i++)
            mad += abs(s[i] - mean);
        return (mad / 9.0) / (mean + 0.02);
    }

    float WindowSpread(float2 pos, float2 texel_size, int mip)
    {
        float a[25];
        float mean = 0.0;
        [unroll]
        for (int y = 0; y < 5; y++)
        {
            [unroll]
            for (int x = 0; x < 5; x++)
            {
                a[y * 5 + x] = tex2Dlod(sCurrLuma, float4(pos + float2(x - 2, y - 2) * texel_size, 0, mip)).r;
                mean += a[y * 5 + x];
            }
        }
        mean /= 25.0;
        float d = 0.0;
        [unroll]
        for (int i = 0; i < 25; i++)
            d += abs(a[i] - mean);
        return d / 25.0;
    }

    #define BB_S2(a, b) { float2 bb_tmp = (a); (a) = min((a), (b)); (b) = max(bb_tmp, (b)); }
    #define BB_MN3(a, b, c) BB_S2(a, b) BB_S2(a, c)
    #define BB_MX3(a, b, c) BB_S2(b, c) BB_S2(a, c)
    #define BB_MNMX3(a, b, c) BB_MX3(a, b, c) BB_S2(a, b)
    #define BB_MNMX4(a, b, c, d) BB_S2(a, b) BB_S2(c, d) BB_S2(a, c) BB_S2(b, d)
    #define BB_MNMX5(a, b, c, d, e) BB_S2(a, b) BB_S2(c, d) BB_MN3(a, c, e) BB_MX3(b, d, e)
    #define BB_MNMX6(a, b, c, d, e, f) BB_S2(a, d) BB_S2(b, e) BB_S2(c, f) BB_MN3(a, b, c) BB_MX3(d, e, f)

    float2 Median9(float2 v[9])
    {
        BB_MNMX6(v[0], v[1], v[2], v[3], v[4], v[5])
        BB_MNMX5(v[1], v[2], v[3], v[4], v[6])
        BB_MNMX4(v[2], v[3], v[4], v[7])
        BB_MNMX3(v[3], v[4], v[8])
        return v[4];
    }

    float2 TexelCentre(float2 uv, float2 size)
    {
        return (clamp(floor(uv * size + 1.0 / 512.0), 0.0, size - 1.0) + 0.5) / size;
    }

    float2 Median(sampler2D motion_tex, float2 uv)
    {
        float2 v[9];
        [unroll]
        for (int i = 0; i < 9; i++)
            v[i] = tex2Dlodoffset(motion_tex, float4(uv, 0, 0), int2(i % 3 - 1, i / 3 - 1)).xy;
        return Median9(v);
    }

    static const float REFINE_LUMA_SIGMA = 0.1;
    static const float REFINE_SPATIAL_SIGMA = 1.5;
    static const float REFINE_FLOW_SIGMA_PIXELS = 1.5;
    static const float REFINE_DISOCCLUSION_REL = 0.02;
    static const float REFINE_DISOCCLUSION_MIN = 1e-4;
    static const float REFINE_DEPTH_SLOPE_SLACK = 0.25;
    static const float REFINE_CONFIDENCE_FLOOR = 0.01;
    static const float REFINE_FARPLANE_DEPTH = 0.999;

    float RefineDepthTap(float2 uv)
    {
        return FlowDepthAt(saturate(uv));
    }

    float2 RefineDepthGradient(float center_depth, float depth_xp, float depth_xm, float depth_yp, float depth_ym)
    {
        float dxp = depth_xp - center_depth;
        float dxm = center_depth - depth_xm;
        float dyp = depth_yp - center_depth;
        float dym = center_depth - depth_ym;
        return float2((abs(dxp) < abs(dxm)) ? dxp : dxm,
                      (abs(dyp) < abs(dym)) ? dyp : dym);
    }

    float RefineDepthGate(float center_depth, bool center_far, float2 gradient, float2 offset, float neighbor_depth)
    {
        float expected = center_depth + dot(gradient, offset);
        float tolerance = REFINE_DISOCCLUSION_REL * abs(expected) +
            REFINE_DEPTH_SLOPE_SLACK * length(gradient * offset) + REFINE_DISOCCLUSION_MIN;
        bool same_surface = abs(neighbor_depth - expected) < tolerance;
        bool same_far = center_far == (neighbor_depth >= REFINE_FARPLANE_DEPTH);
        return (same_surface && same_far) ? 1.0 : 0.0;
    }

    float RefineConfidenceWeight(float confidence)
    {
        confidence = IsNaN1(confidence) ? 0.0 : saturate(confidence);
        return max(confidence * confidence, REFINE_CONFIDENCE_FLOOR);
    }

    void RefineAccumulate(int x, int y, float2 neighbor_flow, float neighbor_luma, float neighbor_depth,
                          float confidence_weight, float2 center_flow, float center_luma,
                          float center_depth, bool center_far, float2 depth_gradient,
                          inout float2 flow_sum, inout float weight_sum)
    {
        const float inv_spatial_sigma_sq = -0.5 / (REFINE_SPATIAL_SIGMA * REFINE_SPATIAL_SIGMA);
        const float inv_luma_sigma_sq = -0.5 / (REFINE_LUMA_SIGMA * REFINE_LUMA_SIGMA);
        const float inv_flow_sigma_sq = -0.5 / (REFINE_FLOW_SIGMA_PIXELS * REFINE_FLOW_SIGMA_PIXELS);

        float spatial_weight = exp(dot(float2(x, y), float2(x, y)) * inv_spatial_sigma_sq);
        float luma_diff = center_luma - neighbor_luma;
        float luma_weight = exp(luma_diff * luma_diff * inv_luma_sigma_sq);
        float2 flow_diff_px = (neighbor_flow - center_flow) * bb::ScreenSize;
        float flow_weight = exp(dot(flow_diff_px, flow_diff_px) * inv_flow_sigma_sq);

        float disocclusion_gate = (x == 0 && y == 0) ? 1.0 : RefineDepthGate(center_depth, center_far, depth_gradient,
            float2(x, y), neighbor_depth);
        float total_weight = spatial_weight * luma_weight * flow_weight * disocclusion_gate * confidence_weight;
        flow_sum += neighbor_flow * total_weight;
        weight_sum += total_weight;
    }

    static const int REFINE_RADIUS = 2;
    static const int REFINE_LUMA_MIP = 2;

    float2 RefineFlow(sampler2D motion_tex, float2 uv, float2 texel_size)
    {
        float2 center_flow = GetLod(motion_tex, uv).xy;
        float center_luma = tex2Dlod(sCurrLuma, float4(uv, 0, REFINE_LUMA_MIP)).r;
        float center_depth = RefineDepthTap(uv);
        bool center_far = center_depth >= REFINE_FARPLANE_DEPTH;
        float2 depth_gradient = RefineDepthGradient(center_depth,
            RefineDepthTap(uv + float2(texel_size.x, 0.0)),
            RefineDepthTap(uv - float2(texel_size.x, 0.0)),
            RefineDepthTap(uv + float2(0.0, texel_size.y)),
            RefineDepthTap(uv - float2(0.0, texel_size.y)));

        float2 flow_sum = 0.0;
        float weight_sum = 0.0;
        [unroll]
        for (int y = -REFINE_RADIUS; y <= REFINE_RADIUS; ++y)
        {
            [unroll]
            for (int x = -REFINE_RADIUS; x <= REFINE_RADIUS; ++x)
            {
                float2 sample_uv = uv + float2(x, y) * texel_size;
                RefineAccumulate(x, y, GetLod(motion_tex, sample_uv).xy,
                    tex2Dlod(sCurrLuma, float4(sample_uv, 0, REFINE_LUMA_MIP)).r,
                    RefineDepthTap(sample_uv),
                    RefineConfidenceWeight(GetLod(sConfidence, sample_uv).r),
                    center_flow, center_luma, center_depth, center_far, depth_gradient,
                    flow_sum, weight_sum);
            }
        }

        return (weight_sum > EPSILON) ?
            (flow_sum / weight_sum) : center_flow;
    }

#if __RENDERER__ < 0xa000
    static const int2 SOURCE_OFFS[9] = { int2(0,0), int2(0,-1), int2(0,1), int2(-1,0), int2(1,0),
                                         int2(-1,-1), int2(1,-1), int2(-1,1), int2(1,1) };

    float2 SourceTap(int level, float2 uv)
    {
        float2 tap;
        if (level == 0) tap = GetLod(sCoarseFlowL0_B, uv).xy;
        else if (level == 1) tap = GetLod(sCoarseFlowL1_B, uv).xy;
        else if (level == 2) tap = GetLod(sCoarseFlowL2_B, uv).xy;
        else if (level == 3) tap = GetLod(sCoarseFlowL3_B, uv).xy;
        else tap = GetLod(sCoarseFlowL4, uv).xy;
        return tap;
    }
#else
    void SourceTaps(sampler2D source_flow_sampler, float2 uv, float2 inner, bool inward, out float2 taps[25], out float2 inside[9])
    {
        [unroll]
        for (int i = 0; i < 25; i++)
            taps[i] = tex2Dlodoffset(source_flow_sampler, float4(uv, 0, 0), int2(i % 5 - 2, i / 5 - 2)).xy;
        [unroll]
        for (int j = 0; j < 9; j++)
            inside[j] = 0.0;
        [branch]
        if (inward)
        {
            [unroll]
            for (int k = 0; k < 9; k++)
                inside[k] = tex2Dlodoffset(source_flow_sampler, float4(inner, 0, 0), int2(k % 3 - 1, k / 3 - 1)).xy;
        }
    }
#endif

    bool SourceInner(float2 uv, int level, out float2 source_size, out float2 inner)
    {
        source_size = float2(BUFFER_WIDTH / 8, BUFFER_HEIGHT / 8);
        if (level == 1) source_size = float2(BUFFER_WIDTH / 16, BUFFER_HEIGHT / 16);
        if (level == 2) source_size = float2(BUFFER_WIDTH / 32, BUFFER_HEIGHT / 32);
        if (level == 3) source_size = float2(BUFFER_WIDTH / 64, BUFFER_HEIGHT / 64);
        if (level == 4) source_size = float2(BUFFER_WIDTH / 128, BUFFER_HEIGHT / 128);
        float2 source_texel_size = rcp(source_size);
        inner = clamp(uv, 4.0 * source_texel_size, 1.0 - 4.0 * source_texel_size);
        return CameraFast(tex2Dfetch(sGlobalFlow, int2(0, 0), 0).xy) && all(source_texel_size < 1.0 / 9.0) && any(inner != uv);
    }

    static const int DENSE_STEPS = 5;

#if __RENDERER__ < 0xa000
    float2 ComputeFlow(float2 uv, int level)
#else
    float2 ComputeFlow(float2 uv, int level, float2 taps[25], float2 inside[9])
#endif
    {
        int mip1 = max(level, 1), mip2 = level;
        float2 result = 0.0;
        if (FRAME_COUNT != 0)
        {
            const int2 c8[8] = {
                int2(-1, 1), int2(0, 1), int2(1, 1), int2(1, 0),
                int2(1,-1), int2(0,-1), int2(-1,-1), int2(-1, 0)
            };
            const int2 c8_it[9] = {
                int2(6, 3), int2(0, 3), int2(0, 5), int2(2, 5),
                int2(2, 7), int2(4, 7), int2(4, 1), int2(6, 1),
                int2(0, 0)
            };
            float2 texel_size = rcp(float2(BUFFER_WIDTH, BUFFER_HEIGHT)) * ((level == 4) ? 16.0 : ((level == 3) ? 8.0 : ((level == 2) ? 4.0 : 2.0)));
            float2 source_size, inner;
            bool inward = SourceInner(uv, level, source_size, inner);
            float2 source_texel_size = rcp(source_size);
            float2 global_flow = tex2Dfetch(sGlobalFlow, int2(0,0), 0).xy;
#if __RENDERER__ >= 0xa000
            float2 source_uv = TexelCentre(uv, source_size);
#endif

            float predRef[9];
            ZAD_BuildRef(sCurrLuma, uv, texel_size, mip1, predRef);

#if __RENDERER__ < 0xa000
            float2 prediction = SourceTap(level, uv);
            float min_cost = 1e6;
            [unroll]
            for (int s = 0; s < 9; s++)
                ZAD_Consider(SourceTap(level, uv + float2(SOURCE_OFFS[s]) * source_texel_size), uv, texel_size, mip1, predRef, prediction, min_cost);
            ZAD_Consider(global_flow, uv, texel_size, mip1, predRef, prediction, min_cost);
            ZAD_Consider(float2(0.0, 0.0), uv, texel_size, mip1, predRef, prediction, min_cost);
            ZAD_Consider(GetLod(sPrevFrameFlow, uv).xy, uv, texel_size, mip1, predRef, prediction, min_cost);
            if (inward)
                ZAD_Consider(SourceTap(level, inner), uv, texel_size, mip1, predRef, prediction, min_cost);
#else
            const int near_at[5] = { 12, 7, 17, 11, 13 };
            const bool4 outside = bool4(source_uv.y < source_texel_size.y, source_uv.y > 1.0 - source_texel_size.y,
                                        source_uv.x < source_texel_size.x, source_uv.x > 1.0 - source_texel_size.x);
            float2 cand[10];
            [unroll]
            for (int s = 0; s < 5; s++)
            {
                float2 window[9];
                [unroll]
                for (int m = 0; m < 9; m++)
                    window[m] = taps[near_at[s] + (m / 3 - 1) * 5 + m % 3 - 1];
                cand[s] = (level == 4) ? taps[near_at[s]] : Median9(window);
            }
            cand[1] = outside.x ? cand[0] : cand[1];
            cand[2] = outside.y ? cand[0] : cand[2];
            cand[3] = outside.z ? cand[0] : cand[3];
            cand[4] = outside.w ? cand[0] : cand[4];
            cand[5] = global_flow;
            cand[6] = float2(0.0, 0.0);
            cand[7] = GetLod(sPrevFrameFlow, uv).xy;
            cand[8] = float2(0.0, 0.0);
            cand[9] = (level == 4) ? inside[4] : Median9(inside);
            bool seeded = false;
    #if _BABA_FLOW_COMPUTE
            seeded = SeedGuess(uv, global_flow, texel_size, cand[8]) && level != 0;
    #endif

            float2 prediction = cand[0];
            float min_cost = 1e6;
            [loop]
            for (int c = 0; c < 10; c++)
            {
                if ((c != 8 || seeded) && (c != 9 || inward))
                    ZAD_Consider(cand[c], uv, texel_size, mip1, predRef, prediction, min_cost);
            }
#endif

            if (level == 0)
                texel_size *= 0.5;

            float searchRef[9];
            ZAD_BuildRef(sCurrLuma, uv, texel_size, mip2, searchRef);

            float2 residual = 0.0;
            float match_cost = ZAD_Cost(sPrevLuma, uv + prediction + residual, texel_size, mip2, searchRef);
            int match_i = 8;

            const int SEARCH_ITER_MAX = _BABA_FLOW_SEARCH_ITER;
            int searchIter = (mip2 != 0) ? 2 : SEARCH_ITER_MAX;

            {
                bool search_done = level < 2;
                [loop]
                for (int search = 0; search < SEARCH_ITER_MAX; search++)
                {
                    if (search < searchIter && !search_done)
                    {
                        int i = c8_it[match_i].x;
                        int end = c8_it[match_i].y;
                        float2 search_center = residual;

                        float2 candidate_residual = search_center + float2(c8[i]) * texel_size;
                        float cost = ZAD_Cost(sPrevLuma, uv + prediction + candidate_residual, texel_size, mip2, searchRef);
                        if (cost < match_cost)
                        {
                            residual = candidate_residual;
                            match_i = i;
                            match_cost = cost;
                        }
                        i = ZAD_Ring8(i + 1);
                        [loop]
                        for(int k=0; k<8; k++)
                        {
                            if (i != end)
                            {
                                float2 cand_res = search_center + float2(c8[i]) * texel_size;
                                float c_cost = ZAD_Cost(sPrevLuma, uv + prediction + cand_res, texel_size, mip2, searchRef);
                                if (c_cost < match_cost)
                                {
                                    residual = cand_res;
                                    match_i = i;
                                    match_cost = c_cost;
                                }
                                i = ZAD_Ring8(i + 1);
                            }
                        }

                        if (all(search_center == residual) || match_cost < FLOW_SEARCH_EARLY_OUT)
                            search_done = true;
                    }
                }
            }

            float4 around = 0.0;
            bool walked = false;
    #if __RENDERER__ < 0xa000
            [unroll]
    #else
            [loop]
    #endif
            for (int step = 0; step < DENSE_STEPS; step++)
            {
                if (!walked)
                {
                    float4 side = 0.0;
    #if __RENDERER__ < 0xa000
                    [unroll]
    #else
                    [loop]
    #endif
                    for (int a = 0; a < 4; a++)
                    {
                        float4 pick = float4(a == 0, a == 1, a == 2, a == 3);
                        side += pick * ZAD_Cost(sPrevLuma, uv + prediction + residual + float2(pick.y - pick.x, pick.w - pick.z) * texel_size,
                            texel_size, mip2, searchRef);
                    }
                    around = side;
                    float least = min(min(side.x, side.y), min(side.z, side.w));
                    if (level > 1 || !(least < match_cost) || step == DENSE_STEPS - 1)
                        walked = true;
                    else
                    {
                        float4 pick = (side.x == least) ? float4(1, 0, 0, 0) : ((side.y == least) ? float4(0, 1, 0, 0) :
                            ((side.z == least) ? float4(0, 0, 1, 0) : float4(0, 0, 0, 1)));
                        residual += float2(pick.y - pick.x, pick.w - pick.z) * texel_size;
                        match_cost = least;
                    }
                }
            }
            float2 integer_match = prediction + residual;
            float cost_left = around.x, cost_right = around.y, cost_down = around.z, cost_up = around.w;

            float2 curvature = 2.0 * float2(cost_left + cost_right, cost_down + cost_up) - 4.0 * match_cost;
            float2 gradient = float2(cost_left - cost_right, cost_down - cost_up);

            float2 subpixel_offset = clamp(gradient / (curvature + EPSILON), -0.5, 0.5);

            float2 refined = integer_match + subpixel_offset * texel_size;

            if (any(subpixel_offset != 0.0))
            {
                float refined_cost = ZAD_Cost(sPrevLuma, uv + refined, texel_size, mip2, searchRef);
                if (!(refined_cost < match_cost))
                    refined = integer_match;
            }

            result = refined;
        }
        return result;
    }

    //-------------------|
    // :: Optical Flow ::|
    //-------------------|
    static const float FLOW_HDR_PAPER_WHITE = 2.5;

    float3 FlowPQToScRGB(float3 e)
    {
        float3 p = pow(saturate(e), 1.0 / PQ_M2);
        return pow(max(p - PQ_C1, 0.0) / (PQ_C2 - PQ_C3 * p), 1.0 / PQ_M1) * (10000.0 / 80.0);
    }

    float FlowLuma(float3 color)
    {
        int mode = GetHDRMode();
        float luma;
        if (mode == 3)
            luma = pow(max(dot(FlowPQToScRGB(color), LUMA_2020), 0.0) / FLOW_HDR_PAPER_WHITE, 1.0 / 2.2);
        else if (mode == 2)
            luma = pow(max(dot(max(color, 0.0), LUMA_709), 0.0) / FLOW_HDR_PAPER_WHITE, 1.0 / 2.2);
        else
            luma = dot(max(color, 0.0), LUMA_709);
        luma = IsNaN1(luma) ? 0.0 : luma;
        return luma * rcp(1.0 + luma);
    }

    static const float LUMA_TAP = 0.6;

    float CurrentLuma(float2 uv)
    {
        float3 color = 0.0;
        [unroll]
        for (int i = 0; i < 4; i++)
            color += GetColor(uv + float2((i % 2) * 2 - 1, (i / 2) * 2 - 1) * (LUMA_TAP * bb::PixelSize)).rgb;
        return FlowLuma(0.25 * color);
    }

    static const float FLOW_WIDE_GAIN = 0.8;
    static const float FLOW_WIDE_MARGIN = 0.003;
    static const float FLOW_WIDE_FLOOR = 0.01;
    static const float FLOW_WIDE_FAIL = 0.5;
    static const float FLOW_WIDE_NONE = 1e30;
    static const int FLOW_TOP_MIP = 5;

    bool TopAsksWide(float4 near)
    {
        return near.w > FLOW_WIDE_FLOOR && near.z > FLOW_WIDE_FAIL * near.w;
    }

    float2 TopWideOffset(float order)
    {
        float row = floor(order / _BABA_FLOW_WIDE_SIDE);
        return float2(order - row * _BABA_FLOW_WIDE_SIDE, row) - _BABA_FLOW_WIDE_RADIUS;
    }

    static const float FLOW_SEED_APART = 2.0;

    float3 CoarseTopPrediction(float2 uv, out float2 wide_centre)
    {
        static const int mip = FLOW_TOP_MIP;
        wide_centre = 0.0;
        float3 result = 0.0;
        if (FRAME_COUNT != 0)
        {
            float2 texel_size = rcp(float2(BUFFER_WIDTH, BUFFER_HEIGHT) / exp2(mip));

            float refWindow[9];
            ZAD_BuildRef(sCurrLuma, uv, texel_size, mip, refWindow);

            float2 global_prediction = tex2Dfetch(sGlobalFlow, int2(0,0), 0).xy;
            float2 local_prediction = GetLod(sPrevFrameFlow, uv).xy;
            float2 static_prediction = float2(0, 0);
            float global_cost = ZAD_Cost(sPrevLuma, uv + global_prediction, texel_size, mip, refWindow);
            float local_cost = ZAD_Cost(sPrevLuma, uv + local_prediction, texel_size, mip, refWindow);
            float static_cost = ZAD_Cost(sPrevLuma, uv + static_prediction, texel_size, mip, refWindow);

            float2 prediction = (static_cost < local_cost) ?
                ((static_cost < global_cost) ? static_prediction : global_prediction) :
                ((local_cost < global_cost) ? local_prediction : global_prediction);
            float pred_cost = min(min(static_cost, local_cost), global_cost);
    #if _BABA_FLOW_COMPUTE
            float2 seed_s = tex2Dfetch(sFlowSeed, int2(0, 0), 0).xy;
            float2 seed_u = tex2Dfetch(sFlowSeed, int2(1, 0), 0).xy;
            float2 seed_p = TurnVector(seed_s, uv, SeedFocal2(seed_u.y));
            bool seed_ok = seed_u.x > 0.5 && !IsInvalidFlow(seed_s) && !IsInvalidFlow(seed_p);
            float2 seed_t = seed_p / texel_size;
            bool seed_far = seed_ok && any(abs(seed_t - global_prediction / texel_size) > FLOW_SEED_APART) &&
                any(abs(seed_t - local_prediction / texel_size) > FLOW_SEED_APART) && any(abs(seed_t) > FLOW_SEED_APART);
            float dc = 1e30;
            if (seed_ok)
                dc = ZAD_Cost(sPrevLuma, uv + seed_p, texel_size, mip, refWindow);
            if (seed_far && dc < pred_cost)
            {
                prediction = seed_p;
                pred_cost = dc;
            }
            if (!ModelHostCold(tex2Dfetch(sThetaPub, int2(15, 0), 0).r) && tex2Dfetch(sThetaPub, int2(0, 1), 0).r > 0.5)
            {
                float th[11];
                bool th_ok = true;
                [unroll]
                for (int q = 0; q < 11; ++q)
                {
                    th[q] = tex2Dfetch(sThetaPub, int2(q, 0), 0).r;
                    th_ok = th_ok && !IsNaN1(th[q]) && abs(th[q]) < 1e4;
                }
                float2 x = (uv - 0.5) * FLOW_TURN_NORM;
                float den = th[6] * x.x + th[7] * x.y + 1.0;
                if (th_ok && den > 0.25)
                {
                    float2 prev_m = (float2(th[0] * x.x + th[1] * x.y + th[2], th[3] * x.x + th[4] * x.y + th[5]) / den - x) / FLOW_TURN_NORM;
                    float2 pm_t = prev_m / texel_size;
                    bool pm_far = !IsInvalidFlow(prev_m) && any(abs(pm_t - global_prediction / texel_size) > FLOW_SEED_APART) &&
                        any(abs(pm_t - local_prediction / texel_size) > FLOW_SEED_APART) && any(abs(pm_t) > FLOW_SEED_APART) &&
                        (!seed_far || any(abs(pm_t - seed_t) > FLOW_SEED_APART));
                    if (pm_far)
                    {
                        float mc = ZAD_Cost(sPrevLuma, uv + prev_m, texel_size, mip, refWindow);
                        if (mc < min(min(min(static_cost, local_cost), global_cost), seed_far ? dc : 1e30))
                        {
                            prediction = prev_m;
                            pred_cost = mc;
                        }
                    }
                }
            }
            if (seed_ok && any(abs(seed_t) > 0.5 * _BABA_FLOW_WIDE_RADIUS) && dc < static_cost)
                wide_centre = seed_p;
    #endif
            result = float3(prediction, pred_cost);
        }
        return result;
    }

    static const uint NEAR_SIDE = 7u;
    float2 NearOffset(uint i) { return float2(float(i % NEAR_SIDE), float(i / NEAR_SIDE)) - 3.0; }

    float CoarseTopCost(float2 uv, float2 flow)
    {
        float2 texel_size = rcp(float2(BUFFER_WIDTH, BUFFER_HEIGHT) / exp2(FLOW_TOP_MIP));
        float refWindow[9];
        ZAD_BuildRef(sCurrLuma, uv, texel_size, FLOW_TOP_MIP, refWindow);
        return ZAD_Cost(sPrevLuma, uv + flow, texel_size, FLOW_TOP_MIP, refWindow);
    }

    float4 CoarseTopResult(float2 uv, float2 flow)
    {
        float2 texel_size = rcp(float2(BUFFER_WIDTH, BUFFER_HEIGHT) / exp2(FLOW_TOP_MIP));
        return (FRAME_COUNT == 0) ? 0.0 : float4(flow,
            ZAD_Dense(uv, uv + flow, texel_size, FLOW_TOP_MIP),
            WindowSpread(uv, texel_size, FLOW_TOP_MIP));
    }

#if _BABA_FLOW_COMPUTE
    groupshared float4 gsTopNear;
    groupshared float2 gsTopCentre;
    groupshared float gsTopCost[_BABA_FLOW_WIDE_SIDE * _BABA_FLOW_WIDE_SIDE];
    groupshared float2 gsTopRow[_BABA_FLOW_WIDE_SIDE];

    void CS_CoarseTop(uint3 gid : SV_GroupID, uint3 tid : SV_GroupThreadID, uint gi : SV_GroupIndex)
    {
        float2 uv = (float2(gid.xy) + 0.5) / float2(BUFFER_WIDTH / 128, BUFFER_HEIGHT / 128);
        float2 texel_size = rcp(float2(BUFFER_WIDTH, BUFFER_HEIGHT) / exp2(FLOW_TOP_MIP));
        [branch]
        if (gi == 0u)
        {
            float2 centre;
            gsTopNear = float4(CoarseTopPrediction(uv, centre), 0.0);
            gsTopCentre = centre;
        }
        barrier();
        float near_cost = FLOW_WIDE_NONE;
        [branch]
        if (gi < NEAR_SIDE * NEAR_SIDE)
            near_cost = CoarseTopCost(uv, gsTopNear.xy + NearOffset(gi) * texel_size);
        if (gi < NEAR_SIDE * NEAR_SIDE)
            gsTopCost[gi] = near_cost;
        barrier();
        [branch]
        if (gi == 0u)
        {
            float2 flow = gsTopNear.xy;
            float least = gsTopNear.z;
            [loop]
            for (uint n = 0u; n < NEAR_SIDE * NEAR_SIDE; ++n)
            {
                if (n != NEAR_SIDE * NEAR_SIDE / 2u && gsTopCost[n] < least)
                {
                    least = gsTopCost[n];
                    flow = gsTopNear.xy + NearOffset(n) * texel_size;
                }
            }
            gsTopNear = CoarseTopResult(uv, flow);
        }
        barrier();
        bool wide = FRAME_COUNT != 0 && TopAsksWide(gsTopNear);
        float cost = FLOW_WIDE_NONE;
        [branch]
        if (wide)
            cost = ZAD_Dense(uv, uv + gsTopCentre + (float2(tid.xy) - _BABA_FLOW_WIDE_RADIUS) * texel_size, texel_size, FLOW_TOP_MIP);
        gsTopCost[gi] = cost;
        barrier();
        if (tid.x == 0u)
        {
            float2 row = float2(FLOW_WIDE_NONE, 0.0);
            [loop]
            for (uint c = 0u; c < uint(_BABA_FLOW_WIDE_SIDE); ++c)
            {
                float at = gsTopCost[gi + c];
                row = (at < row.x) ? float2(at, float(gi + c)) : row;
            }
            gsTopRow[tid.y] = row;
        }
        barrier();
        if (gi == 0u)
        {
            float2 best = float2(FLOW_WIDE_NONE, 0.0);
            [loop]
            for (uint r = 0u; r < uint(_BABA_FLOW_WIDE_SIDE); ++r)
                best = (gsTopRow[r].x < best.x) ? gsTopRow[r] : best;
            float2 flow = gsTopNear.xy;
            if (wide && best.x < FLOW_WIDE_GAIN * gsTopNear.z - FLOW_WIDE_MARGIN)
                flow = gsTopCentre + TopWideOffset(best.y) * texel_size;
            tex2Dstore(stCoarseFlowL4, int2(gid.xy), float4(FRAME_COUNT != 0 ? flow : float2(0.0, 0.0), 0.0, 0.0));
        }
    }
#else
    float4 PS_CoarseTopNear(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
    {
        float2 centre;
        float3 near = CoarseTopPrediction(uv, centre);
        float2 texel_size = rcp(float2(BUFFER_WIDTH, BUFFER_HEIGHT) / exp2(FLOW_TOP_MIP));
        float2 flow = near.xy;
        float least = near.z;
        float refWindow[9];
        ZAD_BuildRef(sCurrLuma, uv, texel_size, FLOW_TOP_MIP, refWindow);
        [loop]
        for (int y = -3; y <= 3; ++y)
        {
            [loop]
            for (int x = -3; x <= 3; ++x)
            {
                float2 candidate = near.xy + float2(x, y) * texel_size;
                float cost = ZAD_Cost(sPrevLuma, uv + candidate, texel_size, FLOW_TOP_MIP, refWindow);
                if ((x != 0 || y != 0) && cost < least)
                {
                    least = cost;
                    flow = candidate;
                }
            }
        }
        return CoarseTopResult(uv, flow);
    }

    float PS_CoarseTopWide(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
    {
        if (FRAME_COUNT == 0) return FLOW_WIDE_NONE;
        float2 tile = floor(floor(pos.xy) / _BABA_FLOW_WIDE_SIDE);
        float2 offset = floor(pos.xy) - tile * _BABA_FLOW_WIDE_SIDE - _BABA_FLOW_WIDE_RADIUS;
        float4 near = tex2Dfetch(sTopNear, int2(tile), 0);
        if (!TopAsksWide(near)) return FLOW_WIDE_NONE;

        float2 top_uv = (tile + 0.5) / tex2Dsize(sTopNear, 0);
        float2 texel_size = rcp(float2(BUFFER_WIDTH, BUFFER_HEIGHT) / exp2(FLOW_TOP_MIP));
        return ZAD_Dense(top_uv, top_uv + offset * texel_size, texel_size, FLOW_TOP_MIP);
    }

    float2 PS_CoarseTopWideRows(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
    {
        int2 p = int2(floor(pos.xy));
        float tile_y = floor(float(p.y) / _BABA_FLOW_WIDE_SIDE);
        float row = float(p.y) - tile_y * _BABA_FLOW_WIDE_SIDE;
        float best_cost = FLOW_WIDE_NONE;
        float best_col = 0.0;
        [unroll]
        for (int c = 0; c < _BABA_FLOW_WIDE_SIDE; c++)
        {
            float cost = tex2Dfetch(sTopWide, int2(p.x * _BABA_FLOW_WIDE_SIDE + c, p.y), 0).r;
            if (cost < best_cost)
            {
                best_cost = cost;
                best_col = c;
            }
        }
        return float2(best_cost, row * _BABA_FLOW_WIDE_SIDE + best_col);
    }

    float2 PS_CoarseFlowL4(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
    {
        if (FRAME_COUNT == 0) return float2(0, 0);
        int2 p = int2(floor(pos.xy));
        float4 near = tex2Dfetch(sTopNear, p, 0);
        if (!TopAsksWide(near))
            return near.xy;

        float2 wide = float2(FLOW_WIDE_NONE, 0.0);
        [unroll]
        for (int r = 0; r < _BABA_FLOW_WIDE_SIDE; r++)
        {
            float2 row = tex2Dfetch(sTopWideRow, int2(p.x, p.y * _BABA_FLOW_WIDE_SIDE + r), 0).xy;
            if (row.x < wide.x)
                wide = row;
        }

        float2 texel_size = rcp(float2(BUFFER_WIDTH, BUFFER_HEIGHT) / exp2(FLOW_TOP_MIP));
        if (wide.x < FLOW_WIDE_GAIN * near.z - FLOW_WIDE_MARGIN)
            return TopWideOffset(wide.y) * texel_size;
        return near.xy;
    }
#endif

#if _BABA_FLOW_COMPUTE
    //=== Frame turn
    static const uint SEED_COLS = 48u;
    static const uint SEED_MAX_ROWS = 40u;
    static const int SEED_REACH = 12;
    static const uint SEED_FOCALS = 5u;
    static const float SEED_FOCAL2[5] = { 1.0, 1.7, 2.9, 4.9, 8.3 };
    static const float SEED_GAIN = 0.7;
    static const float SEED_FLOOR = 0.004;
    static const float SEED_OVERLAP = 0.25;
    static const float SEED_SKIP_GAIN = 0.5;
    static const float SEED_SKIP_CONTRAST = 0.1;
    static const uint SEED_SKIP_CONTRAST_PARTS = 64u;
    static const uint SEED_SKIP_CANDS = 10u;
    static const uint SEED_SKIP_SLICES = 25u;
    static const int SEED_FINE_SIDE = 7;
    static const float SEED_FINE_STEP = 0.25;
    static const uint SEED_FINE_COLS = 64u;
    static const uint SEED_FINE_SLICES = 5u;

    groupshared float gsSeedA[SEED_COLS * SEED_MAX_ROWS];
    groupshared float gsSeedB[SEED_COLS * SEED_MAX_ROWS];
    groupshared float gsSeedCost[256];
    groupshared uint gsSeedOrder[256];
    groupshared float3 gsSeedP[256];
    groupshared float gsSeedOut[4];
    groupshared float gsSeedContrast[SEED_SKIP_CONTRAST_PARTS];

    uint SeedRows() { return clamp(uint(round(float(SEED_COLS) * BUFFER_HEIGHT / BUFFER_WIDTH)), 8u, SEED_MAX_ROWS); }
    uint SeedFineRows() { return clamp(uint(round(float(SEED_FINE_COLS) * BUFFER_HEIGHT / BUFFER_WIDTH)), 8u, SEED_FINE_COLS); }

    float SeedPrev(float u, float v, uint rows)
    {
        float iu = min(floor(u), float(SEED_COLS - 2u)), iv = min(floor(v), float(rows - 2u));
        float fu = u - iu, fv = v - iv;
        uint at = uint(iv) * SEED_COLS + uint(iu);
        return lerp(lerp(gsSeedB[at], gsSeedB[at + 1u], fu), lerp(gsSeedB[at + SEED_COLS], gsSeedB[at + SEED_COLS + 1u], fu), fv);
    }

    float3 SeedTurn(int dx, int dy, float f2, uint step, uint rows, uint phase, float shift)
    {
        float2 cell = FLOW_TURN_NORM / float2(float(SEED_COLS), float(rows));
        float4 r = TurnRotation(float2(float(dx), float(dy)) * cell, f2);
        float f = sqrt(f2);
        float3 s = 0.0;
        [loop]
        for (uint y = 0u; y < rows; y += step)
        {
            [loop]
            for (uint x = 0u; x < SEED_COLS; x += step)
            {
                float2 xc = (float2(float(x), float(y)) + 0.5) * cell - 0.5 * FLOW_TURN_NORM;
                float3 p = TurnApply(r, f, xc);
                float2 at = (p.xy + 0.5 * FLOW_TURN_NORM) / cell - 0.5;
                if (!(p.z > 0.5) || at.x < 0.0 || at.y < 0.0 || at.x > float(SEED_COLS - 1u) || at.y > float(rows - 1u))
                    continue;
                float a = gsSeedA[y * SEED_COLS + x], b = SeedPrev(at.x, at.y, rows);
                s += (phase == 0u) ? float3(a, b, 1.0) : float3(abs(a - b - shift), 0.0, 0.0);
            }
        }
        return s;
    }

    float3 SeedTurnSlice(int dx, int dy, float f2, uint rows, uint phase, float shift, uint slice, uint slices)
    {
        float2 cell = FLOW_TURN_NORM / float2(float(SEED_COLS), float(rows));
        float4 r = TurnRotation(float2(float(dx), float(dy)) * cell, f2);
        float f = sqrt(f2);
        float3 s = 0.0;
        [loop]
        for (uint c = slice; c < SEED_COLS * rows; c += slices)
        {
            uint x = c % SEED_COLS, y = c / SEED_COLS;
            float2 xc = (float2(float(x), float(y)) + 0.5) * cell - 0.5 * FLOW_TURN_NORM;
            float3 p = TurnApply(r, f, xc);
            float2 at = (p.xy + 0.5 * FLOW_TURN_NORM) / cell - 0.5;
            if (!(p.z > 0.5) || at.x < 0.0 || at.y < 0.0 || at.x > float(SEED_COLS - 1u) || at.y > float(rows - 1u))
                continue;
            float a = gsSeedA[c], b = SeedPrev(at.x, at.y, rows);
            s += (phase == 0u) ? float3(a, b, 1.0) : float3(abs(a - b - shift), 0.0, 1.0);
        }
        return s;
    }

    float SeedCost(int dx, int dy, float f2, uint step, uint rows, float need)
    {
        float3 m = 0.0;
        float cost = 1e30, shift = 0.0;
        [loop]
        for (uint phase = 0u; phase < 2u; ++phase)
        {
            float3 s = SeedTurn(dx, dy, f2, step, rows, phase, shift);
            if (phase == 0u)
            {
                m = s;
                if (!(m.z >= need))
                    break;
                shift = (m.x - m.y) / m.z;
            }
            else
                cost = s.x / max(m.z, 1.0);
        }
        return cost;
    }

    float3 SeedFine(float2 h, float f2, uint slice, uint slices, int mip, uint phase, float shift)
    {
        uint fr = SeedFineRows();
        float4 r = TurnRotation(h, f2);
        float f = sqrt(f2);
        float3 s = 0.0;
        [loop]
        for (uint p = slice; p < SEED_FINE_COLS * fr; p += slices)
        {
            float2 uv = (float2(float(p % SEED_FINE_COLS), float(p / SEED_FINE_COLS)) + 0.5) / float2(float(SEED_FINE_COLS), float(fr));
            float2 x = (uv - 0.5) * FLOW_TURN_NORM;
            float3 q = TurnApply(r, f, x);
            float2 at = q.xy / FLOW_TURN_NORM + 0.5;
            if (!(q.z > 0.5) || any(at < 0.0) || any(at > 1.0))
                continue;
            float a = tex2Dlod(sCurrLuma, float4(uv, 0, mip)).r, b = tex2Dlod(sPrevLuma, float4(at, 0, mip)).r;
            s += (phase == 0u) ? float3(a, b, 1.0) : float3(abs(a - b - shift), 0.0, 1.0);
        }
        return s;
    }

    void CS_Seed(uint3 tid : SV_GroupThreadID)
    {
        uint gi = tid.x;
        bool first = FRAME_COUNT == 0;
        uint rows = SeedRows();
        uint cells = SEED_COLS * rows;
        float cell_px = float(BUFFER_WIDTH) / float(SEED_COLS);
        int mip = int(clamp(floor(log2(max(0.5 * cell_px, 1.0))), 0.0, 5.0));
        float2 cell_uv = float2(1.0 / float(SEED_COLS), 1.0 / float(rows));
        [loop]
        for (uint c = gi; c < cells; c += 256u)
        {
            float2 corner = float2(float(c % SEED_COLS), float(c / SEED_COLS)) * cell_uv;
            float a = 0.0, b = 0.0;
            [unroll]
            for (uint t = 0u; t < 4u; ++t)
            {
                float2 uv = corner + (float2(float(t & 1u), float(t >> 1u)) * 0.5 + 0.25) * cell_uv;
                a += tex2Dlod(sCurrLuma, float4(uv, 0, mip)).r;
                b += tex2Dlod(sPrevLuma, float4(uv, 0, mip)).r;
            }
            gsSeedA[c] = 0.25 * a;
            gsSeedB[c] = 0.25 * b;
        }
        if (gi < 32u)
            gsSeedCost[gi] = FlowDepthAt(SparseScreen(gi));
        barrier();
        if (gi == 0u)
        {
            float depth_lo = 1.0, depth_hi = 0.0;
            [loop]
            for (uint d = 0u; d < 32u; ++d)
            {
                depth_lo = min(depth_lo, gsSeedCost[d]);
                depth_hi = max(depth_hi, gsSeedCost[d]);
            }
            tex2Dstore(stFlowHasDepth, int2(0, 0), float4((depth_hi - depth_lo > 1e-5) ? 1.0 : 0.0, 0.0, 0.0, 0.0));
        }
        barrier();

        bool skip = false;
        {
            float2 gp = tex2Dfetch(sGlobalFlow, int2(0, 0), 0).xy;
            int gx = IsInvalidFlow(gp) ? 0 : int(round(gp.x * float(SEED_COLS)));
            int gy = IsInvalidFlow(gp) ? 0 : int(round(gp.y * float(rows)));
            uint cand = gi % SEED_SKIP_CANDS, slice = gi / SEED_SKIP_CANDS;
            bool mine = gi < SEED_SKIP_CANDS * SEED_SKIP_SLICES;
            int sx = (cand == 0u) ? 0 : gx + int((cand - 1u) % 3u) - 1;
            int sy = (cand == 0u) ? 0 : gy + int((cand - 1u) / 3u) - 1;
            float f2s = SEED_FOCAL2[SEED_FOCALS / 2u];
            float sh = 0.0;
            [loop]
            for (uint phase = 0u; phase < 2u; ++phase)
            {
                if (phase == 1u)
                {
                    float3 tot = 0.0, r0 = 0.0;
                    [loop]
                    for (uint q = 0u; q < SEED_SKIP_SLICES; ++q)
                    {
                        tot += gsSeedP[q * SEED_SKIP_CANDS + cand];
                        r0 += gsSeedP[q * SEED_SKIP_CANDS];
                    }
                    sh = (tot.z > 0.0) ? (tot.x - tot.y) / tot.z : 0.0;
                    if (gi < SEED_SKIP_CONTRAST_PARTS)
                    {
                        float2 m = (r0.z > 0.0) ? r0.xy / r0.z : float2(0.0, 0.0);
                        float con = 0.0;
                        [loop]
                        for (uint c2 = gi; c2 < cells; c2 += SEED_SKIP_CONTRAST_PARTS)
                            con += abs(gsSeedA[c2] - m.x) + abs(gsSeedB[c2] - m.y);
                        gsSeedContrast[gi] = con;
                    }
                }
                barrier();
                float3 part = 0.0;
                if (mine)
                    part = SeedTurnSlice(sx, sy, f2s, rows, phase, sh, slice, SEED_SKIP_SLICES);
                gsSeedP[gi] = part;
                barrier();
            }
            if (gi < SEED_SKIP_CANDS)
            {
                float3 tot = 0.0;
                [loop]
                for (uint q2 = 0u; q2 < SEED_SKIP_SLICES; ++q2)
                    tot += gsSeedP[q2 * SEED_SKIP_CANDS + gi];
                gsSeedCost[gi] = (tot.z >= SEED_OVERLAP * float(cells)) ? tot.x / tot.z : 1e30;
            }
            barrier();
            if (gi == 0u)
            {
                float near_prev = 1e30;
                [loop]
                for (uint j = 1u; j < SEED_SKIP_CANDS; ++j)
                    near_prev = min(near_prev, gsSeedCost[j]);
                float rest = gsSeedCost[0];
                float con = 0.0;
                [loop]
                for (uint p = 0u; p < SEED_SKIP_CONTRAST_PARTS; ++p)
                    con += gsSeedContrast[p];
                con *= 0.5 / float(cells);
                gsSeedOut[0] = (first || !(rest < 1e29) || rest <= SEED_FLOOR || rest < SEED_SKIP_CONTRAST * con ||
                                near_prev < SEED_SKIP_GAIN * rest) ? 1.0 : 0.0;
            }
            barrier();
            skip = gsSeedOut[0] > 0.5;
            barrier();
        }

        int reach_y = int(rows / 4u);
        int wide_x = 2 * SEED_REACH + 1, wide_y = 2 * reach_y + 1;
        float coarse_need = SEED_OVERLAP * float((SEED_COLS / 2u) * ((rows + 1u) / 2u));
        float f2_mid = SEED_FOCAL2[SEED_FOCALS / 2u];
        float best = 1e30;
        uint order = 0xffffffffu;
        uint coarse_n = skip ? 0u : uint(wide_x * wide_y);
        [loop]
        for (uint k = gi; k < coarse_n; k += 256u)
        {
            int dx = 2 * (int(k % uint(wide_x)) - SEED_REACH), dy = 2 * (int(k / uint(wide_x)) - reach_y);
            float cost = SeedCost(dx, dy, f2_mid, 2u, rows, coarse_need);
            uint o = uint(dx * dx + dy * dy) * 1024u + k;
            if (cost < 1e29 && (cost < best || (cost == best && o < order)))
            {
                best = cost;
                order = o;
            }
        }
        gsSeedCost[gi] = best;
        gsSeedOrder[gi] = order;
        barrier();
        [loop]
        for (uint span = 128u; span > 0u; span >>= 1u)
        {
            if (gi < span)
            {
                float c2 = gsSeedCost[gi + span];
                uint o2 = gsSeedOrder[gi + span];
                if (c2 < gsSeedCost[gi] || (c2 == gsSeedCost[gi] && o2 < gsSeedOrder[gi]))
                {
                    gsSeedCost[gi] = c2;
                    gsSeedOrder[gi] = o2;
                }
            }
            barrier();
        }
        uint won = gsSeedOrder[0] & 1023u;
        bool found = gsSeedOrder[0] != 0xffffffffu;
        int cx = found ? 2 * (int(won % uint(wide_x)) - SEED_REACH) : 0;
        int cy = found ? 2 * (int(won / uint(wide_x)) - reach_y) : 0;
        barrier();

        uint kCand = 25u * SEED_FOCALS;
        float fine_need = SEED_OVERLAP * float(cells);
        uint ci = min(gi, kCand);
        int fx = (ci < kCand) ? cx + int(ci % 25u % 5u) - 2 : 0;
        int fy = (ci < kCand) ? cy + int(ci % 25u / 5u) - 2 : 0;
        float f2 = SEED_FOCAL2[(ci < kCand) ? ci / 25u : SEED_FOCALS / 2u];
        float cand_cost = 1e30;
        if (!skip && gi <= kCand)
            cand_cost = SeedCost(fx, fy, f2, 1u, rows, fine_need);
        gsSeedCost[gi] = cand_cost;
        barrier();
        if (gi == 0u)
        {
            uint at = 12u + 25u * (SEED_FOCALS / 2u);
            [loop]
            for (uint i = 0u; i < kCand; ++i)
            {
                int ox = int(i % 25u % 5u) - 2, oy = int(i % 25u / 5u) - 2, of = int(i / 25u) - int(SEED_FOCALS / 2u);
                int ax = int(at % 25u % 5u) - 2, ay = int(at % 25u / 5u) - 2, af = int(at / 25u) - int(SEED_FOCALS / 2u);
                int on = (ox * ox + oy * oy) * 16 + of * of, an = (ax * ax + ay * ay) * 16 + af * af;
                if (gsSeedCost[i] < gsSeedCost[at] || (gsSeedCost[i] == gsSeedCost[at] && on < an))
                    at = i;
            }
            float2 sub = 0.0;
            uint ux = at % 25u % 5u, uy = at % 25u / 5u;
            float c0 = gsSeedCost[at];
            if (ux >= 1u && ux <= 3u)
            {
                float l = gsSeedCost[at - 1u], r = gsSeedCost[at + 1u], d = l + r - 2.0 * c0;
                if (d > 1e-9 && l < 1e29 && r < 1e29)
                    sub.x = clamp((l - r) / (2.0 * d), -0.5, 0.5);
            }
            if (uy >= 1u && uy <= 3u)
            {
                float u = gsSeedCost[at - 5u], v = gsSeedCost[at + 5u], d = u + v - 2.0 * c0;
                if (d > 1e-9 && u < 1e29 && v < 1e29)
                    sub.y = clamp((u - v) / (2.0 * d), -0.5, 0.5);
            }
            float rest = gsSeedCost[kCand];
            bool use = !skip && !first && found && c0 < 1e29 && rest < 1e29 && rest > SEED_FLOOR && c0 < SEED_GAIN * rest;
            gsSeedOut[0] = float(cx + int(ux) - 2) + sub.x;
            gsSeedOut[1] = float(cy + int(uy) - 2) + sub.y;
            gsSeedOut[2] = skip ? f2_mid : SEED_FOCAL2[at / 25u];
            gsSeedOut[3] = use ? 1.0 : 0.0;
        }
        barrier();

        float2 cell = FLOW_TURN_NORM / float2(float(SEED_COLS), float(rows));
        float2 h2 = float2(gsSeedOut[0], gsSeedOut[1]) * cell;
        float f2b = gsSeedOut[2];
        bool on = gsSeedOut[3] > 0.5;
        float step = SEED_FINE_STEP * cell.x;
        int fmip = int(clamp(floor(log2(max(step * 0.5 * BUFFER_HEIGHT, 1.0))), 0.0, 5.0));
        uint fc = gi / SEED_FINE_SLICES, fs = gi % SEED_FINE_SLICES;
        uint kFine = uint(SEED_FINE_SIDE * SEED_FINE_SIDE);
        bool fmine = on && fc < kFine;
        float2 hf = h2 + float2(float(int(fc % uint(SEED_FINE_SIDE)) - SEED_FINE_SIDE / 2),
                                float(int(fc / uint(SEED_FINE_SIDE)) - SEED_FINE_SIDE / 2)) * step;
        float fshift = 0.0;
        [loop]
        for (uint fphase = 0u; fphase < 2u; ++fphase)
        {
            if (fphase == 1u)
            {
                float3 total = 0.0;
                [loop]
                for (uint q3 = 0u; q3 < SEED_FINE_SLICES; ++q3)
                    total += gsSeedP[(fc < kFine ? fc : kFine - 1u) * SEED_FINE_SLICES + q3];
                fshift = (total.z > 0.0) ? (total.x - total.y) / total.z : 0.0;
            }
            barrier();
            float3 part2 = 0.0;
            if (fmine)
                part2 = SeedFine(hf, f2b, fs, SEED_FINE_SLICES, fmip, fphase, fshift);
            gsSeedP[gi] = part2;
            barrier();
        }
        if (gi < kFine)
        {
            float3 total = 0.0;
            [loop]
            for (uint q4 = 0u; q4 < SEED_FINE_SLICES; ++q4)
                total += gsSeedP[gi * SEED_FINE_SLICES + q4];
            gsSeedCost[gi] = (total.z >= SEED_OVERLAP * float(SEED_FINE_COLS * SeedFineRows())) ? total.x / max(total.z, 1.0) : 1e30;
        }
        barrier();
        if (gi == 0u)
        {
            uint fat = kFine / 2u;
            [loop]
            for (uint i4 = 0u; i4 < kFine; ++i4)
            {
                int ox = int(i4 % uint(SEED_FINE_SIDE)) - SEED_FINE_SIDE / 2, oy = int(i4 / uint(SEED_FINE_SIDE)) - SEED_FINE_SIDE / 2;
                int ax = int(fat % uint(SEED_FINE_SIDE)) - SEED_FINE_SIDE / 2, ay = int(fat / uint(SEED_FINE_SIDE)) - SEED_FINE_SIDE / 2;
                if (gsSeedCost[i4] < gsSeedCost[fat] || (gsSeedCost[i4] == gsSeedCost[fat] && ox * ox + oy * oy < ax * ax + ay * ay))
                    fat = i4;
            }
            float2 fsub = 0.0;
            uint fx3 = fat % uint(SEED_FINE_SIDE), fy3 = fat / uint(SEED_FINE_SIDE);
            if (fx3 >= 1u && fx3 + 1u < uint(SEED_FINE_SIDE))
            {
                float l = gsSeedCost[fat - 1u], r = gsSeedCost[fat + 1u], d = l + r - 2.0 * gsSeedCost[fat];
                if (d > 1e-9 && l < 1e29 && r < 1e29)
                    fsub.x = clamp((l - r) / (2.0 * d), -0.5, 0.5);
            }
            if (fy3 >= 1u && fy3 + 1u < uint(SEED_FINE_SIDE))
            {
                float u = gsSeedCost[fat - uint(SEED_FINE_SIDE)], v = gsSeedCost[fat + uint(SEED_FINE_SIDE)], d = u + v - 2.0 * gsSeedCost[fat];
                if (d > 1e-9 && u < 1e29 && v < 1e29)
                    fsub.y = clamp((u - v) / (2.0 * d), -0.5, 0.5);
            }
            bool refined = on && gsSeedCost[fat] < 1e29;
            float2 h_out = refined ? h2 + (float2(float(int(fx3) - SEED_FINE_SIDE / 2), float(int(fy3) - SEED_FINE_SIDE / 2)) + fsub) * step : h2;
            tex2Dstore(stFlowSeed, int2(0, 0), float4(on ? h_out / FLOW_TURN_NORM : float2(0.0, 0.0), 0.0, 0.0));
            tex2Dstore(stFlowSeed, int2(1, 0), float4(on ? 1.0 : 0.0, f2b, 0.0, 0.0));
        }
    }
#endif

    void FlowVS(uint id, float level, out float4 pos, out float3 uv_level)
    {
        float2 uv;
        PostProcessVS(id, pos, uv);
        uv_level = float3(uv, level);
    }
    void VS_FlowL3(in uint id : SV_VertexID, out float4 pos : SV_Position, out float3 uv_level : TEXCOORD) { FlowVS(id, 4.0, pos, uv_level); }
    void VS_FlowL2(in uint id : SV_VertexID, out float4 pos : SV_Position, out float3 uv_level : TEXCOORD) { FlowVS(id, 3.0, pos, uv_level); }
    void VS_FlowL1(in uint id : SV_VertexID, out float4 pos : SV_Position, out float3 uv_level : TEXCOORD) { FlowVS(id, 2.0, pos, uv_level); }
    void VS_FlowL0(in uint id : SV_VertexID, out float4 pos : SV_Position, out float3 uv_level : TEXCOORD) { FlowVS(id, 1.0, pos, uv_level); }
    void VS_FlowDense(in uint id : SV_VertexID, out float4 pos : SV_Position, out float3 uv_level : TEXCOORD) { FlowVS(id, 0.0, pos, uv_level); }

#if __RENDERER__ < 0xa000
    float2 PS_FlowL3(float4 pos : SV_Position, float3 uv_level : TEXCOORD) : SV_Target { return ComputeFlow(uv_level.xy, 4); }
    float2 PS_FlowL2(float4 pos : SV_Position, float3 uv_level : TEXCOORD) : SV_Target { return ComputeFlow(uv_level.xy, 3); }
    float2 PS_FlowL1(float4 pos : SV_Position, float3 uv_level : TEXCOORD) : SV_Target { return ComputeFlow(uv_level.xy, 2); }
    float2 PS_FlowL0(float4 pos : SV_Position, float3 uv_level : TEXCOORD) : SV_Target { return ComputeFlow(uv_level.xy, 1); }
    float2 PS_FlowDense(float4 pos : SV_Position, float3 uv_level : TEXCOORD) : SV_Target { return ComputeFlow(uv_level.xy, 0); }
#else
    float2 PS_FlowEven(float4 pos : SV_Position, float3 uv_level : TEXCOORD) : SV_Target
    {
        int level = int(uv_level.z + 0.5);
        float2 taps[25], inside[9], source_size, inner;
        bool inward = SourceInner(uv_level.xy, level, source_size, inner);
        [branch]
        if (level == 0) SourceTaps(sCoarseFlowL0_A, uv_level.xy, inner, inward, taps, inside);
        else if (level == 2) SourceTaps(sCoarseFlowL2_A, uv_level.xy, inner, inward, taps, inside);
        else SourceTaps(sCoarseFlowL4, uv_level.xy, inner, inward, taps, inside);
        return ComputeFlow(uv_level.xy, level, taps, inside);
    }

    float2 PS_FlowOdd(float4 pos : SV_Position, float3 uv_level : TEXCOORD) : SV_Target
    {
        int level = int(uv_level.z + 0.5);
        float2 taps[25], inside[9], source_size, inner;
        bool inward = SourceInner(uv_level.xy, level, source_size, inner);
        [branch]
        if (level == 1) SourceTaps(sCoarseFlowL1_A, uv_level.xy, inner, inward, taps, inside);
        else SourceTaps(sCoarseFlowL3_A, uv_level.xy, inner, inward, taps, inside);
        return ComputeFlow(uv_level.xy, level, taps, inside);
    }
    #define PS_FlowL3 PS_FlowEven
    #define PS_FlowL2 PS_FlowOdd
    #define PS_FlowL1 PS_FlowEven
    #define PS_FlowL0 PS_FlowOdd
    #define PS_FlowDense PS_FlowEven
#endif

#if !_BABA_FLOW_COMPUTE
#if __RENDERER__ < 0xa000
    float2 GlobalFlowSample(int i, out float depth)
    {
        float2 at = SparseScreen(i);
        depth = FlowDepthAt(at);
        return GetLod(sCoarseFlowL0_B, at).xy;
    }

    float2 GlobalFlowMedian()
    {
        float depth_lo = 1.0, depth_hi = 0.0;
        [loop]
        for (int d = 0; d < 32; d++)
        {
            float depth;
            float2 flow = GlobalFlowSample(d, depth);
            depth_lo = min(depth_lo, depth);
            depth_hi = max(depth_hi, depth);
        }
        float sky = (depth_hi - depth_lo > 1e-5) ? 0.999 : 2.0;
        uint count = 0;
        [loop]
        for (int i = 0; i < 32; i++)
        {
            float depth;
            float2 flow = GlobalFlowSample(i, depth);
            if (depth < sky && !IsNaN2(flow))
                count++;
        }

        float2 median = 0.0;
        if (count >= 3u)
        {
            uint mid = count / 2u;
            [loop]
            for (int a = 0; a < 32; a++)
            {
                float depth_a;
                float2 fa = GlobalFlowSample(a, depth_a);
                if (!(depth_a < sky) || IsNaN2(fa))
                    continue;
                uint2 rank = 0;
                [loop]
                for (int b = 0; b < 32; b++)
                {
                    float depth_b;
                    float2 fb = GlobalFlowSample(b, depth_b);
                    if (!(depth_b < sky) || IsNaN2(fb))
                        continue;
                    rank.x += (fb.x < fa.x || (fb.x == fa.x && b < a)) ? 1u : 0u;
                    rank.y += (fb.y < fa.y || (fb.y == fa.y && b < a)) ? 1u : 0u;
                }
                median.x = (rank.x == mid) ? fa.x : median.x;
                median.y = (rank.y == mid) ? fa.y : median.y;
            }
        }
        return median;
    }
#else
    float2 GlobalFlowMedian()
    {
        float x_values[32], y_values[32];
        float depths[32];
        uint count = 0;
        float depth_lo = 1.0, depth_hi = 0.0;

        [loop]
        for(int d = 0; d < 32; d++)
        {
            depths[d] = FlowDepthAt(SparseScreen(d));
            depth_lo = min(depth_lo, depths[d]);
            depth_hi = max(depth_hi, depths[d]);
        }

        float sky = (depth_hi - depth_lo > 1e-5) ? 0.999 : 2.0;

        [loop]
        for(int i = 0; i < 32; i++)
        {
            float2 flow = Median(sCoarseFlowL0_A, SparseScreen(i));
            if(depths[i] < sky && !IsNaN2(flow))
            {
                x_values[count] = flow.x;
                y_values[count] = flow.y;
                count++;
            }
        }
        float2 median = 0.0;
        if(count >= 3u)
        {
            uint mid = count / 2u;
            [loop]
            for(int k = 0; k < 32; k++)
            {
                if(k > mid) break;
                [loop]
                for(int j = 0; j < 32; j++)
                {
                    if(j >= count - 1 - k) break;
                    if(x_values[j] > x_values[j+1])
                    {
                        float tmp = x_values[j];
                        x_values[j] = x_values[j+1];
                        x_values[j+1] = tmp;
                    }
                    if(y_values[j] > y_values[j+1])
                    {
                        float tmp = y_values[j];
                        y_values[j] = y_values[j+1];
                        y_values[j+1] = tmp;
                    }
                }
            }
            median = float2(x_values[mid], y_values[mid]);
        }
        return median;
    }
#endif

    void PS_GlobalFlow(float4 pos : SV_Position, float2 uv : TEXCOORD,
                       out float2 flow : SV_Target0, out float textured : SV_Target1)
    {
        flow = GlobalFlowMedian();
        textured = TEXTURED_NORMALS > 0 ? 1.0 : 0.0;
    }

    void PS_ExportFlow(float4 pos : SV_Position, float2 uv : TEXCOORD,
                       out float2 flow : SV_Target0, out float2 confidence : SV_Target1)
    {
        float2 f = GetLod(sFinalFlow, uv).xy;
        flow = IsInvalidFlow(f) ? 0.0 : f;

        float2 c = GetLod(sConfidence, uv).rg;
        confidence.x = IsNaN1(c.x) ? 0.0 : saturate(c.x);
        confidence.y = IsNaN1(c.y) ? 0.0 : saturate(c.y);
    }

    void PS_PublishFlow(float4 pos : SV_Position, float2 uv : TEXCOORD,
                        out float2 flow : SV_Target0, out float confidence : SV_Target1)
    {
        float2 f = GetLod(sFinalFlow, uv).xy;
        float2 g = tex2Dfetch(sGlobalFlow, int2(0, 0), 0).xy;
        g = IsInvalidFlow(g) ? 0.0 : g;
        float guard = GetLod(sConfidence, uv).b;
        guard = IsNaN1(guard) ? 0.0 : saturate(guard);
        flow = !IsInvalidFlow(f) ? lerp(f, g, guard) : g;

        float c = GetLod(sConfidence, uv).r;
        confidence = IsNaN1(c) ? 0.0 : saturate(c);
    }
#endif

#if __RENDERER__ < 0xa000
    float2 PS_SpatialFilterL3(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Median(sCoarseFlowL3_A, uv); }
    float2 PS_SpatialFilterL2(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Median(sCoarseFlowL2_A, uv); }
    float2 PS_SpatialFilterL1(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Median(sCoarseFlowL1_A, uv); }
    float2 PS_SpatialFilterL0(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Median(sCoarseFlowL0_A, uv); }
#endif

    float2 PS_SmoothFlow(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
    {
        return RefineFlow(sDenseFlow_M, uv, rcp(tex2Dsize(sDenseFlow_M, 0)));
    }

#if _BABA_FLOW_COMPUTE
    #define _BABA_REFINE_TILE (8 + 2 * 2)
    groupshared float2 gsRefFlow[_BABA_REFINE_TILE * _BABA_REFINE_TILE];
    groupshared float gsRefLuma[_BABA_REFINE_TILE * _BABA_REFINE_TILE];
    groupshared float gsRefDepth[_BABA_REFINE_TILE * _BABA_REFINE_TILE];
    groupshared float gsRefConf[_BABA_REFINE_TILE * _BABA_REFINE_TILE];
#endif

    static const float CONFIDENCE_ALPHA_RISE = 0.15;
    static const float CONFIDENCE_ALPHA_FALL = 0.60;
    static const float CONFIDENCE_FALL_DEADBAND = 0.08;

    //=== Flicker guard
    static const float FLICKER_JUMP_LO = 0.15;
    static const float FLICKER_JUMP_HI = 0.5;
    static const float FLICKER_SHARE_LO = 0.3;
    static const float FLICKER_SHARE_HI = 0.7;
    static const float FLICKER_RATE = 0.4;
    static const float FLICKER_TEX_LO = 0.45;
    static const float FLICKER_TEX_HI = 0.75;
    static const float FLICKER_FLAT_LO = 0.15;
    static const float FLICKER_FLAT_HI = 0.4;
    static const float FLICKER_FLAT_CONTRAST_LO = 0.02;
    static const float FLICKER_FLAT_CONTRAST_HI = 0.08;

    float2 FlickerGuard(float2 uv, float2 flow)
    {
        float2 prev_uv = uv + flow;
        bool tracked = FRAME_COUNT > 1 && !IsInvalidFlow(flow);
        float jump = 0.0, history = 0.0;
        if (tracked && !IsOOB(prev_uv))
        {
            float2 prev = GetLod(sPrevFrameFlow, prev_uv).xy;
            if (!IsInvalidFlow(prev))
            {
                float2 px = float2(BUFFER_WIDTH, BUFFER_HEIGHT);
                float change = length((flow - prev) * px);
                float size = max(max(length(flow * px), length(prev * px)), 1e-3);
                jump = smoothstep(FLICKER_JUMP_LO, FLICKER_JUMP_HI, change) *
                    smoothstep(FLICKER_SHARE_LO, FLICKER_SHARE_HI, change / size);
            }
            history = GetLod(sPrevConfidence, prev_uv).g;
            history = IsNaN1(history) ? 0.0 : saturate(history);
        }
        float jumpy = saturate(lerp(history, jump, FLICKER_RATE));
        float flat = 1.0 - smoothstep(FLICKER_FLAT_CONTRAST_LO, FLICKER_FLAT_CONTRAST_HI,
            LocalContrast(uv, rcp(tex2Dsize(sDenseFlow_A, 0)), 2));
        float guard = lerp(smoothstep(FLICKER_TEX_LO, FLICKER_TEX_HI, jumpy),
            smoothstep(FLICKER_FLAT_LO, FLICKER_FLAT_HI, jumpy), flat);
        return tracked ? float2(jumpy, guard) : 0.0;
    }

    float MatchConfidence(float2 uv, float2 flow, float2 prev_uv, float photometric_gate, float luma_error)
    {
        float subpixel_threshold = length(rcp(float2(BUFFER_WIDTH, BUFFER_HEIGHT)));
        float flow_magnitude = length(flow);

        float current_confidence = photometric_gate;
        float2 destination_flow = flow;
        if (flow_magnitude > subpixel_threshold)
        {
            destination_flow = Median(sDenseFlow_A, prev_uv);
            float2 flow_difference = flow - destination_flow;
            float error = length(flow_difference);
            float normalized_error = error / flow_magnitude;
            float motion_penalty = flow_magnitude / subpixel_threshold;

            float length_confidence = rcp(motion_penalty * 0.05 + 1.0);
            float consistency_confidence = rcp(normalized_error + 1.0);
            float photometric_confidence = exp(-luma_error * 5.0) * photometric_gate;

            current_confidence = consistency_confidence * length_confidence * photometric_confidence;
        }

        current_confidence = saturate(current_confidence);

        float structure = smoothstep(0.020, 0.080,
            LocalContrast(uv, rcp(tex2Dsize(sDenseFlow_A, 0)), 2));
        float claim = saturate(flow_magnitude / (4.0 * subpixel_threshold));
        current_confidence *= lerp(1.0, structure, claim);

        float history = GetLod(sPrevConfidence, prev_uv).r;
        if (FRAME_COUNT > 1 && !IsNaN1(history))
        {
            history = saturate(history);
            float alpha = (current_confidence < history - CONFIDENCE_FALL_DEADBAND) ?
                CONFIDENCE_ALPHA_FALL : CONFIDENCE_ALPHA_RISE;
            current_confidence = saturate(lerp(history, current_confidence, alpha));
        }
        return IsInvalidFlow(destination_flow) ? 0.0 : current_confidence;
    }

    float4 FlowConfidence(float2 uv, float2 flow)
    {
        float confidence = 0.0;
        float2 prev_uv = uv + flow;
        if (FRAME_COUNT != 0 && !IsInvalidFlow(flow) && !IsOOB(prev_uv))
        {
            float curr_luma = tex2Dlod(sCurrLuma, float4(uv, 0, 2)).r;
            float prev_luma = tex2Dlod(sPrevLuma, float4(prev_uv, 0, 2)).r;
            float luma_error = abs(curr_luma - prev_luma);
            float photometric_gate = 1.0 - smoothstep(0.10, 0.22, luma_error);
            if (photometric_gate > 0.0)
                confidence = MatchConfidence(uv, flow, prev_uv, photometric_gate, luma_error);
        }
        return float4(confidence, FlickerGuard(uv, flow), 0.0);
    }

    void PS_MedianConfidence(float4 pos : SV_Position, float2 uv : TEXCOORD,
                             out float2 flow : SV_Target0, out float4 confidence : SV_Target1)
    {
        flow = Median(sDenseFlow_A, uv);
        confidence = FlowConfidence(uv, flow);
    }

#if _BABA_FLOW_COMPUTE
    //-------------------|
    // :: Camera Model ::|
    //-------------------|
#if RESHADE_DEPTH_INPUT_IS_LOGARITHMIC
    #define _BABA_MODEL_HAS_DEPTH 0
#else
    #define _BABA_MODEL_HAS_DEPTH 1
#endif

    static const float MODEL_GUARD_PX_LO = 0.3;
    static const float MODEL_GUARD_PX_HI = 0.6;
    static const float MODEL_HELD_LO = 0.15;
    static const float MODEL_HELD_HI = 0.3;
    static const float MODEL_HUD_CAMERA_PX = 1.0;
    static const float MODEL_HUD_PX = 0.25;
    static const float MODEL_LINE_TOL = 1.0;
    static const float MODEL_TEX_TOL = 0.5;
    static const float MODEL_NEAR_LO = 0.6;
    static const float MODEL_NEAR_HI = 0.85;
    static const float MODEL_FAR_RHO = 1e-6;
    static const float MODEL_FAR_WEIGHT = 0.02;
    static const float MODEL_LINE_NOISE = 0.6;
    static const float MODEL_TEX_NOISE = 0.15;
    static const int MODEL_SURFACE_REACH = 8;
    static const float MODEL_SURFACE_AGREE_LO = 0.80;
    static const float MODEL_SURFACE_AGREE_HI = 0.92;
    static const float ARB_FLOOR_LO = 0.004;
    static const float ARB_FLOOR_HI = 0.008;
    static const float ARB_RATIO_LO = 1.6;
    static const float ARB_RATIO_HI = 2.6;
    static const float ARB_LINE_LO = 0.55;
    static const float ARB_LINE_HI = 0.75;
    static const float ARB_STRUCT_LO = 0.60;
    static const float ARB_STRUCT_HI = 0.80;
    static const float ARB_NOISE = 3e-4;
    static const float ARB_MAX_PX = 3.0;
    static const float ARB_MAX_PX_HI = 4.5;
    static const float MODEL_PHOTO_GRAD = 0.002;
    static const float MODEL_TEXTURE_SHARE = 0.008;
    static const float MODEL_EXTRA_PHOTO_TAKE = 0.5;
    static const float MODEL_PHOTO_SIGMA = 4.0;
    static const float MODEL_WARM_AGREE = 0.75;
    static const float MODEL_WARM_SPLIT = 0.5;
    static const float MODEL_WARM_SHARP = 0.88;
    static const float MODEL_STRUCT_FLOOR = 2e-5;
    static const float MODEL_COLD_SIGMA[4] = { 24.0, 8.0, 3.0, 1.5 };
    static const float MODEL_COLD_SPREAD = 1.0;
    static const float MODEL_WIDE_AGREE = 3.0;
    static const float MODEL_WIDE_SHARE = 0.85;
    static const float MODEL_PUBLISH_SNAP_PX = 0.35;
    static const uint MODEL_PUBLISHED_FITS = 2u;

    static const float MODEL_NORM_X = 2.0 * BUFFER_WIDTH / BUFFER_HEIGHT;
    static const float2 MODEL_NORM = float2(MODEL_NORM_X, 2.0);
    static const float MODEL_PX_PER_UNIT = 0.5 * BUFFER_HEIGHT;
    static const float2 MODEL_Q_SIZE = float2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H);

    float2 ModelNorm(float2 uv) { return (uv - 0.5) * MODEL_NORM; }

    bool IsNaN4(float4 v) { return IsNaN2(v.xy) || IsNaN2(v.zw); }

    float LineLike(float4 st) { return smoothstep(0.35, 0.6, st.y); }

    float CameraFastRamp(float2 g)
    {
        return IsInvalidFlow(g) ? 0.0 :
            smoothstep(FLOW_FAST_PIXELS - 2.0, FLOW_FAST_PIXELS + 2.0, length(g * bb::ScreenSize));
    }

    float CameraPx(float2 global_flow)
    {
        return IsInvalidFlow(global_flow) ? 0.0 : length(global_flow * bb::ScreenSize);
    }

    float FitCalm(float guard, float camera_px)
    {
        return IsNaN1(guard) ? 1.0 :
            1.0 - saturate(guard) * (1.0 - smoothstep(MODEL_GUARD_PX_LO, MODEL_GUARD_PX_HI, camera_px));
    }

    float ModelDepthRhoAt(float2 uv)
    {
#if _BABA_MODEL_HAS_DEPTH
        return FlowRho(tex2Dlod(sFlowDepthPoint, float4(uv, 0, 0)).r);
#else
        return 0.0;
#endif
    }

    bool ModelDepthOn()
    {
#if _BABA_MODEL_HAS_DEPTH
        return tex2Dfetch(sFlowHasDepth, int2(0, 0), 0).r > 0.5;
#else
        return false;
#endif
    }

    bool DfmCarried()
    {
        float stamp = tex2Dfetch(sDfmEpi, int2(3, 0), 0).x;
        return FRAME_COUNT > 1 && stamp == ModelFrameStamp(FRAME_COUNT - 1);
    }

    bool DfmReadNow() { return tex2Dfetch(sDfmEpi, int2(3, 0), 0).y > 1.5; }

    uint ModelDepthMode()
    {
#if _BABA_MODEL_HAS_DEPTH
        uint mode = 0u;
        if (ModelDepthOn())
            mode = 1u;
        else if (DfmCarried())
            mode = 2u;
        return mode;
#else
        return 0u;
#endif
    }

    float ModelRhoAt(float2 uv, uint mode)
    {
        float rho = 0.0;
        if (mode == 1u)
            rho = ModelDepthRhoAt(uv);
        else if (mode == 2u)
            rho = 1.0 - tex2Dlod(sDfmDepthPoint, float4(uv, 0, 0)).r;
        return rho;
    }

    float ModelRhoNear(float rho, bool depth_on)
    {
        return depth_on ? smoothstep(MODEL_NEAR_LO, MODEL_NEAR_HI, rho) : 0.0;
    }

    bool ModelRhoFar(float rho, bool depth_on)
    {
        return depth_on && rho < MODEL_FAR_RHO;
    }

    float2 ModelAt(float th[11], float2 x, float rho)
    {
        float den = th[6] * x.x + th[7] * x.y + 1.0 + th[10] * rho;
        float2 moved = float2(th[0] * x.x + th[1] * x.y + th[2] + th[8] * rho,
                              th[3] * x.x + th[4] * x.y + th[5] + th[9] * rho) / max(den, 0.25);
        return (den > 0.25) ? moved : x;
    }

    float ModelDen(float th[11], float2 x, float rho)
    {
        float dd = th[6] * x.x + th[7] * x.y + 1.0 + th[10] * rho;
        return (dd > 0.25) ? dd : 1.0;
    }

    float ModelColdSigma(uint step, float2 g_px)
    {
        float s0 = max(MODEL_COLD_SIGMA[0], MODEL_COLD_SPREAD * length(g_px) / MODEL_TEX_TOL);
        float sigma = MODEL_COLD_SIGMA[3];
        if (step < 3u)
            sigma = max(MODEL_COLD_SIGMA[step], s0 / ((step == 0u) ? 1.0 : ((step == 1u) ? 3.0 : 9.0)));
        return sigma;
    }

    float ModelColdStart(uint k, float2 g)
    {
        float h13 = g.x * MODEL_NORM_X, h23 = g.y * 2.0;
        float v = (k == 0u || k == 4u) ? 1.0 : 0.0;
        if (k == 2u)
            v = h13;
        else if (k == 5u)
            v = h23;
        else if (k == 6u)
            v = -h13 / FLOW_TURN_FOCAL2;
        else if (k == 7u)
            v = -h23 / FLOW_TURN_FOCAL2;
        return v;
    }

    float ThetaAt(int x, int y) { return tex2Dfetch(sTheta, int2(x, y), 0).r; }
    float ThetaPubAt(int x, int y) { return tex2Dfetch(sThetaPub, int2(x, y), 0).r; }

    bool ModelCold(uint iter, float carried_flag, float valid, float inlier, bool host_cold)
    {
        bool first_cold = host_cold || !(valid > 0.5) || !(inlier > 0.35);
        return (iter != 0u) ? (carried_flag > 0.5) : first_cold;
    }

    float ModelSupport()
    {
        float valid = ThetaPubAt(0, 1);
        float inlier = ThetaPubAt(1, 1);
        float weight = ThetaPubAt(2, 1);
        float textured = ThetaPubAt(5, 1) / (MODEL_Q_SIZE.x * MODEL_Q_SIZE.y);
        bool usable = valid > 0.5 && !IsNaN1(inlier) && !IsNaN1(weight) && !IsNaN1(textured);
        float support = smoothstep(0.35, 0.55, inlier) * smoothstep(200.0, 400.0, weight) *
            smoothstep(MODEL_TEXTURE_SHARE, 2.0 * MODEL_TEXTURE_SHARE, textured);
        return usable ? support : 0.0;
    }

    float ModelHeld()
    {
        float inlier = ThetaPubAt(1, 1);
        return (ThetaPubAt(0, 1) > 0.5 && !IsNaN1(inlier)) ? smoothstep(MODEL_HELD_LO, MODEL_HELD_HI, inlier) : 0.0;
    }

    float ModelQuality()
    {
        float at_rest = ThetaPubAt(6, 1);
        return ModelSupport() * (1.0 - smoothstep(0.7, 0.85, IsNaN1(at_rest) ? 0.0 : at_rest));
    }

    //=== Structure
    void TensorsOf(float2 L[81], out float3 fine, out float3 coarse)
    {
        float2 sxx = 0.0, sxy = 0.0, syy = 0.0;
        float wsum = 0.0;
        [unroll]
        for (int j = 1; j < 8; ++j)
        {
            [unroll]
            for (int i = 1 + (j + 1) % 2; i < 8; i += 2)
            {
                float2 gx = 0.5 * (L[j * 9 + i + 1] - L[j * 9 + i - 1]);
                float2 gy = 0.5 * (L[(j + 1) * 9 + i] - L[(j - 1) * 9 + i]);
                float w = exp(-0.125 * float((i - 4) * (i - 4) + (j - 4) * (j - 4)));
                sxx += w * gx * gx;
                sxy += w * gx * gy;
                syy += w * gy * gy;
                wsum += w;
            }
        }
        fine = float3(sxx.x, sxy.x, syy.x) / wsum;
        coarse = float3(sxx.y, sxy.y, syy.y) / wsum;
    }

    float SurfaceRho(float r[16])
    {
        float mean = 0.0, near_rho = 0.0, bx = 0.0, by = 0.0;
        [unroll]
        for (int b = 0; b < 16; ++b)
        {
            float2 o = float2(float(b % 4) - 1.5, float(b / 4) - 1.5);
            mean += r[b];
            near_rho = max(near_rho, r[b]);
            bx += o.x * r[b];
            by += o.y * r[b];
        }
        mean *= 1.0 / 16.0;
        bx *= 1.0 / 20.0;
        by *= 1.0 / 20.0;
        float off = 0.0;
        [unroll]
        for (int b2 = 0; b2 < 16; ++b2)
        {
            float2 o = float2(float(b2 % 4) - 1.5, float(b2 / 4) - 1.5);
            off = max(off, abs(r[b2] - (mean + bx * o.x + by * o.y)));
        }
        return (off > 0.02 * mean + 1e-6) ? near_rho : mean;
    }

#if (BUFFER_WIDTH % 4 == 0) && (BUFFER_HEIGHT % 4 == 0)
    #define _BABA_MODEL_STRUCT_TILED 1
#else
    #define _BABA_MODEL_STRUCT_TILED 0
#endif
#if _BABA_MODEL_STRUCT_TILED
    groupshared float gsStructFine[37 * 37];
    groupshared float gsStructCoarse[23 * 23];
#endif

    groupshared float3 gsGlobal[32];
    groupshared float2 gsGlobalMid;
    groupshared float gsGlobalSome;

    void GlobalFlowRank(uint me)
    {
        float lo = 1.0, hi = 0.0;
        [loop]
        for (uint d = 0u; d < 32u; ++d)
        {
            lo = min(lo, gsGlobal[d].z);
            hi = max(hi, gsGlobal[d].z);
        }
        float sky = (hi - lo > 1e-5) ? 0.999 : 2.0;
        float3 own = gsGlobal[me];
        uint count = 0u;
        uint2 rank = 0u;
        [loop]
        for (uint i = 0u; i < 32u; ++i)
        {
            float3 other = gsGlobal[i];
            if (other.z < sky && !IsNaN2(other.xy))
            {
                count++;
                rank.x += (other.x < own.x || (other.x == own.x && i < me)) ? 1u : 0u;
                rank.y += (other.y < own.y || (other.y == own.y && i < me)) ? 1u : 0u;
            }
        }
        bool counts = own.z < sky && !IsNaN2(own.xy);
        if (counts && rank.x == count / 2u)
            gsGlobalMid.x = own.x;
        if (counts && rank.y == count / 2u)
            gsGlobalMid.y = own.y;
        if (me == 0u)
            gsGlobalSome = (count >= 3u) ? 1.0 : 0.0;
    }

    void CS_FlowRefine(uint3 id : SV_DispatchThreadID, uint3 gid : SV_GroupID,
                       uint3 tid : SV_GroupThreadID, uint gi : SV_GroupIndex)
    {
        bool sparse = all(gid.xy == 0u) && gi < 32u;
        [branch]
        if (sparse)
            gsGlobal[gi] = float3(Median(sCoarseFlowL0_A, SparseScreen(gi)), FlowDepthAt(SparseScreen(gi)));
        float2 texel_size = rcp(float2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H));
        int2 corner = int2(gid.xy) * 8 - REFINE_RADIUS;
        [loop]
        for (uint r = gi; r < uint(_BABA_REFINE_TILE * _BABA_REFINE_TILE); r += 64u)
        {
            float2 sample_uv = (float2(corner + int2(r % uint(_BABA_REFINE_TILE), r / uint(_BABA_REFINE_TILE))) + 0.5) * texel_size;
            gsRefFlow[r] = GetLod(sDenseFlow_M, sample_uv).xy;
            gsRefLuma[r] = tex2Dlod(sCurrLuma, float4(sample_uv, 0, REFINE_LUMA_MIP)).r;
            gsRefDepth[r] = RefineDepthTap(sample_uv);
            gsRefConf[r] = RefineConfidenceWeight(GetLod(sConfidence, sample_uv).r);
        }
#if _BABA_MODEL_STRUCT_TILED
        int2 f0 = int2(gid.xy) * 32 - 2;
        [loop]
        for (uint t = gi; t < 37u * 37u; t += 64u)
        {
            int2 c = f0 + int2(t % 37u, t / 37u);
            gsStructFine[t] = tex2Dlod(sCurrLuma, float4(float2(c) * bb::PixelSize, 0, 0)).r;
        }
        int2 c0 = int2(gid.xy) * 16 - 3;
        [loop]
        for (uint t2 = gi; t2 < 23u * 23u; t2 += 64u)
        {
            int2 c = c0 + int2(t2 % 23u, t2 / 23u);
            gsStructCoarse[t2] = tex2Dlod(sCurrLuma, float4(float2(c) * (2.0 * bb::PixelSize), 0, 1)).r;
        }
#endif
        barrier();
        [branch]
        if (sparse)
            GlobalFlowRank(gi);
        barrier();
        if (all(id.xy == 0u))
        {
            tex2Dstore(stGlobalFlow, int2(0, 0), float4(gsGlobalSome > 0.5 ? gsGlobalMid.xy : float2(0.0, 0.0), 0.0, 0.0));
            tex2Dstore(stNormalTextured, int2(0, 0), float4(TEXTURED_NORMALS > 0 ? 1.0 : 0.0, 0.0, 0.0, 0.0));
        }
        if (any(id.xy >= uint2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H)))
            return;

        int2 home = int2(id.xy) - corner;
        int center_at = home.y * _BABA_REFINE_TILE + home.x;
        float2 center_flow = gsRefFlow[center_at];
        float center_luma = gsRefLuma[center_at];
        float center_depth = gsRefDepth[center_at];
        bool center_far = center_depth >= REFINE_FARPLANE_DEPTH;
        float2 depth_gradient = RefineDepthGradient(center_depth,
            gsRefDepth[center_at + 1],
            gsRefDepth[center_at - 1],
            gsRefDepth[center_at + _BABA_REFINE_TILE],
            gsRefDepth[center_at - _BABA_REFINE_TILE]);

        float2 flow_sum = 0.0;
        float weight_sum = 0.0;
        [unroll]
        for (int y = -REFINE_RADIUS; y <= REFINE_RADIUS; ++y)
        {
            [unroll]
            for (int x = -REFINE_RADIUS; x <= REFINE_RADIUS; ++x)
            {
                int at = center_at + y * _BABA_REFINE_TILE + x;
                RefineAccumulate(x, y, gsRefFlow[at], gsRefLuma[at], gsRefDepth[at], gsRefConf[at],
                    center_flow, center_luma, center_depth, center_far, depth_gradient,
                    flow_sum, weight_sum);
            }
        }

        float2 refined = (weight_sum > EPSILON) ? (flow_sum / weight_sum) : center_flow;
        tex2Dstore(stFinalFlow, int2(id.xy), float4(refined, 0.0, 0.0));

        float2 uv = (float2(id.xy) + 0.5) / MODEL_Q_SIZE;
        float3 fine, coarse;
#if _BABA_MODEL_STRUCT_TILED
        float2 L[81];
        [unroll]
        for (int y = 0; y < 9; ++y)
        {
            [unroll]
            for (int x = 0; x < 9; ++x)
                L[y * 9 + x] = float2(gsStructFine[(int(tid.y) * 4 + y) * 37 + int(tid.x) * 4 + x],
                                      gsStructCoarse[(int(tid.y) * 2 + y) * 23 + int(tid.x) * 2 + x]);
        }
#else
        float2 L[81];
        [unroll]
        for (int y = 0; y < 9; ++y)
        {
            [unroll]
            for (int x = 0; x < 9; ++x)
            {
                float2 o = float2(x - 4, y - 4) * bb::PixelSize;
                L[y * 9 + x] = float2(tex2Dlod(sCurrLuma, float4(uv + o, 0, 0)).r, tex2Dlod(sCurrLuma, float4(uv + 2.0 * o, 0, 1)).r);
            }
        }
#endif
        TensorsOf(L, fine, coarse);
        float tr = fine.x + fine.z;
        float3 st = fine / max(tr, 1e-12) + coarse / max(coarse.x + coarse.z, 1e-12);
        float sxx = st.x, sxy = st.y, syy = st.z;
        float str = sxx + syy;
        float disc = sqrt(max(0.25 * (sxx - syy) * (sxx - syy) + sxy * sxy, 0.0));
        float aniso = (str > 1e-12) ? saturate(2.0 * disc / str) : 0.0;
        float angle = (disc > 1e-6 * str) ? 0.5 * atan2(2.0 * sxy, sxx - syy) : 0.0;
        float strength = tr / (tr + MODEL_STRUCT_FLOOR);

        float rho = 0.0;
#if _BABA_MODEL_HAS_DEPTH
        uint mode = ModelDepthMode();
        if (mode == 1u)
        {
            float r[16];
            [unroll]
            for (int b = 0; b < 4; ++b)
            {
                int2 o = int2(b % 2, b / 2) * 2;
                float4 g = FlowRho(tex2DgatherR(sFlowDepthPoint, uv + (float2(o) - 1.0) * bb::PixelSize));
                r[o.y * 4 + o.x] = g.w;
                r[o.y * 4 + o.x + 1] = g.z;
                r[o.y * 4 + o.x + 4] = g.x;
                r[o.y * 4 + o.x + 5] = g.y;
            }
            rho = SurfaceRho(r);
        }
        else if (mode == 2u)
        {
            rho = 1.0 - tex2Dlod(sDfmDepthLinear, float4(uv, 0, 0)).r;
        }
#endif
        tex2Dstore(stStructQ, int2(id.xy), float4(angle, aniso, strength, rho));
    }

    //=== Fit terms
    void ModelAddSample(inout float4 acc[_BABA_MODEL_ACC], float w, float3 I, float2 x, float2 xm, float2 xp,
                        float rho, float den)
    {
        float wd = w / (den * den);
        float2 res = (xp - xm) * den;
        float ix = I.x * xm.x + I.y * xm.y;
        float iy = I.y * xm.x + I.z * xm.y;
        float pw[6] = { wd * I.x, wd * I.z, wd * I.y, -wd * ix, -wd * iy, wd * (xm.x * ix + xm.y * iy) };
        float mono[10] = { 1.0, x.x, x.y, rho, x.x * x.x, x.x * x.y, x.x * rho, x.y * x.y, x.y * rho, rho * rho };
        [unroll]
        for (int r = 0; r < 15; ++r)
        {
            int k = r * 4;
            acc[r] += float4(pw[k / 10], pw[(k + 1) / 10], pw[(k + 2) / 10], pw[(k + 3) / 10]) *
                float4(mono[k % 10], mono[(k + 1) % 10], mono[(k + 2) % 10], mono[(k + 3) % 10]);
        }
        float rx = wd * (I.x * res.x + I.y * res.y);
        float ry = wd * (I.y * res.x + I.z * res.y);
        float rq = -(xm.x * rx + xm.y * ry);
        acc[15] += rx * float4(1.0, x, rho);
        acc[16] += ry * float4(1.0, x, rho);
        acc[17].xyz += rq * float3(x, rho);
    }

    groupshared float4 gsTerms[64 * _BABA_MODEL_ACC];

    void ModelStoreTerms(float4 acc[_BABA_MODEL_ACC], uint gi, uint row)
    {
        [loop]
        for (uint a1 = 0u; a1 < uint(_BABA_MODEL_ACC); ++a1)
            gsTerms[a1 * 64u + gi] = acc[a1];
        barrier();
        if (gi < uint(_BABA_MODEL_ACC))
        {
            float4 sum = 0.0;
            [loop]
            for (uint j = 0u; j < 64u; ++j)
                sum += gsTerms[gi * 64u + j];
            tex2Dstore(stModelPartials, int2(gi, row), sum);
        }
    }

    void ModelLoadFit(out float th[11], bool identity)
    {
        [unroll]
        for (int k = 0; k < 11; ++k)
            th[k] = identity ? ((k == 0 || k == 4) ? 1.0 : 0.0) : ThetaAt(k, 0);
    }

    bool ModelRests(uint iter, bool cold) { return !cold && (iter == 1u || iter == 2u); }

    bool ModelPhotoSparse(uint iter) { return iter == 5u || iter == 6u; }

    uint ModelIter() { return uint(tex2Dfetch(sTheta, int2(8, 1), 0).r); }

    static const uint2 MODEL_SKIP[4] = { uint2(0, 0), uint2(1, 1), uint2(1, 0), uint2(0, 1) };
    static const float MODEL_SKIP_WEIGHT = 4.0;

    void CS_ModelTerms(uint3 gid : SV_GroupID, uint3 tid : SV_GroupThreadID, uint gi : SV_GroupIndex)
    {
        uint iter = ModelIter();
        bool host_cold = ModelHostCold(ThetaPubAt(15, 0));
        bool cold = ModelCold(iter, ThetaAt(3, 1), ThetaAt(0, 1), ThetaAt(1, 1), host_cold);
        if (ModelRests(iter, cold))
            return;
        float th[11];
        ModelLoadFit(th, iter == 0u);
        float2 global_flow = tex2Dfetch(sGlobalFlow, int2(0, 0), 0).xy;
        bool fast = CameraFast(global_flow);
        bool depth_on = ModelDepthOn();
        if (iter == 0u && fast && !IsInvalidFlow(global_flow))
        {
            th[2] = ModelColdStart(2u, global_flow);
            th[5] = ModelColdStart(5u, global_flow);
            th[6] = ModelColdStart(6u, global_flow);
            th[7] = ModelColdStart(7u, global_flow);
        }
        float carried[11];
        ModelLoadFit(carried, false);
        bool probe = iter == 0u && !cold;
        float2 g_px = global_flow * bb::ScreenSize;
        float camera_px = CameraPx(global_flow);
        float sigma;
        if (fast && iter == 0u)
            sigma = ModelColdSigma(0u, g_px);
        else if (fast && cold)
            sigma = ModelColdSigma(iter, g_px);
        else if (iter == 0u)
            sigma = 0.0;
        else if (cold)
            sigma = (iter == 1u) ? 4.0 : ((iter == 2u) ? 2.0 : 1.5);
        else
            sigma = (iter == 1u) ? 2.0 : 1.5;

        float4 acc[_BABA_MODEL_ACC];
        [unroll]
        for (int a0 = 0; a0 < _BABA_MODEL_ACC; ++a0)
            acc[a0] = 0.0;

        [loop]
        for (uint s = 0u; s < 16u; ++s)
        {
            uint2 q = 2u * (gid.xy * 32u + tid.xy + 8u * uint2(s % 4u, s / 4u)) + MODEL_SKIP[iter & 3u];
            if (any(q >= uint2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H)))
                continue;
            float2 f = tex2Dfetch(sRefinedFlow, int2(q), 0).xy;
            float4 st = tex2Dfetch(sStructQ, int2(q), 0);
            if (IsInvalidFlow(f) || !(st.z > 1e-3) || IsNaN4(st))
                continue;
            float4 cq = tex2Dfetch(sConfidence, int2(q), 0);
            float c = IsNaN1(cq.r) ? 0.0 : saturate(cq.r);
            float calm = FitCalm(cq.b, camera_px) * MODEL_SKIP_WEIGHT;
            bool hud = camera_px > MODEL_HUD_CAMERA_PX && length(f * bb::ScreenSize) < MODEL_HUD_PX;
            float2 n = float2(cos(st.x), sin(st.x));
            float2 tg = float2(-n.y, n.x);
            float l = LineLike(st);
            float2 x = ModelNorm((float2(q) + 0.5) / MODEL_Q_SIZE);
            float2 xp = x + f * MODEL_NORM;
            float rho = _BABA_MODEL_HAS_DEPTH ? st.w : 0.0;
            float2 xm = ModelAt(th, x, rho);
            bool off_frame = false, left_out = false;
            if (fast && (iter == 0u || cold))
            {
                float2 uvm = xm / MODEL_NORM + 0.5;
                off_frame = any(uvm < 0.0) || any(uvm > 1.0);
                left_out = off_frame || all(abs(f * MODEL_NORM * MODEL_PX_PER_UNIT) < 0.25);
            }
            float keep = hud ? 0.0 : (1.0 - ModelRhoNear(rho, depth_on)) * calm;
            left_out = left_out || !(keep > 1e-3 * MODEL_SKIP_WEIGHT);
            float fit_w = keep * (ModelRhoFar(rho, depth_on) ? MODEL_FAR_WEIGHT : 1.0);
            float wn = 1.0, wt = 1.0;
            if (sigma > 0.0)
            {
                float2 r = (xm - xp) * MODEL_PX_PER_UNIT;
                float en = dot(r, n) / lerp(MODEL_TEX_TOL, MODEL_LINE_TOL, l);
                float et = dot(r, tg) / MODEL_TEX_TOL;
                if (iter == 3u)
                {
                    float tn = saturate(1.0 - en * en / (4.0 * sigma * sigma));
                    float tt = saturate(1.0 - et * et / (4.0 * sigma * sigma));
                    wn = tn * tn;
                    wt = tt * tt;
                }
                else
                {
                    float gn = 1.0 + en * en / (sigma * sigma);
                    float gt = 1.0 + et * et / (sigma * sigma);
                    wn = 1.0 / (gn * gn);
                    wt = 1.0 / (gt * gt);
                }
            }
            else if (probe)
            {
                float2 mc = ModelAt(carried, x, rho);
                float slack = 1.0 + 0.5 * (length(mc - x) + length(xp - x)) * MODEL_PX_PER_UNIT;
                float g = length(mc - xp) * MODEL_PX_PER_UNIT / slack;
                g = 1.0 + g * g;
                wn = 1.0 / (g * g);
                wt = wn;
            }
            float sn = lerp(MODEL_TEX_NOISE, MODEL_LINE_NOISE, l);
            float an = st.z * wn / (sn * sn);
            float at = st.z * (1.0 - l) * wt / (MODEL_TEX_NOISE * MODEL_TEX_NOISE);
            float3 I = float3(an * n.x * n.x + at * tg.x * tg.x,
                              an * n.x * n.y + at * tg.x * tg.y,
                              an * n.y * n.y + at * tg.y * tg.y) * (MODEL_PX_PER_UNIT * MODEL_PX_PER_UNIT);
            float base = st.z * (0.25 + 0.75 * c);
            if (!left_out)
            {
                ModelAddSample(acc, (0.25 + 0.75 * c) * fit_w, I, x, xm, xp, rho, ModelDen(th, x, rho));
                acc[17].w += base * fit_w;
                acc[18].x += base * fit_w * wn * lerp(wt, 1.0, l);
                acc[18].y += st.z * keep * (1.0 - l) * wn * wt;
            }
            if (iter == 3u && !left_out)
            {
                float2 rw = (xm - xp) * MODEL_PX_PER_UNIT;
                float wn2 = dot(rw, n) / lerp(MODEL_TEX_TOL, MODEL_LINE_TOL, l);
                float wt2 = dot(rw, tg) / MODEL_TEX_TOL;
                float un = saturate(1.0 - wn2 * wn2 / (4.0 * MODEL_WIDE_AGREE * MODEL_WIDE_AGREE));
                float ut = saturate(1.0 - wt2 * wt2 / (4.0 * MODEL_WIDE_AGREE * MODEL_WIDE_AGREE));
                acc[19].z += base * fit_w * un * un * lerp(ut * ut, 1.0, l);
                acc[19].w += st.z * keep * (1.0 - l) * un * un * ut * ut;
            }
            if (probe && !off_frame && keep > 1e-3 * MODEL_SKIP_WEIGHT)
            {
                float2 r = (ModelAt(carried, x, rho) - xp) * MODEL_PX_PER_UNIT;
                float en = dot(r, n) / (3.0 * lerp(MODEL_TEX_TOL, MODEL_LINE_TOL, l));
                float et = dot(r, tg) / (3.0 * MODEL_TEX_TOL);
                float gn = 1.0 + en * en, gt = 1.0 + et * et;
                acc[19].x += base * fit_w;
                float agree = lerp(1.0 / (gt * gt), 1.0, l) / (gn * gn);
                acc[19].y += base * fit_w * agree;
                acc[19].z += base * fit_w * agree * agree;
            }
            if (st.z > 0.3)
            {
                acc[18].z += calm;
                acc[18].w += (all(abs(f * MODEL_NORM * MODEL_PX_PER_UNIT) < 0.01)) ? calm : 0.0;
            }
        }
        ModelStoreTerms(acc, gi, gid.y * _BABA_MODEL_GX_E + gid.x);
    }

    void CS_PhotoTerms(uint3 gid : SV_GroupID, uint3 tid : SV_GroupThreadID, uint gi : SV_GroupIndex)
    {
        if (ModelRests(ModelIter(), ThetaAt(3, 1) > 0.5))
            return;
        bool quarter = ModelIter() == 4u;
        int mip = quarter ? 2 : 1;
        uint2 level_size = quarter ? uint2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H) : uint2(_BABA_MODEL_H_W, _BABA_MODEL_H_H);
        float2 level_texel = quarter ? rcp(float2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H)) : rcp(float2(_BABA_MODEL_H_W, _BABA_MODEL_H_H));
        uint groups_x = quarter ? uint(_BABA_MODEL_GX_E) : uint(_BABA_MODEL_GX_Q);
        uint2 skip = MODEL_SKIP[ModelIter() & 3u];
        bool sparse = ModelPhotoSparse(ModelIter());
        uint stride = sparse ? 4u : 2u;
        float stands_for = sparse ? 16.0 : 4.0;
        groups_x = sparse ? uint(_BABA_MODEL_GX_E) : groups_x;
        if (sparse && any(gid.xy >= uint2(_BABA_MODEL_GX_E, _BABA_MODEL_GY_E)))
            return;
        float th[11];
        ModelLoadFit(th, false);
        bool depth_on = ModelDepthOn();
        uint depth_mode = ModelDepthMode();
        float2 texel = exp2(mip) * bb::PixelSize;
        float to_unit = MODEL_PX_PER_UNIT / exp2(mip);
        float camera_px = CameraPx(tex2Dfetch(sGlobalFlow, int2(0, 0), 0).xy);

        float4 acc[_BABA_MODEL_ACC];
        [unroll]
        for (int a0 = 0; a0 < _BABA_MODEL_ACC; ++a0)
            acc[a0] = 0.0;

        [loop]
        for (uint s = 0u; s < 16u; ++s)
        {
            uint2 q = stride * (gid.xy * 32u + tid.xy + 8u * uint2(s % 4u, s / 4u)) + skip;
            float2 uv = (float2(q) + 0.5) * level_texel;
            float rho = ModelRhoAt(uv, depth_mode);
            float guard = GetLod(sConfidenceLinear, uv).b;
            float keep = (1.0 - ModelRhoNear(rho, depth_on)) * FitCalm(guard, camera_px);
            float fit_w = keep * (ModelRhoFar(rho, depth_on) ? MODEL_FAR_WEIGHT : 1.0) * stands_for;
            float2 x = ModelNorm(uv);
            float2 xm = ModelAt(th, x, rho);
            float2 uvp = xm / MODEL_NORM + 0.5;
            bool inside = all(q < level_size) && keep > 1e-3 && all(uvp >= texel) && all(uvp <= 1.0 - texel);
            float lc = tex2Dlod(sCurrLuma, float4(uv, 0, mip)).r;
            float lp = tex2Dlod(sPrevLuma, float4(uvp, 0, mip)).r;
            float gxp = tex2Dlod(sPrevLuma, float4(uvp + float2(texel.x, 0.0), 0, mip)).r;
            float gxm = tex2Dlod(sPrevLuma, float4(uvp - float2(texel.x, 0.0), 0, mip)).r;
            float gyp = tex2Dlod(sPrevLuma, float4(uvp + float2(0.0, texel.y), 0, mip)).r;
            float gym = tex2Dlod(sPrevLuma, float4(uvp - float2(0.0, texel.y), 0, mip)).r;
            float2 g = 0.5 * float2(gxp - gxm, gyp - gym) * to_unit;
            float gg = dot(g, g);
            if (inside && gg > 1e-6)
            {
                float r = lp - lc;
                float2 xp = xm - g * (r / gg);
                float e = (r / sqrt(gg)) * MODEL_PX_PER_UNIT / MODEL_PHOTO_SIGMA;
                float tk = saturate(1.0 - e * e);
                float wr = tk * tk;
                float cap = 1.0 / (gg + MODEL_PHOTO_GRAD * MODEL_PHOTO_GRAD * MODEL_PX_PER_UNIT * MODEL_PX_PER_UNIT);
                ModelAddSample(acc, wr * fit_w, float3(g.x * g.x, g.x * g.y, g.y * g.y) * cap, x, xm, xp, rho, ModelDen(th, x, rho));
                acc[17].w += fit_w;
                acc[18].x += wr * fit_w;
            }
        }
        ModelStoreTerms(acc, gi, gid.y * groups_x + gid.x);
    }

    //=== Solve
    static const uint MODEL_TYPE[11] = { 0, 0, 0, 1, 1, 1, 2, 2, 0, 1, 2 };
    static const uint MODEL_FACTOR[11] = { 1, 2, 0, 1, 2, 0, 1, 2, 3, 3, 3 };
    static const uint MODEL_MONO[16] = { 0, 1, 2, 3, 1, 4, 5, 6, 2, 5, 7, 8, 3, 6, 8, 9 };
    static const uint MODEL_PAIR[9] = { 0, 2, 3, 2, 1, 4, 3, 4, 5 };
    static const uint MODEL_RHS[3] = { 60, 64, 67 };

    static const uint MODEL_SUM_SLICES = 7u;
    groupshared float4 gsPart[144];
    groupshared float gsSum[_BABA_MODEL_ACC * 4];
    groupshared float gsD[11];
    groupshared float gsP[11];
    groupshared float gsA[11 * 12];
    groupshared float gsPivot[11];

    float SystemEntry(uint i, uint j)
    {
        return gsSum[MODEL_PAIR[MODEL_TYPE[i] * 3u + MODEL_TYPE[j]] * 10u + MODEL_MONO[MODEL_FACTOR[i] * 4u + MODEL_FACTOR[j]]];
    }

    float SystemRhs(uint i)
    {
        return gsSum[MODEL_RHS[MODEL_TYPE[i]] + MODEL_FACTOR[i]];
    }

    float ThetaRW(int x, int y) { return tex2Dfetch(stTheta, int2(x, y)).r; }

    void CS_ModelSolve(uint3 tid : SV_GroupThreadID)
    {
        uint t = tid.x;
        uint iter = uint(ThetaRW(8, 1));
        bool host_cold = ModelHostCold(ThetaPubAt(15, 0));
        bool cold = ModelCold(iter, ThetaRW(3, 1), ThetaRW(0, 1), ThetaRW(1, 1), host_cold);
        bool rests = ModelRests(iter, cold);
        float4 part = 0.0;
        if (!rests && t < uint(_BABA_MODEL_ACC) * MODEL_SUM_SLICES)
        {
            uint rows = (iter <= 4u || ModelPhotoSparse(iter)) ? uint(_BABA_MODEL_GX_E * _BABA_MODEL_GY_E) : uint(_BABA_MODEL_GX_Q * _BABA_MODEL_GY_Q);
            [loop]
            for (uint r = t / uint(_BABA_MODEL_ACC); r < rows; r += MODEL_SUM_SLICES)
                part += tex2Dfetch(sModelPartials, int2(t % uint(_BABA_MODEL_ACC), r), 0);
        }
        gsPart[t] = part;
        barrier();
        if (t < uint(_BABA_MODEL_ACC * 4))
        {
            float sum = 0.0;
            [loop]
            for (uint s = 0u; s < MODEL_SUM_SLICES; ++s)
                sum += gsPart[s * uint(_BABA_MODEL_ACC) + t / 4u][t % 4u];
            gsSum[t] = sum;
        }
        barrier();

        float2 global_flow = tex2Dfetch(sGlobalFlow, int2(0, 0), 0).xy;
        if (t < 11u)
        {
            float dmax = 0.0;
            [loop]
            for (uint d = 0u; d < 11u; ++d)
                dmax = max(dmax, SystemEntry(d, d));
            gsD[t] = rsqrt(max(SystemEntry(t, t), dmax * 1e-10 + 1e-30));
            float cur = ThetaRW(int(t), 0);
            if (iter == 0u || IsNaN1(cur) || !(abs(cur) < 1e4))
                cur = (t == 0u || t == 4u) ? 1.0 : 0.0;
            if (iter == 0u && CameraFast(global_flow) && (t == 2u || t == 5u || t == 6u || t == 7u))
                cur = ModelColdStart(t, global_flow);
            gsP[t] = cur;
        }
        barrier();

        const float lambda = 1e-4;
        const float tie = 0.1;
        uint row = t / 12u, col = t - row * 12u;
        bool mine = t < 132u;
        if (mine)
        {
            float v;
            uint partner = 4u - row;
            bool scale_pair = row == 0u || row == 4u;
            bool shear_pair = row == 1u || row == 3u;
            if (col < 11u)
            {
                v = SystemEntry(row, col) * gsD[row] * gsD[col];
                if (row == col)
                    v += lambda;
                if (scale_pair && (col == 0u || col == 4u))
                    v += (row == col) ? tie * gsD[row] / gsD[partner] : -tie;
                if (shear_pair && (col == 1u || col == 3u))
                    v += (row == col) ? tie * gsD[row] / gsD[partner] : tie;
            }
            else
            {
                v = SystemRhs(row) * gsD[row];
                float scale_target = 0.5 * (gsP[2] * gsP[6] - gsP[5] * gsP[7]);
                float shear_target = 0.5 * (gsP[2] * gsP[7] + gsP[5] * gsP[6]);
                if (scale_pair)
                    v -= tie * (gsP[row] - gsP[partner] - ((row == 0u) ? scale_target : -scale_target)) / gsD[partner];
                if (shear_pair)
                    v -= tie * (gsP[row] + gsP[partner] - shear_target) / gsD[partner];
            }
            gsA[row * 12u + col] = v;
        }
        barrier();

        [loop]
        for (uint k = 0u; k < 11u; ++k)
        {
            float aik = 0.0, akk = 1.0, akj = 0.0;
            if (mine)
            {
                aik = gsA[row * 12u + k];
                akk = gsA[k * 12u + k];
                akj = gsA[k * 12u + col];
            }
            barrier();
            if (mine)
            {
                float piv = (abs(akk) > 1e-20) ? akk : 1e-20;
                if (row == k)
                    gsA[row * 12u + col] = akj / piv;
                else
                    gsA[row * 12u + col] -= aik / piv * akj;
                if (row == k && col == k)
                    gsPivot[k] = akk;
            }
            barrier();
        }

        if (t == 0u && rests)
        {
            tex2Dstore(stTheta, int2(8, 1), float4(float((iter + 1u) % 8u), 0.0, 0.0, 0.0));
        }
        else if (t == 0u)
        {
            float th[11];
            bool ok = gsSum[71] > 0.0 && FRAME_COUNT > 0;
            [unroll]
            for (int i = 0; i < 11; ++i)
            {
                th[i] = gsP[i] + gsA[i * 12 + 11] * gsD[i];
                ok = ok && !IsNaN1(th[i]) && gsPivot[i] > 1e-12;
            }
            ok = ok && abs(th[0] - 1.0) < 0.5 && abs(th[4] - 1.0) < 0.5 &&
                abs(th[1]) < 0.5 && abs(th[3]) < 0.5 && abs(th[6]) < 1.0 && abs(th[7]) < 1.0 &&
                abs(th[2]) < (FLOW_MAX_MAGNITUDE + 0.1) * MODEL_NORM_X && abs(th[5]) < 2.0 * (FLOW_MAX_MAGNITUDE + 0.1);
            float take = (iter >= 6u) ? MODEL_EXTRA_PHOTO_TAKE : 1.0;
            float carried[11];
            bool warm = iter == 0u && !cold && gsSum[76] > 0.0 && (gsSum[77] >= MODEL_WARM_AGREE * gsSum[76] ||
                (gsSum[77] >= MODEL_WARM_SPLIT * gsSum[76] && gsSum[78] >= MODEL_WARM_SHARP * gsSum[77]));
            [unroll]
            for (int c0 = 0; c0 < 11; ++c0)
            {
                carried[c0] = ThetaRW(c0, 0);
                warm = warm && !IsNaN1(carried[c0]) && abs(carried[c0]) < 1e4;
            }
            bool photo = iter >= 4u;
            float old_inlier = ThetaRW(1, 1), old_weight = ThetaRW(2, 1), old_tex = ThetaRW(5, 1);
            float old_rest = ThetaRW(6, 1), old_agree = ThetaRW(7, 1);
            [unroll]
            for (int o = 0; o < 11; ++o)
                tex2Dstore(stTheta, int2(o, 0), float4(warm ? carried[o] : (ok ? lerp(gsP[o], th[o], take) : gsP[o]), 0.0, 0.0, 0.0));
            float inl = gsSum[72] / max(gsSum[71], 1e-6);
            float tex = gsSum[73];
            if (iter == 3u)
            {
                float ramp = MODEL_WIDE_SHARE * CameraFastRamp(global_flow);
                inl = max(inl, ramp * gsSum[78] / max(gsSum[71], 1e-6));
                tex = max(tex, ramp * gsSum[79]);
            }
            tex2Dstore(stTheta, int2(0, 1), float4(((ok || warm) ? 1.0 : 0.0), 0.0, 0.0, 0.0));
            tex2Dstore(stTheta, int2(1, 1), float4((photo ? old_inlier : inl), 0.0, 0.0, 0.0));
            tex2Dstore(stTheta, int2(2, 1), float4((photo ? old_weight : gsSum[71]), 0.0, 0.0, 0.0));
            tex2Dstore(stTheta, int2(3, 1), float4(((iter == 0u) ? (warm ? 0.0 : 1.0) : (cold ? 1.0 : 0.0)), 0.0, 0.0, 0.0));
            tex2Dstore(stTheta, int2(4, 1), float4((photo ? gsSum[72] / max(gsSum[71], 1e-6) : 0.0), 0.0, 0.0, 0.0));
            tex2Dstore(stTheta, int2(5, 1), float4((photo ? old_tex : tex), 0.0, 0.0, 0.0));
            tex2Dstore(stTheta, int2(6, 1), float4((photo ? old_rest : gsSum[75] / max(gsSum[74], 1.0)), 0.0, 0.0, 0.0));
            tex2Dstore(stTheta, int2(8, 1), float4(float((iter + 1u) % 8u), 0.0, 0.0, 0.0));
            tex2Dstore(stTheta, int2(7, 1), float4((iter == 0u) ? ((gsSum[76] > 0.0) ? gsSum[77] / gsSum[76] : -1.0) : old_agree, 0.0, 0.0, 0.0));
        }
    }

    groupshared float gsFit[11];

    //=== Publish
    float ProbeApart(float a[11], float b[11])
    {
        float d = 0.0;
        bool depth_on = ModelDepthOn();
        [loop]
        for (uint p = 0u; p < 96u; ++p)
        {
            float2 uv = (float2(float(p % 12u), float(p / 12u)) + 0.5) / float2(12.0, 8.0);
            float2 x = ModelNorm(uv);
            float rho = _BABA_MODEL_HAS_DEPTH ? tex2Dlod(sStructQ, float4(uv, 0, 0)).w : 0.0;
            float px = length((ModelAt(a, x, rho) - ModelAt(b, x, rho)) * MODEL_PX_PER_UNIT);
            if (!(depth_on && rho > MODEL_NEAR_LO))
                d = max(d, IsNaN1(px) ? 1e6 : px);
        }
        return d;
    }

    float PubRW(int x, int y) { return tex2Dfetch(stThetaPub, int2(x, y)).r; }

    groupshared float gsHist[44];
    void ModelPublish()
    {
        float raw[11];
        [loop]
        for (int k = 0; k < 11; ++k)
            raw[k] = ThetaAt(k, 0);
        float stored = PubRW(0, 6);
        uint n = (!IsNaN1(stored) && stored >= 0.0 && stored <= 4.0) ? uint(stored) : 0u;
        bool usable = ThetaAt(0, 1) > 0.5;
        [loop]
        for (int k1 = 0; k1 < 11; ++k1)
            usable = usable && !IsNaN1(raw[k1]);
        if (ModelHostCold(PubRW(15, 0)) || !usable)
            n = 0u;

        [loop]
        for (int r = 0; r < 4; ++r)
        {
            [loop]
            for (int k2 = 0; k2 < 11; ++k2)
                gsHist[r * 11 + k2] = PubRW(k2, 2 + r);
        }
        if (n > 0u)
        {
            float mean[11];
            [loop]
            for (int k3 = 0; k3 < 11; ++k3)
            {
                float s = 0.0;
                [loop]
                for (int r2 = 0; r2 < 4; ++r2)
                    s += (uint(r2) < n) ? gsHist[r2 * 11 + k3] : 0.0;
                mean[k3] = s / float(n);
            }
            if (!(ProbeApart(raw, mean) <= MODEL_PUBLISH_SNAP_PX))
                n = 0u;
        }
        [loop]
        for (int r3 = 3; r3 > 0; --r3)
        {
            [loop]
            for (int k4 = 0; k4 < 11; ++k4)
                gsHist[r3 * 11 + k4] = gsHist[(r3 - 1) * 11 + k4];
        }
        [loop]
        for (int k5 = 0; k5 < 11; ++k5)
            gsHist[k5] = raw[k5];
        n = min(n + 1u, MODEL_PUBLISHED_FITS);

        [loop]
        for (int k6 = 0; k6 < 11; ++k6)
        {
            float s = 0.0;
            [loop]
            for (int r4 = 0; r4 < 4; ++r4)
                s += (uint(r4) < n) ? gsHist[r4 * 11 + k6] : 0.0;
            gsFit[k6] = s / float(n);
            tex2Dstore(stThetaPub, int2(k6, 0), float4(gsFit[k6], 0.0, 0.0, 0.0));
        }
        [loop]
        for (int c = 0; c < 8; ++c)
            tex2Dstore(stThetaPub, int2(c, 1), float4(ThetaAt(c, 1), 0.0, 0.0, 0.0));
        [loop]
        for (int r5 = 0; r5 < 4; ++r5)
        {
            [loop]
            for (int k7 = 0; k7 < 11; ++k7)
                tex2Dstore(stThetaPub, int2(k7, 2 + r5), float4(gsHist[r5 * 11 + k7], 0.0, 0.0, 0.0));
        }
        tex2Dstore(stThetaPub, int2(0, 6), float4(float(n), 0.0, 0.0, 0.0));
        tex2Dstore(stThetaPub, int2(1, 6), float4(0.0, 0.0, 0.0, 0.0));
        tex2Dstore(stThetaPub, int2(2, 6), float4(-1.0, 0.0, 0.0, 0.0));
        tex2Dstore(stThetaPub, int2(15, 0), float4(ModelFrameStamp(FRAME_COUNT), 0.0, 0.0, 0.0));
    }

    //=== Decision
    float CurrLuma0(float2 uv) { return tex2Dlod(sCurrLuma, float4(uv, 0, 0)).r; }
    float PrevLuma0(float2 uv) { return tex2Dlod(sPrevLuma, float4(uv, 0, 0)).r; }

    float ArbiterVeto(float2 uv, float4 sc, float2 f, float2 model_uv, bool depth_on)
    {
#if _BABA_MODEL_HAS_DEPTH
        bool straddles = false;
        [branch]
        if (depth_on)
        {
            float own_rho = ModelDepthRhoAt(uv);
            float lo = own_rho, hi = own_rho;
            [unroll]
            for (int d = 0; d < 4; ++d)
            {
                float2 o = float2((d % 2 == 1) ? ((d >= 2) ? 3.0 : -3.0) : 0.0,
                                  (d % 2 == 1) ? 0.0 : ((d >= 2) ? 3.0 : -3.0)) * bb::PixelSize;
                float rn = ModelDepthRhoAt(uv + o);
                lo = min(lo, rn);
                hi = max(hi, rn);
            }
            straddles = abs(sc.w - own_rho) > 0.02 * max(sc.w, own_rho) + 1e-6 ||
                hi - lo > 0.02 * max(hi, 1e-6);
        }
#else
        bool straddles = false;
#endif
        float apart = length((model_uv - f) * MODEL_PX_PER_UNIT * MODEL_NORM);
        float open = smoothstep(ARB_STRUCT_LO, ARB_STRUCT_HI, saturate(sc.z)) *
            (1.0 - smoothstep(ARB_LINE_LO, ARB_LINE_HI, saturate(sc.y))) *
            (1.0 - smoothstep(ARB_MAX_PX, ARB_MAX_PX_HI, apart));
        float veto = 0.0;
        [branch]
        if (!straddles && open > 0.0)
        {
            float em = 0.0, ep = 0.0;
            [unroll]
            for (int b = 0; b < 16; ++b)
            {
                float2 o = (float2(float(b % 4), float(b / 4)) - 1.5) * bb::PixelSize;
                float lc = CurrLuma0(uv + o);
                float am = PrevLuma0(uv + o + f) - lc;
                float ap = PrevLuma0(uv + o + model_uv) - lc;
                em += am * am;
                ep += ap * ap;
            }
            em = sqrt(em * (1.0 / 16.0));
            ep = sqrt(ep * (1.0 / 16.0));
            if (!IsNaN1(em) && !IsNaN1(ep) && em > 1e-6)
                veto = open * smoothstep(ARB_RATIO_LO, ARB_RATIO_HI, ep / max(em, ARB_NOISE)) *
                    (1.0 - smoothstep(ARB_FLOOR_LO, ARB_FLOOR_HI, em));
        }
        return veto;
    }

    static const float LOST_RATIO_LO = 1.25;
    static const float LOST_RATIO_HI = 2.0;

    float2 BlockErrors(float2 uvc, float2 v0, float2 v1)
    {
        float2 e = 0.0;
        [unroll]
        for (int b = 0; b < 16; ++b)
        {
            float2 o = (float2(float(b % 4), float(b / 4)) - 1.5) * bb::PixelSize;
            float2 d = float2(PrevLuma0(uvc + o + v0), PrevLuma0(uvc + o + v1)) - CurrLuma0(uvc + o);
            e += d * d;
        }
        return sqrt(e * (1.0 / 16.0));
    }

    //=== Near surfaces
    static const uint NEAR_VOTE_COLS = 40u;
    static const uint NEAR_VOTE_ROWS = 24u;
    static const float NEAR_VOTE_MIN = 4.0;
    groupshared float2 gsNearVote[64];

    void NearVote(uint gi)
    {
        float2 votes = 0.0;
        if (gi < 64u && ModelDepthOn() && ThetaAt(0, 1) > 0.5)
        {
            float th[11];
            [unroll]
            for (int k = 0; k < 11; ++k)
                th[k] = gsFit[k];
            [loop]
            for (uint i = gi; i < NEAR_VOTE_COLS * NEAR_VOTE_ROWS; i += 64u)
            {
                float2 uv = (float2(float(i % NEAR_VOTE_COLS), float(i / NEAR_VOTE_COLS)) + 0.5) / float2(float(NEAR_VOTE_COLS), float(NEAR_VOTE_ROWS));
                float rho = tex2Dlod(sStructQ, float4(uv, 0, 0)).w;
                float2 x = ModelNorm(uv);
                float2 mv = (ModelAt(th, x, rho) - x) / MODEL_NORM;
                if (rho > MODEL_NEAR_LO && !IsInvalidModel(mv) && all(abs(uv + mv - 0.5) < 0.5) &&
                    length(mv * MODEL_NORM * MODEL_PX_PER_UNIT) > 1.0)
                {
                    float2 err = max(BlockErrors(uv, float2(0.0, 0.0), mv), ARB_NOISE);
                    if (err.x > err.y * ARB_RATIO_LO)
                        votes.x += 1.0;
                    else if (err.y > err.x * ARB_RATIO_LO)
                        votes.y += 1.0;
                }
            }
        }
        if (gi < 64u)
            gsNearVote[gi] = votes;
        barrier();
        if (gi == 0u)
        {
            float2 sum = 0.0;
            [loop]
            for (uint j = 0u; j < 64u; ++j)
                sum += gsNearVote[j];
            float scenery = (sum.x >= NEAR_VOTE_MIN) ? smoothstep(0.6, 0.8, sum.x / (sum.x + sum.y)) : 0.0;
            tex2Dstore(stThetaPub, int2(3, 6), float4(scenery, 0.0, 0.0, 0.0));
        }
    }

    float LostMatch(uint2 id, float4 sc, float th[11], float alpha, float quality)
    {
        float result = alpha;
        float2 uvc = (float2(id) + 0.5) / MODEL_Q_SIZE;
        float2 xc = ModelNorm(uvc);
        float2 mv = (ModelAt(th, xc, _BABA_MODEL_HAS_DEPTH ? sc.w : 0.0) - xc) / MODEL_NORM;
        if (alpha < 0.999 && !IsInvalidModel(mv))
        {
            float2 fc = tex2Dfetch(sRefinedFlow, int2(id), 0).xy;
            float2 prev_uv = uvc + mv;
            bool outside = any(prev_uv < -2.0 * bb::PixelSize) || any(prev_uv > 1.0 + 2.0 * bb::PixelSize);
            bool still = all(abs(fc * MODEL_NORM * MODEL_PX_PER_UNIT) < 0.25);
            bool apart = !(length((mv - fc) * MODEL_NORM * MODEL_PX_PER_UNIT) < ARB_MAX_PX_HI);
            if (IsInvalidFlow(fc))
            {
                result = max(alpha, quality);
            }
            else [branch] if (outside ? still : apart)
            {
                float2 err = BlockErrors(uvc, fc, mv);
                if (outside)
                {
                    result = (err.x <= ARB_FLOOR_LO) ? alpha : max(alpha, quality);
                }
                else if (!IsNaN2(err))
                {
                    float ratio = max(err.y, ARB_NOISE) / max(err.x, ARB_NOISE);
                    float rest = ThetaPubAt(6, 1);
                    if (quality > 0.0)
                        result = max(alpha, quality * (1.0 - smoothstep(LOST_RATIO_LO, LOST_RATIO_HI, ratio)));
                    else if (ThetaPubAt(0, 1) > 0.5 && !IsNaN1(rest) && rest < 0.7)
                        result = max(alpha, 1.0 - smoothstep(LOST_RATIO_LO, LOST_RATIO_HI, ratio));
                }
            }
            else if (outside)
            {
                result = max(alpha, quality);
            }
        }
        return result;
    }

    float FarRefuses(uint2 id, float4 sc, float th[11])
    {
        float textured = smoothstep(0.05, 0.3, saturate(sc.z));
        float2 fc = tex2Dfetch(sRefinedFlow, int2(id), 0).xy;
        float2 uvc = (float2(id) + 0.5) / MODEL_Q_SIZE;
        float2 xc = ModelNorm(uvc);
        float2 mv = (ModelAt(th, xc, 0.0) - xc) / MODEL_NORM;
        float refused = 0.0;
        [branch]
        if (textured > 0.0 && !IsInvalidFlow(fc) && !IsInvalidModel(mv) &&
            length((mv - fc) * MODEL_NORM * MODEL_PX_PER_UNIT) >= MODEL_TEX_TOL)
        {
            float2 err = BlockErrors(uvc, fc, mv);
            if (!IsNaN2(err))
                refused = textured * smoothstep(ARB_RATIO_LO, ARB_RATIO_HI, max(err.y, ARB_NOISE) / max(err.x, ARB_NOISE));
        }
        return refused;
    }

    static const float EARN_AWAY_LO = 0.25;
    static const float EARN_AWAY_HI = 0.4;
    static const float EARN_LO = 1.5;
    static const float EARN_HI = 2.0;
    static const float EARN_SEEN_LO = 0.0008;
    static const float EARN_SEEN_HI = 0.0016;
    static const float EARN_FAR_LO = 0.10;
    static const float EARN_FAR_HI = 0.20;
    static const float EARN_FAR_RATIO_LO = 2.0;
    static const float EARN_FAR_RATIO_HI = 3.0;
    static const float REST_SNAP_LO = 0.6;
    static const float REST_SNAP_HI = 0.7;

    float RestSnap(float still)
    {
        return IsNaN1(still) ? 0.0 : smoothstep(REST_SNAP_LO, REST_SNAP_HI, still);
    }

    float Unearned(uint2 id, float4 sc, float th[11], bool depth_on)
    {
        float2 fc = tex2Dfetch(sRefinedFlow, int2(id), 0).xy;
        float2 uvc = (float2(id) + 0.5) / MODEL_Q_SIZE;
        float2 xc = ModelNorm(uvc);
        float2 mv = (ModelAt(th, xc, _BABA_MODEL_HAS_DEPTH ? sc.w : 0.0) - xc) / MODEL_NORM *
            (1.0 - RestSnap(ThetaPubAt(6, 1)));
        float taken = 0.0;
        if (!IsInvalidFlow(fc) && !IsInvalidModel(mv))
        {
            float apart = length((mv - fc) * MODEL_NORM * MODEL_PX_PER_UNIT);
            bool far = ModelRhoFar(sc.w, depth_on);
            float open = (far ? smoothstep(EARN_FAR_LO, EARN_FAR_HI, apart) : smoothstep(EARN_AWAY_LO, EARN_AWAY_HI, apart)) *
                (1.0 - smoothstep(ARB_MAX_PX, ARB_MAX_PX_HI, apart));
            [branch]
            if (open > 0.0)
            {
                float2 err = BlockErrors(uvc, fc, mv);
                if (!IsNaN2(err))
                {
                    float seen = far ? 1.0 : smoothstep(EARN_SEEN_LO, EARN_SEEN_HI, err.y);
                    float r = max(err.y, ARB_NOISE) / max(err.x, ARB_NOISE);
                    taken = open * seen * (1.0 - (far ? smoothstep(EARN_FAR_RATIO_LO, EARN_FAR_RATIO_HI, r) : smoothstep(EARN_LO, EARN_HI, r)));
                }
            }
        }
        return taken;
    }

    float2 BlockErrorsWide(float2 uvc, float2 v0, float2 v1)
    {
        float2 e = 0.0;
        [unroll]
        for (int b = 0; b < 16; ++b)
        {
            float2 o = (float2(float(b % 4), float(b / 4)) - 1.5) * 4.0 * bb::PixelSize;
            float2 d = float2(tex2Dlod(sPrevLuma, float4(uvc + o + v0, 0, 2)).r, tex2Dlod(sPrevLuma, float4(uvc + o + v1, 0, 2)).r) -
                tex2Dlod(sCurrLuma, float4(uvc + o, 0, 2)).r;
            e += d * d;
        }
        return sqrt(e * (1.0 / 16.0));
    }

    float2 FlickerAndRest(uint2 id, float4 sc, float th[11])
    {
        float guard = tex2Dfetch(sConfidence, int2(id), 0).b;
        guard = IsNaN1(guard) ? 0.0 : saturate(guard);
        float snap = RestSnap(ThetaPubAt(6, 1));
        float2 result = 0.0;
        [branch]
        if (guard > 0.0 || snap > 0.0)
        {
            float2 fc = tex2Dfetch(sRefinedFlow, int2(id), 0).xy;
            float2 uvc = (float2(id) + 0.5) / MODEL_Q_SIZE;
            float2 xc = ModelNorm(uvc);
            float2 mv = (ModelAt(th, xc, _BABA_MODEL_HAS_DEPTH ? sc.w : 0.0) - xc) / MODEL_NORM * (1.0 - snap);
            if (IsInvalidFlow(fc))
                result.x = guard;
            else if (!IsInvalidModel(mv))
            {
                float2 err = BlockErrorsWide(uvc, fc, mv);
                if (!IsNaN2(err))
                {
                    float won = smoothstep(EARN_LO, EARN_HI, max(err.y, ARB_NOISE) / max(err.x, ARB_NOISE));
                    result = float2(guard * (1.0 - won), snap * smoothstep(EARN_SEEN_LO, EARN_SEEN_HI, err.y) * won);
                }
            }
        }
        return result;
    }

    float NearAlpha(uint2 id, float rho, float alpha, bool depth_on)
    {
        float nearness = ModelRhoNear(rho, depth_on);
        float scenery = ThetaPubAt(3, 6);
        float2 fc = tex2Dfetch(sRefinedFlow, int2(id), 0).xy;
        float taken = 0.0, lost = 1.0;
        [branch]
        if (nearness > 0.0 && !IsInvalidFlow(fc))
        {
            float moved = smoothstep(0.5, 1.5, length(fc * MODEL_NORM * MODEL_PX_PER_UNIT));
            [branch]
            if (moved > 0.0)
            {
                float2 uvc = (float2(id) + 0.5) / MODEL_Q_SIZE;
                float2 err = BlockErrors(uvc, fc, float2(0.0, 0.0));
                if (!IsNaN2(err))
                {
                    lost = smoothstep(ARB_FLOOR_LO, ARB_FLOOR_HI, err.x);
                    taken = moved * smoothstep(ARB_RATIO_LO, ARB_RATIO_HI, max(err.y, ARB_NOISE) / max(err.x, ARB_NOISE));
                }
            }
        }
        return lerp(alpha, lerp(1.0 - taken, max(alpha, lost), scenery), nearness);
    }

    float GateAlpha(float4 st, float2 f, float2 x, float th[11])
    {
        float rho = _BABA_MODEL_HAS_DEPTH ? st.w : 0.0;
        float2 r = (ModelAt(th, x, rho) - (x + f * MODEL_NORM)) * MODEL_PX_PER_UNIT;
        float2 n = float2(cos(st.x), sin(st.x));
        float l = LineLike(st);
        float k = sqrt(saturate(st.z));
        float an = 1.0 - smoothstep(1.0, 2.5, abs(dot(r, n)) * k / lerp(MODEL_TEX_TOL, MODEL_LINE_TOL, l));
        float at = 1.0 - smoothstep(1.0, 2.5, abs(dot(r, float2(-n.y, n.x))) * k / MODEL_TEX_TOL);
        return an * lerp(at, 1.0, l);
    }

    static const float MODEL_STILL_PX = 1.0;
    static const int MODEL_ALONG_REACH = 4;
    static const float MODEL_ALONG_PX = 0.5;
    static const float MODEL_ALONG_TEXTURE = 0.8;

    float AlongTrust()
    {
        float th[11];
        [unroll]
        for (int k = 0; k < 11; ++k)
            th[k] = ThetaPubAt(k, 0);
        float moved = 0.0;
        bool degenerate = false;
        [unroll]
        for (int c = 0; c < 8; ++c)
        {
            float2 x = float2(((c % 2) != 0) ? 0.5 * MODEL_NORM_X : -0.5 * MODEL_NORM_X,
                              (((c / 2) % 2) != 0) ? 1.0 : -1.0);
            float rho = (c >= 4) ? 1.0 : 0.0;
            degenerate = degenerate || !(th[6] * x.x + th[7] * x.y + 1.0 + th[10] * rho > 0.25);
            moved = max(moved, length(ModelAt(th, x, rho) - x) * MODEL_PX_PER_UNIT);
        }
        float trust = ModelSupport() * (1.0 - smoothstep(MODEL_STILL_PX, 2.0 * MODEL_STILL_PX, moved));
        return (degenerate || IsNaN1(moved)) ? 0.0 : trust;
    }

    float AlongKept(int2 q, float th[11])
    {
        float4 st = tex2Dfetch(sStructQ, q, 0);
        float2 f = tex2Dfetch(sRefinedFlow, q, 0).xy;
        float2 x = ModelNorm((float2(q) + 0.5) / MODEL_Q_SIZE);
        float2 m = (ModelAt(th, x, _BABA_MODEL_HAS_DEPTH ? st.w : 0.0) - x) / MODEL_NORM;
        float2 n = float2(cos(st.x), sin(st.x));
        float kept = 1.0;
        if (LineLike(st) > 0.0 && !IsInvalidFlow(f) && !IsInvalidModel(m) &&
            abs(dot(float2(-n.y, n.x), (f - m) * MODEL_NORM)) * MODEL_PX_PER_UNIT >= MODEL_ALONG_PX)
        {
            float agree = 0.0;
            [loop]
            for (int oy = -MODEL_ALONG_REACH; oy <= MODEL_ALONG_REACH; oy += 2)
            {
                [loop]
                for (int ox = -MODEL_ALONG_REACH; ox <= MODEL_ALONG_REACH; ox += 2)
                {
                    int2 qq = q + int2(ox, oy);
                    if (any(qq < 0) || any(qq >= int2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H)) || (ox == 0 && oy == 0))
                        continue;
                    float4 sn = tex2Dfetch(sStructQ, qq, 0);
                    if (!(sn.z > 0.3) || LineLike(sn) >= MODEL_ALONG_TEXTURE)
                        continue;
                    float2 fn = tex2Dfetch(sRefinedFlow, qq, 0).xy;
                    if (IsInvalidFlow(fn))
                        continue;
                    agree += 1.0 - smoothstep(1.0, 2.0, length((fn - f) * MODEL_NORM) * MODEL_PX_PER_UNIT);
                }
            }
            kept = smoothstep(0.5, 2.5, agree);
        }
        return kept;
    }

    //=== Published confidence
    static const float TRUST_SPEED_FALL = 0.04;

    float TrustLog(float e) { return log2(e + 1.0 / 1024.0) * 0.25 + 1.25; }
    float TrustPx(float2 v) { return log2(1.0 + length(v * bb::ScreenSize)) * 0.25; }

    float MotionTrust(uint2 id, float4 sc, float th[11], float alpha, float along, bool depth_on)
    {
        float2 uv = (float2(id) + 0.5) / MODEL_Q_SIZE;
        float2 fc = tex2Dfetch(sRefinedFlow, int2(id), 0).xy;
        bool lost = IsInvalidFlow(fc);
        fc = lost ? 0.0 : fc;
        alpha = lost ? 1.0 : (IsNaN1(alpha) ? 0.0 : saturate(alpha));
        along = IsNaN1(along) ? 0.0 : along;

        float2 xc = ModelNorm(uv);
        float off_near = 1.0 - ModelRhoNear(sc.w, depth_on) * (1.0 - ThetaPubAt(3, 6));
        float2 m = (ModelAt(th, xc, _BABA_MODEL_HAS_DEPTH ? sc.w : 0.0) - xc) / MODEL_NORM * off_near *
            (1.0 - RestSnap(ThetaPubAt(6, 1)));
        m = IsInvalidModel(m) ? fc : m;
        float2 ln = float2(-sin(sc.x), cos(sc.x)) * sqrt(LineLike(sc));
        float2 d = (fc - m) * MODEL_NORM;
        d -= ln * (dot(ln, d) * max(alpha, along * off_near));
        float2 v = m + (1.0 - alpha) * d / MODEL_NORM;
        v = IsInvalidModel(v) ? fc : v;
        float2 pv = uv + v;

        float fine = 0.0, coarse = 0.0, spread = 0.0, mean_c = 0.0, mean_p = 0.0, sq_c = 0.0;
        [unroll]
        for (int i = 0; i < 4; ++i)
        {
            float2 s = float2((i % 2) * 2 - 1, (i / 2) * 2 - 1);
            float2 o = s * bb::PixelSize;
            fine += 0.25 * abs(PrevLuma0(pv + o) - CurrLuma0(uv + o));
            float c = tex2Dlod(sCurrLuma, float4(uv + 4.0 * o, 0, 2)).r;
            float p = tex2Dlod(sPrevLuma, float4(pv + 4.0 * o, 0, 2)).r;
            coarse += 0.25 * abs(p - c);
            mean_c += 0.25 * c;
            mean_p += 0.25 * p;
            sq_c += 0.25 * c * c;
            float2 fn = tex2Dfetch(sRefinedFlow, clamp(int2(id) + int2(s) * 2, 0, int2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H) - 1), 0).xy;
            spread = max(spread, IsInvalidFlow(fn) ? 0.0 : length((fn - fc) * bb::ScreenSize));
        }

        float zc = tex2Dlod(sFlowDepthPoint, float4(uv, 0, 0)).r;
        float4 zp = tex2DgatherA(BaBa_Launcher::sNormalHistory0, pv);
        float zlo = min(min(zp.x, zp.y), min(zp.z, zp.w)), zhi = max(max(zp.x, zp.y), max(zp.z, zp.w));
        float zm = max(max(zc, zlo), 1e-5);
        float2 pf = GetLod(sPrevFrameFlow, pv).xy;
        pf = IsInvalidFlow(pf) ? v : pf;
        float4 cf = tex2Dfetch(sConfidence, int2(id), 0);
        cf = IsNaN4(cf) ? 0.0 : saturate(cf);

        float logit = Launcher_Neural::ConfidenceLogit(
            float4(TrustLog(fine), TrustLog(coarse), TrustPx(fc - m), TrustPx(v)),
            float4(TrustPx(v - fc), alpha, cf.x, cf.z),
            float4(saturate(sc.z), saturate(sc.w), TrustLog(sqrt(max(sq_c - mean_c * mean_c, 0.0))), TrustLog(abs(mean_c - mean_p))),
            float4(clamp((zlo - zc) / zm, -1.0, 1.0), clamp((zhi - zc) / zm, -1.0, 1.0), TrustPx(pf - fc), log2(1.0 + spread) * 0.25));
        return (FRAME_COUNT <= 1 || IsOOB(pv) || IsNaN1(logit)) ? 0.0 : rcp(1.0 + exp(-logit));
    }

    float MatchHolds(uint2 id, float4 sc, float th[11])
    {
        float2 fc = tex2Dfetch(sRefinedFlow, int2(id), 0).xy;
        float2 uvc = (float2(id) + 0.5) / MODEL_Q_SIZE;
        float2 xc = ModelNorm(uvc);
        float2 mv = (ModelAt(th, xc, _BABA_MODEL_HAS_DEPTH ? sc.w : 0.0) - xc) / MODEL_NORM * (1.0 - RestSnap(ThetaPubAt(6, 1)));
        float held = 0.0;
        [branch]
        if (!IsInvalidFlow(fc) && !IsInvalidModel(mv) && all(abs(uvc + mv - 0.5) < 0.5))
        {
            float guard = tex2Dfetch(sConfidence, int2(id), 0).b;
            guard = IsNaN1(guard) ? 0.0 : saturate(guard);
            float2 err = BlockErrors(uvc, fc, mv);
            float2 wide = BlockErrorsWide(uvc, fc, mv);
            float r = max(err.y, ARB_NOISE) / max(err.x, ARB_NOISE), rw = max(wide.y, ARB_NOISE) / max(wide.x, ARB_NOISE);
            held = (1.0 - guard) * smoothstep(0.02, 0.1, saturate(sc.z)) * smoothstep(1.0, 1.2, sqrt(r * rw));
        }
        return held;
    }

    void VS_ModelDecision(in uint vid : SV_VertexID, out float4 pos : SV_Position, out float2 uv : TEXCOORD0,
                          nointerpolation out float4 fit0 : TEXCOORD1, nointerpolation out float4 fit1 : TEXCOORD2,
                          nointerpolation out float4 fit2 : TEXCOORD3, nointerpolation out float3 state : TEXCOORD4)
    {
        PostProcessVS(vid, pos, uv);
        bool started = FRAME_COUNT != 0;
        fit0 = float4(ThetaPubAt(0, 0), ThetaPubAt(1, 0), ThetaPubAt(2, 0), ThetaPubAt(3, 0));
        fit1 = float4(ThetaPubAt(4, 0), ThetaPubAt(5, 0), ThetaPubAt(6, 0), ThetaPubAt(7, 0));
        fit2 = float4(ThetaPubAt(8, 0), ThetaPubAt(9, 0), ThetaPubAt(10, 0), started ? ModelQuality() : 0.0);
        state = float3(started ? AlongTrust() : 0.0, ModelDepthOn() ? 1.0 : 0.0, started ? ModelHeld() : 0.0);
    }

    void PS_ModelDecision(float4 pos : SV_Position, float2 uv : TEXCOORD0,
                          nointerpolation float4 fit0 : TEXCOORD1, nointerpolation float4 fit1 : TEXCOORD2,
                          nointerpolation float4 fit2 : TEXCOORD3, nointerpolation float3 state : TEXCOORD4,
                          out float4 decision : SV_Target0, out float trusted : SV_Target1)
    {
        uint2 id = uint2(pos.xy);
        bool started = FRAME_COUNT != 0;
        bool depth_on = state.y > 0.5, solved = state.z > 0.0;
        float quality = fit2.w, trust = state.x;
        bool weighs = quality > 0.0;
        float th[11] = { fit0.x, fit0.y, fit0.z, fit0.w, fit1.x, fit1.y, fit1.z, fit1.w, fit2.x, fit2.y, fit2.z };
        float along = 0.0;
        [branch]
        if (trust > 0.0)
            along = trust * (1.0 - AlongKept(int2(id.xy), th));
        float4 sc = tex2Dfetch(sStructQ, int2(id.xy), 0);
        float alpha = 0.0;
        [branch]
        if (weighs)
        {
            int2 last = int2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H) - 1;
            float num = 0.0, wsum = 0.0, own = 1.0;
            bool far_round = true;
            [loop]
            for (int dy = -2; dy <= 2; ++dy)
            {
                [loop]
                for (int dx = -2; dx <= 2; ++dx)
                {
                    int2 at = int2(id) + int2(dx, dy);
                    float4 gate = tex2Dfetch(sModelGate, clamp(at, 0, last), 0);
                    bool there = all(at >= 0) && all(at <= last);
                    far_round = far_round && (!there || gate.w < MODEL_FAR_RHO);
                    if (!there || gate.x < 0.0)
                        continue;
                    float a = gate.y;
                    float stz = gate.z, stw = gate.w;
                    if (dx == 0 && dy == 0)
                        own = a;
                    float w = stz * exp(-0.22 * float(dx * dx + dy * dy));
                    if (depth_on)
                        w *= (abs(stw - sc.w) <= 0.1 * max(stw, sc.w) + 1e-5) ? 1.0 : 0.05;
                    num += w * a;
                    wsum += w;
                }
            }
            float prop = (wsum > 0.05) ? num / wsum : own;
            alpha = saturate(lerp(prop, own, saturate(sc.z))) * quality;
#if _BABA_MODEL_HAS_DEPTH
            [branch]
            if (depth_on && alpha < 0.999)
            {
                float agree = 0.0, count = 0.0;
                [loop]
                for (int oy = -MODEL_SURFACE_REACH; oy <= MODEL_SURFACE_REACH; oy += 2)
                {
                    [loop]
                    for (int ox = -MODEL_SURFACE_REACH; ox <= MODEL_SURFACE_REACH; ox += 2)
                    {
                        int2 at = int2(id) + int2(ox, oy);
                        float4 gate = tex2Dfetch(sModelGate, clamp(at, 0, last), 0);
                        float a = gate.x;
                        float stz = gate.z, stw = gate.w;
                        if (any(at < 0) || any(at > last) || a < 0.0 || !(stz > 0.3) || !(abs(stw - sc.w) <= 0.02 * max(stw, sc.w) + 1e-6))
                            continue;
                        agree += a;
                        count += 1.0;
                    }
                }
                if (count >= 20.0)
                    alpha = max(alpha, smoothstep(MODEL_SURFACE_AGREE_LO, MODEL_SURFACE_AGREE_HI, agree / count) * quality);
            }
#endif
            [branch]
            if (ModelRhoFar(sc.w, depth_on) && far_round && alpha > 0.02)
                alpha *= 1.0 - FarRefuses(id.xy, sc, th);
        }
        if (weighs || solved)
        {
            alpha = LostMatch(id.xy, sc, th, alpha, quality);
            [branch]
            if (weighs && alpha > 0.02)
            {
                float2 uvc = (float2(id.xy) + 0.5) / MODEL_Q_SIZE;
                float2 fc = tex2Dfetch(sRefinedFlow, int2(id.xy), 0).xy;
                if (!IsInvalidFlow(fc))
                {
                    float2 xc = ModelNorm(uvc);
                    float2 mv = (ModelAt(th, xc, _BABA_MODEL_HAS_DEPTH ? sc.w : 0.0) - xc) / MODEL_NORM;
                    if (!IsInvalidModel(mv))
                        alpha *= 1.0 - ArbiterVeto(uvc, sc, fc, mv, depth_on);
                }
            }
            float2 flicker = FlickerAndRest(id.xy, sc, th);
            if (weighs)
                alpha *= 1.0 - flicker.y;
            alpha = max(alpha, max(Unearned(id.xy, sc, th, depth_on), flicker.x));
            alpha *= weighs ? 1.0 : state.z;
            [branch]
            if (alpha > 0.0)
                alpha *= 1.0 - MatchHolds(id.xy, sc, th);
        }
        if (started)
            alpha = NearAlpha(id.xy, sc.w, alpha, depth_on);
        decision = float4(alpha, along, float2(-sin(sc.x), cos(sc.x)) * sqrt(LineLike(sc)));
        trusted = MotionTrust(id, sc, th, alpha, along, depth_on);
    }

    //=== Fuse
    float PixelRho(float2 uv, bool ignore_near)
    {
        float4 a = FlowRho(tex2DgatherR(sFlowDepthPoint, uv - 0.5 * bb::PixelSize));
        float4 b = FlowRho(tex2DgatherR(sFlowDepthPoint, uv + 0.5 * bb::PixelSize));
        float own = a.y;
        float3 one = float3(a.z, a.x, a.w), other = float3(b.x, b.z, b.y);
        float3 bend = abs(one + other - 2.0 * own);
        float off = max(bend.x, max(bend.y, bend.z));
        if (ignore_near && own <= MODEL_NEAR_LO)
        {
            one = (one > MODEL_NEAR_LO) ? 0.0 : one;
            other = (other > MODEL_NEAR_LO) ? 0.0 : other;
        }
        float3 nearer = max(one, other);
        return (off > 0.04 * own + 1e-6) ? max(own, max(nearer.x, max(nearer.y, nearer.z))) : own;
    }

    uint ModelDepthModeFuse() { return ModelDepthOn() ? 1u : ((_BABA_MODEL_HAS_DEPTH != 0 && DfmReadNow()) ? 2u : 0u); }

    void VS_ModelFuse(in uint id : SV_VertexID, out float4 pos : SV_Position, out float2 uv : TEXCOORD0,
                      nointerpolation out float4 fit0 : TEXCOORD1, nointerpolation out float4 fit1 : TEXCOORD2,
                      nointerpolation out float4 fit2 : TEXCOORD3, nointerpolation out float2 state : TEXCOORD4)
    {
        PostProcessVS(id, pos, uv);
        fit0 = float4(ThetaPubAt(0, 0), ThetaPubAt(1, 0), ThetaPubAt(2, 0), ThetaPubAt(3, 0));
        fit1 = float4(ThetaPubAt(4, 0), ThetaPubAt(5, 0), ThetaPubAt(6, 0), ThetaPubAt(7, 0));
        fit2 = float4(ThetaPubAt(8, 0), ThetaPubAt(9, 0), ThetaPubAt(10, 0), 1.0 - RestSnap(ThetaPubAt(6, 1)));
        state = float2(float(ModelDepthModeFuse()), ThetaPubAt(3, 6));
    }

    void PS_ModelFuse(float4 pos : SV_Position, float2 uv : TEXCOORD0,
                      nointerpolation float4 fit0 : TEXCOORD1, nointerpolation float4 fit1 : TEXCOORD2,
                      nointerpolation float4 fit2 : TEXCOORD3, nointerpolation float2 state : TEXCOORD4,
                      out float2 outFlow : SV_Target0, out float outConfidence : SV_Target1)
    {
        float2 flow = GetLod(sFinalFlow, uv).xy;
        float conf = GetLod(sModelTrust, uv).r;
        bool lost = IsInvalidFlow(flow);
        if (lost)
            flow = 0.0;
        if (IsNaN1(conf))
            conf = 0.0;
        float2 matched = flow;
        float alpha = GetLod(sModelAlpha, uv).r;
        alpha = lost ? 1.0 : (IsNaN1(alpha) ? 0.0 : saturate(alpha));
        float3 line_at = GetLod(sModelAlong, uv).yzw;
        float trust = IsNaN1(line_at.x) ? 0.0 : saturate(line_at.x);
        [branch]
        if (alpha > 0.0 || trust > 0.0)
        {
            float th[11] = { fit0.x, fit0.y, fit0.z, fit0.w, fit1.x, fit1.y, fit1.z, fit1.w, fit2.x, fit2.y, fit2.z };
#if _BABA_MODEL_HAS_DEPTH
            bool depth_on = state.x == 1.0;
            float rho = depth_on ? PixelRho(uv, state.y <= 0.5) : ModelRhoAt(uv, uint(state.x));
#else
            bool depth_on = false;
            float rho = 0.0;
#endif
            float off_near = 1.0 - ModelRhoNear(rho, depth_on) * (1.0 - state.y);
            float2 x = ModelNorm(uv);
            float2 m = (ModelAt(th, x, rho) - x) / MODEL_NORM * off_near * fit2.w;
            if (!IsInvalidModel(m))
            {
                float2 d = (flow - m) * MODEL_NORM;
                d -= line_at.yz * (dot(line_at.yz, d) * max(alpha, trust * off_near));
                flow = m + (1.0 - alpha) * d / MODEL_NORM;
            }
        }
        if (IsInvalidModel(flow))
            flow = matched;
        outFlow = flow;
        outConfidence = saturate(conf) * SpeedFall(flow, TRUST_SPEED_FALL);
    }

    //=== Depth from motion
    static const float DFM_RHO_MAX = 0.58;
    static const float DFM_BOOT_MEAN = 0.3;
    static const float DFM_BOOT_SPREAD = 0.12;
    static const float DFM_HIST_CAP = 8.0;
    static const float DFM_DECAY = 0.985;
    static const float DFM_MIN_PX = 0.15;
    static const float DFM_MAX_PX = 6.0;
    static const float DFM_BOOT_PX = 0.35;
    static const float DFM_BOOT_VARY = 0.1;
    static const float DFM_BOOT_SHARE = 0.25;
    static const float DFM_BOOT_FRAMES = 3.0;
    static const float DFM_FIT_AGREE = 0.35;
    static const float DFM_ESTABLISHED = 0.05;
    static const uint DFM_SUMS = 3u;
    static const uint DFM_EPI_STEP = 4u;
    static const float DFM_EPI_MIN = 100.0;
    static const float DFM_PHOTO_GAIN = 0.25;
    static const float DFM_PHOTO_STEP = 0.1;

    groupshared float4 gsDfm[256 * 3];
    groupshared float gsDfmT[4];
    groupshared float gsDfmRatio;

    void DfmReduce(uint gi)
    {
        [loop]
        for (uint s = 128u; s > 0u; s >>= 1u)
        {
            barrier();
            if (gi < s)
            {
                [unroll]
                for (uint k = 0u; k < DFM_SUMS; ++k)
                    gsDfm[gi * DFM_SUMS + k] += gsDfm[(gi + s) * DFM_SUMS + k];
            }
        }
        barrier();
    }

    float4 DfmSmallest(float a00, float a01, float a02, float a11, float a12, float a22)
    {
        float3 A[3] = { float3(a00, a01, a02), float3(a01, a11, a12), float3(a02, a12, a22) };
        float3 V[3] = { float3(1.0, 0.0, 0.0), float3(0.0, 1.0, 0.0), float3(0.0, 0.0, 1.0) };
        [loop]
        for (int sweep = 0; sweep < 8; ++sweep)
        {
            [unroll]
            for (int pq = 0; pq < 3; ++pq)
            {
                int p = (pq == 2) ? 1 : 0;
                int q = (pq == 0) ? 1 : 2;
                if (abs(A[p][q]) > 1e-30)
                {
                    float theta = 0.5 * (A[q][q] - A[p][p]) / A[p][q];
                    float t = ((theta >= 0.0) ? 1.0 : -1.0) / (abs(theta) + sqrt(theta * theta + 1.0));
                    float c = rsqrt(t * t + 1.0), s = t * c;
                    [unroll]
                    for (int k = 0; k < 3; ++k)
                    {
                        float akp = A[k][p], akq = A[k][q];
                        A[k][p] = c * akp - s * akq;
                        A[k][q] = s * akp + c * akq;
                    }
                    float3 ap = A[p], aq = A[q], vp = V[p], vq = V[q];
                    A[p] = c * ap - s * aq;
                    A[q] = s * ap + c * aq;
                    V[p] = c * vp - s * vq;
                    V[q] = s * vp + c * vq;
                }
            }
        }
        float e0 = A[0].x, e1 = A[1].y, e2 = A[2].z;
        float3 v = V[0];
        float elo = e0;
        float mid = min(e1, e2);
        if (e1 < e0 && e1 <= e2)
        {
            v = V[1];
            elo = e1;
            mid = min(e0, e2);
        }
        else if (e2 < e0 && e2 < e1)
        {
            v = V[2];
            elo = e2;
            mid = min(e0, e1);
        }
        return float4(v, (mid > 1e-30) ? max(elo, 0.0) / mid : 1.0);
    }

    bool DfmSample(uint2 q, float th[11], bool carried, out float2 x, out float2 xm, out float2 r, out float3 I, out float w,
                   out float rho0, out float c0)
    {
        x = 0.0;
        xm = 0.0;
        r = 0.0;
        I = 0.0;
        w = 0.0;
        rho0 = 0.0;
        c0 = 0.0;
        float2 f = tex2Dfetch(sRefinedFlow, int2(q), 0).xy;
        float4 st = tex2Dfetch(sStructQ, int2(q), 0);
        bool ok = !IsInvalidFlow(f) && st.z > 0.05 && !IsNaN4(st);
        if (ok)
        {
            if (carried)
            {
                rho0 = clamp(st.w, 0.0, DFM_RHO_MAX);
                float c = tex2Dfetch(sDfmDepthPoint, int2(q), 0).y;
                c0 = IsNaN1(c) ? 0.0 : max(c, 0.0);
            }
            float conf = tex2Dfetch(sConfidence, int2(q), 0).r;
            conf = IsNaN1(conf) ? 0.0 : saturate(conf);
            x = ModelNorm((float2(q) + 0.5) / MODEL_Q_SIZE);
            xm = ModelAt(th, x, rho0);
            r = (x + f * MODEL_NORM - xm) * MODEL_PX_PER_UNIT;
            ok = length(r) < DFM_MAX_PX;
            float l = LineLike(st);
            float2 n = float2(cos(st.x), sin(st.x));
            float2 tg = float2(-n.y, n.x);
            float sn = lerp(MODEL_TEX_NOISE, MODEL_LINE_NOISE, l);
            float an = 1.0 / (sn * sn);
            float at = (1.0 - l) / (MODEL_TEX_NOISE * MODEL_TEX_NOISE);
            I = float3(an * n.x * n.x + at * tg.x * tg.x, an * n.x * n.y + at * tg.x * tg.y,
                       an * n.y * n.y + at * tg.y * tg.y);
            w = st.z * (0.25 + 0.75 * conf);
        }
        return ok;
    }

    float DfmQuad(float3 I, float2 a, float2 b) { return a.x * (I.x * b.x + I.y * b.y) + a.y * (I.y * b.x + I.z * b.y); }

    bool DfmRuns() { return (_BABA_MODEL_HAS_DEPTH != 0) && FRAME_COUNT > 0 && !ModelDepthOn(); }

    void DfmEpipole(uint gi)
    {
        bool runs = DfmRuns();
        bool carried = runs && FRAME_COUNT > 1 && tex2Dfetch(stDfmEpi, int2(3, 0)).x == ModelFrameStamp(FRAME_COUNT - 1);
        barrier();
        float th[11];
        ModelLoadFit(th, false);
        uint2 grid = (uint2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H) + DFM_EPI_STEP - 1u) / DFM_EPI_STEP;
        uint count = runs ? grid.x * grid.y : 0u;
        float4 s[DFM_SUMS];
        [unroll]
        for (uint z = 0u; z < DFM_SUMS; ++z)
            s[z] = 0.0;
        [loop]
        for (uint i = gi; i < count; i += 256u)
        {
            float2 x, xm, r;
            float3 I;
            float w, rho0, c0;
            uint2 q = min(uint2(i % grid.x, i / grid.x) * DFM_EPI_STEP + DFM_EPI_STEP / 2u, uint2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H) - 1u);
            if (!DfmSample(q, th, carried, x, xm, r, I, w, rho0, c0))
                continue;
            float rl = length(r);
            float tr = I.x + I.z;
            if (!(rl > DFM_MIN_PX) || !(tr > 0.0))
                continue;
            float iso = saturate(4.0 * (I.x * I.z - I.y * I.y) / (tr * tr));
            float3 a = float3(-r.y, r.x, r.y * xm.x - r.x * xm.y) / rl;
            float wa = w * iso * saturate(rl * rl / 0.25);
            s[0].x += wa * a.x * a.x;
            s[0].y += wa * a.x * a.y;
            s[0].z += wa * a.x * a.z;
            s[0].w += wa * a.y * a.y;
            s[1].x += wa * a.y * a.z;
            s[1].y += wa * a.z * a.z;
            s[1].z += wa;
            s[1].w += 1.0;
            s[2].x += wa * rl;
        }
        [unroll]
        for (uint k = 0u; k < DFM_SUMS; ++k)
            gsDfm[gi * DFM_SUMS + k] = s[k];
        DfmReduce(gi);
        if (gi == 0u)
        {
            float4 e = DfmSmallest(gsDfm[0].x, gsDfm[0].y, gsDfm[0].z, gsDfm[0].w, gsDfm[1].x, gsDfm[1].y);
            gsDfmT[0] = e.x;
            gsDfmT[1] = e.y;
            gsDfmT[2] = e.z;
            bool fitted = ThetaAt(0, 1) > 0.5 && ThetaAt(1, 1) > DFM_FIT_AGREE;
            bool held = runs && fitted && gsDfm[1].w >= DFM_EPI_MIN && gsDfm[1].z > 0.0 && e.w < 0.5 && !IsNaN4(e) &&
                gsDfm[2].x > DFM_BOOT_PX * gsDfm[1].z;
            float4 before = tex2Dfetch(stDfmEpi, int2(0, 0));
            float streak = tex2Dfetch(stDfmEpi, int2(2, 0)).x;
            streak = (!IsNaN1(streak) && streak >= 0.0 && streak < 1e4) ? streak : 0.0;
            bool fresh = !carried;
            streak = fresh ? 0.0 : streak;
            bool same = !fresh && !IsNaN4(before) && abs(dot(normalize(e.xyz), normalize(before.xyz + 1e-20))) > 0.95;
            streak = held ? (same ? min(streak + 1.0, DFM_BOOT_FRAMES) : 1.0) : 0.0;
            gsDfmT[3] = (held && streak >= DFM_BOOT_FRAMES) ? 1.0 : 0.0;
            tex2Dstore(stDfmEpi, int2(2, 0), float4(streak, 0.0, 0.0, 0.0));
            tex2Dstore(stDfmEpi, int2(3, 0), float4(runs ? ModelFrameStamp(FRAME_COUNT) : -1.0, carried ? 2.0 : 0.0, 0.0, 0.0));
            gsDfmRatio = e.w;
        }
        barrier();
        float3 te = float3(gsDfmT[0], gsDfmT[1], gsDfmT[2]);
        [unroll]
        for (uint z2 = 0u; z2 < DFM_SUMS; ++z2)
            s[z2] = 0.0;
        [loop]
        for (uint j = gi; j < count; j += 256u)
        {
            float2 x, xm, r;
            float3 I;
            float w, rho0, c0;
            uint2 q = min(uint2(j % grid.x, j / grid.x) * DFM_EPI_STEP + DFM_EPI_STEP / 2u, uint2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H) - 1u);
            if (!DfmSample(q, th, carried, x, xm, r, I, w, rho0, c0))
                continue;
            bool measured = c0 > DFM_ESTABLISHED;
            if (measured)
            {
                s[2].x += c0;
                s[2].y += c0 * rho0;
            }
            float2 d = float2(te.x - te.z * xm.x, te.y - te.z * xm.y);
            float dd = DfmQuad(I, d, d);
            if (!(dd > 1e-12) || !(length(r) > DFM_MIN_PX))
                continue;
            float qv = DfmQuad(I, d, r) / dd;
            if (!(abs(qv) < 1e6))
                continue;
            s[0].x += w;
            s[0].y += w * qv;
            s[0].z += w * qv * qv;
            if (measured)
            {
                float v = w * c0;
                s[0].w += v;
                s[1].x += v * qv;
                s[1].y += v * qv * qv;
                s[1].z += v * rho0;
                s[1].w += v * qv * rho0;
                s[2].w += v * rho0 * rho0;
            }
        }
        barrier();
        [unroll]
        for (uint k2 = 0u; k2 < DFM_SUMS; ++k2)
            gsDfm[gi * DFM_SUMS + k2] = s[k2];
        DfmReduce(gi);
        if (gi == 0u && runs)
        {
            float sw = gsDfm[0].x;
            float mq = gsDfm[0].y / max(sw, 1e-12);
            float vq = max(gsDfm[0].z / max(sw, 1e-12) - mq * mq, 0.0);
            float fill = (gsDfm[2].x > 0.0) ? gsDfm[2].y / gsDfm[2].x : 0.0;
            bool ok = gsDfmT[3] > 0.5 && sw > 0.0 && vq > DFM_BOOT_VARY * DFM_BOOT_VARY &&
                vq > DFM_BOOT_SHARE * (vq + mq * mq);
            float a = 0.0, b = 0.0;
            float sv = gsDfm[0].w;
            if (ok && !(sv > 0.02 * sw))
            {
                a = DFM_BOOT_SPREAD * rsqrt(vq);
                b = DFM_BOOT_MEAN - a * mq;
            }
            else if (ok)
            {
                float mqv = gsDfm[1].x / sv;
                float vqv = gsDfm[1].y / sv - mqv * mqv;
                float mrv = gsDfm[1].z / sv;
                float vrv = gsDfm[2].w / sv - mrv * mrv;
                float cov = gsDfm[1].w / sv - mqv * mrv;
                ok = vqv > 1e-12 && vrv > 1e-8 && abs(cov) > 0.3 * sqrt(vqv * vrv);
                a = ok ? cov / vqv : 0.0;
                b = ok ? mrv - a * mqv : 0.0;
            }
            tex2Dstore(stDfmEpi, int2(0, 0), float4(te, ok ? 1.0 : 0.0));
            tex2Dstore(stDfmEpi, int2(1, 0), float4(a, b, fill, gsDfmRatio));
        }
    }

    void CS_ModelFinish(uint3 tid : SV_GroupThreadID)
    {
        [branch]
        if (tid.x == 0u)
            ModelPublish();
        barrier();
        NearVote(tid.x);
        barrier();
        DfmEpipole(tid.x);
    }

    bool DfmRanNow() { return tex2Dfetch(sDfmEpi, int2(3, 0), 0).x == ModelFrameStamp(FRAME_COUNT) && DfmRuns(); }

    float4 ModelGateAt(int2 q)
    {
        float2 f = tex2Dfetch(sRefinedFlow, q, 0).xy;
        float4 gate = float4(-1.0, -1.0, 0.0, 0.0);
        if (FRAME_COUNT != 0 && !IsInvalidFlow(f))
        {
            float th[11];
            [unroll]
            for (int k = 0; k < 11; ++k)
                th[k] = ThetaPubAt(k, 0);
            float rest_share = ThetaPubAt(6, 1);
            float resting = smoothstep(0.5, 0.7, IsNaN1(rest_share) ? 0.0 : rest_share);
            float4 st = tex2Dfetch(sStructQ, q, 0);
            float a = GateAlpha(st, f, ModelNorm((float2(q) + 0.5) / MODEL_Q_SIZE), th);
            float rest = a;
            if (all(abs(f * MODEL_NORM * MODEL_PX_PER_UNIT) < 0.01))
                rest *= (st.z > 0.3 && LineLike(st) < 0.5) ? 0.0 : 1.0 - resting;
            gate = float4(a, rest, st.zw);
        }
        return gate;
    }

    void CS_ModelGate(uint3 id : SV_DispatchThreadID)
    {
        if (any(id.xy >= uint2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H)))
            return;
        tex2Dstore(stModelGate, int2(id.xy), ModelGateAt(int2(id.xy)));
        if (!DfmRanNow())
            return;
        bool carried = DfmReadNow();
        float th[11];
        ModelLoadFit(th, false);
        float2 x, xm, r;
        float3 I;
        float w, rho0, c0;
        bool have = DfmSample(id.xy, th, carried, x, xm, r, I, w, rho0, c0);
        if (!have && carried)
        {
            rho0 = tex2Dfetch(sStructQ, int2(id.xy), 0).w;
            float c = tex2Dfetch(sDfmDepthPoint, int2(id.xy), 0).y;
            c0 = IsNaN1(c) ? 0.0 : max(c, 0.0);
        }
        rho0 = IsNaN1(rho0) ? 0.0 : clamp(rho0, 0.0, DFM_RHO_MAX);
        float meas = rho0, wm = 0.0;
        bool fitted = ThetaAt(0, 1) > 0.5 && ThetaAt(1, 1) > DFM_FIT_AGREE;
        bool gn = false;
        if (have && fitted)
        {
            float2 J = (ModelAt(th, x, rho0 + 0.05) - xm) * (MODEL_PX_PER_UNIT / 0.05);
            float4 e0 = tex2Dfetch(sDfmEpi, int2(0, 0), 0);
            float4 e1 = tex2Dfetch(sDfmEpi, int2(1, 0), 0);
            if (carried && dot(J, J) > 4.0)
            {
                float2 Jn = J / MODEL_PX_PER_UNIT;
                float2 texel = 2.0 * bb::PixelSize;
                float to_unit = 0.5 * MODEL_PX_PER_UNIT;
                float num = 0.0, den = 0.0;
                [unroll]
                for (uint sp = 0u; sp < 4u; ++sp)
                {
                    float2 u = (float2(id.xy) * 4.0 + float2(1.0 + 2.0 * float(sp & 1u), 1.0 + 2.0 * float(sp >> 1u))) * bb::PixelSize;
                    float2 xs = ModelNorm(u);
                    float2 xms = ModelAt(th, xs, rho0);
                    float2 uvp = xms / MODEL_NORM + 0.5;
                    float lc = tex2Dlod(sCurrLuma, float4(u, 0, 1)).r;
                    float lp = tex2Dlod(sPrevLuma, float4(uvp, 0, 1)).r;
                    float2 g = 0.5 * float2(
                        tex2Dlod(sPrevLuma, float4(uvp + float2(texel.x, 0.0), 0, 1)).r -
                            tex2Dlod(sPrevLuma, float4(uvp - float2(texel.x, 0.0), 0, 1)).r,
                        tex2Dlod(sPrevLuma, float4(uvp + float2(0.0, texel.y), 0, 1)).r -
                            tex2Dlod(sPrevLuma, float4(uvp - float2(0.0, texel.y), 0, 1)).r) * to_unit;
                    float gg = dot(g, g);
                    if (all(uvp >= texel) && all(uvp <= 1.0 - texel) && gg > 1e-6)
                    {
                        float rr = lp - lc;
                        float e = (rr / sqrt(gg)) * MODEL_PX_PER_UNIT / MODEL_PHOTO_SIGMA;
                        float tk = saturate(1.0 - e * e);
                        float gj = dot(g, Jn);
                        num += tk * tk * rr * gj;
                        den += tk * tk * gj * gj;
                    }
                }
                if (den > 1e-9)
                {
                    meas = rho0 - clamp(num / den, -DFM_PHOTO_STEP, DFM_PHOTO_STEP);
                    wm = w * saturate(den * DFM_PHOTO_GAIN);
                    gn = true;
                }
            }
            else if (e0.w > 0.5 && length(r) > DFM_MIN_PX)
            {
                float2 d = float2(e0.x - e0.z * xm.x, e0.y - e0.z * xm.y);
                float dd = DfmQuad(I, d, d);
                if (dd > 1e-12)
                {
                    meas = e1.x * (DfmQuad(I, d, r) / dd) + e1.y;
                    wm = w;
                }
            }
            if (IsNaN1(meas) || IsNaN1(wm) || !(abs(meas) < 1e4))
            {
                meas = rho0;
                wm = 0.0;
            }
            meas = clamp(meas, 0.0, DFM_RHO_MAX);
        }
        float ch = min(c0, DFM_HIST_CAP);
        float tot = ch + wm;
        float rho = (tot > 1e-6) ? (rho0 * ch + meas * wm) / tot : rho0;
        tex2Dstore(stDfmAcc, int2(id.xy), float4(clamp(rho, 0.0, DFM_RHO_MAX), tot, meas, gn ? wm : -wm));
    }

    void CS_ExportFlow(uint3 id : SV_DispatchThreadID)
    {
        if (any(id.xy >= uint2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H)))
            return;
        float2 own = tex2Dfetch(sRefinedFlow, int2(id.xy), 0).xy;
        float2 trusted = tex2Dfetch(sConfidence, int2(id.xy), 0).rg;
        trusted.x = IsNaN1(trusted.x) ? 0.0 : saturate(trusted.x);
        trusted.y = IsNaN1(trusted.y) ? 0.0 : saturate(trusted.y);
        tex2Dstore(stPrevFlow, int2(id.xy), float4(IsInvalidFlow(own) ? float2(0.0, 0.0) : own, 0.0, 0.0));
        tex2Dstore(stPrevConfidence, int2(id.xy), float4(trusted, 0.0, 0.0));
        if (!DfmRanNow())
            return;
        float2 uv = (float2(id.xy) + 0.5) / MODEL_Q_SIZE;
        float2 v = GetLod(sMotionLinear, uv).xy;
        if (IsInvalidModel(v))
            v = 0.0;
        float fill = tex2Dfetch(sDfmEpi, int2(1, 0), 0).z;
        fill = IsNaN1(fill) ? 0.0 : clamp(fill, 0.0, DFM_RHO_MAX);
        float2 src = uv + v;
        float num = 0.0, den = 0.0, gs = 0.0;
        if (!IsOOB(src))
        {
            float2 base = src * MODEL_Q_SIZE - 0.5;
            int2 b0 = int2(floor(base));
            [unroll]
            for (int dy = -1; dy <= 2; ++dy)
            {
                [unroll]
                for (int dx = -1; dx <= 2; ++dx)
                {
                    int2 p = clamp(b0 + int2(dx, dy), int2(0, 0), int2(_BABA_MODEL_Q_W, _BABA_MODEL_Q_H) - 1);
                    float2 o = float2(b0 + int2(dx, dy)) - base;
                    float g = exp(-0.5 * dot(o, o));
                    float4 a = tex2Dfetch(sDfmAcc, p, 0);
                    float c = IsNaN1(a.y) ? 0.0 : max(a.y, 0.0);
                    float rr = IsNaN1(a.x) ? 0.0 : a.x;
                    num += g * c * rr;
                    den += g * c;
                    gs += g;
                }
            }
        }
        float c = (gs > 0.0) ? DFM_DECAY * den / gs : 0.0;
        float rho = (den > 1e-4) ? num / den : fill;
        tex2Dstore(stDfmDepth, int2(id.xy), float4(1.0 - clamp(rho, 0.0, DFM_RHO_MAX), c, 0.0, 0.0));
    }
#endif

    //------------------------|
    // :: Depth and Normals ::|
    //------------------------|
    struct PrepassVS_OUTPUT
    {
        float4 vpos : SV_Position;
        float2 uv : TEXCOORD0;
        float2 pScale : TEXCOORD1;
    };

    float2 ReconstructionScale()
    {
        float y = tan(ReconstructionFOV * DEG2RAD * 0.5);
        return float2(y * bb::AspectRatio, y);
    }

    void VS_Prepass(in uint id : SV_VertexID, out PrepassVS_OUTPUT output)
    {
        output.uv.x = (id == 2) ? 2.0 : 0.0;
        output.uv.y = (id == 1) ? 2.0 : 0.0;
        output.vpos = float4(output.uv * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0);
        output.pScale = ReconstructionScale();
    }

    //=== Edge flicker guard
    static const float DEPTH_FLIP = 0.02;
    static const float DEPTH_WOBBLE = 0.004;
    static const float DEPTH_WOBBLE_SHARE = 0.9;
    static const float FLIP_RISE = 0.1;
    static const float FLIP_FALL = 0.03;
    static const float FLIP_HOLD = 0.12;

    static const int2 NORMAL_RING[16] = { int2(-2, -2), int2(-1, -2), int2(0, -2), int2(1, -2), int2(2, -2), int2(-2, -1), int2(2, -1), int2(-2, 0),
                                          int2(2, 0), int2(-2, 1), int2(2, 1), int2(-2, 2), int2(-1, 2), int2(0, 2), int2(1, 2), int2(2, 2) };

    float2 PackEdgeNormal(float3 n)
    {
        n /= max(abs(n.x) + abs(n.y) + abs(n.z), 1e-6);
        return n.z <= 0.0 ? n.xy : (1.0 - abs(n.yx)) * (n.xy >= 0.0 ? 1.0 : -1.0);
    }

    float3 UnpackEdgeNormal(float2 e)
    {
        float3 n = float3(e, abs(e.x) + abs(e.y) - 1.0);
        n.xy = n.z <= 0.0 ? n.xy : (1.0 - abs(n.yx)) * (n.xy >= 0.0 ? 1.0 : -1.0);
        return NM_SafeNormalize(n);
    }

    void PS_DepthLuma(PrepassVS_OUTPUT input, out float depth : SV_Target0, out float luma : SV_Target1, out float4 edge : SV_Target2)
    {
        depth = NM_SafeDepth(bb::GetLinearizedDepth(input.uv));
        edge = float4(depth, 0.0, tex2Dfetch(sPrevEdge, int2(input.vpos.xy), 0).zw);
        [branch]
        if (NORMAL_STABILITY > 0 && FRAME_COUNT > 1)
        {
            float2 velocity = GetLod(BaBa_Launcher::sMotionVectors, input.uv).xy;
            float2 previousUV = input.uv + (IsInvalidFlow(velocity) ? 0.0 : velocity);
            float still = IsInvalidFlow(velocity) ? 0.0 : saturate(1.0 - length(velocity * bb::ScreenSize) / 4.0);
            float2 before = GetLod(sPrevEdge, previousUV).xy;
            bool known = all(previousUV >= 0.0) && all(previousUV <= 1.0) && before.x > 0.0 && !IsNaN1(before.x) && !IsNaN1(before.y);
            bool held = known && before.y < 0.0;
            float moved = abs(before.x - depth) / max(min(before.x, depth), 1e-6);
            bool same = moved <= (held ? DEPTH_FLIP : lerp(DEPTH_FLIP, DEPTH_WOBBLE, still));
            float flipped = same == held ? 1.0 : 0.0;
            edge.y = known ? lerp(saturate(abs(before.y)), flipped, flipped > 0.0 ? FLIP_RISE : FLIP_FALL) : 0.0;
            [branch]
            if (edge.y > FLIP_HOLD)
            {
                float front = depth, back = depth, bend = 0.0;
                [unroll]
                for (int i = 0; i < 4; i++)
                {
                    float2 o = (i < 3 ? float2(i - 1, -1.0) : float2(-1.0, 0.0)) * bb::PixelSize;
                    float a = NM_SafeDepth(bb::GetLinearizedDepth(input.uv + o));
                    float b = NM_SafeDepth(bb::GetLinearizedDepth(input.uv - o));
                    front = min(front, min(a, b));
                    back = max(back, max(a, b));
                    bend = max(bend, abs(depth / max(a, 1e-6) + depth / max(b, 1e-6) - 2.0));
                }
                bool replaced = bend > DEPTH_FLIP && depth - front > DEPTH_FLIP * front;
                float steady = lerp(depth, clamp(before.x, front, back), DEPTH_WOBBLE_SHARE * still);
                [branch]
                if (still > 0.0 && held && !same && !replaced && before.x < depth)
                {
                    float nearest = DEPTH_FLIP * before.x;
                    [loop]
                    for (int k = 0; k < 16; k++)
                    {
                        float a = NM_SafeDepth(bb::GetLinearizedDepth(input.uv + float2(NORMAL_RING[k]) * bb::PixelSize));
                        bool closer = abs(a - before.x) < nearest;
                        nearest = closer ? abs(a - before.x) : nearest;
                        front = closer ? a : front;
                        replaced = replaced || closer;
                    }
                }
                front = lerp(front, before.x, abs(before.x - front) < DEPTH_FLIP * front ? DEPTH_WOBBLE_SHARE * still : 0.0);
                depth = replaced ? front : (moved < DEPTH_FLIP ? steady : depth);
                edge.x = depth;
                edge.y = replaced ? -edge.y : edge.y;
            }
        }
        luma = CurrentLuma(input.uv);
    }

    //=== Normal smoothing
    static const float NORMAL_HISTORY_SHARE[4] = { 0.0, 0.6, 0.88, 0.95 };
    static const float NORMAL_HISTORY_AGREE_LO = 0.9;
    static const float NORMAL_HISTORY_AGREE_HI = 0.985;
    static const float NORMAL_HISTORY_DEPTH = 0.1;
    static const float NORMAL_BROKEN_LO = 0.8;
    static const float NORMAL_BROKEN_HI = 0.93;
    static const float NORMAL_BROKEN_DEPTH = 0.05;
    static const float NORMAL_BROKEN_KEEP = 0.8;
    static const float NORMAL_BROKEN_SHARE = 0.93;
    static const float NORMAL_BROKEN_SHARE_FAST = 0.75;
    static const float NORMAL_UNKNOWN_TURN_FALL = 0.1;

    float4 HalfNormalLevel(float4 vpos, float2 pScale, sampler sPacked, int level, int stepPx, int kind)
    {
        int2 home = int2(vpos.xy);
        float4 result;
        [branch]
        if (NORMAL_SMOOTHING < level)
            result = tex2Dfetch(sPacked, home, 0);
        else
        {
            float4 n = (kind == 0) ? NM_PlaneFitLattice(home, stepPx, sPacked, pScale)
                                   : NM_FacetSmoothLattice(home, stepPx, kind == 1, sPacked, pScale);
            result = NM_PackNormalDepth(n.xyz, n.w);
        }
        return result;
    }

    void PS_NormalSmooth1(PrepassVS_OUTPUT input, out float4 outNormal : SV_Target0, out float4 outHistory : SV_Target1)
    {
        outHistory = tex2Dfetch(BaBa_Launcher::sNormalHistory0, int2(input.vpos.xy), 0);
        int2 home = int2(input.vpos.xy) * 2;
        float4 n = NM_PlaneFitDepth(home, BaBa_Launcher::sLinearDepth, input.pScale, NORMAL_SMOOTHING > 0);
        outNormal = NM_PackNormalDepth(n.xyz, n.w);
    }

    void PS_NormalSmooth2(PrepassVS_OUTPUT input, out float4 outNormal : SV_Target) { outNormal = HalfNormalLevel(input.vpos, input.pScale, sNormalHalfA, 2, 4, 0); }
    void PS_NormalFacet1(PrepassVS_OUTPUT input, out float4 outNormal : SV_Target) { outNormal = HalfNormalLevel(input.vpos, input.pScale, sNormalHalfB, 3, 2, 1); }
    void PS_NormalFacet2(PrepassVS_OUTPUT input, out float4 outNormal : SV_Target) { outNormal = HalfNormalLevel(input.vpos, input.pScale, sNormalHalfA, 3, 4, 2); }

    //=== Normal stability
    struct TemporalVS_OUTPUT
    {
        float4 vpos : SV_Position;
        float2 uv : TEXCOORD0;
        float2 pScale : TEXCOORD1;
        nointerpolation float4 turnX : TEXCOORD2;
        nointerpolation float3 turnY : TEXCOORD3;
        nointerpolation float3 turnZ : TEXCOORD4;
    };

    void VS_NormalTemporal(in uint id : SV_VertexID, out TemporalVS_OUTPUT output)
    {
        PrepassVS_OUTPUT o;
        VS_Prepass(id, o);
        output.vpos = o.vpos;
        output.uv = o.uv;
        output.pScale = o.pScale;
        output.turnX = float4(1.0, 0.0, 0.0, 0.0);
        output.turnY = float3(0.0, 1.0, 0.0);
        output.turnZ = float3(0.0, 0.0, 1.0);
#if _BABA_FLOW_COMPUTE
        float t = o.pScale.y;
        float known = (FRAME_COUNT > 1 && ModelDepthOn()) ? ModelSupport() : 0.0;
        [branch]
        if (known > 0.0)
        {
            output.turnX = float4(ThetaPubAt(0, 0), -ThetaPubAt(1, 0), ThetaPubAt(2, 0) * t, known);
            output.turnY = float3(-ThetaPubAt(3, 0), ThetaPubAt(4, 0), -ThetaPubAt(5, 0) * t);
            output.turnZ = float3(ThetaPubAt(6, 0) / t, -ThetaPubAt(7, 0) / t, 1.0);
        }
#endif
    }

    float4 PS_NormalTemporal(TemporalVS_OUTPUT input) : SV_Target
    {
        int2 home = int2(input.vpos.xy);
        float4 current;
        [branch]
        if (NORMAL_SMOOTHING < 3)
            current = NM_UnpackNormalDepth(tex2Dfetch(sNormalHalfB, home, 0));
        else
            current = NM_FacetSmoothLattice(home, 8, true, sNormalHalfB, input.pScale);
        float mark = 0.0;

        float2 uv = (float2(home * 2) + 0.5) * bb::PixelSize;
        float2 velocity = GetLod(BaBa_Launcher::sMotionVectors, uv).xy;
        float2 previousUV = uv + velocity;
        [branch]
        if (NORMAL_STABILITY > 0 && FRAME_COUNT > 1 && current.a < 0.999 && !IsInvalidFlow(velocity) &&
            all(previousUV >= 0.0) && all(previousUV <= 1.0))
        {
            int2 size = int2((BUFFER_WIDTH + 1) / 2, (BUFFER_HEIGHT + 1) / 2);
            float2 at = (previousUV * bb::ScreenSize - 0.5) * 0.5;
            int2 base = int2(floor(at));
            float2 f = at - float2(base);
            float3 lo = current.rgb, hi = current.rgb, other = current.rgb, mean = 0.0;
            float3 around[9];
            float least = 1.0;
            [unroll]
            for (int k = 0; k < 9; k++)
            {
                float3 n = NM_UnpackNormalDepth(tex2Dfetch(sNormalHalfB, clamp(home + int2(k % 3, k / 3) - 1, 0, size - 1), 0)).rgb;
                around[k] = n;
                mean += n;
                lo = min(lo, n);
                hi = max(hi, n);
                float a = dot(n, current.rgb);
                other = (a < least) ? n : other;
                least = min(least, a);
            }
            float twoSided = 0.0;
            [unroll]
            for (int m = 0; m < 9; m++)
                twoSided += max(dot(around[m], current.rgb), dot(around[m], other)) / 9.0;
            float broken = 1.0 - smoothstep(NORMAL_BROKEN_LO, NORMAL_BROKEN_HI, twoSided);
            float3 previous = 0.0;
            float share = 0.0, wasBroken = 0.0, seen = 0.0;
            [unroll]
            for (int i = 0; i < 4; i++)
            {
                int2 o = int2(i % 2, i / 2);
                float4 h = tex2Dfetch(BaBa_Launcher::sNormalHistory1, clamp(base + o, 0, size - 1), 0);
                float marked = NM_BrokenMark(h.rgb);
                h.rgb = NM_SafeNormalize(h.r * input.turnX.xyz + h.g * input.turnY + h.b * input.turnZ);
                float w = (o.x == 0 ? 1.0 - f.x : f.x) * (o.y == 0 ? 1.0 - f.y : f.y);
                w *= abs(current.a - h.a) < NORMAL_HISTORY_DEPTH * max(current.a, h.a) ? 1.0 : 0.0;
                wasBroken += marked * w;
                seen += w;
                w *= max(max(broken, marked), smoothstep(NORMAL_HISTORY_AGREE_LO, NORMAL_HISTORY_AGREE_HI, dot(current.rgb, h.rgb)));
                previous += h.rgb * w;
                share += w;
            }
#if _BABA_FLOW_COMPUTE
            float flowConfidence = GetLod(sModelTrust, uv).r;
#else
            float flowConfidence = GetLod(BaBa_Launcher::sMotionConfidence, uv).r;
#endif
            flowConfidence = !IsNaN1(flowConfidence) ? saturate(flowConfidence) : 0.0;
            flowConfidence *= lerp(SpeedFall(velocity, NORMAL_UNKNOWN_TURN_FALL), 1.0, input.turnX.w);
            broken = (seen > 1e-3) ? lerp(broken, wasBroken / seen, NORMAL_BROKEN_KEEP) : broken;
            [branch]
            if (broken > 0.0)
            {
                [unroll]
                for (int g = 0; g < 16; g++)
                {
                    int2 o = NORMAL_RING[g];
                    float4 n = NM_UnpackNormalDepth(tex2Dfetch(sNormalHalfB, clamp(home + o, 0, size - 1), 0));
                    mean += n.rgb * (abs(n.a - current.a) < NORMAL_BROKEN_DEPTH * current.a ? 1.0 : 0.0);
                }
                float3 smoothed = NM_SafeNormalize(mean);
                current.rgb = NM_SafeNormalize(lerp(current.rgb, smoothed, broken));
                lo = lerp(lo, -1.0, broken);
                hi = lerp(hi, 1.0, broken);
            }
            previous /= max(share, 1e-3);
            previous = clamp(previous, lo, hi);
            if (share > 1e-3)
            {
                float steady = NORMAL_HISTORY_SHARE[clamp(NORMAL_STABILITY, 0, 3)] * flowConfidence;
                float brokenShare = lerp(NORMAL_BROKEN_SHARE, NORMAL_BROKEN_SHARE_FAST, saturate(length(velocity * bb::ScreenSize) / 4.0));
                current.rgb = lerp(current.rgb, previous, saturate(lerp(steady, brokenShare, broken) * share));
            }
            mark = broken;
        }
        current = NM_SanitizeNormalData(current);
        return float4(current.rgb * (1.0 - 0.5 * mark), current.a);
    }

    //=== Published normals
    struct PublishVS_OUTPUT
    {
        float4 vpos : SV_Position;
        float2 uv : TEXCOORD0;
        float2 pScale : TEXCOORD1;
        nointerpolation float noise : TEXCOORD2;
    };

    void VS_NormalPublishIf(uint id, bool runs, out PublishVS_OUTPUT output)
    {
        PrepassVS_OUTPUT o;
        VS_Prepass(id, o);
        output.vpos = runs ? o.vpos : float4(0.0, 0.0, 0.0, 1.0);
        output.uv = o.uv;
        output.pScale = o.pScale;
        output.noise = NM_DepthNoise(o.pScale);
    }
    void VS_NormalPublish(in uint id : SV_VertexID, out PublishVS_OUTPUT output) { VS_NormalPublishIf(id, TEXTURED_NORMALS <= 0, output); }
    void VS_NormalPublishTextured(in uint id : SV_VertexID, out PublishVS_OUTPUT output) { VS_NormalPublishIf(id, TEXTURED_NORMALS > 0, output); }

    static const float NORMAL_FLIP = 0.985;
    static const float NORMAL_FLIP_SHARE = 0.92;
    static const float NORMAL_FLIP_SHARE_FAST = 0.6;

    float4 PublishedNormal(PublishVS_OUTPUT input, out float4 edge)
    {
        int2 home = int2(input.vpos.xy);
        edge = tex2Dfetch(sEdge, home, 0);
        float4 normal = NM_UpsampleLattice(home, BaBa_Launcher::sLinearDepth, BaBa_Launcher::sNormalHistory0,
                                           input.pScale, input.noise, NORMAL_SMOOTHING > 0);
        [branch]
        if (NORMAL_STABILITY > 0 && FRAME_COUNT > 1)
        {
            float2 velocity = tex2Dfetch(BaBa_Launcher::sMotionVectors, home, 0).xy;
            float2 at = input.vpos.xy - 0.5 + (IsInvalidFlow(velocity) ? 0.0 : velocity * bb::ScreenSize);
            int2 size = int2(BUFFER_WIDTH, BUFFER_HEIGHT);
            float3 before = UnpackEdgeNormal(tex2Dfetch(sEdge, clamp(int2(floor(at + 0.5)), 0, size - 1), 0).zw);
            bool known = all(at >= 0.0) && all(at <= float2(size - 1)) && !IsNaN1(before.x + before.y + before.z);
            [branch]
            if (known && dot(before, normal.rgb) < NORMAL_FLIP)
            {
                float rate = lerp(abs(edge.y), 1.0, FLIP_RISE);
                edge.y = edge.y < 0.0 ? -rate : rate;
                [branch]
                if (rate > FLIP_HOLD)
                {
                    int2 base = int2(floor(at));
                    float2 f = at - float2(base);
                    float3 held = 0.0;
                    [unroll]
                    for (int i = 0; i < 4; i++)
                    {
                        int2 o = int2(i % 2, i / 2);
                        float3 n = UnpackEdgeNormal(tex2Dfetch(sEdge, clamp(base + o, 0, size - 1), 0).zw);
                        held += n * (o.x == 0 ? 1.0 - f.x : f.x) * (o.y == 0 ? 1.0 - f.y : f.y);
                    }
                    int2 lattice = int2((BUFFER_WIDTH + 1) / 2, (BUFFER_HEIGHT + 1) / 2);
                    float3 lo = normal.rgb, hi = normal.rgb;
                    [unroll]
                    for (int k = 0; k < 9; k++)
                    {
                        int2 q = clamp(int2(input.vpos.xy * 0.5) + int2(k % 3, k / 3) - 1, 0, lattice - 1);
                        float3 n = NM_SafeNormalize(tex2Dfetch(BaBa_Launcher::sNormalHistory0, q, 0).rgb);
                        lo = min(lo, n);
                        hi = max(hi, n);
                    }
                    held = clamp(held, lo, hi);
                    float share = lerp(NORMAL_FLIP_SHARE, NORMAL_FLIP_SHARE_FAST, saturate(length(velocity * bb::ScreenSize) / 8.0));
                    normal.rgb = NM_SafeNormalize(lerp(normal.rgb, held, share));
                }
            }
        }
        edge.zw = PackEdgeNormal(normal.rgb);
        return normal;
    }

    void PS_NormalPublish(PublishVS_OUTPUT input, out float4 normal : SV_Target0, out float luma : SV_Target1, out float4 edge : SV_Target2)
    {
        normal = PublishedNormal(input, edge);
        luma = tex2Dfetch(sCurrLuma, int2(input.vpos.xy), 0).r;
    }

    //=== Textured normals
    static const float TEXTURED_NORMAL_STRENGTH[4] = { 0.0, 0.5, 1.5, 4.0 };

    void PS_NormalPublishTextured(PublishVS_OUTPUT input, out float4 normal : SV_Target0, out float luma : SV_Target1,
                                  out float4 geometric : SV_Target2, out float4 edge : SV_Target3)
    {
        geometric = PublishedNormal(input, edge);
#if _BABA_FLOW_COMPUTE
        geometric = f16tof32(f32tof16(geometric));
#endif
        luma = tex2Dfetch(sCurrLuma, int2(input.vpos.xy), 0).r;
        normal = geometric;
        [branch]
        if (normal.a < 0.999)
            normal.rgb = NM_ApplyTextureBump(normal.rgb, input.uv, bb::BackBuffer, bb::PixelSize,
                TEXTURED_NORMAL_STRENGTH[clamp(TEXTURED_NORMALS, 0, 3)], 0.0);
    }

#if BABA_LAUNCHER_DEBUG
    //------------|
    // :: Debug ::|
    //------------|
    float3 MotionToColor(float2 motion)
    {
        float angle = atan2(-motion.y, -motion.x) / 6.283 + 0.5;
        float raw_length = length(motion) / (15.0 * bb::PixelSize.x);
        float compressed = raw_length / (1.0 + raw_length * 1.4);
        float boosted = pow(compressed, 0.5);
        float magnitude = saturate(lerp(compressed, boosted, saturate(raw_length * 3.0)));
        float3 hsv = float3(angle, 1, magnitude);
        float4 K = float4(1, 2.0 / 3.0, 1.0 / 3.0, 3);
        float3 p = abs(frac(hsv.xxx + K.xyz) * 6 - K.www);
        return hsv.z * lerp(K.xxx, clamp(p - K.xxx, 0, 1), hsv.y) + 0.1;
    }

    float sdSegment(float2 p, float2 a, float2 b)
    {
        float2 pa = p - a;
        float2 ba = b - a;
        float h = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-6));
        return length(pa - ba * h);
    }

    // Based on Inigo Quilez's sdTriangle
    float sdTriangle(float2 p, float2 p0, float2 p1, float2 p2)
    {
        float2 e0 = p1 - p0, e1 = p2 - p1, e2 = p0 - p2;
        float2 v0 = p - p0, v1 = p - p1, v2 = p - p2;
        float2 pq0 = v0 - e0 * saturate(dot(v0, e0) / dot(e0, e0));
        float2 pq1 = v1 - e1 * saturate(dot(v1, e1) / dot(e1, e1));
        float2 pq2 = v2 - e2 * saturate(dot(v2, e2) / dot(e2, e2));
        float s = sign(e0.x * e2.y - e0.y * e2.x);
        float2 d0 = float2(dot(pq0, pq0), s * (v0.x * e0.y - v0.y * e0.x));
        float2 d1 = float2(dot(pq1, pq1), s * (v1.x * e1.y - v1.y * e1.x));
        float2 d2 = float2(dot(pq2, pq2), s * (v2.x * e2.y - v2.y * e2.x));
        float2 d = min(min(d0, d1), d2);
        return -sqrt(d.x) * sign(d.y);
    }

    float ArrowCoverage(float dist, float aaWidth)
    {
        return saturate(0.5 - dist / max(aaWidth, 1e-4));
    }

    float4 PS_Debug(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
    {
        if (DEBUG_VIEW == 1)
            return float4(MotionToColor(GetLod(BaBa_Launcher::sMotionVectors, uv).xy), 1);

        if (DEBUG_VIEW == 2)
        {
            static const float ARROW_THICKNESS  = 1.2;
            static const float ARROW_OUTLINE     = 1.0;
            static const float CELL_SIZE         = 28.0;
            static const float ARROWHEAD_LENGTH  = 6.0;
            static const float ARROWHEAD_WIDTH   = 3.0;
            static const float AA_WIDTH          = 1.4;
            static const float MAX_ARROW_LENGTH  = CELL_SIZE - 6.0;

            float3 base_color = GetColor(uv).rgb;
            float2 screen_size = float2(BUFFER_WIDTH, BUFFER_HEIGHT);
            float2 pixel_pos = uv * screen_size;
            float2 grid_pixel_pos = (floor(pixel_pos / CELL_SIZE) + 0.5) * CELL_SIZE;
            float2 motion_grid = grid_pixel_pos * bb::PixelSize;

            float2 motion = GetLod(BaBa_Launcher::sMotionVectors, motion_grid).xy;
            float2 motion_pixels = motion * screen_size;
            float motion_magnitude = length(motion_pixels);

            if (motion_magnitude < 0.5)
                return float4(base_color, 1.0);

            float arrow_length = clamp(motion_magnitude * 3.0, 8.0, MAX_ARROW_LENGTH);
            float2 arrow_dir  = NM_SafeNormalize(float3(-motion_pixels, 0.0)).xy;
            float2 arrow_perp = float2(-arrow_dir.y, arrow_dir.x);

            float shaft_length = max(arrow_length - ARROWHEAD_LENGTH * 0.65, 0.0);
            float2 shaft_start = grid_pixel_pos;
            float2 shaft_end   = grid_pixel_pos + arrow_dir * shaft_length;
            float2 arrow_tip   = grid_pixel_pos + arrow_dir * arrow_length;
            float2 head_base_l = shaft_end + arrow_perp * ARROWHEAD_WIDTH;
            float2 head_base_r = shaft_end - arrow_perp * ARROWHEAD_WIDTH;

            float dist_shaft = sdSegment(pixel_pos, shaft_start, shaft_end) - ARROW_THICKNESS;
            float dist_head  = sdTriangle(pixel_pos, arrow_tip, head_base_l, head_base_r);
            float dist_arrow = min(dist_shaft, dist_head);

            float outline_mask = ArrowCoverage(dist_arrow - ARROW_OUTLINE, AA_WIDTH);
            float fill_mask     = ArrowCoverage(dist_arrow, AA_WIDTH);

            float head_t = saturate(dot(pixel_pos - grid_pixel_pos, arrow_dir) / max(arrow_length, 1e-4));
            float3 arrow_color = MotionToColor(motion) * lerp(0.8, 1.2, head_t);

            float3 result = lerp(base_color, float3(0.02, 0.02, 0.02), outline_mask);
            result = lerp(result, arrow_color, fill_mask);
            return float4(result, 1.0);
        }

        if (DEBUG_VIEW == 3)
        {
            float confidence = GetLod(BaBa_Launcher::sMotionConfidence, uv).x;
            float3 confidenceColor;
            if (confidence < 0.5)
                confidenceColor = lerp(float3(1.0, 0.0, 0.0), float3(1.0, 1.0, 0.0), confidence * 2.0);
            else
                confidenceColor = lerp(float3(1.0, 1.0, 0.0), float3(0.0, 1.0, 0.0), (confidence - 0.5) * 2.0);
            return float4(confidenceColor, 1.0);
        }

        if (DEBUG_VIEW == 4)
        {
            float depth = GetLod(BaBa_Launcher::sLinearDepth, uv).r;
            float visibleDepth = pow(saturate(depth), 0.25);
            return float4(visibleDepth.xxx, 1.0);
        }

        if (DEBUG_VIEW == 5)
        {
            float3 normal = BaBa_Launcher_SampleNormal(uv);
            return float4(normal * 0.5 + 0.5, 1.0);
        }

        return GetColor(uv);
    }
#endif

    //----------------|
    // :: Technique ::|
    //----------------|
    technique BaBa_Launcher <
        ui_label = "BaBa: Launcher";
        ui_tooltip = "Shared depth, smoothed normals and dense optical flow prepass.";
    >
    {
        //=== Shared depth and luma pyramid
        pass { VertexShader = VS_Prepass;
        PixelShader = PS_DepthLuma;
        RenderTarget0 = BaBa_Launcher::LinearDepth; RenderTarget1 = tCurrLuma; RenderTarget2 = tEdge; GenerateMipMaps = true; }

        //=== Optical flow
#if _BABA_FLOW_COMPUTE
        pass { ComputeShader = CS_Seed<256, 1>; DispatchSizeX = 1; DispatchSizeY = 1; }
        pass { ComputeShader = CS_CoarseTop<_BABA_FLOW_WIDE_SIDE, _BABA_FLOW_WIDE_SIDE>;
        DispatchSizeX = BUFFER_WIDTH / 128; DispatchSizeY = BUFFER_HEIGHT / 128; }
#else
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_CoarseTopNear; RenderTarget = tTopNear; }
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_CoarseTopWide; RenderTarget = tTopWide; }
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_CoarseTopWideRows; RenderTarget = tTopWideRow; }
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_CoarseFlowL4; RenderTarget = tCoarseFlowL4; }
#endif

        pass { VertexShader = VS_FlowL3;
        PixelShader = PS_FlowL3; RenderTarget = tCoarseFlowL3_A; }
#if __RENDERER__ < 0xa000
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_SpatialFilterL3; RenderTarget = tCoarseFlowL3_B; }
#endif

        pass { VertexShader = VS_FlowL2;
        PixelShader = PS_FlowL2; RenderTarget = tCoarseFlowL2_A; }
#if __RENDERER__ < 0xa000
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_SpatialFilterL2; RenderTarget = tCoarseFlowL2_B; }
#endif

        pass { VertexShader = VS_FlowL1;
        PixelShader = PS_FlowL1; RenderTarget = tCoarseFlowL1_A; }
#if __RENDERER__ < 0xa000
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_SpatialFilterL1; RenderTarget = tCoarseFlowL1_B; }
#endif

        pass { VertexShader = VS_FlowL0;
        PixelShader = PS_FlowL0; RenderTarget = tCoarseFlowL0_A; }
#if __RENDERER__ < 0xa000
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_SpatialFilterL0; RenderTarget = tCoarseFlowL0_B; }
#endif

        pass { VertexShader = VS_FlowDense;
        PixelShader = PS_FlowDense; RenderTarget = tDenseFlow_A; }

        //=== Flow confidence
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_MedianConfidence; RenderTarget0 = tDenseFlow_M; RenderTarget1 = tConfidence; }

#if !_BABA_FLOW_COMPUTE
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_SmoothFlow; RenderTarget = tDenseFlow_B; }

        //=== Global flow
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_GlobalFlow; RenderTarget0 = tGlobalFlow; RenderTarget1 = BaBa_Launcher::NormalTextured; }
#endif

#if _BABA_FLOW_COMPUTE
        //=== Camera model
        pass { ComputeShader = CS_FlowRefine<8, 8>;
        DispatchSizeX = (_BABA_MODEL_Q_W + 7) / 8; DispatchSizeY = (_BABA_MODEL_Q_H + 7) / 8; }
        pass { ComputeShader = CS_ModelTerms<8, 8>; DispatchSizeX = _BABA_MODEL_GX_E; DispatchSizeY = _BABA_MODEL_GY_E; }
        pass { ComputeShader = CS_ModelSolve<144, 1>; DispatchSizeX = 1; DispatchSizeY = 1; }
        pass { ComputeShader = CS_ModelTerms<8, 8>; DispatchSizeX = _BABA_MODEL_GX_E; DispatchSizeY = _BABA_MODEL_GY_E; }
        pass { ComputeShader = CS_ModelSolve<144, 1>; DispatchSizeX = 1; DispatchSizeY = 1; }
        pass { ComputeShader = CS_ModelTerms<8, 8>; DispatchSizeX = _BABA_MODEL_GX_E; DispatchSizeY = _BABA_MODEL_GY_E; }
        pass { ComputeShader = CS_ModelSolve<144, 1>; DispatchSizeX = 1; DispatchSizeY = 1; }
        pass { ComputeShader = CS_ModelTerms<8, 8>; DispatchSizeX = _BABA_MODEL_GX_E; DispatchSizeY = _BABA_MODEL_GY_E; }
        pass { ComputeShader = CS_ModelSolve<144, 1>; DispatchSizeX = 1; DispatchSizeY = 1; }
        pass { ComputeShader = CS_PhotoTerms<8, 8>; DispatchSizeX = _BABA_MODEL_GX_E; DispatchSizeY = _BABA_MODEL_GY_E; }
        pass { ComputeShader = CS_ModelSolve<144, 1>; DispatchSizeX = 1; DispatchSizeY = 1; }
        pass { ComputeShader = CS_PhotoTerms<8, 8>; DispatchSizeX = _BABA_MODEL_GX_Q; DispatchSizeY = _BABA_MODEL_GY_Q; }
        pass { ComputeShader = CS_ModelSolve<144, 1>; DispatchSizeX = 1; DispatchSizeY = 1; }
        pass { ComputeShader = CS_PhotoTerms<8, 8>; DispatchSizeX = _BABA_MODEL_GX_Q; DispatchSizeY = _BABA_MODEL_GY_Q; }
        pass { ComputeShader = CS_ModelSolve<144, 1>; DispatchSizeX = 1; DispatchSizeY = 1; }
        pass { ComputeShader = CS_PhotoTerms<8, 8>; DispatchSizeX = _BABA_MODEL_GX_Q; DispatchSizeY = _BABA_MODEL_GY_Q; }
        pass { ComputeShader = CS_ModelSolve<144, 1>; DispatchSizeX = 1; DispatchSizeY = 1; }
        pass { ComputeShader = CS_ModelFinish<256, 1>; DispatchSizeX = 1; DispatchSizeY = 1; }
        pass { ComputeShader = CS_ModelGate<8, 8>;
        DispatchSizeX = (_BABA_MODEL_Q_W + 7) / 8; DispatchSizeY = (_BABA_MODEL_Q_H + 7) / 8; }
        pass { VertexShader = VS_ModelDecision;
        PixelShader = PS_ModelDecision; RenderTarget0 = tModelAlpha; RenderTarget1 = tModelTrust; }
        pass { VertexShader = VS_ModelFuse;
        PixelShader = PS_ModelFuse; RenderTarget0 = BaBa_Launcher::MotionVectors; RenderTarget1 = BaBa_Launcher::MotionConfidence; }
        pass { ComputeShader = CS_ExportFlow<8, 8>;
        DispatchSizeX = (_BABA_MODEL_Q_W + 7) / 8; DispatchSizeY = (_BABA_MODEL_Q_H + 7) / 8; }
#else
        //=== Published flow
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_PublishFlow; RenderTarget0 = BaBa_Launcher::MotionVectors; RenderTarget1 = BaBa_Launcher::MotionConfidence; }
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_ExportFlow; RenderTarget0 = tPrevFlow; RenderTarget1 = tPrevConfidence; }
#endif

        //=== Normal smoothing and stability
        pass { VertexShader = VS_Prepass;
        PixelShader = PS_NormalSmooth1; RenderTarget0 = tNormalHalfA; RenderTarget1 = BaBa_Launcher::NormalHistory1; }

        pass { VertexShader = VS_Prepass;
        PixelShader = PS_NormalSmooth2; RenderTarget = tNormalHalfB; }

        pass { VertexShader = VS_Prepass;
        PixelShader = PS_NormalFacet1; RenderTarget = tNormalHalfA; }

        pass { VertexShader = VS_Prepass;
        PixelShader = PS_NormalFacet2; RenderTarget = tNormalHalfB; }

        pass { VertexShader = VS_NormalTemporal;
        PixelShader = PS_NormalTemporal; RenderTarget = BaBa_Launcher::NormalHistory0; }

        //=== Published normals
        pass { VertexShader = VS_NormalPublish;
        PixelShader = PS_NormalPublish; RenderTarget0 = BaBa_Launcher::NormalMap; RenderTarget1 = tPrevLuma; RenderTarget2 = tPrevEdge; }

        pass { VertexShader = VS_NormalPublishTextured;
        PixelShader = PS_NormalPublishTextured; RenderTarget0 = BaBa_Launcher::NormalMap; RenderTarget1 = tPrevLuma;
        RenderTarget2 = BaBa_Launcher::NormalGeometric; RenderTarget3 = tPrevEdge; GenerateMipMaps = true; }

#if BABA_LAUNCHER_DEBUG
        //=== Debug
        pass { VertexShader = PostProcessVS;
        PixelShader = PS_Debug; }
#endif
    }
}
