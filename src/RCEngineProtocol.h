// Shared between the screensaver and its engine helper. The engine runs the scene's JavaScript in its own process,
// where JavaScriptCore may use its JIT (the screensaver host forbids it), and the GPU writes each finished frame into
// a small ring of frames in a shared file. The screensaver only shows the newest one.
#import <stdatomic.h>
#import <stdint.h>

#define RC_ENGINE_MAGIC 0x52434531u      // "RCE1"
#define RC_ENGINE_SLOTS 3
#define RC_ENGINE_HEADER_BYTES 16384

typedef struct {
    uint32_t magic, width, height, stride, slots, slotOffset, slotBytes, pad;
    _Atomic int32_t latest;     // newest finished slot, -1 until the first frame
    _Atomic int32_t reading;    // slot the screensaver is showing; the engine never writes into it
    _Atomic uint64_t sequence;  // frames finished so far
    float rect[4];              // where the scene sits in the view, in points (x, y, width, height)
    double renderMilliseconds;  // CPU time for the last frame
    double rectTime;            // system uptime (seconds) when rect was set, for predicting the pan between frames
} RCEngineHeader;

static inline size_t RCEnginePageRound(size_t n) { return (n + 16383) & ~(size_t)16383; }
