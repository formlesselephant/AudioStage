#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct ASMovable ASMovable;
typedef struct { float azimuth, elevation, rms; } ASRegion;
// Control thread. Pass Resources/MovableDSP/Ideal.f32 and the room's final_gain.
// The data may be released after creation. All other calls except Read are single-writer.
ASMovable *ASMovableCreate(int rate, const float *data, size_t bytes, double finalGain);
void ASMovableDestroy(ASMovable *);
int ASMovableLatency(const ASMovable *);
// Configure while stopped. Adds one hop of latency, with no worker thread.
void ASMovableStage(ASMovable *, bool staged);
void ASMovableStart(ASMovable *);
void ASMovableReset(ASMovable *);
void ASMovableStop(ASMovable *);
void ASMovableEnable(ASMovable *, bool enabled);
void ASMovableMonitor(ASMovable *, bool enabled);
// Interleaved 11 in, 2 correction out, optional 2 delayed original direct out.
// Pass null input to drain a finite clip (zero padding after the delayed input and direct paths).
void ASMovableProcess(ASMovable *, const float *input, float *correction, float *direct, size_t frames);
// One reader, never waits for the writer. Degrees: positive towards L, zero in front.
bool ASMovableRead(const ASMovable *, ASRegion regions[29], float remaining[11]);
#ifdef __cplusplus
}
#endif
