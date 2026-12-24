#include <metal_stdlib>
using namespace metal;

// Both are filled in by Sky.swift, field for field.
struct Palette { float3 zenith, horizon, abyss, light, shade, stars; };
struct Scene {
  float2 size, tilt, orb;
  float time, depth, fall, glow, fresh, flare, turn;
};

constant float3 sun = float3(0.444, 0.316, 0.838);

// MARK: Once, at launch

static float random(int3 cell, int period) {
  uint3 c = uint3((cell % period + period) % period);
  uint n = c.x * 1597334677u ^ c.y * 3812015801u ^ c.z * 2798796415u;
  n = (n ^ (n >> 15)) * 2246822519u;
  return float((n ^ (n >> 13)) & 0xFFFF) / 65535;
}

static float smoothNoise(float3 p, int period) {
  int3 c = int3(floor(p));
  float3 f = p - floor(p), s = f * f * (3 - 2 * f);
  float4 near = float4(random(c, period), random(c + int3(1, 0, 0), period), random(c + int3(0, 1, 0), period), random(c + int3(1, 1, 0), period));
  float4 far = float4(random(c + int3(0, 0, 1), period), random(c + int3(1, 0, 1), period), random(c + int3(0, 1, 1), period), random(c + int3(1, 1, 1), period));
  float4 slab = mix(near, far, s.z);
  float2 row = mix(slab.xy, slab.zw, s.y);
  return mix(row.x, row.y, s.x);
}

/// A block of cloud that repeats seamlessly in every direction, so that a single lookup replaces all this arithmetic later.
kernel void skyGrain(texture3d<float, access::write> grain [[texture(0)]], uint3 id [[thread_position_in_grid]]) {
  float3 p = float3(id) / grain.get_width() * 8;
  float shape = 0, weight = 0.5;
  for (int period = 8; period <= 64; period *= 2, p *= 2, weight *= 0.5) { shape += weight * smoothNoise(p, period); }
  grain.write(shape / 0.9375, id);
}

// MARK: Every frame

/// How thick the cloud is at a place relative to the viewer: a sea of it below while floating, scattered ones all around while falling.
static float cloud(float3 p, constant Scene &scene, texture3d<float> grain, bool finely) {
  constexpr sampler repeating(filter::linear, address::repeat);
  float3 q = (p + float3(scene.time * 0.06, -scene.depth, scene.time * 0.34)) * 0.106;
  float shape = grain.sample(repeating, q).r * 0.74 + grain.sample(repeating, q.zxy * 0.37 + scene.time * 0.004).r * 0.26 - 0.5;  // two sizes, so that the repetition does not show, sliding past each other, so that shapes come and go
  if (finely) { shape += (grain.sample(repeating, q.yzx * 5.3).r - 0.5) * 0.09; }
  float sea = shape * 3.3 + clamp((-1.75 - p.y) * 0.62, -1.4, 0.7);
  float scattered = (shape - 0.075) * 3.6 * smoothstep(0.7, 3.2, length(p));
  return mix(sea, scattered, scene.fall);
}

vertex float4 skyVertex(uint id [[vertex_id]]) { return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1); }

/// The clouds, in few pixels. Every frame looks at slightly different spots and is blended into the ones before, which adds up to a fine picture.
fragment float4 skyClouds(float4 place [[position]], constant Scene &scene [[buffer(0)]], constant Palette &palette [[buffer(1)]], texture3d<float> grain [[texture(0)]]) {
  float noise = fract(52.9829189 * fract(dot(floor(place.xy), float2(0.06711056, 0.00583715))) + scene.turn);
  float2 spot = place.xy + float2(scene.turn, fract(scene.turn * 7.236)) - 0.5;
  float2 uv = (spot * 2 - scene.size) / scene.size.y * float2(1, -1);
  float pitch = mix(-0.06, -1.05, scene.fall) + scene.tilt.y;  // level while floating, down while falling
  float3 eye = normalize(float3(uv + float2(scene.tilt.x, 0), 1.25));
  float3 ray = float3(eye.x, eye.y * cos(pitch) + eye.z * sin(pitch), eye.z * cos(pitch) - eye.y * sin(pitch));

  float3 sky = ray.y > 0 ? mix(palette.horizon, palette.zenith, pow(smoothstep(0.0, 0.62, ray.y), 0.7)) : mix(palette.horizon, palette.abyss, smoothstep(0.0, 0.55, -ray.y));
  sky += palette.light * 0.35 * pow(max(dot(ray, sun), 0.0), 24);

  // Nothing reaches higher than 0.8 below the viewer while floating, so go straight there.
  float top = ray.y < 0 ? 0.8 / -ray.y : 100, t = mix(top, 0.7, smoothstep(0.0, 0.6, scene.fall)), clear = 1;
  float3 colour = 0;
  t += noise * (0.05 + t * 0.025);
  for (int i = 0; i < 48 && t < 22 && clear > 0.08; i++) {
    float3 p = ray * t;
    float thick = cloud(p, scene, grain, t < 7), stride = (0.06 + t * 0.03) * (1 + scene.fall);  // speed blurs what falling rushes past
    if (thick > 0) {
      float shelter = max(0.0, cloud(p + sun * 0.22, scene, grain, false)) + max(0.0, cloud(p + sun * 0.6, scene, grain, false)) * 1.4;
      float lit = exp(-shelter * (1.25 - 0.8 * scene.glow)) * (0.62 + 0.38 * saturate(thick * 3)) + 0.06 + 0.3 * scene.glow;
      float veil = 1 - exp(-thick * stride * 14), haze = max(1 - exp(-t * t * 0.0045), smoothstep(12.0, 22.0, t));
      colour += clear * veil * mix(mix(palette.shade, palette.light, saturate(lit)), sky, haze);
      clear *= 1 - veil;
    } else { stride += min(-thick * 0.45, 0.8); }  // the further from a cloud, the longer the stride
    t += stride;
  }
  return float4(colour + sky * clear, scene.fresh);
}

/// The small picture, smoothed.
static float3 soften(texture2d<float> clouds, float2 at) {
  constexpr sampler mirrored(filter::linear, address::mirrored_repeat);
  float2 size = float2(clouds.get_width(), clouds.get_height()), p = at * size - 0.5, f = fract(p), c = floor(p) + 0.5;
  float2 w0 = 1.0 / 6 + f * (-0.5 + 0.5 * f) - f * f * f / 6, w1 = 2.0 / 3 - f * f + 0.5 * f * f * f, w3 = f * f * f / 6, w2 = 1 - w0 - w1 - w3;
  float2 g0 = w0 + w1, g1 = w2 + w3, h0 = (c - 1 + w1 / g0) / size, h1 = (c + 1 + w3 / g1) / size;
  return g0.y * (g0.x * clouds.sample(mirrored, h0).rgb + g1.x * clouds.sample(mirrored, float2(h1.x, h0.y)).rgb)
       + g1.y * (g0.x * clouds.sample(mirrored, float2(h0.x, h1.y)).rgb + g1.x * clouds.sample(mirrored, h1).rgb);
}

/// The clouds at full size, with what is too fine for the small picture: the stars, and the ball of glass that is the button.
fragment float4 skyScreen(float4 place [[position]], constant Scene &scene [[buffer(0)]], constant Palette &palette [[buffer(1)]], texture2d<float> clouds [[texture(0)]]) {
  float2 at = place.xy / scene.size;
  float3 colour = soften(clouds, at);
  if (palette.stars.x > 0) {
    float2 field = (place.xy / scene.size.y + float2(scene.tilt.x, -scene.tilt.y) * 0.6) * 34, cell = floor(field);
    float3 rolls = fract(sin(float3(dot(cell, float2(127.1, 311.7)), dot(cell, float2(269.5, 183.3)), dot(cell, float2(419.2, 371.9)))) * 43758.5453);
    float glint = pow(rolls.z, 5) * (0.7 + 0.3 * sin(scene.time * (1 + 2 * rolls.y) + rolls.x * 40));
    float point = smoothstep(0.07, 0.0, length(field - cell - 0.1 - 0.8 * rolls.xy));
    colour += palette.stars * (1 - scene.fall) * glint * point * smoothstep(0.42, 0.15, at.y);
  }

  // A dive begins by falling into the ball: it grows until there is nothing around it any more, and is clear by then.
  float glass = 1 - smoothstep(0.25, 0.75, scene.fall), radius = (scene.orb.y * scene.size.y / 2 - 0.7) * (1 + 13 * smoothstep(0.0, 0.8, scene.fall));
  float2 d = (place.xy - float2(0.5, 0.5 - scene.orb.x / 2) * scene.size) / radius;
  float r = length(d), breath = 0.5 + 0.5 * sin(scene.time * 1.4);
  if (glass > 0) {
    colour *= mix(1, palette.shade, 0.42 * glass * exp(3 - 3 * max(1.0, length(d - float2(-0.08, 0.16)))));  // its shadow on the clouds
  }
  if (glass > 0 && r < 1.02) {
    // Glass turns the world behind it upside down, all of it.
    float2 turned = float2(0.5, 0.54) - d * float2(0.47, 0.5) * (0.35 + 0.65 * r * r);
    float3 inner = soften(clouds, turned + float2(scene.tilt.x, -scene.tilt.y) * 0.5), normal = float3(d.x, -d.y, sqrt(saturate(1 - r * r)));
    float dark = 1 - dot(palette.light, float3(1.0 / 3));
    inner = mix(inner, palette.zenith * 0.8, 0.62 * smoothstep(0.62, 1.0, r));  // the edge is thick and swallows light
    inner += palette.light * 0.65 * pow(saturate(-dot(normal.xy, normalize(sun.xy))), 3) * smoothstep(0.45, 0.95, r);  // which gathers on the far side
    inner += mix(palette.light, 1, 0.5) * exp(-r * r * 5) * ((0.3 + dark) * (0.12 + 0.2 * breath) + 0.7 * scene.flare);  // somebody is in there
    inner += pow(saturate(dot(normal, normalize(float3(0.5, 0.56, 0.72)))), 260) * 1.3 + 0.22 * pow(saturate(dot(normal, normalize(float3(0.5, 0.56, 0.72)))), 14);  // and the sun outside
    colour = mix(colour, inner, glass * smoothstep(1 + 0.5 / radius, 1 - 1 / radius, r));
  }
  float noise = fract(52.9829189 * fract(dot(place.xy, float2(0.06711056, 0.00583715))));
  return float4(colour + (noise - 0.5) / 255, 1);
}
