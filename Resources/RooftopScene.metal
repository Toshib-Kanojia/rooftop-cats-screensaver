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
float3 aurora(float2 p, float3 c, constant Uniforms &u) {
  float t = uTime;
  float base = 92.0 + 22.0 * sin(p.x * 0.006 + t * 0.035) + 12.0 * sin(p.x * 0.017 - t * 0.05);
  float rays = 0.55 + 0.45 * sin(p.x * 0.11 + 3.0 * sin(p.x * 0.013 + t * 0.12));
  float h = base - p.y;                                     // height above the curtain's lower edge
  if (h < -6.0 || h > 120.0) return c;
  float lower = smoothstep(-10.0, 16.0, h), fade = 1.0 - smoothstep(18.0, 120.0, h);
  float a = lower * fade * rays * (0.6 + 0.4 * vn(float2(p.x * 0.02, t * 0.2))) * uAur;
  float3 col = mix(float3(0.30, 1.0, 0.62), float3(0.62, 0.36, 0.95), smoothstep(30.0, 100.0, h));
  return c + col * a * 0.55;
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
  float b = BAY[((q.y & 3) << 2) | (q.x & 3)];
  float4 info = uInfo.read(uint2(q));
  int flags = int(info.g * 255.0 + 0.5);
  float3 c;
  if ((flags & 1) != 0) {                       // open sky / distant city
    c = sky(float(q.y), b, u);
    if (uAur > 0.001) c = aurora(float2(q), c, u);
    if(uUseClouds > 0.5) {
      float4 back = uBack.read(uint2(q)); c=mix(c,back.rgb,back.a);
      float4 cloud=uCloud.read(uint2(q)); c=c*(1.0-cloud.a)+cloud.rgb;
    }
    float4 bo = uBg.read(uint2(q)); c = mix(c, bo.rgb, bo.a);
    float4 fd = uFarD.read(uint2(q));
    if (fd.a > 0.5) {
      float3 fn = uFarN.read(uint2(q)).rgb, f = fd.rgb;
      if (uDL > 0.0) f = mix(f, uFarM.read(uint2(q)).rgb, uDL);
      if (uLate > 0.001 && fn.g > fn.b && dot(fn, float3(0.3, 0.59, 0.11)) > 0.42 && h2(floor(float2(q) / float2(2.0, 3.0))) < uLate) fn *= 0.2;   // the city falls asleep
      if (uK > 0.0) f = mix(f, fn, uK);
      if (uO > 0.0) f = mix(f, mix(RAIN_HAZE, fn, uK), uO * 0.5);
      if (uDL > 0.0) f = mix(f, f * float3(0.8, 0.82, 0.9), uDL * 0.6);   // daytime skyline a shade deeper than the sky, so it reads
      c = f;
    }
  } else {
    float3 s = uStat.read(uint2(q)).rgb;
    if ((flags & 2) != 0) {                     // lamps and window glass
      if ((flags & 8) != 0) {
        int wi = int(info.a * 255.0 + 0.5) - 1;
        bool streak = uDL > 0.2 && fmod(float(q.x) + float(q.y) * 0.8, 18.0) < 3.0;
        if (uWin.read(uint2(int2(wi, 0))).r < 0.5) s = mix(s, uOffBase, streak ? 0.5 : 0.85);
        else if (uDL > 0.0) s = mix(s, mix(uOffBase, s, streak ? 0.3 : 0.42), uDL * 0.8);   // in daylight a lit room is a dim glow behind reflective glass
      } else s = mix(s, LAMP_DAY, uDL * 0.7);
    } else {
      float gl = info.r * (1.0 - uDL) * (1.0 - uK);
      if (gl > 0.01) s = mix(s, GLOW, floor(clamp(gl, 0.0, 1.0) * 5.0 + b) / 5.0);
      if (uDL > 0.0) s = mix(s, uDay.read(uint2(q)).rgb, uDL);
      if (uK > 0.0) {
        s = mix(s, uNight.read(uint2(q)).rgb, uK);
        int hw = int(info.a * 255.0 + 0.5) - 1; float hf = uInfo2.read(uint2(q)).b;
        if (hw >= 0 && hf < 0.985 && uWin.read(uint2(int2(hw, 0))).r > 0.5) {                      // spill from a lit window
          float t = hf / 0.98; s = mix(s, float3(1.0, 0.69, 0.376), floor(clamp(t * t * 0.45 * uK, 0.0, 1.0) * 5.0 + b) / 5.0);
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
          s = mix(s, sky(clamp(float(q.y) * 0.18, 12.0, 110.0), b, u), info.b > level - 0.03 ? 0.35 : 0.62);   // the bright sky overhead, not the dark horizon
          if (uRain > 0.05 && h3(float3(float(q.x / 2), float(q.y), floor(uTime * 7.5))) < 0.02 * uRain) s = mix(s, float3(1.0), 0.35);
        }
      }
    }
    c = s;
    // snow settles on upward-facing surfaces, patchy at first
    if (uCover > 0.0) {
      float4 i2 = uInfo2.read(uint2(q));
      if (i2.g < 0.999 && i2.g < uCover * 1.12) {
        float3 snowCol = mix(float3(1.0, 0.86, 0.80), float3(0.95, 0.96, 0.99), uDL);
        snowCol = mix(snowCol, float3(0.80, 0.81, 0.86), uO * 0.5);
        float3 nightSnow = mix(float3(0.26, 0.29, 0.46), float3(1.0, 0.80, 0.58), clamp(i2.r * 1.4, 0.0, 1.0));
        snowCol = mix(snowCol, nightSnow, uK);
        float edge = i2.g > uCover * 1.12 - 0.05 ? 0.5 : 0.84;   // thin at the edges of drifts
        if (i2.b > 0.99) edge *= 0.82;                             // slopes facing away catch less light
        snowCol *= 0.95 + 0.09 * (1.0 - i2.g);                     // gentle drift shading
        c = mix(c, snowCol, edge);
        if (h3(float3(float(q.x), float(q.y), floor(uTime * 1.5))) > 0.997) c = mix(c, float3(1.0), 0.6 * (1.0 - uO * 0.5));   // sparkle
      }
    }
  }
  float4 o = uOv.read(uint2(q)); c = mix(c, o.rgb, o.a);
  if (uFog > 0.001) {
    float dep = uInfo2.read(uint2(q)).a;                                  // 0 = open sky
    float far = dep < 0.002 ? 0.85 : 1.0 - dep;                              // nearer rooftops stay clearer
    float2 fp = float2(q) / float2(110.0, 30.0);
    float n = vn(fp + float2(uTime * 0.018, 0.0)) * 0.6 + vn(fp * 2.3 - float2(uTime * 0.03, 0.0)) * 0.4;
    float band = smoothstep(0.3, 0.75, n) * (0.45 + 0.55 * float(q.y) / uH);
    float3 fogCol = mix(mix(float3(0.93, 0.88, 0.92), float3(0.85, 0.89, 0.96), uDL), float3(0.22, 0.22, 0.34), uK);
    c = mix(c, fogCol, clamp(uFog * band * (0.25 + 0.75 * far), 0.0, 0.8));
  }
  if (uFlash > 0.0) c = mix(c, float3(0.847, 0.847, 1.0), uFlash * 0.5);
  // Match the color treatment and soft-light setting in rcPostProcess().
  if (uRefined > 0.5) {
    c = c * float3(1.015, 1.008, 0.985) + float3(uGold * 0.035, 0.0, 0.0);
    // lofi grade: muted colour, blacks lifted toward indigo, whites softened to warm cream
    float l = dot(c, float3(0.299, 0.587, 0.114));
    c = mix(float3(l), c, 0.9);
    c = mix(float3(0.075, 0.06, 0.13), float3(0.97, 0.92, 0.86), clamp(c, 0.0, 1.0));
  }
  if (uSoftLights > 0.5) c *= 0.87;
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
    constexpr sampler nearest(coord::normalized,filter::nearest,address::clamp_to_edge);return image.sample(nearest,v.uv);
}
