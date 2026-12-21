// Edge-Adaptive 2x Spatial Upscaler (Fragment GLSL, GLES 2.0 / GL 3.2 compatible)
// MIT License

//!DESC Edge-Adaptive Spatial Upscaler 2x (Fragment)
//!HOOK LUMA
//!BIND HOOKED
//!SAVE LUMA
//!WIDTH LUMA.w 2 *
//!HEIGHT LUMA.h 2 *
//!WHEN OUTPUT.w LUMA.w 1.15 * > OUTPUT.h LUMA.h 1.15 * > +

float lumaAt(vec2 pos) {
    return HOOKED_tex(pos).x;
}

vec4 hook() {
    vec2 f = fract(HOOKED_pos * HOOKED_size - 0.5);
    vec2 base = HOOKED_pos - (f - 0.5) * HOOKED_pt;

    float c00 = lumaAt(base + vec2(-0.5, -0.5) * HOOKED_pt);
    float c10 = lumaAt(base + vec2( 0.5, -0.5) * HOOKED_pt);
    float c01 = lumaAt(base + vec2(-0.5,  0.5) * HOOKED_pt);
    float c11 = lumaAt(base + vec2( 0.5,  0.5) * HOOKED_pt);

    float gx = abs((c10 - c00) + (c11 - c01));
    float gy = abs((c01 - c00) + (c11 - c10));
    float dir = clamp((gx - gy) / (gx + gy + 1e-4), -1.0, 1.0);

    // Subtle edge-directed cubic weighting along the sharper axis
    vec2 s = f * f * (3.0 - 2.0 * f);
    vec2 w = mix(f, s, vec2(0.5 + 0.35 * dir, 0.5 - 0.35 * dir));

    float top = mix(c00, c10, w.x);
    float bot = mix(c01, c11, w.x);
    float val = mix(top, bot, w.y);

    // Clamp against local 2x2 extrema to prevent ringing
    float lo = min(min(c00, c10), min(c01, c11));
    float hi = max(max(c00, c10), max(c01, c11));
    return vec4(clamp(val, lo, hi), 0.0, 0.0, 1.0);
}
