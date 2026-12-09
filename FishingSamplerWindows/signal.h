#ifndef FISHING_SIGNAL_H
#define FISHING_SIGNAL_H
#include <math.h>
#include <stdint.h>
#include <string.h>

enum { SAMPLE_RATE = 48000, CLIP_FRAMES = 3 * SAMPLE_RATE, BAND_FRAME = 2048 };
typedef struct {
    float block[BAND_FRAME];
    int used, streak;
} BiteDetector;

// Six Haar-band RMS values measured from the Mac recording ending in 6BBA.
static int detect_sample(BiteDetector *d, float sample) {
    static const double reference[] = {.00148936,.00250483,.00363546,.00468844,.00493627,.00388431};
    d->block[d->used++] = sample;
    if (d->used < BAND_FRAME) return 0;
    d->used = 0;
    int width = BAND_FRAME;
    double dot = 0, energy = 0, reference_energy = 0;
    for (int band = 0; band < 6; ++band) {
        width /= 2;
        double power = 0;
        for (int i = 0; i < width; ++i) {
            float a = d->block[2*i], b = d->block[2*i+1];
            double detail = (a-b)*.5f;
            power += detail*detail;
            d->block[i] = (a+b)*.5f;
        }
        double rms = sqrt(power/width);
        energy += rms*rms;
        reference_energy += reference[band]*reference[band];
        dot += rms*reference[band];
    }
    if (energy > reference_energy*.25 && dot > .985*sqrt(reference_energy*energy))
        ++d->streak;
    else d->streak = 0;
    return d->streak >= 4;
}
typedef struct {
    int16_t clip[CLIP_FRAMES];
    unsigned next, count;
    BiteDetector detector;
    int armed, hit;
    uint64_t phase;
    float previous;
    int primed;
} Signal;

static void push_sample(Signal *s, float value) {
    value = fmaxf(-1, fminf(1,value));
    s->clip[s->next] = value < 0 ? (int16_t)(value*32768) : (int16_t)(value*32767);
    s->next = (s->next+1) % CLIP_FRAMES;
    if (s->count < CLIP_FRAMES) ++s->count;
    if (s->armed && detect_sample(&s->detector, value)) {
        s->hit = 1;
        s->armed = 0;
    }
}
static void feed_sample(Signal *s, float value, unsigned input_rate) {
    if (input_rate == SAMPLE_RATE) { push_sample(s,value); return; }
    if (!s->primed) {
        s->primed = 1;
        s->previous = value;
        s->phase = 0;
        return;
    }
    while (s->phase < SAMPLE_RATE) {
        push_sample(s,s->previous + (value-s->previous)*(float)s->phase/SAMPLE_RATE);
        s->phase += input_rate;
    }
    s->phase -= SAMPLE_RATE;
    s->previous = value;
}
#endif
