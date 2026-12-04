// Allocation-free procedural ambience, shared by the live engine and offline tests.
#include <math.h>
#include <stdint.h>
#include <stdatomic.h>
typedef struct { _Atomic(float) rain, city, birds, train; float r,c,b,t,low; double phase; uint32_t noise; } RCAudioState;
static inline float RCAudioNext(RCAudioState *s,double sampleRate) {
 s->r+=(atomic_load(&s->rain)-s->r)*.00005f;s->c+=(atomic_load(&s->city)-s->c)*.00005f;s->b+=(atomic_load(&s->birds)-s->b)*.00005f;s->t+=(atomic_load(&s->train)-s->t)*.00005f;
 s->noise=s->noise*1664525u+1013904223u;float n=(s->noise/2147483648.f)-1;s->low+=.025f*(n-s->low);s->phase+=1/sampleRate;
 double bird=fmod(s->phase,7.3),env=bird<.55?pow(sin(bird/.55*M_PI),4):0;
 double chirp=sin(2*M_PI*(1700*s->phase+90*sin(s->phase*35)))*env;
 float sample=s->r*(n*.07f+s->low*.13f)+s->c*(s->low*.15f+sin(s->phase*2*M_PI*62)*.009f)+s->b*chirp*.045f+s->t*(s->low*.15f+sin(s->phase*2*M_PI*113)*.018f);
 return fmaxf(-.35f,fminf(.35f,sample));
}
