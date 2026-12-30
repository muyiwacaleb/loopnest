#include "CPlayer.h"
#include <math.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#define TAPS 48
#define HALF (TAPS / 2)
#define PHASES 512
#define STAGE 40000                 // frames held for the filter
#define MAXBLOCK 8192
#define WINDOW_FRAMES 96000         // how long the low-water mark is watched before correcting drift
#define FADE 128

// Filter tables for the cutoffs needed: up-sampling / same rate, then the common down-sampling ratios.
static const double kCutoff[] = { 1.0, 0.86, 0.50, 0.45 };
#define NTABLES 4
static float gTable[NTABLES][PHASES + 1][TAPS];
static pthread_once_t gOnce = PTHREAD_ONCE_INIT;

static double bessel0(double x) {
    double sum = 1, term = 1;
    for (int k = 1; k < 32; k++) { term *= (x / (2 * k)) * (x / (2 * k)); sum += term; }
    return sum;
}

static void buildTables(void) {
    const double beta = 9.0, pi = 3.14159265358979323846;
    for (int t = 0; t < NTABLES; t++) {
        double fc = kCutoff[t];
        for (int ph = 0; ph <= PHASES; ph++) {
            double mu = (double)ph / PHASES, sum = 0, h[TAPS];
            for (int k = 0; k < TAPS; k++) {
                double x = (double)(k - (HALF - 1)) - mu;
                double s = fabs(x) < 1e-9 ? fc : sin(pi * fc * x) / (pi * x);
                double w = x / HALF;
                h[k] = fabs(w) < 1 ? s * bessel0(beta * sqrt(1 - w * w)) / bessel0(beta) : 0;
                sum += h[k];
            }
            for (int k = 0; k < TAPS; k++) gTable[t][ph][k] = (float)(h[k] / sum);
        }
    }
}

struct CPlayer {
    float stage[STAGE * 2];
    int have;                       // frames in stage
    double pos;                     // read position in stage
    double adj;                     // small speed correction for clock drift
    bool primed;
    uint32_t underruns;
    uint32_t burst;                 // largest delivery seen from the writer
    uint32_t cushion;               // extra frames kept beyond one block
    int64_t lastFill;               // ring level after the previous call
    int64_t low;                    // lowest spare level in the current window
    int64_t windowCount;
    double desired;
    float lastL, lastR;             // last sample sent out, for click-free fades
    int fadeIn;
};

CPlayer *cplayer_create(void) {
    pthread_once(&gOnce, buildTables);
    CPlayer *p = calloc(1, sizeof(CPlayer));
    p->have = HALF - 1;             // silent history for the filter
    p->pos = HALF - 1;
    p->lastFill = -1;
    p->low = INT64_MAX;
    return p;
}

void cplayer_destroy(CPlayer *p) { free(p); }
uint32_t cplayer_underruns(const CPlayer *p) { return p->underruns; }

// Slide the unused part of the stage to the front, keeping the history the filter needs.
static void compact(CPlayer *p) {
    int drop = (int)p->pos - (HALF - 1);
    if (drop <= 0) return;
    if (drop > p->have) drop = p->have;
    memmove(p->stage, p->stage + drop * 2, (size_t)(p->have - drop) * 2 * sizeof(float));
    p->have -= drop;
    p->pos -= drop;
}

// Glide from the last sample to silence instead of cutting it off.
static void fadeOut(CPlayer *p, float *l, float *r, uint32_t n) {
    for (uint32_t i = 0; i < n; i++) {
        float g = i < FADE ? 0.5f * (1 + cosf((float)(i + 1) / FADE * 3.14159265f)) : 0;
        l[i] = p->lastL * g; r[i] = p->lastR * g;
    }
    p->lastL = 0; p->lastR = 0;
}

static void skipFrames(CPlayer *p, CRing *ring, int64_t skip) {
    int64_t staged = p->have - (int)p->pos - 1;
    int64_t fromStage = skip < staged ? skip : staged;
    if (fromStage > 0) { p->pos += (double)fromStage; skip -= fromStage; }
    compact(p);
    float bin[512 * 2];
    while (skip > 0) {
        uint32_t c = skip > 512 ? 512 : (uint32_t)skip;
        uint32_t got = cring_read(ring, bin, c);
        if (got == 0) break;
        skip -= got;
    }
}

void cplayer_render(CPlayer *p, CRing *ring, double ratio, float *left, float *right, uint32_t frames) {
    if (frames > MAXBLOCK) {
        memset(left + MAXBLOCK, 0, (frames - MAXBLOCK) * sizeof(float));
        memset(right + MAXBLOCK, 0, (frames - MAXBLOCK) * sizeof(float));
        frames = MAXBLOCK;
    }
    if (!(ratio > 0.2 && ratio < 5)) ratio = 1;

    int64_t inRing = cring_available(ring);
    if (p->lastFill >= 0) {
        int64_t grew = inRing - p->lastFill;
        if (grew > (int64_t)p->burst && grew <= 12000) p->burst = (uint32_t)grew;   // bigger jumps are stalls, not bursts
    }
    int64_t need = (int64_t)ceil((double)frames * ratio * 1.002) + HALF + 2;
    uint32_t base = (uint32_t)(frames * ratio);
    if (base < 512) base = 512;
    if (p->cushion < base) p->cushion = base;

    int64_t staged = p->have - (int64_t)p->pos;
    int64_t fill = inRing + staged;

    if (!p->primed) {
        int64_t start = need + p->cushion + p->burst;
        if (fill < start) { p->lastFill = inRing; fadeOut(p, left, right, frames); return; }
        int64_t excess = fill - start;
        if (excess > 0) { skipFrames(p, ring, excess); fill -= excess; }   // start at the cushion, not behind it
        p->primed = true; p->fadeIn = FADE;
        p->low = INT64_MAX; p->windowCount = 0; p->adj = 0; p->desired = 0;
    }
    if (fill < need) {
        p->underruns++;
        p->primed = false;
        if (p->cushion < 9600) p->cushion += base;       // be more careful from now on
        p->lastFill = inRing;
        fadeOut(p, left, right, frames);
        return;
    }
    if (fill > need + 3 * (int64_t)p->cushion + 2 * (int64_t)p->burst + 9600) {   // far behind after a stall: jump forward, faded
        skipFrames(p, ring, fill - need - p->cushion - p->burst);
        fill = need + p->cushion + p->burst;
        p->fadeIn = FADE;
        p->low = INT64_MAX; p->windowCount = 0;
    }

    // Drift: watch the lowest spare level over a window, so bursty writers are not mistaken for drift.
    int64_t spare = fill - need;
    if (spare < p->low) p->low = spare;
    p->windowCount += frames;
    if (p->windowCount >= WINDOW_FRAMES) {
        // Leave the speed alone while the spare level is healthy, so matched clocks stay bit exact.
        int64_t floor_ = p->burst + p->cushion / 4, ceiling = 3 * (int64_t)p->cushion + p->burst;
        if (p->low >= floor_ && p->low <= ceiling) p->desired = 0;
        else {
            double err = (double)(p->low - (int64_t)p->cushion - p->burst);
            p->desired = err / WINDOW_FRAMES * 0.5;
            if (p->desired > 0.001) p->desired = 0.001;
            if (p->desired < -0.001) p->desired = -0.001;
        }
        p->low = INT64_MAX; p->windowCount = 0;
    }
    p->adj += (p->desired - p->adj) * 0.05;
    if (p->desired == 0 && fabs(p->adj) < 2e-6) p->adj = 0;

    double step = ratio * (1 + p->adj);
    if (fabs(step - 1) < 1e-9) step = 1;

    compact(p);
    int lastIndex = (int)(p->pos + step * (frames - 1)) + HALF + 1;
    if (lastIndex >= STAGE) lastIndex = STAGE - 1;
    if (lastIndex + 1 > p->have) {
        uint32_t got = cring_read(ring, p->stage + p->have * 2, (uint32_t)(lastIndex + 1 - p->have));
        p->have += (int)got;
    }
    p->lastFill = cring_available(ring);

    int table = 0;
    if (ratio > 1.01) { table = NTABLES - 1; for (int t = 1; t < NTABLES; t++) if (kCutoff[t] <= 0.95 / ratio) { table = t; break; } }

    for (uint32_t i = 0; i < frames; i++) {
        int i0 = (int)p->pos;
        double mu = p->pos - i0;
        float l, r;
        if (i0 + HALF >= p->have) { l = 0; r = 0; }
        else if (mu == 0 && ratio <= 1.01) { l = p->stage[i0 * 2]; r = p->stage[i0 * 2 + 1]; }     // exact copy
        else {
            double fp = mu * PHASES;
            int ph = (int)fp;
            float a = (float)(fp - ph);
            const float *h0 = gTable[table][ph], *h1 = gTable[table][ph + 1];
            const float *s = p->stage + (i0 - (HALF - 1)) * 2;
            l = 0; r = 0;
            for (int k = 0; k < TAPS; k++) {
                float h = h0[k] + (h1[k] - h0[k]) * a;
                l += s[k * 2] * h; r += s[k * 2 + 1] * h;
            }
        }
        if (p->fadeIn > 0) {
            float g = 0.5f * (1 - cosf((float)(FADE - p->fadeIn + 1) / FADE * 3.14159265f));
            l = p->lastL * (1 - g) + l * g; r = p->lastR * (1 - g) + r * g;
            p->fadeIn--;
            if (p->fadeIn == 0) { p->lastL = l; p->lastR = r; }
        } else { p->lastL = l; p->lastR = r; }
        left[i] = l; right[i] = r;
        p->pos += step;
    }
}
