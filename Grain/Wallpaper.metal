#include <metal_stdlib>
using namespace metal;

struct RenderParameters {
    uint2 size;
    float aspect;
    float chaos;
    float grain;
    float seed;
    uint colorCount;
    float time;
    float grainSize;
    float grainDensity;
    float grainVariance;
    float grainLevelBlack;
    float grainLevelGamma;
    float grainLevelWhite;
};

float hash11(float p) {
    p = fract(p * 0.1031f);
    p *= p + 33.33f;
    p *= p + p;
    return fract(p);
}

float2 hash21(float p) {
    float3 p3 = fract(float3(p) * float3(0.1031f, 0.1030f, 0.0973f));
    p3 += dot(p3, p3.yzx + 33.33f);
    return fract((p3.xx + p3.yz) * p3.zy);
}

float hash21v(float2 p) {
    float3 p3 = fract(p.xyx * 0.1031f);
    p3 += dot(p3, p3.yzx + 33.33f);
    return fract((p3.x + p3.y) * p3.z);
}

float2 grad2(float2 p) {
    float a = hash21v(p) * 6.28318530718f;
    return float2(cos(a), sin(a));
}

float gnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * f * (f * (f * 6.0f - 15.0f) + 10.0f);

    float a = dot(grad2(i + float2(0.0f, 0.0f)), f - float2(0.0f, 0.0f));
    float b = dot(grad2(i + float2(1.0f, 0.0f)), f - float2(1.0f, 0.0f));
    float c = dot(grad2(i + float2(0.0f, 1.0f)), f - float2(0.0f, 1.0f));
    float d = dot(grad2(i + float2(1.0f, 1.0f)), f - float2(1.0f, 1.0f));

    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(float2 p) {
    float val = 0.0f;
    float amp = 0.55f;
    float2x2 rot = float2x2(float2(0.80f, -0.60f), float2(0.60f, 0.80f));
    for (int i = 0; i < 3; i++) {
        val += amp * gnoise(p);
        p = rot * p * 2.02f + float2(13.7f, 7.3f);
        amp *= 0.5f;
    }
    return val;
}

float3 meshColor(float2 uv, constant RenderParameters &parameters, constant float4 *palette) {
    float aspect = parameters.aspect;

    float effAspect = mix(1.0f, aspect, 0.55f);
    float2 p = (uv - 0.5f) * float2(effAspect, 1.0f);

    float chaos = parameters.chaos;
    int count = int(parameters.colorCount);
    float t = parameters.time;

    float2 seedOffA = (hash21(parameters.seed * 1.37f + 11.1f) - 0.5f) * 40.0f;
    float2 seedOffB = (hash21(parameters.seed * 2.71f + 29.7f) - 0.5f) * 40.0f;

    float2 drift1 = float2(sin(t * 0.21f + 0.7f), cos(t * 0.17f + 1.4f)) * 0.18f;
    float2 drift2 = float2(cos(t * 0.15f + 2.3f), sin(t * 0.19f + 0.4f)) * 0.16f;

    float warpScale = mix(1.05f, 2.65f, chaos);
    float warpAmt1 = mix(0.06f, 0.56f, chaos);
    float warpAmt2 = mix(0.02f, 0.36f, chaos * chaos);

    float2 q = float2(
        fbm(p * warpScale + seedOffA + drift1),
        fbm(p * warpScale + seedOffB + drift2)
    );

    float2 r = float2(
        fbm(p * (warpScale * 1.4f) + q * (1.1f + chaos * 1.5f) + seedOffB * 0.5f - drift2 * 0.7f),
        fbm(p * (warpScale * 1.4f) + q * (1.1f + chaos * 1.5f) + seedOffA * 0.5f + drift1 * 0.7f)
    );

    float2 warped = p + q * warpAmt1 + r * warpAmt2;

    float baseAngle = hash11(parameters.seed * 0.73f + 3.1f) * 6.28318530718f;
    float2 baseDir = float2(cos(baseAngle), sin(baseAngle));
    float baseGrad = clamp(dot(warped, baseDir) * 0.85f + 0.5f, 0.0f, 1.0f);
    float firstWeight = palette[0].w;
    float lastWeight = palette[count - 1].w;
    float baseAmount = smoothstep(0.05f, 0.95f, baseGrad);
    float weightedFirst = baseAmount * firstWeight;
    float weightedLast = (1.0f - baseAmount) * lastWeight;
    float weightedBaseAmount = weightedFirst + weightedLast > 0.0001f
        ? weightedFirst / (weightedFirst + weightedLast)
        : baseAmount;
    float3 col = mix(palette[count - 1].rgb, palette[0].rgb, weightedBaseAmount);
    float totalWeight = 0.0f;
    for (int i = 0; i < count; i++) {
        totalWeight += palette[i].w;
    }
    float meanWeight = totalWeight > 0.0001f ? totalWeight / float(count) : 0.5f;

    int totalLayers = count + 3;
    for (int i = 0; i < totalLayers; i++) {
        bool isAccent = i >= count;
        int cIdx = min(isAccent ? i - count : i, count - 1);

        float fi = float(i);
        float2 rnd = hash21(parameters.seed * 17.13f + fi * 31.7f + 5.3f);
        float2 rnd2 = hash21(parameters.seed * 43.29f + fi * 19.3f + 17.9f);

        float angle = baseAngle + (fi / float(totalLayers)) * 6.28318530718f
                    + (rnd.x - 0.5f) * mix(0.45f, 1.85f, chaos);
        float distFromCenter = mix(0.18f, 0.58f, rnd.y) * (isAccent ? 0.95f : 1.08f);

        float2 center = float2(
            cos(angle) * distFromCenter * effAspect * 0.92f,
            sin(angle) * distFromCenter * 0.92f
        );

        float orbitPhase = rnd2.x * 6.28318530718f;
        float orbitSpeed = 0.14f + rnd2.y * 0.14f;
        center += float2(
            cos(t * orbitSpeed + orbitPhase),
            sin(t * orbitSpeed * 0.81f + orbitPhase + 1.3f)
        ) * float2(0.12f * effAspect, 0.11f);

        float rotation = orbitPhase + t * (0.04f * (rnd2.y - 0.5f));
        float cs = cos(rotation);
        float sn = sin(rotation);
        float2 delta = warped - center;
        float2 local = float2(cs * delta.x - sn * delta.y, sn * delta.x + cs * delta.y);

        float stretch = mix(1.15f, 2.25f, rnd2.y * (0.45f + 0.55f * chaos));
        local.x /= stretch;
        local.y *= mix(1.0f, 1.35f, chaos * 0.5f);

        float d = length(local);
        float radius = mix(0.36f, 0.72f, rnd.x) * (isAccent ? 0.76f : 1.0f);

        float feather = mix(0.85f, 0.42f, chaos * 0.65f);
        float mask = 1.0f - smoothstep(radius * (1.0f - feather), radius * (1.0f + feather * 0.55f), d);
        mask = pow(clamp(mask, 0.0f, 1.0f), mix(1.35f, 1.05f, chaos));

        float strength = isAccent ? mix(0.62f, 0.88f, chaos) : mix(0.84f, 0.96f, rnd.y);
        float weightScale = pow(palette[cIdx].w / meanWeight, 1.6f);
        col = mix(col, palette[cIdx].rgb, clamp(mask * strength * weightScale, 0.0f, 1.0f));
    }

    float silk = (q.x * 0.55f + r.y * 0.45f) * mix(0.03f, 0.10f, chaos);
    return clamp(col * (1.0f + silk), 0.0f, 1.0f);
}

uint grainHash(uint2 pixel, uint seed) {
    uint bits = pixel.x * 0x9E3779B9u ^ pixel.y * 0x85EBCA6Bu ^ seed * 0xC2B2AE35u;
    bits = (bits ^ (bits >> 16)) * 0x7FEB352Du;
    bits = (bits ^ (bits >> 15)) * 0x846CA68Bu;
    return bits ^ (bits >> 16);
}

float3 grainSample(int2 cell, uint seed, float variance,
                   float levelBlack, float levelGamma, float levelWhite) {
    uint2 coordinate = as_type<uint2>(cell);
    uint bits = grainHash(coordinate, seed);
    uint4 bytes = (uint4(bits) >> uint4(0, 8, 16, 24)) & 255u;
    float4 values = float4(bytes) / 255.0f;
    float tone = values.x + values.y - 1.0f;
    float3 tint = float3(values.z - 0.5f, 0.0f, values.w - 0.5f) * 0.12f;
    if (variance > 0.0f) {
        // Uneven grains: a sign-preserving power curve crushes most grains
        // toward zero while rare extremes keep full strength, like stars.
        float p = mix(1.0f, 6.0f, variance);
        float k = pow(abs(tone), p - 1.0f);
        tone *= k;
        tint *= k;
    }
    if (levelBlack > 0.0f || levelGamma != 1.0f || levelWhite < 1.0f) {
        // Levels for the noise itself, like Photoshop: remap the grain tone
        // from [-1, 1] through black / gamma / white points in [0, 1].
        // Black and white clip the dark/light tails, gamma shifts the
        // balance of midtones. The colour tint keeps its variance scaling.
        float denom = max(levelWhite - levelBlack, 0.02f);
        float u = clamp(tone * 0.5f + 0.5f, 0.0f, 1.0f);
        float base = clamp((u - levelBlack) / denom, 0.0f, 1.0f);
        float mapped = pow(base, 1.0f / max(levelGamma, 0.05f));
        tone = mapped * 2.0f - 1.0f;
    }
    return tone + tint;
}

float3 filmGrain(uint2 pixel, float grainSize, uint seed, float variance,
                 float levelBlack, float levelGamma, float levelWhite) {
    if (grainSize == 1.0f) return grainSample(int2(pixel), seed, variance, levelBlack, levelGamma, levelWhite);

    float2 position = (float2(pixel) + 0.5f) / grainSize - 0.5f;
    int2 cell = int2(floor(position));
    float2 weight = smoothstep(0.0f, 1.0f, fract(position));
    float3 top = mix(grainSample(cell, seed, variance, levelBlack, levelGamma, levelWhite),
                     grainSample(cell + int2(1, 0), seed, variance, levelBlack, levelGamma, levelWhite), weight.x);
    float3 bottom = mix(grainSample(cell + int2(0, 1), seed, variance, levelBlack, levelGamma, levelWhite),
                        grainSample(cell + int2(1, 1), seed, variance, levelBlack, levelGamma, levelWhite), weight.x);
    float2 varianceMix = weight * weight + (1.0f - weight) * (1.0f - weight);
    return mix(top, bottom, weight.y) * rsqrt(varianceMix.x * varianceMix.y);
}

// Density is the spacing between grains, not their strength: one grain of
// grainSize x grainSize sits in each pitch x pitch cell (jittered within the
// cell, so the spacing stays irregular), and the gaps between grains carry
// no grain at all. Grains inside their patch keep full film-grain amplitude.
float grainSpacingMask(float2 position, float grainSize, float pitch, uint seed) {
    float halfSize = grainSize * 0.5f;
    float feather = min(0.75f, grainSize * 0.125f);
    float gap = max(pitch - grainSize, 0.0f);
    int2 baseCell = int2(floor(position / pitch));
    float mask = 0.0f;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            int2 cell = baseCell + int2(dx, dy);
            uint bits = grainHash(as_type<uint2>(cell), seed ^ 0x63D83595u);
            float2 jitter = float2(float(bits & 65535u), float(bits >> 16)) / 65535.0f;
            float2 center = (float2(cell) + 0.5f) * pitch + (jitter - 0.5f) * gap;
            float distance = max(abs(position.x - center.x), abs(position.y - center.y));
            mask = max(mask, 1.0f - smoothstep(halfSize, halfSize + feather, distance));
        }
    }
    return mask;
}

uchar4 pixelWithGrain(float3 col, uint2 pixel, constant RenderParameters &parameters) {
    float lum = dot(col, float3(0.299f, 0.587f, 0.114f));
    float midWeight = 0.48f + 0.52f * (1.0f - abs(lum * 2.0f - 1.0f));
    uint seed = uint(parameters.seed);
    float dither = (float(grainHash(pixel, seed ^ 0xA511E9B3u) & 255u) / 255.0f - 0.5f) / 255.0f;
    if (parameters.grain > 0.0f && parameters.grainDensity > 0.0f) {
        float grainAmp = pow(parameters.grain, 1.15f) * 0.155f * midWeight;
        // Spacing grows as density falls (pitch = size / sqrt(density), so
        // density stays the covered fraction of the surface); the amplitude
        // of each grain is untouched, only the gaps between grains widen.
        float pitch = parameters.grainSize / sqrt(max(parameters.grainDensity, 0.0001f));
        float spacing = grainSpacingMask(float2(pixel) + 0.5f, parameters.grainSize, pitch, seed);
        col += filmGrain(pixel, parameters.grainSize, seed, parameters.grainVariance,
                         parameters.grainLevelBlack, parameters.grainLevelGamma, parameters.grainLevelWhite) * grainAmp * spacing;
    }
    return uchar4(uchar3(round(clamp(col + dither, 0.0f, 1.0f) * 255.0f)), 255);
}

kernel void wallpaper(device uchar4 *pixels [[buffer(0)]],
                      constant RenderParameters &parameters [[buffer(1)]],
                      constant float4 *palette [[buffer(2)]],
                      uint2 pixel [[thread_position_in_grid]]) {
    if (any(pixel >= parameters.size)) return;

    float2 uv = (float2(pixel) + 0.5f) / float2(parameters.size);
    pixels[pixel.y * parameters.size.x + pixel.x] = pixelWithGrain(meshColor(uv, parameters, palette), pixel, parameters);
}

kernel void wallpaperMesh(texture2d<half, access::write> mesh [[texture(0)]],
                          constant RenderParameters &parameters [[buffer(1)]],
                          constant float4 *palette [[buffer(2)]],
                          uint2 pixel [[thread_position_in_grid]]) {
    uint2 size(mesh.get_width(), mesh.get_height());
    if (any(pixel >= size)) return;

    float2 uv = (float2(pixel) + 0.5f) / float2(size);
    mesh.write(half4(half3(meshColor(uv, parameters, palette)), 1.0h), pixel);
}

kernel void wallpaperDetail(device uchar4 *pixels [[buffer(0)]],
                            texture2d<half> mesh [[texture(0)]],
                            constant RenderParameters &parameters [[buffer(1)]],
                            uint2 pixel [[thread_position_in_grid]]) {
    if (any(pixel >= parameters.size)) return;

    constexpr sampler filtering(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = (float2(pixel) + 0.5f) / float2(parameters.size);
    float3 color = float3(mesh.sample(filtering, uv).rgb);
    pixels[pixel.y * parameters.size.x + pixel.x] = pixelWithGrain(color, pixel, parameters);
}
