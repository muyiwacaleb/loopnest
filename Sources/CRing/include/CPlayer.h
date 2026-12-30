#ifndef CPLAYER_H
#define CPLAYER_H
#include <stdint.h>
#include "CRing.h"

// Plays a stereo ring on an output clock without clicks.
// Matched clocks: samples come out bit for bit. Different rates or drifting clocks: windowed-sinc resampling.
// The safety cushion sizes itself to the bursts the writer actually delivers.
typedef struct CPlayer CPlayer;

CPlayer *cplayer_create(void);
void cplayer_destroy(CPlayer *p);
// ratio = ring sample rate / output sample rate. Audio thread safe (no allocation, no locks).
void cplayer_render(CPlayer *p, CRing *ring, double ratio, float *left, float *right, uint32_t frames);
uint32_t cplayer_underruns(const CPlayer *p);

#endif
