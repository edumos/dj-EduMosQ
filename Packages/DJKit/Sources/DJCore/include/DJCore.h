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
#define DJ_SAMPLER_SLOT_COUNT 8
#define DJ_BUILTIN_SAMPLE_COUNT 8
#define DJ_TRANSITION_SOUND_COUNT 4
#define DJ_TRANSITION_VOICE_COUNT 2

// Effect types for dj_deck_set_fx_type().
enum {
    DJ_FX_NONE = 0,
    DJ_FX_ECHO = 1,    // repeats; keeps ringing after it is switched off
    DJ_FX_REVERB = 2,  // room; keeps ringing after it is switched off
    DJ_FX_FLANGER = 3, // sweeping comb filter
    DJ_FX_PHASER = 4,  // sweeping notches
    DJ_FX_GATE = 5,    // chops the sound in time with the beat
    DJ_FX_CRUSH = 6,   // lower sample rate and bit depth
    DJ_FX_COUNT = 7
};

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

// As dj_engine_render(), plus the headphone mix in `phones_left` and
// `phones_right`, for audio interfaces with a second stereo output.
void dj_engine_render_with_phones(DJEngine *engine, float *left, float *right, float *phones_left,
                                  float *phones_right, int32_t frame_count);

// Master graphic equaliser: ten peaking bands, one per octave from 31 Hz to
// 16 kHz. It acts on the master and the recording, not on the pre-listened
// decks. Gain per band in decibels, clamped to [-12, 12]; 0 leaves the band
// untouched. Changes are ramped.
#define DJ_GRAPHIC_EQ_BAND_COUNT 10
void dj_engine_set_graphic_eq_band(DJEngine *engine, int32_t band, float decibels);
// Bypass without losing the band settings. On by default.
void dj_engine_set_graphic_eq_enabled(DJEngine *engine, bool enabled);
// Centre frequency of a band in Hz; 0 for an invalid band.
double dj_graphic_eq_frequency(int32_t band);

// Pink noise on the master, after the graphic equaliser, for measuring how a
// room and its loudspeakers colour the sound.
void dj_engine_set_test_noise(DJEngine *engine, bool enabled);
// Level of each of the graphic equaliser's octave bands in a mono recording,
// in decibels, into `out_decibels[DJ_GRAPHIC_EQ_BAND_COUNT]`. Pink noise
// reads the same in every band. Returns false if the recording is too short
// (under a quarter of a second). Not for the audio thread.
bool dj_measure_octave_bands(const float *samples, int64_t sample_count, double sample_rate,
                             float *out_decibels);

// Headphones: 0 = only the decks being pre-listened (see dj_deck_set_cue),
// 1 = only the master. Clamped to [0, 1].
void dj_engine_set_cue_mix(DJEngine *engine, float mix);
// Linear headphone gain, clamped to [0, 2].
void dj_engine_set_phones_gain(DJEngine *engine, float linear_gain);
// Split cue, for a single stereo output with a splitter cable: the main
// output carries the headphone mix in mono on the left channel and the master
// in mono on the right.
void dj_engine_set_split_cue(DJEngine *engine, bool enabled);

// Recording: while on, the master output is copied into a buffer that holds
// about five seconds. Drain it regularly with dj_engine_read_recording(),
// from one thread only. Switching it on discards anything left over.
void dj_engine_set_recording(DJEngine *engine, bool recording);
// Copies up to `max_frames` recorded frames as interleaved stereo (L R L R …)
// into `interleaved` and returns how many were copied.
int32_t dj_engine_read_recording(DJEngine *engine, float *interleaved, int32_t max_frames);
// Frames lost since recording was switched on because the buffer was full.
int64_t dj_engine_recording_dropped_frames(DJEngine *engine);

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
// 0 for a null track.
double dj_track_get_sample_rate(const DJTrack *track);
int64_t dj_track_get_frame_count(const DJTrack *track);
// A second track over the same audio, without copying it. Made for stems:
// the track goes to a deck at once, the twin has its stems separated on a
// background thread and is then handed over with dj_deck_adopt_stems().
// Call it once the audio is complete; neither track may be written to
// afterwards. NULL when memory is short.
DJTrack *dj_track_share(const DJTrack *track);
// Writable sample data for channel 0 (left) or 1 (right); NULL otherwise.
float *dj_track_channel(DJTrack *track, int32_t channel);
// Shortens the track, e.g. when decoding produced fewer frames than expected.
void dj_track_truncate(DJTrack *track, int64_t frame_count);
// Only for tracks that were never passed to dj_deck_load().
void dj_track_destroy(DJTrack *track);

// Stems. Splits the track into a percussive part (drums, attacks) and the
// rest, and takes two more parts out of the rest: the bass, by frequency,
// and a rough voice, which is whatever sits in the middle of the stereo
// image in the range a voice sings in. This is signal processing, not a
// trained model: an instrument mixed to the middle comes along with the
// voice, and a mono track has no sides to tell apart. Slow (seconds per
// track) and takes the track's memory to two and a half times; call from a
// background thread before dj_deck_load(). Returns false if there is not
// enough memory, leaving the track usable without stems.
bool dj_track_separate_stems(DJTrack *track);

// Stems from a trained model, in place of the signal processing above. The
// core cuts the track into stretches of DJ_STEM_MODEL_FRAMES spectrogram
// frames (4096 samples long, 1024 apart) and calls `estimate` once for each,
// on the calling thread, with the magnitudes of the mix: `mix` holds
// [frame][bin][channel], DJ_STEM_MODEL_BINS bins and 2 channels. The
// estimator fills `estimates`, [frame][bin][8], with its estimate of the
// magnitudes of vocals, drums, bass and other, two channels each, and
// returns true; false abandons the separation and leaves the track without
// stems. What is above the model's bins stays with "other".
#define DJ_STEM_MODEL_FRAMES 512
#define DJ_STEM_MODEL_BINS 1024
typedef bool (*DJStemEstimator)(void *context, const float *mix, float *estimates);
bool dj_track_separate_stems_with_model(DJTrack *track, DJStemEstimator estimate, void *context);
bool dj_track_has_stems(const DJTrack *track);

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
// Takes ownership of `twin`: a track made with dj_track_share() from the one
// on the deck, whose stems have been separated since. The deck goes on
// playing where it was, now with stems. A twin without stems, or of a track
// that is no longer on the deck, is thrown away.
void dj_deck_adopt_stems(DJEngine *engine, int32_t deck, DJTrack *twin);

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

// Loop: when the playhead reaches `end_seconds` it returns to
// `start_seconds`. If the playhead is already past the end it is wrapped into
// the loop at once. Loops shorter than 64 samples are ignored.
void dj_deck_set_loop(DJEngine *engine, int32_t deck, double start_seconds, double end_seconds);
void dj_deck_clear_loop(DJEngine *engine, int32_t deck);

// Moves the playhead by `delta_seconds` from wherever it is when the audio
// thread handles the request, so a jump of whole beats keeps the beat.
void dj_deck_jump(DJEngine *engine, int32_t deck, double delta_seconds);

// Slip mode: while a loop or a scratch is active, a second, silent playhead
// keeps running as if nothing had happened; when the loop or scratch ends,
// playback continues from there.
void dj_deck_set_slip(DJEngine *engine, int32_t deck, bool enabled);
// Where the silent playhead is, in seconds, or -1 when it is not running.
double dj_deck_get_slip_position(DJEngine *engine, int32_t deck);

// Scratch: while on, the track is held like a record under a hand and only
// moves when dj_deck_scratch_move() pushes it, forwards or backwards. It is
// heard even if the deck is paused. Key lock is bypassed meanwhile.
void dj_deck_set_scratching(DJEngine *engine, int32_t deck, bool scratching);
// Moves the held record by `delta_seconds` of track time. Deltas add up.
void dj_deck_scratch_move(DJEngine *engine, int32_t deck, double delta_seconds);

// One effect per deck, after EQ and filter, before the fader.
void dj_deck_set_fx_type(DJEngine *engine, int32_t deck, int32_t type); // DJ_FX_*
void dj_deck_set_fx_enabled(DJEngine *engine, int32_t deck, bool enabled);
// How much of the effect is heard, clamped to [0, 1].
void dj_deck_set_fx_amount(DJEngine *engine, int32_t deck, float amount);
// Echo time, or length of one sweep or gate cycle, in beats; clamped to
// [1/16, 16]. Without a beat grid a beat is taken as half a second.
void dj_deck_set_fx_beats(DJEngine *engine, int32_t deck, float beats);

// Stem levels for tracks prepared with dj_track_separate_stems(); ignored for
// others. Linear, clamped to [0, 1]. With all at 1 the track plays untouched.
// MELODY is the level of everything that is not drums; BASS, VOCALS and
// OTHER (what is left: guitars, keyboards, anything on the sides) are levels
// within it.
#define DJ_STEM_DRUMS 0
#define DJ_STEM_MELODY 1
#define DJ_STEM_BASS 2
#define DJ_STEM_VOCALS 3
#define DJ_STEM_OTHER 4
void dj_deck_set_stem_gain(DJEngine *engine, int32_t deck, int32_t stem, float linear_gain);

// Pre-listen: sends the deck to the headphone mix regardless of its fader
// and the crossfader (taken after trim, EQ, filter and effect).
void dj_deck_set_cue(DJEngine *engine, int32_t deck, bool enabled);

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

// --------------------------------------------------------------- Sampler
// `slot` is 0 … DJ_SAMPLER_SLOT_COUNT - 1. The sampler is mixed into the
// master after the crossfader.

// Takes ownership of `sample`. Pass NULL to empty the slot.
void dj_sampler_load(DJEngine *engine, int32_t slot, DJTrack *sample);
// Plays the slot from its start, cutting off a previous hit.
void dj_sampler_trigger(DJEngine *engine, int32_t slot);
void dj_sampler_stop(DJEngine *engine, int32_t slot);
bool dj_sampler_is_playing(DJEngine *engine, int32_t slot);
// Linear gain for all slots, clamped to [0, 2].
void dj_sampler_set_gain(DJEngine *engine, float linear_gain);

// ----------------------------------------------------------------- Voice
// A spoken announcement for the DJ. It is mixed into the headphone output
// only, at the headphone volume: never into the master or the recording.
// Takes ownership of `speech`; a new announcement replaces the one sounding.
void dj_voice_play(DJEngine *engine, DJTrack *speech);
void dj_voice_stop(DJEngine *engine);
bool dj_voice_is_playing(DJEngine *engine);

// Synthesises built-in sound `kind` (0 … DJ_BUILTIN_SAMPLE_COUNT - 1: kick,
// snare, clap, hi-hat, horn, siren, laser, riser). NULL if out of range.
DJTrack *dj_sample_create_builtin(int32_t kind);

// Synthesises a sound to dress a transition, `seconds` long (0.25 … 16) so it
// can be made to end on a beat. `kind` is 0 … DJ_TRANSITION_SOUND_COUNT - 1:
// riser (climbs to its end), impact (a low boom that dies away), downlifter
// (falls away from its start), swell (a hiss that grows to its end). NULL if
// out of range.
DJTrack *dj_sample_create_transition(int32_t kind, double seconds);

// ---- Transition sounds ----
// Played over the mix like the sampler, on voices of their own so the pads
// stay free. `voice` is 0 … DJ_TRANSITION_VOICE_COUNT - 1. Takes ownership of
// `sound`; a new sound on a voice replaces the one sounding there.
void dj_transition_play(DJEngine *engine, int32_t voice, DJTrack *sound, float linear_gain);
void dj_transition_stop(DJEngine *engine);
bool dj_transition_is_playing(DJEngine *engine, int32_t voice);

#ifdef __cplusplus
}
#endif

#endif
