#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// A small glossy body, lit like a drop of gel. Everything about it comes from `v`, see `Creature.values`.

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

    /// What the shapes differ in: width, height, how far apart ears and horns sit, how low the face sits.
    float4 build(int shape) {
        switch (shape) {
            case 1: return float4(1.16, 0.87, 1.20, -0.03);  // pebble
            case 2: return float4(1.02, 1.05, 0.56, -0.20);  // pear
            case 3: return float4(1.08, 0.96, 0.80, -0.06);  // cloud
            case 4: return float4(0.80, 1.14, 0.78, 0.10);   // egg
            default: return float4(1, 1, 1, 0);              // drop
        }
    }

    /// The bare body around the origin, one unit large. It begins as a ball at `shape` 0.
    float torso(float2 q, int kind, float shape) {
        if (kind == 2 && shape > 0) {
            float low = part(q, float2(0, -0.20 * shape), mix(1.0, 0.84, shape), 1);
            return smax(low, part(q, float2(0, 0.46 * shape), mix(1.0, 0.56, shape), 1), 0.20 * shape + 0.0001);
        }
        if (kind == 3 && shape > 0) {
            float left = part(q, float2(-0.44, -0.18) * shape, mix(1.0, 0.60, shape), 1);
            float middle = part(q, float2(0.03, 0.20) * shape, mix(1.0, 0.76, shape), 1);
            float right = part(q, float2(0.50, -0.22) * shape, mix(1.0, 0.54, shape), 1);
            float under = part(q, float2(0, -0.34) * shape, mix(1.0, 0.62, shape), 1);
            float seam = 0.20 * shape + 0.0001;
            return smax(smax(left, right, seam), smax(middle, under, seam), seam);
        }
        return 1 - dot(q, q);
    }

    /// Above zero inside. Its root is the thickness towards the eye.
    float field(float2 p, thread const Look &l, float time, float size) {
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
        // A flat foot makes it sit instead of float.
        q.y = q.y < 0 ? q.y * mix(1.0, 1.12, shape) : q.y;
        float angle = atan2(q.y, q.x);
        float radius = 1
            + l.harmonics.x * cos(2 * angle + l.phase)
            + l.harmonics.y * cos(3 * angle + 1.7 * l.phase)
            + l.harmonics.z * sin(4 * angle + 2.3 * l.phase)
            + l.harmonics.w * sin(angle);
        // Stress ruffles the skin.
        float ruffle = smoothstep(0.34, 0.95, l.roughness);
        radius += 0.045 * ruffle * sin(13 * angle + time * (1.0 + 3 * ruffle));
        // Only the outline is uneven. Towards the middle the body is round, or it would show creases like a balloon.
        radius = mix(1.0, radius, smoothstep(0.55, 1.0, length(q)) * shape);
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

        float r = bodyRadius * size;
        float lift = stretch.y * r;
        int feature = int(l.feature + 0.5);
        // The feet catch the weight, then ears or tuft pop up.
        float grow = moment(l.assembly, 0.50, 0.12), stand = moment(l.assembly, 0.445, 0.10);
        float wide = frame.z, broad = frame.x;
        // Even a part without size would leave a bump, so the seam grows along.
        float seam = 0.10 * grow + 0.0001;
        float sway = 0.03 * sin(time * 1.1 + l.phase) * r;
        if (grow <= 0) feature = 0;
        if (feature == 1) {
            h = smax(h, part(p, float2(-0.56 * wide * r, lift * 0.84 + sway), 0.30 * r * grow + 0.001, r), seam);
            h = smax(h, part(p, float2(0.56 * wide * r, lift * 0.84 - sway), 0.30 * r * grow + 0.001, r), seam);
        } else if (feature == 2) {
            // A thin feeler with a ball. A wide seam would turn it into a finger.
            float thin = 0.028 * grow + 0.0001;
            float2 tip = float2(sway * 4, lift * 0.94 + 0.40 * r * grow);
            for (int i = 0; i < 6; i++) h = smax(h, part(p, mix(float2(0, lift * 0.90), tip, float(i) / 6), 0.085 * r * grow + 0.001, r), thin);
            h = smax(h, part(p, tip, 0.17 * r * grow + 0.001, r), thin);
        } else if (feature == 3) {
            for (int i = 0; i < 5; i++) h = smax(h, part(p, float2((0.05 * float(i * i) * 0.35 + sway * float(i) * 0.4), lift * (0.86 + 0.075 * float(i) * grow)), (0.33 - 0.062 * float(i)) * r * grow + 0.001, r), seam);
        } else if (feature == 4) {
            for (int i = -1; i < 2; i++) h = smax(h, part(p, float2(0.42 * wide * r * float(i), lift * (1.0 - 0.13 * abs(float(i))) + sway * float(i)), 0.21 * r * grow + 0.001, r), seam);
        } else if (feature == 5) {
            h = smax(h, part(p, float2(-0.97 * broad * r, -0.17 * lift + sway), 0.185 * r * grow + 0.001, r), seam);
            h = smax(h, part(p, float2(0.97 * broad * r, -0.17 * lift - sway), 0.185 * r * grow + 0.001, r), seam);
        } else if (feature == 6) {
            // Two feelers, like a snail.
            float thin = 0.028 * grow + 0.0001;
            for (int side = -1; side < 2; side += 2) {
                float2 root = float2(0.20 * float(side) * r, lift * 0.90), tip = float2((0.36 * float(side)) * r + sway * 2, lift * 0.94 + 0.30 * r * grow);
                for (int i = 0; i < 5; i++) h = smax(h, part(p, mix(root, tip, float(i) / 5), 0.075 * r * grow + 0.001, r), thin);
                h = smax(h, part(p, tip, 0.13 * r * grow + 0.001, r), thin);
            }
        } else if (feature == 7) {
            // A stalk with a leaf.
            float thin = 0.03 * grow + 0.0001;
            for (int i = 0; i < 3; i++) h = smax(h, part(p, float2(0, lift * 0.92 + 0.07 * float(i) * r * grow), 0.075 * r * grow + 0.001, r), thin);
            for (int i = 0; i < 5; i++) {
                float t = float(i) / 4;
                h = smax(h, part(p, float2((0.06 + 0.40 * t) * r, lift * 0.94 + (0.17 + 0.17 * t) * r * grow + sway), (0.075 + 0.075 * sin(t * M_PI_F)) * r * grow + 0.001, r), thin);
            }
        }
        if (l.stature > 0.45 && stand > 0) {
            float out = saturate((l.stature - 0.45) * 16) * stand, step = 0.10 * stand + 0.0001;
            h = smax(h, part(p, float2(-0.33 * broad * r, -0.87 * lift), 0.205 * r * out + 0.001, r), step);
            h = smax(h, part(p, float2(0.33 * broad * r, -0.87 * lift), 0.205 * r * out + 0.001, r), step);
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

    /// An open smile: everything between the parabola and its chord, with the same round corners.
    float grin(float2 p, float width, float bend, float thickness) {
        float inside = max(p.y, bend * (1 - (p.x * p.x) / (width * width)) - p.y);
        return min(min(arc(p, width, bend, thickness), capsule(p.yx, width, thickness)), abs(p.x) < width ? inside : 1.0);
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

    float h = field(p, l, time, size);
    float e = 0.004;
    float2 slope = float2(field(p + float2(e, 0), l, time, size) - h, field(p + float2(0, e), l, time, size) - h) / e;
    float alpha = saturate(0.5 + h / max(length(slope), 0.6) / pixel);

    // Colours arrive with their droplets.
    float3 grey = float3(0.72, 0.73, 0.76);
    float3 skin = mix(l.body, float3(dot(l.body, float3(0.3, 0.59, 0.11))), 0.12);
    float3 body = mix(grey, skin, landed(l.assembly, 0));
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
    float2 ground = (p - float2(0, -0.66 * size * mix(1.0, frame.y, 0.7))) / float2(0.50 * size * frame.x, 0.085);
    float spill = exp(-dot(ground, ground) * 1.6) * 0.14;
    float halo = exp(-max(length(p) - 0.45 * size, 0.0) * 6.0) * 0.06;
    float3 outside = body * (spill + halo);

    if (alpha > 0) {
        float depth = sqrt(max(h, 0.0));
        float3 n = normalize(float3(-slope * r * 0.5, depth + 0.02));
        float3 key = normalize(float3(-0.45, 0.80, 0.55));
        float wrap = saturate(dot(n, key) * 0.6 + 0.4);
        float edge = pow(1 - saturate(n.z), 2.2);

        float3 deep = body * body * 0.34 + body * 0.06;
        result = mix(deep, body, smoothstep(0.10, 0.92, wrap));
        // Light that falls through and gathers at the bottom.
        float through = pow(saturate(-n.y * 0.75 + 0.25 * n.z), 2.0);
        result = mix(result, mix(body, belly, 0.66) * 1.12, through * 0.78);
        result += body * 0.10 * pow(saturate(n.z), 4.0);
        // A rim in the colour of the day's stress, stronger away from the key light.
        float side = saturate(0.35 + 0.65 * dot(normalize(n.xy + 1e-4), normalize(float2(0.8, -0.35))));
        result = mix(result, rim * 1.08, edge * side * 0.78);
        result = mix(result, min(body * 1.35 + 0.12, 1.0), edge * (1 - side) * 0.5);

        // Softbox above left, a small window right.
        float3 mirror = reflect(float3(0, 0, -1), n);
        float2 box = float2(mirror.x + 0.42, mirror.y - 0.74);
        float shine = 1 - smoothstep(0.25, 1.0, length(box / float2(0.44, 0.23)));
        result = mix(result, float3(1), shine * 0.46);
        float2 window = float2(mirror.x - 0.62, mirror.y - 0.60);
        result = mix(result, float3(1), (1 - smoothstep(0.6, 1.0, length(window / float2(0.15, 0.12)))) * 0.20);
        float2 bounce = float2(mirror.x - 0.1, mirror.y + 0.90);
        result += (1 - smoothstep(0.0, 1.0, length(bounce / float2(0.75, 0.24)))) * 0.09;

        // Face. It looks around a little and follows the finger.
        // It comes to life with closed eyes, opens them, looks where it was let go, then at you.
        float shown = moment(l.assembly, 0.54, 0.06), wake = moment(l.assembly, 0.65, 0.07), speak = moment(l.assembly, 0.88, 0.06);
        float2 turn = l.turn;
        if (l.assembly < 1) turn = l.turn / max(1 - l.assembly, 0.02) * wake * (1 - moment(l.assembly, 0.79, 0.08));
        float2 gaze = turn * 0.10 + 0.016 * float2(sin(time * 0.6 + l.phase), cos(time * 0.43 + l.phase));
        gaze += l.tension * l.tension * 0.008 * float2(sin(time * 21), cos(time * 17)) * l.awake;
        float2 f = (p - float2(0, 0.055 * size + frame.w * r) - gaze) / r;
        f.x *= 1 + 0.18 * abs(f.x);
        float3 dark = body * body * 0.05 + 0.012;
        float soft = pixel / r;

        float blinkTime = fract(time * 0.21 + l.phase);
        float blink = 1 - smoothstep(0.0, 0.012, blinkTime) * (1 - smoothstep(0.022, 0.036, blinkTime));
        float open = mix(1.0, 0.32, l.sleepy) * blink * (1 + 0.28 * l.tension) * wake;
        float2 eye = float2(abs(f.x) - 0.25, f.y - 0.05);
        float distance;
        float joy = smoothstep(0.46, 0.54, smoothstep(0.76, 0.93, l.lightness) * (1 - l.tension * 0.45)) * l.awake;
        if (l.awake < 0.5) {
            distance = arc(eye - float2(0, 0.0), 0.095, -0.045, 0.022);
        } else {
            float radius = 0.061 + 0.027 * l.tension;
            float round = capsule(eye, max(0.095 * open - 0.018, 0.0), radius * mix(0.55, 1.0, saturate(open * 1.6)));
            float laughing = arc(eye - float2(0, -0.02), 0.085, 0.076, 0.027);
            distance = mix(round, laughing, joy);
            // Tired lids and worried brows cut the eye from above.
            float worry = saturate((0.42 - l.lightness) * 2.4);
            float lid = f.y - (0.05 + 0.16 * open - 0.05 * worry - worry * 0.42 * (abs(f.x) - 0.25));
            distance = max(distance, mix(-1.0, lid, saturate(worry + l.sleepy)));
            // Closed eyes are a line, when it wakes and when it blinks.
            float lift = min(wake, blink);
            if (lift < 0.5) distance = mix(arc(eye, 0.095, -0.045, 0.022), distance, smoothstep(0.0, 0.45, lift));
        }
        float ink = (1 - smoothstep(-soft, soft, distance)) * shown;
        result = mix(result, dark, ink);
        if (l.awake > 0.5) {
            float glint = length(eye - float2(-0.022, 0.062 * open)) - 0.024;
            result = mix(result, float3(1), (1 - smoothstep(-soft, soft, glint)) * ink * (1 - joy) * saturate(open * 2 - 0.4));
            // Mouth: up when light, down when heavy, unsteady when wired.
            float mood = (l.lightness - 0.45) * 2;
            float2 m = f - float2(0, -0.215 - 0.03 * mood);
            m.y += 0.013 * smoothstep(0.55, 1.0, l.tension) * (1 - smoothstep(0.55, 0.72, mood)) * sin(m.x * 46 + time * 2);
            float width = 0.085 + 0.045 * abs(mood);
            float mouth = mood > 0.72 ? grin(m, width, -0.092 * mood, 0.018) : arc(m, width, -0.085 * mood, 0.018);
            result = mix(result, dark, (1 - smoothstep(-soft, soft, mouth)) * speak);
            // Cheeks on good days.
            float2 cheek = (float2(abs(f.x) - 0.47, f.y + 0.13)) / float2(0.13, 0.08);
            result = mix(result, float3(1, 0.62, 0.66), exp(-dot(cheek, cheek) * 1.4) * 0.10 * saturate(mood * 1.3) * speak);
        }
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
