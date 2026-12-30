/* The little that Null9 needs of Flite: one text to one sound.

   Flite's own entry points also bring in its code for files, sound cards and the network.
   This doesn't use them, so that code is not in the app. */

#include <setjmp.h>
#include <stdlib.h>

#include "cst_cg.h"
#include "cst_regex.h"
#include "cst_synth.h"
#include "cst_utt_utils.h"
#include "cst_utterance.h"
#include "cst_wave.h"

cst_voice *register_cmu_us_slt(const char *folder);

/* Replaces Flite's cst_error.c, which prints its complaints. They can quote the text. */
jmp_buf *cst_errjmp = 0;

int cst_errmsg(const char *format, ...)
{
    (void)format;
    return 0;
}

/* What Flite's code still names of the parts that are left out. Without them, the voice can't
   open a file or an address, and plays nothing itself. */
void flite_feat_set(cst_features *all, const char *name, const cst_val *value)
{
    feat_set(all, name, value);
}

void flite_feat_set_int(cst_features *all, const char *name, int value)
{
    feat_set_int(all, name, value);
}

void flite_feat_set_string(cst_features *all, const char *name, const char *value)
{
    feat_set_string(all, name, value);
}

int flite_munmap_clunit_voxdata(cst_voice *voice)
{
    (void)voice;
    return 0;
}

cst_audio_streaming_info *val_audio_streaming_info(const cst_val *value)
{
    (void)value;
    return 0;
}

void val_delete_audio_streaming_info(void *info)
{
    (void)info;
}

int cst_urlp(const char *address)
{
    (void)address;
    return 0;
}

cst_file cst_url_open(const char *address)
{
    (void)address;
    return 0;
}

/* The caller lets only one thread in at a time. Gives back 0 if it went wrong, or a sound
   that belongs to null9_flite_free. */
cst_wave *null9_flite_speak(const char *text, float stretch)
{
    static cst_voice *volatile voice = 0;
    jmp_buf before;
    cst_utterance *utterance;
    cst_wave *volatile sound = 0;

    /* Flite ends the whole program on an error, unless it can jump back here. What it had
       in memory is lost then. */
    if (setjmp(before)) {
        cst_errjmp = 0;
        return 0;
    }
    cst_errjmp = &before;

    if (!voice) {
        cst_regex_init();
        voice = register_cmu_us_slt(0);
    }
    feat_set_float(voice->features, "duration_stretch", stretch);
    utterance = new_utterance();
    utt_set_input_text(utterance, text);
    utt_init(utterance, voice);
    if (utt_synth(utterance))
        sound = copy_wave(utt_wave(utterance));
    delete_utterance(utterance);

    cst_errjmp = 0;
    return sound;
}

const short *null9_flite_samples(const cst_wave *sound, int *length, int *rate)
{
    *length = sound->num_samples * sound->num_channels;
    *rate = sound->sample_rate;
    return sound->samples;
}

void null9_flite_free(cst_wave *sound)
{
    delete_wave(sound);
}
