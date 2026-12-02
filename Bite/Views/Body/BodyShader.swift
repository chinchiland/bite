/// The body's shaders, compiled the first time your body is drawn instead of at build time, so
/// Bite builds on any Xcode, with or without its Metal toolchain.
///
/// The body is drawn in ink, the way a comic is (`BodyInk` has the look's numbers): two flat tones
/// of skin split where the light stops, one line around every form, the fat printed over it in
/// amber dots. Three passes make a picture. The body itself. Then the body again a little
/// swollen, back faces only and set back from the eye: that is the line, and it shows around
/// every form but never through a mouth or between toes. Then, in Glass, the body swollen further
/// at the far end of depth: the pale edge the figure is cut out with. Colors are sRGB and leave
/// the shader premultiplied, the way the screen composites them, so edges blend without a halo.
/// tools/body/Preview/main.swift draws the same picture in software: keep the two alike.
enum BodyShader {
    static let source = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct BodyUniforms {
        float4x4 viewProjection;
        float4x4 model;
        float4 camera;     // the eye
        float4 look;       // x what it wears (0 its fat in dots, 1 bare skin, 2 clothes), y a woman's top, z how solid, w how far the fat's dots have grown
        float4 metrics;    // x the line's width in pixels, y the dots' pitch in pixels, z 1 on the stage and 0 on a small picture, w how far the line sits behind the skin
        float4 skin;
        float4 line;
        float4 fat;
        float4 briefs;
        float4 tee;
        float4 jeans;
        float4 hems;       // half a hem's width: x in body heights (the waist, the ankles, the collar), y in arm lengths (the sleeves)
    };

    struct BodyPass {
        float4 color;      // what a flat pass is filled with
        float4 shape;      // x how far the body is swollen along its normals, y 1 at the far end of depth, z 1 set back from the eye
    };

    struct BodyOut {
        float4 position [[position]];
        float3 world;
        float3 normal;
        float4 cloth;      // height at rest, place along the arm of its side, weight on the arms, height over the neckline
        float2 marks;      // fat, eye
    };

    vertex BodyOut bodyVertex(uint vid [[vertex_id]],
                              const device packed_float3 *positions [[buffer(0)]],
                              const device packed_float3 *normals [[buffer(1)]],
                              const device float *fat [[buffer(2)]],
                              const device float4 *cloth [[buffer(3)]],
                              constant BodyUniforms &u [[buffer(4)]],
                              const device float *eyes [[buffer(5)]],
                              constant BodyPass &pass [[buffer(6)]]) {
        BodyOut out;
        float3 n = float3(normals[vid]);
        float4 world = u.model * float4(float3(positions[vid]) + n * pass.shape.x, 1.0);
        out.position = u.viewProjection * world;
        if (pass.shape.z > 0.5) {
            float3 back = world.xyz + normalize(world.xyz - u.camera.xyz) * u.metrics.w;
            float4 behind = u.viewProjection * float4(back, 1.0);
            out.position.z = behind.z / behind.w * out.position.w;
        }
        if (pass.shape.y > 0.5) out.position.z = 0.9999 * out.position.w;
        out.world = world.xyz;
        out.normal = (u.model * float4(n, 0.0)).xyz;
        out.cloth = cloth[vid];
        out.marks = float2(fat[vid], eyes[vid]);
        return out;
    }

    // A step that is always a pixel wide, so flat shapes have clean edges at any size.
    static float aa(float x, float t) {
        float w = max(fwidth(x), 1e-5);
        return smoothstep(t - w, t + w, x);
    }

    static float within(float lo, float hi, float x) {
        return aa(x, lo) * (1.0 - aa(x, hi));
    }

    // A line where x crosses t, reaching as far either side as it is told: a hem. Its width is
    // measured on the body, not on the screen, so it is the same in every triangle and thins
    // where the cloth turns away, the way a drawn seam does. (Metal keeps the word half for a
    // type of its own.)
    static float hem(float x, float t, float reach) {
        float w = max(fwidth(x), 1e-6) * 0.5;
        return 1.0 - smoothstep(reach - w, reach + w, abs(x - t));
    }

    static float spots(float2 p, float r) {
        float2 g = fract(p) - 0.5;
        float w = max(fwidth(p.x), 1e-4) * 0.75;
        return (1.0 - smoothstep(r - w, r + w, length(g))) * step(0.02, r);
    }

    static float3 shade(float3 c) {
        return c * float3(0.87, 0.79, 0.77);
    }

    fragment float4 bodyFragment(BodyOut in [[stage_in]], constant BodyUniforms &u [[buffer(0)]]) {
        const float3 key = normalize(float3(-6.0, 8.0, 7.0));
        float3 v = normalize(u.camera.xyz - in.world);
        float3 n = normalize(in.normal);
        if (dot(n, v) < 0.0) n = -n;
        float lit = aa(dot(n, key), \#(BodyInk.terminator));
        float band = in.cloth.x, along = in.cloth.y, arm = in.cloth.z, neck = in.cloth.w;
        float3 c = mix(shade(u.skin.rgb), u.skin.rgb, lit);
        float cover = 0.0, hems = 0.0;
        if (u.look.x > 1.5) {
            float body = 1.0 - aa(arm, 0.48);
            float torso = aa(band, 0.535) * body * (1.0 - aa(neck, 0.0));
            float sleeve = aa(arm, 0.12) * (1.0 - aa(along, 0.43));
            float tee = max(torso, sleeve);
            float jeans = within(0.04, 0.552, band) * body * (1.0 - tee);
            float soft = aa(dot(n, key), \#(BodyInk.clothTerminator));
            c = mix(c, mix(shade(u.tee.rgb) * float3(1.04, 1.1, 1.14), u.tee.rgb, soft), tee);
            c = mix(c, mix(shade(u.jeans.rgb), u.jeans.rgb, soft), jeans);
            cover = max(tee, jeans);
            hems = max(hem(band, 0.535, u.hems.x), hem(band, 0.04, u.hems.x)) * body;
            hems = max(hems, hem(along, 0.43, u.hems.y) * aa(arm, 0.5));
            hems = max(hems, hem(neck, 0.0, u.hems.x) * aa(band, 0.7) * body);
        } else {
            float off = 1.0 - aa(arm, 0.35);
            cover = max(within(0.405, 0.548, band), u.look.y * within(0.664, 0.748, band)) * off;
            c = mix(c, mix(u.briefs.rgb * 0.8, u.briefs.rgb, lit), cover);
        }
        if (u.look.w > 0.004) {
            // The fat, printed: a grid of dots turned 45 degrees, each as big as the fat under it.
            float2 g = in.position.xy / u.metrics.y;
            float2 q = float2(g.x - g.y, g.x + g.y) * 0.7071;
            float r = \#(BodyInk.dotSize) * sqrt(smoothstep(\#(BodyInk.dotFrom), \#(BodyInk.dotFull), in.marks.x)) * u.look.w;
            c = mix(c, u.fat.rgb, spots(q, r) * (1.0 - cover));
        }
        c = mix(c, u.line.rgb, hems);
        // A form turning away from the eye is drawn as line. The toes are too small for lines
        // between them, a hand keeps only its finest ones or its fingers clot into a blot, and
        // on a small picture a face is two eyes, never a mask of lines.
        float face = 1.0 - (1.0 - u.metrics.z) * smoothstep(0.01, 0.03, neck);
        float hand = aa(arm, 0.5) * smoothstep(1.0, 1.1, along);
        float turn = \#(BodyInk.contour) * smoothstep(0.012, 0.03, band) * face * (1.0 - \#(BodyInk.handFade) * hand);
        c = mix(c, u.line.rgb, (1.0 - aa(abs(dot(n, v)), turn)) * step(0.001, turn));
        c = mix(c, u.line.rgb, step(0.5, in.marks.y));
        return float4(c * u.look.z, u.look.z);
    }

    fragment float4 flatFragment(BodyOut in [[stage_in]], constant BodyUniforms &u [[buffer(0)]], constant BodyPass &pass [[buffer(1)]]) {
        return float4(pass.color.rgb * u.look.z, u.look.z);
    }

    // On Paper, a soft shadow on the floor under the feet: a quad with a round fade.
    struct ShadowOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex ShadowOut shadowVertex(uint vid [[vertex_id]], constant BodyUniforms &u [[buffer(4)]], constant float4 &place [[buffer(5)]]) {
        const float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        float2 c = corners[vid];
        ShadowOut out;
        out.position = u.viewProjection * (u.model * float4(c.x * place.x, place.z, c.y * place.y, 1.0));
        out.uv = c;
        return out;
    }

    fragment float4 shadowFragment(ShadowOut in [[stage_in]], constant BodyUniforms &u [[buffer(0)]]) {
        float a = (1.0 - smoothstep(0.0, 1.0, length(in.uv))) * 0.16 * u.look.z;
        return float4(0.0, 0.0, 0.0, a);
    }
    """#
}
