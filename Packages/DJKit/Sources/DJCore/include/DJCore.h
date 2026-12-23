// DJCore: realtime audio core. Plain C API so Swift can call it without C++ interop.
//
// Threading contract:
//   - dj_engine_render() is called from the realtime audio thread. It never
//     locks, allocates, frees, or makes system calls.
//   - Every other function may be called from any non-realtime thread while
//     rendering is in progress. Calls that control the same engine must not
//     run concurrently with each other (the app makes them from the main thread).
#ifndef DJCORE_H
#define DJCORE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define DJ_DECK_COUNT 2

typedef struct DJEngine DJEngine;
typedef struct DJTrack DJTrack;
typedef struct DJAnalysis DJAnalysis;

// ---------------------------------------------------------------- Engine

DJEngine *dj_engine_create(double sample_rate);
// The engine must not be rendering when it is destroyed.
void dj_engine_destroy(DJEngine *engine);

void dj_engine_set_sample_rate(DJEngine *engine, double sample_rate);

// Fills `left` and `right` with `frame_count` samples of the master output.
void dj_engine_render(DJEngine *engine, float *left, float *right, int32_t frame_count);

// Frees tracks the audio thread has finished with. Call periodically.
void dj_engine_collect_garbage(DJEngine *engine);

// Linear gain, clamped to [0, 2]. Changes are smoothed to avoid clicks.
void dj_engine_set_master_gain(DJEngine *engine, float linear_gain);
float dj_engine_get_master_gain(DJEngine *engine);

// -1 = deck 0 only, 0 = centre, +1 = deck 1 only. Constant-power curve.
void dj_engine_set_crossfader(DJEngine *engine, float position);

// Sine test tone at -12 dBFS, used to verify the output chain end to end.
void dj_engine_set_test_tone(DJEngine *engine, bool enabled, float frequency_hz);

// Peak absolute sample value of the master output (0 = left, 1 = right)
// since the previous call for that channel. Reading resets it.
float dj_engine_get_peak(DJEngine *engine, int32_t channel);

// ---------------------------------------------------------------- Tracks

// Allocates a zero-filled stereo track. Returns NULL if the arguments are
// invalid or memory is unavailable. Fill it through dj_track_channel() and
// then hand it to dj_deck_load().
DJTrack *dj_track_create(int64_t frame_count, double sample_rate);
// Writable sample data for channel 0 (left) or 1 (right); NULL otherwise.
float *dj_track_channel(DJTrack *track, int32_t channel);
// Shortens the track, e.g. when decoding produced fewer frames than expected.
void dj_track_truncate(DJTrack *track, int64_t frame_count);
// Only for tracks that were never passed to dj_deck_load().
void dj_track_destroy(DJTrack *track);

// -------------------------------------------------------------- Analysis

// Analyses a track: tempo, beat grid, key and a waveform summary. Slow (around
// a second per few minutes of audio); call from a background thread, before
// the track is handed to a deck. Returns NULL only if memory is unavailable.
DJAnalysis *dj_analyze(DJTrack *track);
void dj_analysis_destroy(DJAnalysis *analysis);

// Beats per minute, assuming a constant tempo. 0 if none was found.
double dj_analysis_bpm(const DJAnalysis *analysis);
// Time of the first beat, in seconds. Beats follow every 60 / bpm seconds.
double dj_analysis_first_beat(const DJAnalysis *analysis);
// 0-11 = C major … B major, 12-23 = C minor … B minor, -1 = unknown.
int32_t dj_analysis_key(const DJAnalysis *analysis);

// Waveform summary: for each column, three bytes with the peak level (0-255,
// linear) of the low, mid and high bands.
double dj_analysis_waveform_rate(const DJAnalysis *analysis); // columns per second
int64_t dj_analysis_waveform_columns(const DJAnalysis *analysis);
const uint8_t *dj_analysis_waveform_data(const DJAnalysis *analysis);

// ---------------------------------------------------------------- Decks
// `deck` is 0 or 1. Out-of-range indices are ignored.

// Takes ownership of `track`. The deck is left paused at the start.
// Pass NULL to unload.
void dj_deck_load(DJEngine *engine, int32_t deck, DJTrack *track);

void dj_deck_set_playing(DJEngine *engine, int32_t deck, bool playing);
// Becomes false by itself when the track reaches its end.
bool dj_deck_is_playing(DJEngine *engine, int32_t deck);

// Positions are in seconds of track time.
void dj_deck_seek(DJEngine *engine, int32_t deck, double seconds);
double dj_deck_get_position(DJEngine *engine, int32_t deck);
double dj_deck_get_duration(DJEngine *engine, int32_t deck);

// Playback speed ratio, clamped to [0.5, 1.5]. Changes pitch along with
// tempo unless key lock is on.
void dj_deck_set_tempo(DJEngine *engine, int32_t deck, float ratio);

// Key lock: tempo changes keep the original pitch (time-stretching).
void dj_deck_set_key_lock(DJEngine *engine, int32_t deck, bool enabled);

// Beat grid of the loaded track, used by dj_deck_sync_phase(). Cleared when a
// track is loaded; bpm <= 0 clears it.
void dj_deck_set_beatgrid(DJEngine *engine, int32_t deck, double bpm, double first_beat_seconds);

// Moves `deck` by less than a beat so its beats line up with those of
// `master_deck`. Both need a beat grid. Applied on the audio thread, so the
// alignment is exact. Tempo is not changed: match it first with
// dj_deck_set_tempo().
void dj_deck_sync_phase(DJEngine *engine, int32_t deck, int32_t master_deck);

// Input gain (trim), linear, clamped to [0, 4].
void dj_deck_set_trim(DJEngine *engine, int32_t deck, float linear_gain);
// Channel fader, linear, clamped to [0, 1].
void dj_deck_set_fader(DJEngine *engine, int32_t deck, float linear_gain);

// band: 0 = low, 1 = mid, 2 = high. Clamped to [-26, +6] dB.
void dj_deck_set_eq(DJEngine *engine, int32_t deck, int32_t band, float decibels);

// Single-knob filter: -1 = fully low-passed, 0 = off, +1 = fully high-passed.
void dj_deck_set_filter(DJEngine *engine, int32_t deck, float amount);

// Channel peak after trim, EQ and filter, before the fader. Reading resets it.
float dj_deck_get_peak(DJEngine *engine, int32_t deck, int32_t channel);

#ifdef __cplusplus
}
#endif

#endif
