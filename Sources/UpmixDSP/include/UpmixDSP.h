#pragma once
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
struct ASUpmix;
struct ASUpmix *ASUpmixCreate(double rate, int capacity);
void ASUpmixDestroy(struct ASUpmix *p);
void ASUpmixReset(struct ASUpmix *p);
int ASUpmixLatency(const struct ASUpmix *p);
// Planar output: L R C Ls Rs Lb Rb Tfl Tfr Trl Trr, stride = capacity.
void ASUpmixRender(struct ASUpmix *p, const float *l, const float *r, int count, bool focused, float *out);
double ASUpmixResponse(const struct ASUpmix *p, int filter, double hz);
#ifdef __cplusplus
}
#endif
