// LUT shader loading a custom .cube 3D LUT
// Original: BarricadeMKXX, 2024-01-15, MIT License. Credits to Marty McFly's LUT shader!
//
// Modified version (2026), MIT License. Fixes made with AI assistance.
//  - Tetrahedral sampling fixed for greys (R=G=B snapped to the upper node before)
//  - No NaN on black with the chroma/luma sliders
//  - "ReShade Internal" mode: the intensity/chroma/luma sliders now blend with the real input colour
//  - scRGB (16-bit) games detected automatically and converted to match the cube
//    (PQ or sRGB, set with "scRGB games: cube type") and back; HDR10 and SDR games go to the cube directly
//  - Trilinear code tidied (output unchanged)
//  - Default sampling mode is now Tetrahedral

#include "ReShade.fxh"

#if __RESHADE__ < 60000
    #error "This ReShade version does not support .cube LUT files. Please update to at least ReShade 6.0.0."
#endif
uniform int iSample_Mode<
    ui_type = "combo";
    ui_label = "Sampling Mode";
    ui_items = "ReShade Internal\0Trilinear\0Tetrahedral\0";
> = 2;

uniform int iScRGB_Mode <
    ui_type = "combo";
    ui_label = "scRGB games: cube type";
    ui_items = "HDR cube (PQ)\0SDR cube (gamma/sRGB)\0";
    ui_tooltip = "Only affects games that output scRGB (16-bit linear), e.g. many RenoDX mods.\nTheir image is encoded to match the loaded cube before the lookup and decoded afterwards:\nHDR cube = PQ (1.0 = 80 nits), SDR cube = sRGB (1.0 = SDR white).\nHDR10 and SDR games go straight into the cube and ignore this setting.";
> = 0;

uniform float fLUT_Intensity <
    ui_type = "slider";
    ui_min = 0.00; ui_max = 1.00;
    ui_label = "LUT Intensity";
    ui_tooltip = "Overall intensity of the LUT effect.";
> = 1.00;

uniform float fLUT_AmountChroma <
	ui_type = "slider";
	ui_min = 0.00; ui_max = 1.00;
	ui_label = "LUT Chroma Amount";
	ui_tooltip = "Intensity of color/chroma change of the LUT.";
> = 1.00;

uniform float fLUT_AmountLuma <
	ui_type = "slider";
	ui_min = 0.00; ui_max = 1.00;
	ui_label = "LUT Luma Amount";
	ui_tooltip = "Intensity of luma change of the LUT.";
> = 1.00;

#ifndef SOURCE_CUBELUT3D_FILE
    #define SOURCE_CUBELUT3D_FILE "Neutral33-3D.cube"
#endif

#ifndef CUBE_3D_SIZE
    #define CUBE_3D_SIZE 33
#endif

// Game output colour space, as reported by ReShade: 1 = sRGB (SDR), 2 = scRGB, 3 = HDR10 PQ, 4 = HDR10 HLG.
// Older ReShade versions without BUFFER_COLOR_SPACE fall back to the bit depth (16 = scRGB, 10 = HDR10, 8 = SDR).
#if defined(BUFFER_COLOR_SPACE) && BUFFER_COLOR_SPACE != 0
    #define _CLUT_CSP BUFFER_COLOR_SPACE
#elif BUFFER_COLOR_BIT_DEPTH == 16
    #define _CLUT_CSP 2
#elif BUFFER_COLOR_BIT_DEPTH == 10
    #define _CLUT_CSP 3
#else
    #define _CLUT_CSP 1
#endif


texture3D texCube3D < source = SOURCE_CUBELUT3D_FILE; >
{
    Width = CUBE_3D_SIZE;
    Height = CUBE_3D_SIZE;
    Depth = CUBE_3D_SIZE;
    Format = RGBA32F;
};

sampler3D sampCube3D
{
    Texture = texCube3D;
    AddressU = CLAMP;
    AddressV = CLAMP;
    AddressW = CLAMP;
    MinFilter = LINEAR; MagFilter = LINEAR; MipFilter = LINEAR;
};

float3 Cube3D_Triliniar(sampler3D cube, float3 in_color, int cube_size)
{
    in_color = saturate(in_color) * (cube_size - 1);
    int3 i0 = min(int3(floor(in_color)), cube_size - 2);   // lower corner, always leaves room for the upper one
    int3 i1 = i0 + 1;
    float3 q = in_color - i0;                               // 0..1 inside the cell (1 at the very top)
    int3 indices[2] = { i0, i1 };

    float3 p[8];
    for(int i = 0; i < 8; ++i)
    {
        p[i] = tex3Dfetch(cube, int3(indices[(i>>2)&1].x, indices[(i>>1)&1].y, indices[i&1].z)).xyz;
    }
    return lerp(
                lerp(lerp(p[0], p[1], q.z), lerp(p[2], p[3], q.z), q.y),
                lerp(lerp(p[4], p[5], q.z), lerp(p[6], p[7], q.z), q.y),
            q.x);
}

float3 Cube3D_Tetrahedral(sampler3D cube, float3 in_color, int cube_size)
{
    // Fixed: the original's corner trick broke down when all three channel fractions were equal
    // (greys, R=G=B): it returned the upper node instead of blending, giving grainy, stepped greys.
    in_color = saturate(in_color) * (cube_size - 1);
    int3 i0 = min(int3(floor(in_color)), cube_size - 2);
    float3 q = in_color - i0;

    // order the three fractions: walk from (0,0,0) to (1,1,1) along the largest, middle, smallest axis
    int3 a1, a2;                          // first and second step corners
    float qmax, qmid, qmin;
    if (q.x >= q.y) {
        if (q.y >= q.z)      { a1 = int3(1,0,0); a2 = int3(1,1,0); qmax = q.x; qmid = q.y; qmin = q.z; }
        else if (q.x >= q.z) { a1 = int3(1,0,0); a2 = int3(1,0,1); qmax = q.x; qmid = q.z; qmin = q.y; }
        else                 { a1 = int3(0,0,1); a2 = int3(1,0,1); qmax = q.z; qmid = q.x; qmin = q.y; }
    } else {
        if (q.z >= q.y)      { a1 = int3(0,0,1); a2 = int3(0,1,1); qmax = q.z; qmid = q.y; qmin = q.x; }
        else if (q.z >= q.x) { a1 = int3(0,1,0); a2 = int3(0,1,1); qmax = q.y; qmid = q.z; qmin = q.x; }
        else                 { a1 = int3(0,1,0); a2 = int3(1,1,0); qmax = q.y; qmid = q.x; qmin = q.z; }
    }
    const float3 p000 = tex3Dfetch(cube, i0).xyz;
    const float3 p1   = tex3Dfetch(cube, i0 + a1).xyz;
    const float3 p2   = tex3Dfetch(cube, i0 + a2).xyz;
    const float3 p111 = tex3Dfetch(cube, i0 + 1).xyz;
    return p000 * (1.0 - qmax) + p1 * (qmax - qmid) + p2 * (qmid - qmin) + p111 * qmin;
}

// ---- scRGB support -------------------------------------------------------------------------
// ReShade reports the game's output: 10 = HDR10 (Rec.2020 PQ), 16 = scRGB (linear Rec.709, 1.0 = 80 nits).
// The cube expects Rec.2020 PQ, so scRGB is converted to it before the lookup and back afterwards.
static const float3x3 BT709_TO_BT2020 = float3x3(
    0.6274039, 0.3292830, 0.0433131,
    0.0690973, 0.9195404, 0.0113623,
    0.0163914, 0.0880133, 0.8955953);
static const float3x3 BT2020_TO_BT709 = float3x3(
     1.6604910, -0.5876411, -0.0728499,
    -0.1245505,  1.1328999, -0.0083494,
    -0.0181508, -0.1005789,  1.1187297);

float3 PQ_Encode(float3 nits)   // nits -> PQ signal 0..1
{
    const float m1 = 0.1593017578125, m2 = 78.84375, c1 = 0.8359375, c2 = 18.8515625, c3 = 18.6875;
    const float3 y = pow(saturate(nits / 10000.0), m1);
    return pow((c1 + c2 * y) / (1.0 + c3 * y), m2);
}

float3 PQ_Decode(float3 pq)     // PQ signal 0..1 -> nits
{
    const float m1 = 0.1593017578125, m2 = 78.84375, c1 = 0.8359375, c2 = 18.8515625, c3 = 18.6875;
    const float3 e = pow(saturate(pq), 1.0 / m2);
    return 10000.0 * pow(max(e - c1, 0.0) / (c2 - c3 * e), 1.0 / m1);
}

float3 SRGB_Encode(float3 lin)  // linear 0..1 -> sRGB signal
{
    lin = saturate(lin);
    return lin <= 0.0031308 ? lin * 12.92 : 1.055 * pow(lin, 1.0 / 2.4) - 0.055;
}

float3 SRGB_Decode(float3 v)    // sRGB signal -> linear 0..1
{
    v = saturate(v);
    return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4);
}

void PS_CubeLUT3D_Apply(float4 vpos : SV_Position, float2 texcoord : TEXCOORD, out float4 res : SV_TARGET0)
{
    float3 color = tex2D(ReShade::BackBuffer, texcoord.xy).xyz;
#if _CLUT_CSP == 2
    const bool cubeIsPQ = iScRGB_Mode == 0;
#endif
#if _CLUT_CSP == 2
    color = cubeIsPQ ? PQ_Encode(max(mul(BT709_TO_BT2020, color) * 80.0, 0.0))   // scRGB -> Rec.2020 PQ
                     : SRGB_Encode(color);                                         // linear SDR (1.0 = white) -> sRGB signal
#endif
    float3 lutcolor;
    switch(iSample_Mode)
    {
        case 1:
        {
            lutcolor = Cube3D_Triliniar(sampCube3D, color.xyz, CUBE_3D_SIZE);
            break;
        }
        case 2:
        {
            lutcolor = Cube3D_Tetrahedral(sampCube3D, color.xyz, CUBE_3D_SIZE);
            break;
        }
        default:
        {
            const float3 uvw = (color - 0.5) * ((CUBE_3D_SIZE - 1.0) / CUBE_3D_SIZE) + 0.5;   // texel centres
            lutcolor = tex3D(sampCube3D, uvw).xyz;
            break;
        }
    }

    lutcolor = lerp(color.xyz, lutcolor, fLUT_Intensity);

    if (fLUT_AmountChroma < 1.0 || fLUT_AmountLuma < 1.0)
    {
        // guarded against black (length 0), which made normalize() return NaN
        const float lc = length(color.xyz), ll = length(lutcolor.xyz);
        const float3 nc = lc > 1e-8 ? color.xyz / lc : 0.0;
        const float3 nl = ll > 1e-8 ? lutcolor.xyz / ll : 0.0;
        lutcolor = lerp(nc, nl, fLUT_AmountChroma) * lerp(lc, ll, fLUT_AmountLuma);
    }

#if _CLUT_CSP == 2
    lutcolor = cubeIsPQ ? mul(BT2020_TO_BT709, PQ_Decode(lutcolor) / 80.0)       // Rec.2020 PQ -> scRGB
                        : SRGB_Decode(lutcolor);                                   // sRGB signal -> linear
#endif
    res.xyz = lutcolor.xyz;
    res.w = 1.0;
}

technique CubeLUT3D<
    ui_label = "Cube LUT 3D";
>
{
    pass
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_CubeLUT3D_Apply;
    }
}
