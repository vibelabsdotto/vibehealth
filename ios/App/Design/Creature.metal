#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// A small body of clear gel under a softbox. Everything about it comes from `v`, see `Creature.values`.

namespace {
    constant float bodyRadius = 0.58;

    struct Look {
        float3 body, rim, belly;
        float roughness, stature, sleepy, lightness, tension, awake, lights;
        float2 turn;
        float4 harmonics;
        float feature, phase, assembly, shape;
    };

    Look read(device const float *v) {
        Look l;
        l.body = float3(v[0], v[1], v[2]);
        l.rim = float3(v[3], v[4], v[5]);
        l.belly = float3(v[6], v[7], v[8]);
        l.roughness = v[9]; l.stature = v[10]; l.sleepy = v[11];
        l.lightness = v[12]; l.tension = v[13]; l.awake = v[14]; l.lights = v[15];
        l.turn = float2(v[16], v[17]);
        l.harmonics = float4(v[18], v[19], v[20], v[21]);
        l.feature = v[22]; l.phase = v[23]; l.assembly = v[24]; l.shape = v[25];
        return l;
    }

    float ease(float x) { x = saturate(x); return x * x * (3 - 2 * x); }
    // The droplets differ in size and set off one after the other.
    constant float departure[5] = { 0.0, 0.04, 0.085, 0.135, 0.20 };
    constant float volume[5] = { 0.11, 0.135, 0.16, 0.12, 0.15 };
    constant float origin[5] = { 0.64, 0.72, 0.68, 0.74, 0.76 };
    constant float flight = 0.30;
    /// The last droplet hits the body. From here on it is one being with weight.
    constant float impact = 0.40;
    /// When droplet `i` has arrived, 0 to 1. The last one hesitates and then rushes in.
    float landed(float assembly, int i) {
        float x = saturate((assembly - departure[i]) / flight);
        return i == 4 ? pow(x, 2.6) : ease(x);
    }
    /// How far a moment that starts at `from` and lasts `length` has come.
    float moment(float assembly, float from, float length) { return assembly >= 1 ? 1 : ease((assembly - from) / length); }

    float smax(float a, float b, float k) {
        float h = saturate(0.5 + 0.5 * (a - b) / k);
        return mix(b, a, h) + k * h * (1 - h);
    }

    float ball(float2 p, float2 center, float radius) { float2 d = (p - center) / radius; return 1 - dot(d, d); }
    /// The same measured in body sizes `r`, so that small parts are as thick as they look and grow out softly.
    float part(float2 p, float2 center, float radius, float r) { return ball(p, center, radius) * (radius * radius) / (r * r); }

    float2 droplet(int i, float assembly) {
        // They spiral in.
        float k = landed(assembly, i), angle = 2.3 + 1.2566 * float(i) + 0.85 * k;
        return float2(cos(angle), sin(angle)) * origin[i] * (1 - k);
    }

    /// What the shapes differ in: width, height, how far apart ears sit, how low the face sits.
    float4 build(int shape) {
        switch (shape) {
            case 1: return float4(1.17, 0.88, 1.15, -0.02);  // pebble
            case 2: return float4(1.04, 1.08, 0.66, -0.13);  // pear
            case 3: return float4(1.10, 0.95, 0.80, -0.08);  // mound
            case 4: return float4(0.88, 1.10, 0.86, 0.05);   // egg
            default: return float4(1.05, 0.96, 1, 0);        // drop
        }
    }

    /// The bare body around the origin, one unit large: a single dome whose width changes with its height, so no seam ever shows.
    float torso(float2 q, int kind, float shape) {
        float width = 1 - 0.10 * q.y;
        if (kind == 2) width = 1.02 - 0.36 * smoothstep(-0.55, 0.75, q.y);
        if (kind == 3) width = 0.82 + 0.34 * smoothstep(0.75, -0.75, q.y);
        q.x /= mix(1.0, width, shape);
        // Below it is broad and flat like a drop on glass.
        float down = q.y < 0 ? mix(q.y * q.y, pow(-1.16 * q.y, 2.7), shape) : q.y * q.y;
        return 1 - q.x * q.x - down;
    }

    /// Above zero inside. Its root is the thickness towards the eye. `isBare` leaves out ears, arms and feet.
    float field(float2 p, thread const Look &l, float time, float size, bool isBare) {
        // It starts as a plain pearl that gives nothing away.
        float shape = moment(l.assembly, 0.26, 0.26);
        int kind = int(l.shape + 0.5);
        float4 frame = mix(float4(1, 1, 1, 0), build(kind), shape);
        float sag = (0.5 - l.lightness) * l.awake;
        // Light days stand upright, heavy ones melt a little.
        float2 stretch = float2(1.06 - 0.10 * l.stature + 0.10 * max(sag, 0.0), 0.90 + 0.14 * l.stature - 0.16 * max(sag, 0.0) + 0.05 * max(-sag, 0.0));
        stretch = mix(float2(1), stretch, shape) * frame.xy;
        // The last droplet lands with weight: down and wide, then up and narrow.
        float after = l.assembly - impact;
        if (after > 0 && l.assembly < 1) {
            float squash = 0.12 * sin(after * 52) * exp(-after * 11);
            stretch *= float2(1 + squash, 1 - squash);
        }
        float breath = 0.012 * sin(time * 1.5 + l.phase);
        stretch += float2(-breath, breath);
        float2 q = p / (bodyRadius * size * stretch);
        q.y += 0.04;
        float angle = atan2(q.y, q.x);
        // Two slow waves keep every outline a little uneven, never wobbly.
        float radius = 1 + (0.9 * l.harmonics.x * cos(2 * angle + l.phase) + 0.7 * l.harmonics.y * cos(3 * angle + 1.7 * l.phase) + 0.8 * l.harmonics.w * sin(angle)) * smoothstep(0.1, 1.0, length(q)) * shape;
        // Every droplet pulls the skin towards itself for a moment when it touches.
        if (l.assembly < 1) {
            for (int i = 0; i < 5; i++) {
                float touch = saturate((l.assembly - departure[i] - flight * 0.62) / 0.15);
                if (touch <= 0 || touch >= 1) continue;
                float away = 2.3 + 1.2566 * float(i) + 0.85;
                radius += 0.09 * sin(touch * M_PI_F) * pow(saturate(cos(angle - away)), 3.0) * smoothstep(0.3, 1.0, length(q));
            }
        }
        float h = torso(q / radius, kind, shape);
        if (isBare) return h;

        float r = bodyRadius * size;
        float lift = stretch.y * r;
        int feature = int(l.feature + 0.5);
        // Once it has caught its weight, ears or a tip pop up.
        float grow = moment(l.assembly, 0.48, 0.13);
        float wide = frame.z, broad = frame.x;
        // Even a part without size would leave a bump, so the seam grows along. It is wide: parts flow out of the body instead of sticking to it.
        float seam = 0.24 * grow + 0.0001;
        float sway = 0.03 * sin(time * 1.1 + l.phase) * r;
        if (grow <= 0) feature = 0;
        if (feature == 1) {
            // Round ears.
            h = smax(h, part(p, float2(-0.55 * wide * r, lift * 0.80 + sway), 0.27 * r * grow + 0.001, r), seam);
            h = smax(h, part(p, float2(0.55 * wide * r, lift * 0.80 - sway), 0.27 * r * grow + 0.001, r), seam);
        } else if (feature == 2) {
            // The tip of a drop.
            for (int i = 0; i < 4; i++) h = smax(h, part(p, float2((0.02 * float(i * i)) * r + sway * float(i) * 0.4, lift * (0.86 + 0.13 * float(i) * grow)), (0.32 - 0.075 * float(i)) * r * grow + 0.001, r), seam * 0.8);
        } else if (feature == 3) {
            // A soft hump on the side.
            h = smax(h, part(p, float2(0.74 * broad * r, -0.10 * lift + sway), 0.44 * r * grow + 0.001, r), seam * 1.3);
        } else if (feature == 4) {
            // Three waves on top.
            for (int i = -1; i < 2; i++) h = smax(h, part(p, float2(0.44 * wide * r * float(i), lift * (0.98 - 0.15 * abs(float(i))) + sway * float(i)), 0.21 * r * grow + 0.001, r), seam * 0.8);
        } else if (feature == 5) {
            // A skirt that spreads to both sides.
            h = smax(h, part(p, float2(-0.72 * broad * r, -0.30 * lift + sway), 0.36 * r * grow + 0.001, r), seam * 1.3);
            h = smax(h, part(p, float2(0.72 * broad * r, -0.30 * lift - sway), 0.36 * r * grow + 0.001, r), seam * 1.3);
        } else if (feature == 6) {
            // Two horns, like a snail.
            for (int side = -1; side < 2; side += 2) {
                for (int i = 0; i < 3; i++) h = smax(h, part(p, float2((0.30 + 0.05 * float(i)) * wide * float(side) * r + sway * float(i) * 0.5, lift * (0.88 + 0.14 * float(i) * grow)), (0.20 - 0.025 * float(i)) * r * grow + 0.001, r), seam * 0.7);
            }
        }
        if (l.assembly < 1) {
            for (int i = 0; i < 5; i++) {
                float k = landed(l.assembly, i);
                float out = saturate((l.assembly - 0.6 * departure[i]) * 15); out = out * (2 - out);
                if (k < 0.999 && out > 0) h = smax(h, part(p, droplet(i, l.assembly), volume[i] * out + 0.001, r), 0.10 * out);
            }
        }
        return h;
    }

    float capsule(float2 p, float halfHeight, float radius) {
        p.y -= clamp(p.y, -halfHeight, halfHeight);
        return length(p) - radius;
    }

    /// A stroke along a parabola with round ends.
    float arc(float2 p, float width, float bend, float thickness) {
        p.x = abs(p.x);
        float nearest = 1e3;
        float2 from = float2(0, bend);
        for (int i = 1; i <= 7; i++) {
            float x = float(i) / 7;
            float2 to = float2(x * width, bend * (1 - x * x)), way = to - from, q = p - from;
            nearest = min(nearest, length(q - way * saturate(dot(q, way) / dot(way, way))));
            from = to;
        }
        return nearest - thickness;
    }

    /// A reflection that follows the outline: centred at `angle`, `far` from the middle, both measured on the sphere. It runs out thinner on one side.
    float pane(float2 n, float angle, float far, float2 extent, float corner, float taper) {
        float2 middle = float2(cos(angle), sin(angle));
        float along = atan2(middle.x * n.y - middle.y * n.x, dot(middle, n)) * far;
        float across = length(n) - far, thin = abs(taper) * smoothstep(-0.2, 1.0, along * sign(taper) / extent.x);
        across -= thin * extent.y * 0.55;
        extent.y *= 1 - thin; corner = min(corner, extent.y);
        float2 q = abs(float2(along, across)) - extent + corner;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - corner;
    }
}

[[ stitchable ]] half4 creature(float2 position, half4 color, float4 bounds, float time, device const float *values, int count) {
    Look l = read(values);
    float unit = min(bounds.z, bounds.w) / 2;
    float2 p = (position - bounds.xy - bounds.zw / 2) / unit;
    p.y = -p.y;
    float pixel = 1 / unit;

    float grown = 0;
    for (int i = 0; i < 5; i++) grown += landed(l.assembly, i) / 5;
    float size = l.assembly >= 1 ? 1 : 0.33 + 0.67 * grown;
    // The first breath.
    if (l.assembly > 0.80 && l.assembly < 1) size *= 1 + 0.03 * sin((l.assembly - 0.80) / 0.20 * M_PI_F);
    float4 frame = mix(float4(1, 1, 1, 0), build(int(l.shape + 0.5)), moment(l.assembly, 0.26, 0.26));

    float h = field(p, l, time, size, false);
    float e = 0.004;
    float2 slope = float2(field(p + float2(e, 0), l, time, size, false) - h, field(p + float2(0, e), l, time, size, false) - h) / e;
    float alpha = saturate(0.5 + h / max(length(slope), 0.6) / pixel);

    // Colours arrive with their droplets.
    float3 grey = float3(0.72, 0.73, 0.76);
    float3 body = mix(grey, l.body, landed(l.assembly, 0));
    float3 belly = mix(body, l.belly, landed(l.assembly, 1));
    float3 rim = mix(float3(1), l.rim, landed(l.assembly, 2));
    if (l.assembly < 1) {
        float3 colours[5] = { l.body, l.belly, l.rim, float3(0.97), float3(1, 0.93, 0.72) };
        for (int i = 0; i < 5; i++) {
            // Muted, so that they accompany the pearl instead of outshining it.
            if (i > 0) colours[i] = mix(colours[i], grey, 0.42);
            float near = smoothstep(-0.9, 0.5, ball(p, droplet(i, l.assembly), volume[i] + 0.02)) * (1 - landed(l.assembly, i));
            body = mix(body, colours[i], near); belly = mix(belly, colours[i], near); rim = mix(rim, colours[i], near);
        }
    }

    float3 result = float3(0);
    float r = bodyRadius * size;

    // Light it throws on the ground.
    float2 ground = (p - float2(0, -0.565 * size * mix(1.0, frame.y, 0.8))) / float2(0.52 * size * frame.x, 0.075);
    float spill = exp(-dot(ground, ground) * 1.6) * 0.26;
    float halo = exp(-max(length(p) - 0.45 * size, 0.0) * 5.0) * 0.09;
    float3 outside = body * (spill + halo);

    if (alpha > 0) {
        // Inside, light follows the bare body: one clean drop. Towards the outline it follows whatever grows out there.
        float inner = field(p, l, time, size, true), wide = 0.012;
        float2 fall = float2(field(p + float2(wide, 0), l, time, size, true) - inner, field(p + float2(0, wide), l, time, size, true) - inner) / wide;
        float3 outline = normalize(float3(-slope * r * 0.5, sqrt(max(h, 0.0)) + 0.02));
        float bare = smoothstep(0.02, 0.34, inner);
        float3 n = normalize(mix(outline, normalize(float3(-fall * r * 0.5, sqrt(max(inner, 0.0)) + 0.02)), bare));
        float far = length(n.xy);
        float2 side = n.xy / max(far, 1e-4);

        // Clear gel: deep colour where you look through its flanks, light where it gathers in the middle and at the bottom.
        float3 deep = body * (0.46 + 0.28 * body);
        float3 lit = min(body * 1.06 + float3(0.30, 0.16, 0.06), 1.0);
        result = mix(body, deep, smoothstep(0.42, 0.90, far) * (0.62 + 0.38 * side.y));
        float heart = 1 - smoothstep(0.0, 1.0, length((n.xy - float2(0.02, -0.42)) / float2(0.92, 0.80)));
        result = mix(result, lit, heart);
        // A faint fold, and below it the light that came all the way through.
        float low = saturate(-side.y * 1.3 - 0.10);
        result *= 1 - 0.10 * low * smoothstep(0.76, 0.87, far) * (1 - smoothstep(0.87, 0.94, far));
        result = mix(result, min(lit * 1.08, 1.0), low * smoothstep(0.88, 0.97, far) * 0.9);
        float2 pool = n.xy - float2(0.70, -0.44);
        result = mix(result, min(lit + 0.12, 1.0), exp(-dot(pool, pool) * 34) * 0.75);
        pool = (n.xy - float2(-0.76, -0.34)) * float2(1.6, 0.8);
        result = mix(result, min(lit + 0.06, 1.0), exp(-dot(pool, pool) * 30) * 0.5);

        // A hair-thin bright outline, whitest at the top. On the right it takes the colour of the day's stress.
        float brink = length(outline.xy);
        float line = smoothstep(0.955, 0.995, brink);
        float3 glass = mix(lit, float3(1), 0.15 + 0.70 * saturate(outline.y));
        float turned = saturate(1.6 * dot(normalize(outline.xy + 1e-4), normalize(float2(0.9, 0.10))) - 0.6);
        result = mix(result, mix(glass, mix(rim, float3(1), 0.35), turned * 0.75), line * 0.85);

        // Reflections with clear edges: a softbox above left, a window right, a strip on the left flank.
        // Ears and tips carry a small softbox of their own, but not where they grow out of the body.
        float crisp = max(1.4 * pixel / r, 0.012), own = smoothstep(0.08, 0.24, -inner) * (1 - bare);
        // None where something grows out, or they would splinter along the seam.
        float calm = 1 - smoothstep(0.003, 0.03, h - inner);
        float box = pane(n.xy, mix(2.22, 2.04, bare), 0.745, float2(mix(0.24, 0.36, bare), mix(0.07, 0.118, bare)), mix(0.05, 0.075, bare), 0.62 * bare);
        float fade = smoothstep(0.56, 0.86, far) * smoothstep(-0.95, 0.10, side.y - side.x - 0.6);
        result = mix(result, float3(1), (1 - smoothstep(-crisp, crisp, box)) * mix(0.34, 1.0, fade) * max(smoothstep(0.0, 0.5, bare) * calm, own));
        float window = pane(n.xy, 0.94, 0.815, float2(0.165, 0.046), 0.046, -0.6);
        result = mix(result, float3(1), (1 - smoothstep(-crisp, crisp, window)) * 0.80 * bare * calm);
        float strip = pane(n.xy, 3.20, 0.880, float2(0.24, 0.026), 0.026, -0.5);
        result = mix(result, float3(1), (1 - smoothstep(-0.02, 0.035, strip)) * 0.50 * smoothstep(-0.05, 0.10, inner) * calm);
        float sliver = pane(n.xy, 0.36, 0.905, float2(0.17, 0.016), 0.016, 0.5);
        result = mix(result, float3(1), (1 - smoothstep(-0.012, 0.028, sliver)) * 0.55 * smoothstep(-0.05, 0.10, inner) * calm);

        // Face. It looks around a little and follows the finger.
        // It comes to life with closed eyes, opens them, looks where it was let go, then at you.
        float shown = moment(l.assembly, 0.54, 0.06), wake = moment(l.assembly, 0.65, 0.07);
        float2 turn = l.turn;
        if (l.assembly < 1) turn = l.turn / max(1 - l.assembly, 0.02) * wake * (1 - moment(l.assembly, 0.79, 0.08));
        float2 gaze = turn * 0.10 + 0.016 * float2(sin(time * 0.6 + l.phase), cos(time * 0.43 + l.phase));
        gaze += l.tension * l.tension * 0.008 * float2(sin(time * 21), cos(time * 17)) * l.awake;
        float2 f = (p - float2(0, 0.055 * size + frame.w * r) - gaze) / r;
        f.x *= 1 + 0.18 * abs(f.x);
        float3 dark = body * 0.012;
        float soft = pixel / r;

        float blinkTime = fract(time * 0.21 + l.phase);
        float blink = 1 - smoothstep(0.0, 0.012, blinkTime) * (1 - smoothstep(0.022, 0.036, blinkTime));
        float open = mix(1.0, 0.32, l.sleepy) * blink * (1 + 0.28 * l.tension) * wake;
        float2 eye = float2(abs(f.x) - 0.345, f.y - 0.01);
        float distance;
        float joy = smoothstep(0.46, 0.54, smoothstep(0.76, 0.93, l.lightness) * (1 - l.tension * 0.45)) * l.awake;
        if (l.awake < 0.5) {
            distance = arc(eye, 0.110, -0.050, 0.028);
        } else {
            float radius = 0.108 + 0.016 * l.tension;
            float round = capsule(eye, max(0.215 * open - 0.055, 0.0), radius * mix(0.45, 1.0, saturate(open * 1.6)));
            float laughing = arc(eye - float2(0, -0.03), 0.105, 0.095, 0.036);
            distance = mix(round, laughing, joy);
            // Tired lids and worried brows cut the eye from above.
            float worry = saturate((0.42 - l.lightness) * 2.4);
            float lid = f.y - (0.01 + 0.28 * open + 0.03 - 0.17 * worry - worry * 0.75 * (abs(f.x) - 0.345));
            distance = smax(distance, lid, 0.07);
            // Closed eyes are a line, when it wakes and when it blinks.
            float lift = min(wake, blink);
            if (joy > 0.5) distance = arc(eye - float2(0, -0.03 * lift), 0.108, mix(-0.050, 0.095, ease(lift)), 0.033);
            else if (lift < 0.5) distance = mix(arc(eye, 0.110, -0.050, 0.028), distance, smoothstep(0.0, 0.45, lift));
        }
        float ink = (1 - smoothstep(-soft, soft, distance)) * shown;
        result = mix(result, dark, ink);
    }

    float3 light = outside * (1 - alpha) + result * alpha;
    float cover = saturate(max(max(outside.r, outside.g), outside.b)) * (1 - alpha) + alpha;

    // One light for each thing you are grateful for. They pass behind and in front.
    for (int i = 0; i < 3; i++) {
        float there = saturate(l.lights - float(i)) * moment(l.assembly, 0.86 + 0.04 * float(i), 0.06);
        if (there <= 0) continue;
        float turn = time * 0.45 + 2.0944 * float(i) + l.phase;
        float2 spot = float2(cos(turn) * 0.86, sin(turn) * 0.44 - 0.02 + 0.06 * cos(turn + float(i)));
        float front = -sin(turn);
        float scale = 0.8 + 0.25 * front;
        float away = length(p - spot);
        float core = 1 - smoothstep(0.026 * scale - pixel, 0.026 * scale + pixel, away);
        float glow = exp(-away * away / (0.0045 * scale)) * 0.42;
        float visible = front > 0 ? 1 : 1 - alpha;
        float amount = saturate(core + glow) * there * visible;
        light = light * (1 - core * there * visible) + float3(1, 0.93, 0.74) * amount;
        cover = saturate(max(cover, amount));
    }
    return half4(half3(min(light, float3(1))), half(cover)) * color.a;
}
