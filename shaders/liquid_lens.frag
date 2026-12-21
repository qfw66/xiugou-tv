#include <flutter/runtime_effect.glsl>

// The sampler contains only the decoded still, never a window or video texture.
uniform vec2 size;
uniform vec2 origin;
uniform vec2 extent;
uniform float radius;
uniform float strength;
uniform vec4 tint;
uniform sampler2D still;
out vec4 fragColor;

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 q = p - size * .5;
  vec2 v = q - clamp(q, radius - .5 * size, .5 * size - radius);
  float d = length(v);
  float bevel = 1.0 - smoothstep(0.0, min(12.0, .62 * radius), radius - d);
  vec2 normal = v / max(d, .001);
  vec2 bend = strength * normal * bevel * min(9.0, .42 * radius);
  vec2 uv = (origin + p - bend) / extent;
  vec2 delta = bend * .045 / extent;
  vec2 blur = (2.2 + bevel * 1.4) / extent;
  vec3 c = texture(still, uv).rgb * .24;
  c += texture(still, uv + blur).rgb * .14;
  c += texture(still, uv - blur).rgb * .14;
  c += texture(still, uv + vec2(blur.x, -blur.y)).rgb * .14;
  c += texture(still, uv - vec2(blur.x, -blur.y)).rgb * .14;
  c += vec3(texture(still, uv + delta).r, texture(still, uv).g, texture(still, uv - delta).b) * .20;
  float topSpec = max(0.0, dot(normal, vec2(-0.32, -0.95)));
  float rim = pow(bevel, 4.5) * (0.04 + 0.18 * pow(topSpec, 2.5));
  vec3 rgb = mix(c, tint.rgb, clamp(tint.a, 0.0, 1.0)) + rim;
  fragColor = vec4(rgb, 1.0);
}
