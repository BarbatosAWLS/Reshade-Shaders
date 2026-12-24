/*----------------------------------------------|
| ::        bb Normal Functions                :: |
|----------------------------------------------*/

#pragma once

#include "bb_depth.fxh"
#include "bb_noise.fxh"

float3 NM_SafeNormalize(float3 v)
{
    float lenSq = dot(v, v);
    bool bad = any(v != v) || lenSq != lenSq || lenSq <= 1e-12 || lenSq >= 1e12;
    return bad ? float3(0.0, 0.0, -1.0) : v * rsqrt(lenSq);
}

float NM_SafeDepth(float depth)
{
    return (depth != depth) ? 1.0 : saturate(depth);
}

float4 NM_SanitizeNormalData(float4 data)
{
    return float4(NM_SafeNormalize(data.rgb), NM_SafeDepth(data.a));
}

float3 NM_SampleNormal(sampler sInput, float2 uv)
{
    float4 data = GetLod(sInput, uv);
    return NM_SafeNormalize(data.rgb);
}

float4 NM_CalculateDepthEdges(const float centerZ, const float leftZ, const float rightZ, const float topZ, const float bottomZ)
{
    float4 edgesLRTB = float4(leftZ, rightZ, topZ, bottomZ) - centerZ;
    float4 edgesLRTBSlopeAdjusted = edgesLRTB + edgesLRTB.yxwz;
    edgesLRTB = min(abs(edgesLRTB), abs(edgesLRTBSlopeAdjusted));
    return saturate(1.3 - (edgesLRTB * 25.0) / centerZ);
}

float3 NM_ApplyTextureBump(float3 normal, float2 uv, sampler colorSampler, float2 pixelSize, float intensity, float edgeThreshold)
{
    float3 result = normal;
    if (!(intensity <= 0.0))
    {
        float4 pTL = tex2DgatherG(colorSampler, uv - pixelSize * 0.5);
        float4 pTR = tex2DgatherG(colorSampler, uv + float2(pixelSize.x, -pixelSize.y) * 0.5);
        float4 pBL = tex2DgatherG(colorSampler, uv + float2(-pixelSize.x, pixelSize.y) * 0.5);
        float4 pBR = tex2DgatherG(colorSampler, uv + pixelSize * 0.5);

        float Gx = (3.0 * pTR.z + 10.0 * pBR.z + 3.0 * pBR.y) - (3.0 * pTL.w + 10.0 * pTL.x + 3.0 * pBL.x);
        float Gy = (3.0 * pBL.x + 10.0 * pBL.y + 3.0 * pBR.y) - (3.0 * pTL.w + 10.0 * pTL.z + 3.0 * pTR.z);
        Gx *= 0.25;
        Gy *= 0.25;

        if (!((Gx * Gx + Gy * Gy) < (edgeThreshold * edgeThreshold)))
        {
            float2 slope = float2(Gx, Gy) * intensity;
            float3 up = abs(normal.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
            float3 T = normalize(cross(up, normal));
            float3 B = cross(normal, T);
            result = NM_SafeNormalize(normal + T * slope.x - B * slope.y);
        }
    }
    return result;
}

static const float NM_PLANE_TOLERANCE = 0.5;
static const float NM_PLANE_MIN_SPREAD = 0.3;
static const float NM_PLANE_MIN_SUPPORT = 1.0;
static const float NM_PLANE_SKIP_OFF = 0.1;
static const float NM_PLANE_SKIP_AGREE = 0.99985;

float3 NM_PlaneFitTaps(int2 home, int stepPx, float4 taps[9], float2 pScale)
{
    float zc = taps[4].w;
    float3 nc = NM_SafeNormalize(taps[4].xyz);
    float2 ndc = ((float2(home) + 0.5) * bb::PixelSize) * 2.0 - 1.0;
    float3 ray = float3(ndc.x * pScale.x, -ndc.y * pScale.y, 1.0);
    float3 kray = ray * (0.5 * BUFFER_HEIGHT / pScale.y);
    float rzc = rcp(zc);
    float step = float(stepPx);
    float alongRay = dot(kray, nc);
    float invTolerance = rcp(NM_PLANE_TOLERANCE * step);

    float rel[9], off[9], agree[9];
    float worstOff = 0.0, worstAgree = 1.0;
    [unroll]
    for (int t = 0; t < 9; t++)
    {
        float2 o = float2(t % 3 - 1, t / 3 - 1);
        rel[t] = taps[t].w * rzc - 1.0;
        float lateralN = step * (o.x * nc.x - o.y * nc.y);
        float reach = (o.x != 0.0 && o.y != 0.0) ? 0.70710678 : 1.0;
        off[t] = (lateralN + rel[t] * (alongRay + lateralN)) * (invTolerance * reach);
        agree[t] = saturate(dot(nc, taps[t].xyz));
        worstOff = max(worstOff, (taps[t].w < 0.999) ? abs(off[t]) : 1.0);
        worstAgree = min(worstAgree, agree[t]);
    }

    float3 n = nc;
    [branch]
    if (!(worstOff < NM_PLANE_SKIP_OFF && worstAgree > NM_PLANE_SKIP_AGREE))
    {

        float w0 = 0.0, su = 0.0, sv = 0.0, suu = 0.0, suv = 0.0, svv = 0.0;
        float3 sp = 0.0, sup = 0.0, svp = 0.0, sn = 0.0;
        [unroll]
        for (int k = 0; k < 9; k++)
        {
            float2 o = float2(k % 3 - 1, k / 3 - 1);
            float3 d = rel[k] * kray + (1.0 + rel[k]) * step * float3(o.x, -o.y, 0.0);
            float a = agree[k];
            a *= a; a *= a; a *= a; a *= a;
            float w = exp(-0.25 * dot(o, o) - off[k] * off[k]) * a;
            w = (taps[k].w < 0.999) ? w : 0.0;

            w0 += w;
            su += w * o.x;
            sv += w * o.y;
            suu += w * o.x * o.x;
            suv += w * o.x * o.y;
            svv += w * o.y * o.y;
            sp += w * d;
            sup += (w * o.x) * d;
            svp += (w * o.y) * d;
            sn += w * taps[k].xyz;
        }

        float rw0 = rcp(w0);
        float mu = su * rw0, mv = sv * rw0;
        float cuu = suu * rw0 - mu * mu;
        float cuv = suv * rw0 - mu * mv;
        float cvv = svv * rw0 - mv * mv;
        float3 pm = sp * rw0;
        float3 cup = sup * rw0 - mu * pm;
        float3 cvp = svp * rw0 - mv * pm;
        float det = cuu * cvv - cuv * cuv;

        if (w0 > 1.0 + NM_PLANE_MIN_SUPPORT && det > NM_PLANE_MIN_SPREAD * cuu * cvv && det > 1e-6)
        {
            float rdet = rcp(det);
            float3 tu = (cvv * cup - cuv * cvp) * rdet;
            float3 tv = (cuu * cvp - cuv * cup) * rdet;
            n = NM_SafeNormalize(cross(tu, tv));
            n = (dot(n, ray) > 0.0) ? -n : n;
        }
        else
        {
            n = NM_SafeNormalize(sn);
        }
    }
    return n;
}

float4 NM_PackNormalDepth(float3 n, float z)
{
    float2 o = n.xy / (abs(n.x) + abs(n.y) + abs(n.z));
    if (n.z < 0.0)
        o = (1.0 - abs(o.yx)) * float2(o.x >= 0.0 ? 1.0 : -1.0, o.y >= 0.0 ? 1.0 : -1.0);
    float q = exp2(max(floor(log2(max(z, 1e-30))), -14.0) - 10.0);
    float hi = round(z / q) * q;
    return float4(o, hi, z - hi);
}

float4 NM_UnpackNormalDepth(float4 p)
{
    float3 n = float3(p.xy, 1.0 - abs(p.x) - abs(p.y));
    float t = saturate(-n.z);
    n.xy += float2(n.x >= 0.0 ? -t : t, n.y >= 0.0 ? -t : t);
    return float4(normalize(n), p.z + p.w);
}

float3 NM_PixelRay(int2 p, float2 pScale)
{
    float2 ndc = ((float2(p) + 0.5) * bb::PixelSize) * 2.0 - 1.0;
    return float3(ndc.x * pScale.x, -ndc.y * pScale.y, 1.0);
}

static const float NM_FACET_CREASE_COS = 0.5;
static const float NM_FACET_SMOOTH_COS = 0.94;
static const float NM_FACET_CHORD = 0.5;
static const float NM_FACET_FLAT_LO = 0.990;
static const float NM_FACET_FLAT_HI = 0.9994;
static const float NM_FACET_GRAZE_LO = 0.1;
static const float NM_FACET_GRAZE_HI = 0.35;
static const float NM_FACET_SKIP_AGREE = 0.99996;
static const int2 NM_FACET_ACROSS[4] = { int2(-1, 0), int2(0, -1), int2(0, 1), int2(1, 0) };
static const int2 NM_FACET_DIAGONAL[4] = { int2(-1, -1), int2(1, -1), int2(-1, 1), int2(1, 1) };

float4 NM_FacetSmoothLattice(int2 home, int stepPx, bool diagonal, sampler sPacked, float2 pScale)
{
    int2 size = int2((BUFFER_WIDTH + 1) / 2, (BUFFER_HEIGHT + 1) / 2);
    float4 c = NM_UnpackNormalDepth(tex2Dfetch(sPacked, home, 0));
    float3 n = c.xyz;
    [branch]
    if (c.w < 0.999)
    {
        float4 tap[4];
        int2 at[4];
        bool inside[4];
        float agree[4];
        float minAgree = 1.0;
        [unroll]
        for (int t = 0; t < 4; t++)
        {
            int2 q = home + (diagonal ? NM_FACET_DIAGONAL[t] : NM_FACET_ACROSS[t]) * (stepPx / 2);
            at[t] = clamp(q, 0, size - 1);
            inside[t] = all(q == at[t]);
            tap[t] = NM_UnpackNormalDepth(tex2Dfetch(sPacked, at[t], 0));
            agree[t] = dot(c.xyz, tap[t].xyz);
            minAgree = min(minAgree, agree[t]);
        }
        [branch]
        if (minAgree < NM_FACET_SKIP_AGREE)
        {
            float3 rc = NM_PixelRay(home * 2, pScale);
            float3 pc = rc * c.w;
            float w[4];
            float onPlane[4];
            [unroll]
            for (int t = 0; t < 4; t++)
            {
                float3 d = NM_PixelRay(at[t] * 2, pScale) * tap[t].w - pc;
                float3 m = tap[t].xyz + c.xyz;
                float chord = abs(dot(d, m)) * rsqrt(max(dot(d, d) * dot(m, m), 1e-30));
                float wt = smoothstep(NM_FACET_CREASE_COS, NM_FACET_SMOOTH_COS, agree[t]) * saturate(1.0 - chord / NM_FACET_CHORD);
                w[t] = (inside[t] && tap[t].w < 0.999) ? wt : 0.0;
                onPlane[t] = smoothstep(NM_FACET_FLAT_LO, NM_FACET_FLAT_HI, agree[t]);
            }
            float3 sum = c.xyz;
            [unroll]
            for (int i = 0; i < 2; i++)
            {
                float pair = min(w[i], w[3 - i]);
                sum += tap[i].xyz * max(pair, w[i] * onPlane[i]) + tap[3 - i].xyz * max(pair, w[3 - i] * onPlane[3 - i]);
            }
            float facing = -dot(c.xyz, rc) * rsqrt(dot(rc, rc));
            n = NM_SafeNormalize(lerp(c.xyz, NM_SafeNormalize(sum), smoothstep(NM_FACET_GRAZE_LO, NM_FACET_GRAZE_HI, facing)));
        }
    }
    return float4(n, NM_SafeDepth(c.w));
}

float4 NM_PlaneFitLattice(int2 home, int stepPx, sampler sPacked, float2 pScale)
{
    int2 size = int2((BUFFER_WIDTH + 1) / 2, (BUFFER_HEIGHT + 1) / 2);
    float4 taps[9];
    [unroll]
    for (int t = 0; t < 9; t++)
    {
        int2 q = home + int2(t % 3 - 1, t / 3 - 1) * (stepPx / 2);
        int2 qc = clamp(q, 0, size - 1);
        taps[t] = NM_UnpackNormalDepth(tex2Dfetch(sPacked, qc, 0));
        taps[t].w = all(q == qc) ? taps[t].w : 1.0;
    }
    float zc = taps[4].w;
    float3 n = float3(0.0, 0.0, -1.0);
    [branch]
    if (zc < 0.999)
        n = NM_PlaneFitTaps(home * 2, stepPx, taps, pScale);
    return float4(n, NM_SafeDepth(zc));
}

float3 NM_DepthPos(sampler sDepth, int2 p, float2 pScale)
{
    return NM_PixelRay(p, pScale) * tex2Dfetch(sDepth, p, 0).r;
}

float3 NM_RawNormalFrom(float3 c, float3 l, float3 r, float3 u, float3 d, int2 p)
{
    float3 dl = c - l, dr = r - c, du = c - u, dd = d - c;
    bool useR = p.x == 0 || (p.x + 1 < BUFFER_WIDTH && dot(dr, dr) < dot(dl, dl));
    bool useD = p.y == 0 || (p.y + 1 < BUFFER_HEIGHT && dot(dd, dd) < dot(du, du));
    float3 n = cross(useR ? dr : dl, useD ? dd : du);
    float lenSq = dot(n, n);
    n = (lenSq > 1e-30 && lenSq < 1e12) ? n * rsqrt(lenSq) : float3(0.0, 0.0, -1.0);
    return (dot(n, -c) < 0.0) ? -n : n;
}

float3 NM_RawNormal(int2 p, sampler sDepth, float2 pScale)
{
    int2 hi = int2(BUFFER_WIDTH, BUFFER_HEIGHT) - 1;
    return NM_RawNormalFrom(NM_DepthPos(sDepth, p, pScale),
        NM_DepthPos(sDepth, max(p - int2(1, 0), 0), pScale), NM_DepthPos(sDepth, min(p + int2(1, 0), hi), pScale),
        NM_DepthPos(sDepth, max(p - int2(0, 1), 0), pScale), NM_DepthPos(sDepth, min(p + int2(0, 1), hi), pScale), p);
}

float4 NM_PlaneFitDepth(int2 home, sampler sDepth, float2 pScale, bool fit)
{
    int2 size = int2(BUFFER_WIDTH, BUFFER_HEIGHT);
    home = min(home, size - 1);
    float4 taps[9];
    float zc = tex2Dfetch(sDepth, home, 0).r;
    float3 n = float3(0.0, 0.0, -1.0);
    [branch]
    if (zc < 0.999)
    {
        float3 p[9];
        [unroll]
        for (int t = 0; t < 9; t++)
        {
            int2 q = home + int2(t % 3 - 1, t / 3 - 1);
            int2 qc = clamp(q, 0, size - 1);
            float z = tex2Dfetch(sDepth, qc, 0).r;
            p[t] = NM_PixelRay(qc, pScale) * z;
            taps[t].w = all(q == qc) ? z : 1.0;
        }
        n = NM_RawNormalFrom(p[4], p[3], p[5], p[1], p[7], home);
        [unroll]
        for (int k = 0; k < 9; k++)
            taps[k].xyz = n;
        [branch]
        if (fit)
            n = NM_PlaneFitTaps(home, 1, taps, pScale);
    }
    return float4(n, NM_SafeDepth(zc));
}

float NM_BrokenMark(float3 n)
{
    return saturate(2.0 - 2.0 * length(n) - 0.02);
}

static const float NM_UP_OFF = 0.35;
static const float NM_UP_SMOOTH = 0.997;
static const float NM_UP_BROKEN_DEPTH = 0.05;
static const float NM_UP_ALIKE = 0.9;
static const float NM_UP_ALIKE_COARSE = 0.7;

float NM_OffPlane(float3 d, float3 n)
{
    return abs(dot(d, n)) * rsqrt(max(dot(d, d), 1e-30));
}

float NM_DepthNoise(float2 pScale)
{
    bool coarse = true;
    [unroll]
    for (int i = 0; i < 32; i++)
    {
        float2 at = frac((float(i) + 0.5) * float2(0.7548776662, 0.5698402910));
        float v = tex2Dfetch(bb::DepthBuffer, int2(at * float2(tex2Dsize(bb::DepthBuffer, 0))), 0).r * 65535.0;
        coarse = coarse && abs(v - round(v)) < 0.01;
    }
    return (coarse ? 1.0 / 65535.0 : 1.0 / 16777215.0) * RESHADE_DEPTH_LINEARIZATION_FAR_PLANE * 0.5 * BUFFER_HEIGHT / pScale.y;
}

float3 NM_UpsampleTaps(int2 p, float3 pc, sampler sDepth, sampler sHalf, float2 pScale, float noise, bool smoothed)
{
    int2 last = int2((BUFFER_WIDTH + 1) / 2, (BUFFER_HEIGHT + 1) / 2) - 1;
    int2 block = int2(floor(float2(p) * 0.5));
    int2 odd = p - block * 2;
    float3 normal[4];
    float w[4];
    float3 sum = 0.0;
    float nearest = 1e6;
    float mark = 0.0, marks = 0.0;
    float3 surface = 0.0;
    [unroll]
    for (int i = 0; i < 4; i++)
    {
        int2 q = min(block + int2(i % 2, i / 2) * odd, last);
        float4 s = tex2Dfetch(sHalf, q, 0);
        float close = (abs(s.w - pc.z) < NM_UP_BROKEN_DEPTH * pc.z) ? 1.0 : 0.0;
        float m = NM_BrokenMark(s.xyz);
        s.xyz = NM_SafeNormalize(s.xyz);
        surface += s.xyz * close;
        mark += m * close;
        marks += close;
        float off = (s.w < 0.999) ? NM_OffPlane(NM_PixelRay(q * 2, pScale) * tex2Dfetch(sDepth, q * 2, 0).r - pc, s.xyz) : 1e3;
        normal[i] = s.xyz;
        w[i] = rcp(off * off + 0.0025 + noise * noise);
        sum += s.xyz * w[i];
        nearest = min(nearest, off);
    }
    float alike = min(dot(normal[0], normal[3]), dot(normal[1], normal[2]));
    [branch]
    if (!smoothed || nearest > NM_UP_OFF + 4.0 * noise || alike < (noise < 0.1 ? NM_UP_ALIKE : NM_UP_ALIKE_COARSE))
    {
        float3 own = NM_RawNormal(p, sDepth, pScale);
        sum = 0.0;
        float total = 0.0;
        [unroll]
        for (int k = 0; k < 4; k++)
        {
            float a = w[k] * smoothstep(0.4, 0.8, dot(own, normal[k]));
            sum += normal[k] * a;
            total += a;
        }
        sum = (smoothed && total > 0.05) ? sum : own;
    }
    if (smoothed && marks > 0.0)
        sum = lerp(NM_SafeNormalize(sum), NM_SafeNormalize(surface), smoothstep(0.1, 0.5, mark / marks));
    return sum;
}

float4 NM_UpsampleLattice(int2 p, sampler sDepth, sampler sHalf, float2 pScale, float noise, bool smoothed)
{
    float z = tex2Dfetch(sDepth, p, 0).r;
    float3 n = float3(0.0, 0.0, -1.0);
    [branch]
    if (z < 0.999)
    {
        float3 pc = NM_PixelRay(p, pScale) * z;
        int2 corner = int2(floor(float2(p) * 0.5)) * 2;
        n = tex2Dlod(sHalf, float4((float2(p) + 1.0) * 0.5 / float2((BUFFER_WIDTH + 1) / 2, (BUFFER_HEIGHT + 1) / 2), 0.0, 0.0)).xyz;
        float off = NM_OffPlane(NM_PixelRay(corner, pScale) * tex2Dfetch(sDepth, corner, 0).r - pc, n);
        [branch]
        if (!smoothed || dot(n, n) < NM_UP_SMOOTH || off > NM_UP_OFF + 4.0 * noise * z)
            n = NM_UpsampleTaps(p, pc, sDepth, sHalf, pScale, noise * z, smoothed);
        n = NM_SafeNormalize(n);
    }
    return float4(n, NM_SafeDepth(z));
}
