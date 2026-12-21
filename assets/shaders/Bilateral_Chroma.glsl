// Luma-Guided Bilateral Chroma Upscaler (Fragment GLSL, GLES 2.0 / GL 3.2 compatible)
// MIT License

//!DESC Edge-Guided Chroma Reconstruction (Fragment)
//!HOOK CHROMA
//!BIND HOOKED
//!BIND LUMA
//!WIDTH LUMA.w
//!HEIGHT LUMA.h
//!OFFSET ALIGN

vec4 hook() {
    float centerLuma = LUMA_tex(LUMA_pos).x;
    vec2 chromaSum = vec2(0.0);
    float weightSum = 0.0;

    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            vec2 off = vec2(float(x), float(y)) * HOOKED_pt;
            vec2 samplePos = HOOKED_pos + off;
            vec2 sampleChroma = HOOKED_tex(samplePos).xy;
            float sampleLuma = LUMA_tex(LUMA_pos + off).x;
            float spatial = (x == 0 && y == 0) ? 1.0 : ((x == 0 || y == 0) ? 0.65 : 0.4);
            float diff = abs(sampleLuma - centerLuma);
            float range = exp(-diff * diff * 28.0);
            float w = spatial * range;
            chromaSum += sampleChroma * w;
            weightSum += w;
        }
    }

    vec2 result = weightSum > 1e-5 ? (chromaSum / weightSum) : HOOKED_tex(HOOKED_pos).xy;
    return vec4(result, 0.0, 1.0);
}
