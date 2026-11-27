// Post-processing shader, shared by both builds like scene.glsl.
// Used twice per frame:
//   iPass 0 - bright pass: scene -> half-resolution target (then mipmapped)
//   iPass 1 - composite:   scene + bloom -> screen, tone mapped
uniform vec2 iResolution;     // size of the target being drawn to
uniform float iPass;
uniform sampler2D iChannel0;  // scene, linear HDR
uniform sampler2D iChannel1;  // bright pass with mip chain (composite only)
out vec4 o;

void main() {
    vec2 uv = gl_FragCoord.xy / iResolution;

    if (iPass < .5) {
        // Keep only what is brighter than white: lights, Sun, limb glow.
        vec3 c = texture(iChannel0, uv).rgb;
        o = vec4(c * smoothstep(.9, 2., max(c.r, max(c.g, c.b))), 1);
        return;
    }

    vec3 col = texture(iChannel0, uv).rgb;

    // Bloom: sum the bright pass over five mip levels, four taps each.
    // Wider levels weigh less, which keeps the glow tight and hides mip blocks.
    vec3 bloom = vec3(0);
    float w = .05;
    for (int i = 0; i < 5; i++) {
        float l = float(i);
        vec2 d = exp2(l) / iResolution;
        bloom += w * (textureLod(iChannel1, uv + d, l).rgb
                    + textureLod(iChannel1, uv - d, l).rgb
                    + textureLod(iChannel1, uv + vec2(d.x, -d.y), l).rgb
                    + textureLod(iChannel1, uv + vec2(-d.x, d.y), l).rgb);
        w *= .55;
    }
    col += bloom;

    // Linear up to 0.8, then a soft shoulder toward 1.
    col = mix(col, .8 + .2 * (1. - exp(-(col - .8) * 5.)), step(.8, col));
    o = vec4(pow(max(col, 0.), vec3(.4545)), 1);
}
