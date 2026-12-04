#include <metal_stdlib>
using namespace metal;
struct Uniforms {float v[32];float4 pal[56];};
#define uK u.v[0]
#define uDL u.v[1]
#define uO u.v[2]
#define uWet u.v[3]
#define uRain u.v[4]
#define uFlash u.v[5]
#define uTime u.v[6]
#define uSpan u.v[7]
#define uH u.v[8]
#define uCover u.v[9]
#define uSnowSky u.v[10]
#define uFog u.v[11]
#define uAur u.v[12]
#define uDawn u.v[13]
#define uGold u.v[14]
#define uLate u.v[15]
#define uRefined u.v[16]
#define uSoftLights u.v[17]
#define uUseClouds u.v[18]
#define uWidth u.v[19]
#define uOffBase float3(u.v[20],u.v[21],u.v[22])
#define uBlackout u.v[23]
#define uSheen u.v[24]
#define uAurAct u.v[25]
#define uSing u.v[26]      // the singularity: 0 the world as it is .. 1 all of it fallen into one point
#define uVoid u.v[27]      // 1 while only the void and the voice are shown
#define uSingX u.v[28]
#define uSingY u.v[29]
#define uSingT u.v[30]     // seconds since it began
#define uSingDot u.v[31]   // how brightly the point itself shows in the void
#define SC (uWidth / 1920.0)   // how much finer than 1920x1080 the scene is drawn: distances and patterns in pixels scale by it
constant float BAY[16] = {0.03125, 0.53125, 0.15625, 0.65625, 0.78125, 0.28125, 0.90625, 0.40625, 0.21875, 0.71875, 0.09375, 0.59375, 0.96875, 0.46875, 0.84375, 0.34375};
constant float3 GLOW = float3(1.0, 0.659, 0.282), LAMP_DAY = float3(0.784, 0.722, 0.627), RAIN_HAZE = float3(0.369, 0.353, 0.447);
float3 grad(int p, float y, float b, constant Uniforms &u) {
  float t = clamp(y / uSpan, 0.0, 1.0) * 7.0;
  int k = min(6, int(floor(t))); float f = t - float(k);
  float ff = f < 0.3 ? 0.0 : (f > 0.7 ? 1.0 : (f - 0.3) / 0.4);
  return ff > b ? u.pal[p * 8 + k + 1].xyz : u.pal[p * 8 + k].xyz;
}
float3 sky(float y, float b, constant Uniforms &u) {
  float3 c = grad(0, y, b, u);
  if (uDL > 0.0) c = mix(c, grad(3, y, b, u), uDL);
  if (uK > 0.0) c = uK < 0.5 ? mix(c, grad(1, y, b, u), uK * 2.0) : mix(grad(1, y, b, u), grad(2, y, b, u), (uK - 0.5) * 2.0);
  if (uDawn > 0.0) c = mix(c, grad(6, y, b, u), uDawn);
  if (uO > 0.0) { float3 oc = uSnowSky > 0.0 ? mix(grad(4, y, b, u), grad(5, y, b, u), uSnowSky) : grad(4, y, b, u); c = mix(c, mix(oc, grad(2, y, b, u), uK * 0.75), uO * 0.85); }
  return c;
}
float3 rainG(float3 c) { float l = dot(c, float3(0.3, 0.59, 0.11)); return float3((c.r + (l - c.r) * 0.55) * 0.74, (c.g + (l - c.g) * 0.55) * 0.77, (c.b + (l - c.b) * 0.55) * 0.84 + 0.031); }
float3 wetG(float3 c) { return float3(c.r * 0.8, c.g * 0.82, c.b * 0.9 + 0.016); }
float h3(float3 p) { return fract(sin(dot(p, float3(12.9898, 78.233, 37.719))) * 43758.5453); }
float h2(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
float vn(float2 p) { float2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
  return mix(mix(h2(i), h2(i + float2(1.0, 0.0)), f.x), mix(h2(i + float2(0.0, 1.0)), h2(i + float2(1.0, 1.0)), f.x), f.y); }
// One auroral curtain, in 1920x1080 units: a soft veil, not a neon sign. Its rays lean toward a point far above the
// frame (zy), the ribbon meanders slowly, and from a gentle lower edge the light fades upward along broad rays of
// uneven height, from mint green through teal into a faint lavender.
float3 auroraCurtain(float2 p, float t, float act, float zy, float base, float amp, float hgt, float seed, float gain) {
  float2 d = p - float2(960.0, zy);
  float x = atan2(d.x, d.y) * (base - zy) + 960.0, y = length(d) + zy;
  float w = x + 46.0 * sin(x * 0.0085 + t * 0.035 + seed) + 19.0 * sin(x * 0.023 - t * 0.055 + seed * 2.3);
  float dw = 1.0 + 0.391 * cos(x * 0.0085 + t * 0.035 + seed) + 0.437 * cos(x * 0.023 - t * 0.055 + seed * 2.3);
  float fold = 1.0 / (0.45 + abs(dw));                                               // a little brighter where the ribbon folds back
  float edge = base + amp * (0.6 * sin(w * 0.0052 + t * 0.025 + seed * 1.7) + 0.35 * sin(w * 0.0137 - t * 0.04 + seed) + 0.7 * (vn(float2(w * 0.008 + seed * 5.0, t * 0.05)) - 0.5));
  float h = edge - y;                                                                // height above the curtain's lower edge
  if (h < -24.0) return float3(0.0);
  float patch = vn(float2(w * 0.006 - t * 0.04 + seed * 3.0, t * 0.03 + seed));      // broad stretches that slowly brighten and dim
  float ray = vn(float2(w * 0.05 + seed * 11.0, t * 0.12));                          // soft, wide rays
  float tall = hgt * (0.45 + 0.75 * ray * (0.5 + patch) + 0.5 * act * patch);
  float hn = max(h, 0.0) / tall;
  float a = smoothstep(-22.0, 6.0, h) * exp(-hn * 1.3) * (0.62 + 0.38 * ray) * (0.3 + 0.9 * patch) * (0.85 + 0.25 * fold);
  float3 col = mix(float3(0.42, 0.92, 0.66), float3(0.3, 0.78, 0.82), smoothstep(0.2, 0.9, hn));
  col = mix(col, float3(0.62, 0.52, 0.95), smoothstep(0.7, 1.8, hn));
  return col * a * gain * mix(1.0, 1.6, smoothstep(0.8, 1.9, hn));                   // the lavender tops are the faintest part: lift them a little
}
// The whole display: a faint arc low over the city and one main veil behind the mountain. It breathes: now and then it
// brightens and its rays reach a little higher, then it settles again. The top of the sky stays dark for the stars.
float3 aurora(float2 p, float3 c, constant Uniforms &u) {
  float t = uTime, act = uAurAct;
  float3 a = auroraCurtain(p, t, act, -6000.0, 270.0, 20.0, 60.0, 1.3, 0.35);
  a += auroraCurtain(p, t * 1.1, act, -2600.0, 190.0, 38.0, 130.0, 4.1, 0.72);
  a += float3(0.2, 0.5, 0.38) * exp(-(390.0 - p.y) / 60.0) * 0.08;                   // a breath of glow along the horizon
  a = 1.0 - exp(-a * 0.9 * uAur * (0.55 + 0.45 * act));
  return c + a * (1.0 - 0.5 * c);
}
// what the display lends to everything under it: a faint mint cast
float3 auroraLight(constant Uniforms &u) {
  return float3(0.28, 0.72, 0.5) * uAur * (0.5 + 0.5 * uAurAct);
}
#define RTEX texture2d<float,access::read>
struct Refl { float3 c; float em; };
// what a wet floor sees at point p: the wall, window, lamp or sprite there, and how much of it is light
Refl reflSample(int2 p, float b, RTEX uStat, RTEX uNight, RTEX uDay, RTEX uInfo, RTEX uOv, RTEX uWin, constant Uniforms &u) {
  Refl r; r.em = 0.0;
  float4 i = uInfo.read(uint2(p)); int f = int(i.g * 255.0 + 0.5);
  if ((f & 1) != 0) { r.c = sky(float(p.y), b, u); return r; }
  float3 s = uStat.read(uint2(p)).rgb;
  if ((f & 2) != 0) {
    float lit = (1.0 - uDL * 0.8) * (1.0 - uBlackout);
    if ((f & 8) != 0) {
      int wi = int(i.a * 255.0 + 0.5) - 1;
      if (uWin.read(uint2(int2(wi, 0))).r > 0.5) { r.c = mix(s, mix(uOffBase, s, 0.42), uDL * 0.8); r.em = lit; }
      else r.c = mix(s, uOffBase, 0.85);
    } else { r.c = mix(s, LAMP_DAY, uDL * 0.7); r.em = lit; }
    if (uBlackout > 0.0) r.c = mix(r.c, uOffBase * 0.7, uBlackout);
  } else {
    float3 c = s;
    if (uDL > 0.0) c = mix(c, uDay.read(uint2(p)).rgb, uDL);
    if (uK > 0.0) c = mix(c, uNight.read(uint2(p)).rgb, uK);
    r.c = c;
  }
  float4 o = uOv.read(uint2(p));
  if (o.a > 0.0) {
    r.c = mix(r.c, o.rgb, o.a);
    float l = max(o.r, max(o.g, o.b));
    r.em = max(r.em * (1.0 - o.a), smoothstep(0.6, 0.9, l) * o.a * uK);       // neon, lanterns and glows drawn each frame
  }
  return r;
}
// A wet floor mirrors whatever stands on it. Looking straight up the screen from a floor pixel finds the foot of the wall in
// front of it; in this orthographic view the mirror image is that wall flipped about its foot, so lit windows, lamps and
// signs hang upside down in the paving, stretched toward the viewer the way light streaks on a wet street.
float3 wetReflect(float3 s, int2 q, float4 info, float b, int flags, RTEX uStat, RTEX uNight, RTEX uDay, RTEX uInfo, RTEX uInfo2, RTEX uOv, RTEX uWin, constant Uniforms &u) {
  bool street = (flags & 16) != 0;
  const int MAXD = int((street ? 168.0 : 72.0) * SC), STEP = max(3, int(3.0 * SC + 0.5));
  float wet = clamp(uWet, 0.0, 1.0), sheen = street ? max(uSheen, wet) : wet;
  if (street && uSheen > wet) s = mix(s, wetG(s), (uSheen - wet) * 0.6);       // the evening uchimizu leaves the paving dark and damp
  int hy = -1;
  for (int k = STEP; k <= MAXD; k += STEP) {                                         // coarse steps up the screen, then pin down the foot
    int y = q.y - k; if (y < 0) break;
    int f = int(uInfo.read(uint2(q.x, y)).g * 255.0 + 0.5);
    if ((f & 4) == 0) {
      hy = y;
      for (int j = STEP - 1; j >= 1; j--) { int f1 = int(uInfo.read(uint2(q.x, y + j)).g * 255.0 + 0.5); if ((f1 & 4) == 0) { hy = y + j; break; } }
      break;
    }
  }
  if (hy < 0) return s;
  int fh = int(uInfo.read(uint2(q.x, hy)).g * 255.0 + 0.5);
  if ((fh & 1) != 0) return s;                                                  // the floor's far edge meets open sky: the puddles have that
  float fd = uInfo2.read(uint2(q.x, hy + 1)).a * 255.0, wd = uInfo2.read(uint2(q.x, hy)).a * 255.0;
  if (wd < fd - 1.5) return s;                                                  // what shows beyond stands farther back, not on this floor
  int d = q.y - hy, m = hy - (d - 1);
  if (m < 0) return s;
  float fade = 1.0 - smoothstep(0.0, float(MAXD), float(d));
  int mx = q.x;
  if (uRain > 0.05 || wet > 0.3) mx += int(round(sin(float(q.y) * 0.9 / SC + uTime * 4.0) * (0.45 + uRain * 0.7) * SC));   // rain stirs the mirror
  mx = clamp(mx, 0, int(uWidth) - 1);
  Refl r = reflSample(int2(mx, m), b, uStat, uNight, uDay, uInfo, uOv, uWin, u);
  for (int k = 1; k <= (street ? 3 : 1); k++) {                                 // lights smear down toward the viewer
    int my = m + k * int(4.0 * SC + 0.5); if (my > hy) break;
    Refl r2 = reflSample(int2(mx, my), b, uStat, uNight, uDay, uInfo, uOv, uWin, u);
    float w = 1.0 - float(k) * 0.24;
    if (r2.em * w > r.em) { r.c = mix(r.c, r2.c, w); r.em = r2.em * w; }
  }
  bool pud = info.b < 0.999 && info.b < wet * 0.5;
  float mk = wet * (pud ? 0.7 : 0.3) * fade;                                    // a wet floor mirrors everything, a puddle most of all
  s = mix(s, r.c, floor(mk * 6.0 + b) / 6.0);
  float g = r.em * fade * (sheen * 0.6 + (pud ? 0.3 : 0.0));                     // and lights glint even off damp stone
  float dash = h2(float2(floor((float(q.x) / SC + floor(uTime * (0.6 + uRain * 3.0))) / 5.0), floor(float(q.y) / SC)));   // broken into short horizontal glints, like light on water
  g *= dash < 0.3 ? 0.35 : (dash < 0.75 ? 0.8 : 1.0);
  s = mix(s, max(s, r.c * 0.92), floor(clamp(g, 0.0, 1.0) * 4.0 + 0.5) / 4.0);
  return s;
}
kernel void compose(texture2d<float,access::read> uStat [[texture(0)]],
texture2d<float,access::read> uNight [[texture(1)]],
texture2d<float,access::read> uDay [[texture(2)]],
texture2d<float,access::read> uInfo [[texture(3)]],
texture2d<float,access::read> uFarD [[texture(4)]],
texture2d<float,access::read> uFarN [[texture(5)]],
texture2d<float,access::read> uFarM [[texture(6)]],
texture2d<float,access::read> uBg [[texture(7)]],
texture2d<float,access::read> uOv [[texture(8)]],
texture2d<float,access::read> uWin [[texture(9)]],
texture2d<float,access::read> uInfo2 [[texture(10)]],
texture2d<float,access::read> uBack [[texture(11)]],
texture2d<float,access::read> uCloud [[texture(12)]],
texture2d<float,access::write> output [[texture(13)]],constant Uniforms &u [[buffer(0)]],uint2 gid [[thread_position_in_grid]]) {
  if(gid.x>=uint(uWidth)||gid.y>=uint(uH))return;
  int2 q=int2(gid);
  float2 sp = (float2(gid) + 0.5 - float2(uSingX, uSingY)) / SC;            // this pixel, measured from the singularity in 1920x1080 units
  float sr = length(sp), sth = atan2(sp.y, sp.x), sK = 0.0;
  bool sLost = false;
  if (uVoid > 0.5) {                                                       // the void: black, the point, and whatever the voice has written
    float4 ov0 = uOv.read(gid);
    float halo = 0.0;                                                      // the lettering glows a little, like light through film
    for (int k = 0; k < 8; k++) { float an = float(k) * 0.7853982; halo += uOv.read(uint2(clamp(int2(gid) + int2(round(cos(an) * 5.0 * SC), round(sin(an) * 5.0 * SC)), int2(0), int2(int(uWidth) - 1, int(uH) - 1)))).a + 0.6 * uOv.read(uint2(clamp(int2(gid) + int2(round(cos(an + 0.39) * 12.0 * SC), round(sin(an + 0.39) * 12.0 * SC)), int2(0), int2(int(uWidth) - 1, int(uH) - 1)))).a; }
    float3 vc = float3(1.0, 0.82, 0.62) * halo * 0.02;
    vc = mix(vc, ov0.rgb, ov0.a);
    vc += float3(1.0, 0.96, 0.9) * uSingDot * (exp(-sr * sr / (3.0 + 1.2 * sin(uSingT * 2.3))) + 0.12 * exp(-sr / 14.0));
    vc += (h3(float3(float2(gid), floor(uSingT * 24.0))) - 0.5) * 0.022;     // grain
    output.write(float4(max(vc, float3(0.0)), 1.0), gid);
    return;
  }
  if (uSing > 0.0005) {
    float s1 = uSing, tw = uSingT;
    float z = pow(1.0 - s1, 2.4) + 0.0005;                                   // the whole picture shrinks into the point
    sK = smoothstep(0.26, 0.48, s1) * (1.0 - smoothstep(0.8, 0.95, s1));     // mid-fall it folds into a kaleidoscope
    float sector = 1.0471976, loc = fmod(sth + 62.8318531, sector);            // six mirrored wedges: each keeps its place round the circle
    float th2 = sth - loc + mix(loc, loc < sector * 0.5 ? loc : sector - loc, sK);
    th2 += 7.0 * s1 * s1 / (sr / 260.0 + 0.22);                              // space winds up, tightest at the centre
    float mid = s1 * (1.0 - s1) * 4.0;
    float rs = (sr + mid * 38.0 * sin(sr * 0.035 - tw * 5.0)) / z + 220.0 * s1 / (sr / 60.0 + 1.0);   // rippling as it goes, bent hard near the point
    float2 ps = rs * float2(cos(th2), sin(th2));
    ps.x += sin(ps.y * 0.045 + tw * 7.0) * 26.0 * mid;                        // tearing sideways
    float blk = 1.0 + floor(s1 * s1 * 26.0);                                 // and breaking into ever larger blocks
    ps = (floor(ps / blk) + 0.5) * blk;
    float2 qf = ps * SC + float2(uSingX, uSingY);
    if (sr > 1100.0 * z + 6.0) sLost = true;                                  // beyond the ring there is nothing left
    float2 size2 = float2(uWidth, uH) * 2.0, mq = fmod(abs(qf), size2);       // inside it the world repeats, mirrored, so the disc is whole
    qf = float2(mq.x < uWidth ? mq.x : size2.x - mq.x, mq.y < uH ? mq.y : size2.y - mq.y);
    q = clamp(int2(qf), int2(0), int2(int(uWidth) - 1, int(uH) - 1));
  }
  float b = BAY[((q.y & 3) << 2) | (q.x & 3)];
  float4 info = uInfo.read(uint2(q));
  int flags = int(info.g * 255.0 + 0.5);
  float3 c;
  if ((flags & 1) != 0) {                       // open sky / distant city
    c = sky(float(q.y), b, u);
    if (uAur > 0.001) c = aurora(float2(q) / SC, c, u);
    if(uUseClouds > 0.5) {
      float4 back = uBack.read(uint2(q)); c=mix(c,back.rgb,back.a);
      float4 cloud=uCloud.read(uint2(q)); c=c*(1.0-cloud.a)+cloud.rgb;
    }
    float4 bo = uBg.read(uint2(q)); c = mix(c, bo.rgb, bo.a);
    float4 fd = uFarD.read(uint2(q));
    if (fd.a > 0.5) {
      float3 fn = uFarN.read(uint2(q)).rgb, f = fd.rgb;
      if (uDL > 0.0) f = mix(f, uFarM.read(uint2(q)).rgb, uDL);
      if (uLate > 0.001 && fn.g > fn.b && dot(fn, float3(0.3, 0.59, 0.11)) > 0.42 && h2(floor(float2(q) / SC / float2(2.0, 3.0))) < uLate) fn *= 0.2;   // the city falls asleep
      if (uBlackout > 0.0) fn = mix(fn, min(fn, float3(0.17, 0.17, 0.27)), uBlackout);   // the city's windows go dark too
      if (uK > 0.0) f = mix(f, fn, uK);
      if (uO > 0.0) f = mix(f, mix(RAIN_HAZE, fn, uK), uO * 0.5);
      if (uDL > 0.0) f = mix(f, f * float3(0.8, 0.82, 0.9), uDL * 0.6);   // daytime skyline a shade deeper than the sky, so it reads
      if (uAur > 0.001) f += auroraLight(u) * 0.05 * (dot(f, float3(0.3, 0.59, 0.11)) + 0.2);   // the far city and Fuji's snow catch the glow
      c = f;
    }
  } else {
    float3 s = uStat.read(uint2(q)).rgb;
    if ((flags & 2) != 0) {                     // lamps and window glass
      if ((flags & 8) != 0) {
        int wi = int(info.a * 255.0 + 0.5) - 1;
        bool streak = uDL > 0.2 && fmod((float(q.x) + float(q.y) * 0.8) / SC, 18.0) < 3.0;
        if (uWin.read(uint2(int2(wi, 0))).r < 0.5) s = mix(s, uOffBase, streak ? 0.5 : 0.85);
        else if (uDL > 0.0) s = mix(s, mix(uOffBase, s, streak ? 0.3 : 0.42), uDL * 0.8);   // in daylight a lit room is a dim glow behind reflective glass
      } else s = mix(s, LAMP_DAY, uDL * 0.7);
      if (uBlackout > 0.0) s = mix(s, mix(s, uOffBase, 0.85) * 0.8, uBlackout);   // power cut: glass and lamps go dark
    } else {
      float gl = info.r * (1.0 - uDL) * (1.0 - uK);
      if (gl > 0.01) s = mix(s, GLOW, floor(clamp(gl, 0.0, 1.0) * 5.0 + b) / 5.0);
      if (uDL > 0.0) s = mix(s, uDay.read(uint2(q)).rgb, uDL);
      if (uK > 0.0) {
        s = mix(s, uNight.read(uint2(q)).rgb, uK);
        int hw = int(info.a * 255.0 + 0.5) - 1; float hf = uInfo2.read(uint2(q)).b;
        if (hw >= 0 && hf < 0.985 && uWin.read(uint2(int2(hw, 0))).r > 0.5) {                      // spill from a lit window
          float t = hf / 0.98; s = mix(s, float3(1.0, 0.69, 0.376), clamp(t * t * 0.45 * uK * (1.0 - uBlackout), 0.0, 1.0));   // a smooth falloff: dither this small reads as noise
        }
      }
      if (uO > 0.0) s = mix(s, rainG(s), uO * 0.6 * (1.0 - uSnowSky * 0.4));
      if (uGold > 0.01) {                                                     // golden hour: warm light, strongest on roofs
        float g = uGold * ((flags & 4) != 0 ? 0.6 : 0.38);
        s = mix(s, min(float3(1.0), s * float3(1.16, 1.02, 0.84) + float3(0.035, 0.012, 0.0)), g);
      }
      if (uWet > 0.0 && (flags & 4) != 0) {
        s = mix(s, wetG(s), uWet);
        float level = uWet * 0.5;
        if (info.b < level) {                     // puddles reflect the sky
          float3 over = sky(clamp(float(q.y) * 0.18, 12.0 * SC, 110.0 * SC), b, u);                                       // the bright sky overhead, not the dark horizon
          if (uAur > 0.001) over = aurora(float2(float(q.x) / SC, clamp(float(q.y) * 0.18 / SC, 12.0, 110.0) * 1.6 + 60.0), over, u);   // and the aurora in it
          s = mix(s, over, info.b > level - 0.03 ? 0.35 : 0.62);
          if (uRain > 0.05 && h3(float3(floor(float(q.x) / SC / 2.0), floor(float(q.y) / SC), floor(uTime * 7.5))) < 0.02 * uRain) s = mix(s, float3(1.0), 0.35);
        }
      }
      if ((flags & 4) != 0 && uRefined > 0.5 && (uWet > 0.15 || ((flags & 16) != 0 && max(uSheen, uWet) > 0.01)))
        s = wetReflect(s, q, info, b, flags, uStat, uNight, uDay, uInfo, uInfo2, uOv, uWin, u);
    }
    c = s;
    // snow settles on upward-facing surfaces, patchy at first
    if (uCover > 0.0) {
      float4 i2 = uInfo2.read(uint2(q));
      float over = uCover * 1.12 - i2.g;
      if (i2.g < 0.999 && over > -0.3) {                         // light snow is a dusting everywhere, thickening into full cover
        float3 snowCol = mix(float3(1.0, 0.86, 0.80), float3(0.95, 0.96, 0.99), uDL);
        snowCol = mix(snowCol, float3(0.80, 0.81, 0.86), uO * 0.5);
        float3 nightSnow = mix(float3(0.26, 0.29, 0.46), float3(1.0, 0.80, 0.58), clamp(i2.r * 1.4, 0.0, 1.0));
        snowCol = mix(snowCol, nightSnow, uK);
        float dust = smoothstep(-0.3, 0.12, over);
        float edge = floor((0.84 * dust) * 4.0 + b) / 4.0;       // dithered steps, so it stays pixel art
        if (i2.b > 0.99) edge *= 0.82;                             // slopes facing away catch less light
        snowCol *= 0.95 + 0.09 * (1.0 - i2.g);                     // gentle drift shading
        c = mix(c, snowCol, edge);
        if (dust > 0.8 && h3(float3(float(q.x), float(q.y), floor(uTime * 1.5))) > 0.997) c = mix(c, float3(1.0), 0.6 * (1.0 - uO * 0.5));   // sparkle
      }
    }
  }
  if (uK > 0.2 && (flags & 1) == 0) {
    if (uBlackout > 0.0) { float l0 = dot(c, float3(0.3, 0.59, 0.11)); c = mix(c, float3(l0 * 0.72, l0 * 0.78, l0 * 1.05), uBlackout * uK * 0.8); }   // only moonlight: cool and dim
    // night bloom: lit glass, lanterns, lamps and neon spill a soft warm halo onto the walls and roofs around them
    float3 bl = float3(0.0); float wsum = 0.0;
    for (int ring = 0; ring < 3; ring++) {
      float rad = (ring == 0 ? 4.0 : (ring == 1 ? 9.0 : 16.0)) * SC, wt = ring == 0 ? 0.5 : (ring == 1 ? 0.32 : 0.18);
      for (int k = 0; k < 8; k++) {
        float a = (float(k) + (ring == 1 ? 0.5 : 0.0)) * 0.7853982;
        int2 p2 = clamp(q + int2(round(cos(a) * rad), round(sin(a) * rad * 0.8)), int2(0), int2(int(uWidth) - 1, int(uH) - 1));
        float4 i2 = uInfo.read(uint2(p2)); int f2 = int(i2.g * 255.0 + 0.5);
        wsum += wt;
        if ((f2 & 2) == 0 || (f2 & 1) != 0) continue;
        if ((f2 & 8) != 0) { int wi2 = int(i2.a * 255.0 + 0.5) - 1; if (uWin.read(uint2(int2(wi2, 0))).r > 0.5) bl += float3(1.0, 0.66, 0.34) * wt; }
        else bl += max(uNight.read(uint2(p2)).rgb, float3(0.55, 0.42, 0.28)) * wt * 0.8;
      }
    }
    float k2 = smoothstep(0.2, 0.75, uK) * (1.0 - uBlackout) * ((flags & 4) != 0 ? 1.45 : 1.0);   // floors catch it most: pools of light on the ground
    c += bl / wsum * 0.42 * k2 * (1.0 - 0.6 * dot(c, float3(0.3, 0.59, 0.11)));   // soft, and gentler on what is already bright
  }
  if (uAur > 0.001 && (flags & 3) == 0) c += auroraLight(u) * ((flags & 4) != 0 ? 0.07 : 0.03) * (1.2 - dot(c, float3(0.3, 0.59, 0.11)));   // the roofs and walls under it take on its colour
  float4 o = uOv.read(uint2(q)); c = mix(c, o.rgb, o.a);
  if (uFog > 0.001) {
    float dep = uInfo2.read(uint2(q)).a;                                  // 0 = open sky
    float far = dep < 0.002 ? 0.85 : 1.0 - dep;                              // nearer rooftops stay clearer
    float2 fp = float2(q) / SC / float2(110.0, 30.0);
    float n = vn(fp + float2(uTime * 0.018, 0.0)) * 0.6 + vn(fp * 2.3 - float2(uTime * 0.03, 0.0)) * 0.4;
    float band = smoothstep(0.3, 0.75, n) * (0.45 + 0.55 * float(q.y) / uH);
    float3 fogCol = mix(mix(float3(0.93, 0.88, 0.92), float3(0.85, 0.89, 0.96), uDL), float3(0.22, 0.22, 0.34), uK);
    c = mix(c, fogCol, clamp(uFog * band * (0.25 + 0.75 * far), 0.0, 0.8));
  }
  if (uFlash > 0.0) c = mix(c, float3(0.847, 0.847, 1.0), uFlash * 0.5);
  // Match the color treatment and soft-light setting in rcPostProcess().
  if (uRefined > 0.5) {
    c = c * float3(1.025, 1.01, 0.975) + float3(uGold * 0.035, 0.0, 0.0);   // a little warmer
    // lofi grade: muted colour, blacks lifted toward indigo, whites softened to warm cream
    float l = dot(c, float3(0.299, 0.587, 0.114));
    c = mix(float3(l), c, 1.06);
    if (uK > 0.2 && (flags & 1) == 0 && (flags & 2) == 0) {                         // night: shadows sink deeper and cooler-neutral, so the lamps and signs carry the scene
      float nk = smoothstep(0.2, 0.8, uK) * (1.0 - smoothstep(0.16, 0.5, l)) * (1.0 - uBlackout * 0.5);
      c = mix(c, c * float3(0.80, 0.78, 0.74), nk * 0.85);
    }
    c = mix(mix(float3(0.05, 0.04, 0.10), float3(0.035, 0.028, 0.065), smoothstep(0.3, 0.9, uK)), float3(0.99, 0.95, 0.90), clamp(c, 0.0, 1.0));   // a soft lofi floor and ceiling, but with real contrast
  }
  if (uSoftLights > 0.5) c *= 0.87;
  if (uSing > 0.0005) {
    float s1 = uSing;
    if (sLost) c = float3(0.0);
    float ang = s1 * 8.0 + s1 * sr * 0.004, cs = cos(ang), sn = sin(ang);     // its colours wheel round as it falls
    float3 kx = float3(0.57735);
    c = mix(c, c * cs + cross(kx, c) * sn + kx * dot(kx, c) * (1.0 - cs), smoothstep(0.04, 0.3, s1));
    float lv = mix(255.0, 5.0, sK); c = floor(c * lv + 0.5) / lv;
    float edgeR = 1100.0 * (pow(1.0 - s1, 2.4) + 0.0005) + 6.0;               // a ring of light hugs the shrinking world
    float rg = (sr - edgeR) / (5.0 + 26.0 * (1.0 - s1)), ring = exp(-rg * rg) * smoothstep(0.1, 0.45, s1);
    c += (0.62 + 0.38 * cos(sth * 3.0 + uSingT * 4.0 + float3(0.0, 2.1, 4.2))) * ring * 0.9;
    float flash = smoothstep(0.9, 0.975, s1) * (1.0 - smoothstep(0.985, 1.0, s1));
    c += float3(1.0, 0.97, 0.92) * flash * exp(-sr / (30.0 + 300.0 * flash));  // and at the last, one flash
    c = clamp(c, 0.0, 1.0);
  }
  output.write(float4(c,1.0),gid);
}

struct Vertex {float4 position [[position]];float2 uv;};
struct CloudUniforms {float x,y,w,h,opacity,u0,u1,pad;float width,height,pad2,pad3;};
vertex Vertex cloudVertex(uint i [[vertex_id]],constant CloudUniforms &v [[buffer(0)]]){
    float2 corners[4]={float2(0,0),float2(1,0),float2(0,1),float2(1,1)};
    float2 p=float2(v.x,v.y)+corners[i]*float2(v.w,v.h);
    Vertex out;out.position=float4(p.x/v.width*2-1,1-p.y/v.height*2,0,1);
    out.uv=float2(mix(v.u0,v.u1,corners[i].x),corners[i].y);return out;
}
fragment float4 cloudFragment(Vertex in [[stage_in]],texture2d<float> image [[texture(0)]],constant CloudUniforms &v [[buffer(0)]]){
    constexpr sampler nearest(coord::normalized,filter::nearest,address::clamp_to_edge);
    float4 c=image.sample(nearest,float2(fract(in.uv.x),in.uv.y));c.a*=v.opacity;return c;
}
vertex Vertex presentVertex(uint i [[vertex_id]]){
    float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)};
    Vertex v;v.position=float4(p[i],0,1);v.uv=float2((p[i].x+1)*.5,(1-p[i].y)*.5);return v;
}
fragment float4 presentFragment(Vertex v [[stage_in]],texture2d<float> image [[texture(0)]]){
    // sharp bilinear: each scene pixel stays a crisp block, but its edges are blended across the one screen pixel they
    // straddle, so the slow camera pan glides at sub-pixel speed instead of jumping a whole pixel at a time
    constexpr sampler smooth(coord::normalized,filter::linear,address::clamp_to_edge);
    float2 size=float2(image.get_width(),image.get_height()),t=v.uv*size,per=max(fwidth(t),float2(1e-4));
    float2 p=floor(t)+0.5+clamp((fract(t)-0.5)/per,-0.5,0.5);
    return image.sample(smooth,p/size);
}
