#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include <math.h>

/* Mono oscillator/FM buffers hold doubles. Root pan is applied only in the
   final stereo mixer, leaving modulation depth and random draws unchanged. */
static size_t buffer_size(pTHX_ UV frames) {
    if (frames > 0x07ffffff) croak("Native render buffer too large");
    return (size_t)frames * sizeof(double);
}

static SV *zero_buffer(pTHX_ size_t bytes) {
    SV *sv = newSVpvn("",0);
    SvGROW(sv,bytes+1);
    Zero(SvPVX(sv),bytes+1,char);
    SvCUR_set(sv,bytes);
    return sv;
}

static const double *samples_at(pTHX_ AV *buffers, SSize_t i, size_t expected) {
    SV **slot = av_fetch(buffers,i,0);
    STRLEN size;
    const char *data;
    if (!slot || !SvPOK(*slot)) croak("Missing native sample buffer");
    data = SvPVbyte(*slot,size);
    if (size != expected) croak("Native sample length mismatch");
    return (const double *)data;
}

static SV *stereo_output(pTHX_ const double *sum, const double *sum_right, UV frames, SSize_t count, int want_pcm, SV **samples) {
    AV *left, *right, *pair;
    SV *pcm;
    UV i;
    left=newAV(); right=newAV(); pair=newAV();
    av_push(pair,newRV_noinc((SV *)left));
    av_push(pair,newRV_noinc((SV *)right));
    *samples = sv_2mortal(newRV_noinc((SV *)pair));
    pcm = want_pcm ? sv_2mortal(zero_buffer(aTHX_ frames*4)) : &PL_sv_undef;
    if (frames) { av_extend(left,frames-1); av_extend(right,frames-1); }
    for (i=0; i<frames; ++i) {
        double value=sum[i]/count;
        double value_right=sum_right[i]/count;
        av_push(left,newSVnv(value));
        av_push(right,newSVnv(value_right));
        if (want_pcm) {
            int s = value != value ? 0 : value>32767 ? 32767 : value < -32768 ? -32768 : (int)value;
            unsigned char *p=(unsigned char *)SvPVX(pcm)+4*i;
            int r = value_right != value_right ? 0 : value_right>32767 ? 32767 : value_right < -32768 ? -32768 : (int)value_right;
            p[0]=(unsigned char)s;
            p[1]=(unsigned char)((unsigned int)s >> 8);
            p[2]=(unsigned char)r;
            p[3]=(unsigned char)((unsigned int)r >> 8);
        }
    }
    return pcm;
}

static double triangle_sample(double phase, double increment) {
    double step=fabs(increment), sum=0, sign=1;
    int n;
    if (!isfinite(phase) || !isfinite(step) || step>=0.5) return 0;
    for (n=1; n<=31; n+=2) {
        double partial=step*n;
        double weight;
        if (partial>=0.5) break;
        weight=partial>0.4 ? (0.5-partial)/0.1 : 1;
        sum += sign*sin(6.283185307179586*n*phase)*weight/(n*n);
        sign=-sign;
    }
    return sum*0.8105694691387022;
}

MODULE = Synth::Native    PACKAGE = Synth::Native
PROTOTYPES: DISABLE

void
_oscillator(AV *mods, UV frames, double frequency, double rate, double scale, double gain, double volume_decay, double freq_decay, UV delay)
    PPCODE:
        size_t bytes = buffer_size(aTHX_ frames);
        SSize_t count = av_len(mods)+1;
        UV i;
        SSize_t m;
        double phase = 0, increment;
        SV *buffer;
        double *out;
        if (rate <= 0 || delay > frames) croak("Invalid native oscillator parameters");
        increment = frequency/rate;
        buffer = sv_2mortal(zero_buffer(aTHX_ bytes));
        out = (double *)SvPVX(buffer);
        /* Accumulate modulation directly in the output buffer. Each modulator
           starts at its own time zero relative to the delayed carrier. */
        for (m=0; m<count; ++m) {
            const double *mod = samples_at(aTHX_ mods,m,bytes);
            for (i=0; i<frames-delay; ++i) out[delay+i] += mod[i];
        }
        for (i=delay; i<frames; ++i) {
            double modulation = out[i];
            out[i] = (sin(phase*6.28)*scale)*gain;
            phase += count ? (frequency+modulation/count)/rate : increment;
            if (gain<=0 || frequency<=0) {
                Zero(out+i+1,frames-i-1,double);
                break;
            }
            gain -= volume_decay;
            frequency -= freq_decay;
        }
        XPUSHs(buffer);

void
_triangle(AV *mods, UV frames, double frequency, double rate, double scale, double gain, double volume_decay, double freq_decay, UV delay)
    PPCODE:
        size_t bytes = buffer_size(aTHX_ frames);
        SSize_t count = av_len(mods)+1;
        UV i;
        SSize_t m;
        double phase = 0;
        SV *buffer;
        double *out;
        if (rate <= 0 || delay > frames) croak("Invalid native oscillator parameters");
        buffer = sv_2mortal(zero_buffer(aTHX_ bytes));
        out = (double *)SvPVX(buffer);
        /* Accumulate modulation directly in the output buffer. Each modulator
           starts at its own time zero relative to the delayed carrier. */
        for (m=0; m<count; ++m) {
            const double *mod = samples_at(aTHX_ mods,m,bytes);
            for (i=0; i<frames-delay; ++i) out[delay+i] += mod[i];
        }
        for (i=delay; i<frames; ++i) {
            double modulation = out[i];
            double step = count ? (frequency+modulation/count)/rate : frequency/rate;
            out[i] = (triangle_sample(phase,step)*scale)*gain;
            phase += step;
            phase -= floor(phase);
            if (gain<=0 || frequency<=0) {
                Zero(out+i+1,frames-i-1,double);
                break;
            }
            gain -= volume_decay;
            frequency -= freq_decay;
        }
        XPUSHs(buffer);

void
_noise(UV frames, double frequency, double rate, double scale, double gain, double volume_decay, double freq_decay, UV delay, int tuned)
    PPCODE:
        size_t bytes = buffer_size(aTHX_ frames);
        SV *buffer;
        double *out;
        double held = 0;
        U32 i;
        if (rate <= 0 || delay > frames) croak("Invalid native noise parameters");
        buffer = sv_2mortal(zero_buffer(aTHX_ bytes));
        out = (double *)SvPVX(buffer);
        /* Render before applying delay, as Perl does. Even cropped samples
           consume their random draws so subsequent voices keep the same sound. */
        for (i=0; i<frames && gain>0; ++i) {
            int draw = 1;
            if (tuned) {
                double period;
                /* Match Perl: retain the zero-filled remainder and RNG state
                   once tuned pitch reaches or crosses zero. */
                if (frequency <= 0) break;
                period = rate/frequency;
                if (period < 1) croak("Illegal modulus zero");
                draw = period >= frames ? i == 0 : i % (U32)period == 0;
            }
            if (draw) {
                if (!PL_srand_called) {
                    seedDrand01(Perl_seed(aTHX));
                    PL_srand_called = TRUE;
                }
                held = (int)(Drand01()*scale) - scale/2;
            }
            if (i < frames-delay) out[i+delay] = held*gain;
            if (volume_decay > 0) gain -= volume_decay;
            if (tuned && frequency > 0 && freq_decay > 0) frequency -= freq_decay;
        }
        XPUSHs(buffer);

void
_finish(AV *voices, UV frames, double attack_end, double decay_frames, int want_pcm, int packed_only=0)
    PPCODE:
        size_t bytes = buffer_size(aTHX_ frames);
        SSize_t count = av_len(voices)+1, v;
        double decay_end = attack_end+decay_frames;
        double decay_length = decay_end-attack_end;
        SV *mix;
        double *sum;
        UV i;
        if (!count) croak("Missing native voices");
        mix = sv_2mortal(zero_buffer(aTHX_ bytes));
        sum = (double *)SvPVX(mix);
        for (v=0; v<count; ++v) {
            const double *wave = samples_at(aTHX_ voices,v,bytes);
            for (i=0; i<frames; ++i) {
                double gain;
                if (i<attack_end) gain=i/attack_end;
                else if (i<decay_end) gain=1-(i-attack_end)/decay_length;
                else break;
                sum[i] += wave[i]*gain;
            }
        }
        if (packed_only) {
            for (i=0; i<frames; ++i) sum[i] /= count;
            XPUSHs(mix);
        } else {
            SV *samples;
            SV *pcm = stereo_output(aTHX_ sum, sum, frames, count, want_pcm, &samples);
            EXTEND(SP,2);
            PUSHs(samples);
            PUSHs(pcm);
        }

void
_finish_chord(AV *tones, UV frames)
    PPCODE:
        size_t bytes = buffer_size(aTHX_ frames);
        SSize_t count = av_len(tones)+1, tone;
        SV *samples, *pcm;
        SV *mix = sv_2mortal(zero_buffer(aTHX_ bytes));
        double *sum = (double *)SvPVX(mix);
        UV i;
        if (!count) croak("Missing native chord tones");
        for (tone=0; tone<count; ++tone) {
            const double *wave = samples_at(aTHX_ tones,tone,bytes);
            for (i=0; i<frames; ++i) sum[i] += wave[i];
        }
        pcm = stereo_output(aTHX_ sum, sum, frames, count, 1, &samples);
        EXTEND(SP,2);
        PUSHs(samples);
        PUSHs(pcm);


void
_finish_panned(AV *voices, AV *pans, UV frames, double attack_end, double decay_frames, int want_pcm, int packed_only=0, AV *mutes=NULL)
    ALIAS:
        _finish_muted = 1
    PPCODE:
        size_t bytes = buffer_size(aTHX_ frames);
        SSize_t count = av_len(voices)+1, v;
        double decay_end = attack_end+decay_frames;
        double decay_length = decay_end-attack_end;
        SV *mix;
        double *left, *right;
        UV i;
        if (mutes && av_len(mutes)+1 != count) croak("Missing native mute flags");
        if (!count || av_len(pans)+1 != count) croak("Missing native voices or pans");
        mix = sv_2mortal(zero_buffer(aTHX_ bytes*2));
        left = (double *)SvPVX(mix);
        right = left+frames;
        for (v=0; v<count; ++v) {
            const double *wave = samples_at(aTHX_ voices,v,bytes);
            SV **slot = av_fetch(pans,v,0);
            double pan = slot ? SvNV(*slot) : 2;
            double gain_l, gain_r;
            if (!isfinite(pan) || pan < -1 || pan > 1) croak("Invalid native pan");
            if (mutes) {
                SV **mute = av_fetch(mutes,v,0);
                if (mute && SvTRUE(*mute)) continue;
            }
            gain_l = pan>0 ? 1-pan : 1;
            gain_r = pan<0 ? 1+pan : 1;
            for (i=0; i<frames; ++i) {
                double envelope, value;
                if (i<attack_end) envelope=i/attack_end;
                else if (i<decay_end) envelope=1-(i-attack_end)/decay_length;
                else break;
                value = wave[i]*envelope;
                left[i] += value*gain_l;
                right[i] += value*gain_r;
            }
        }
        if (packed_only) {
            for (i=0; i<frames*2; ++i) left[i] /= count;
            XPUSHs(mix);
        } else {
            SV *samples;
            SV *pcm = stereo_output(aTHX_ left, right, frames, count, want_pcm, &samples);
            EXTEND(SP,2);
            PUSHs(samples);
            PUSHs(pcm);
        }

void
_finish_chord_panned(AV *tones, UV frames)
    PPCODE:
        size_t bytes = buffer_size(aTHX_ frames)*2;
        SSize_t count = av_len(tones)+1, tone;
        SV *samples, *pcm;
        SV *mix = sv_2mortal(zero_buffer(aTHX_ bytes));
        double *sum = (double *)SvPVX(mix);
        UV i;
        if (!count) croak("Missing native chord tones");
        for (tone=0; tone<count; ++tone) {
            const double *wave = samples_at(aTHX_ tones,tone,bytes);
            for (i=0; i<frames*2; ++i) sum[i] += wave[i];
        }
        pcm = stereo_output(aTHX_ sum, sum+frames, frames, count, 1, &samples);
        EXTEND(SP,2);
        PUSHs(samples);
        PUSHs(pcm);

SV *
_smooth_slice(SV *input, UV fade)
    CODE:
        STRLEN bytes;
        const char *source = SvPVbyte(input,bytes);
        UV frames, i;
        unsigned char *out;
        if (bytes % 4) croak("Slice PCM must contain complete stereo frames");
        frames = bytes / 4;
        RETVAL = newSVpvn(source,bytes);
        out = (unsigned char *)SvPVX(RETVAL);
        if (frames == 1 && fade) {
            Zero(out,4,unsigned char);
        } else {
            if (fade > frames/2) fade=frames/2;
            for (i=0;i<fade;++i) {
                double gain=fade>1 ? (double)i/(fade-1) : 0;
                int edge, channel;
                for(edge=0;edge<2;++edge) {
                    UV frame=edge ? frames-1-i : i;
                    for(channel=0;channel<2;++channel) {
                        unsigned char *p=out+frame*4+channel*2;
                        unsigned int raw=p[0] | ((unsigned int)p[1]<<8);
                        int sample=raw>=32768 ? (int)raw-65536 : (int)raw;
                        int scaled=(int)(sample*gain);
                        p[0]=(unsigned char)scaled;
                        p[1]=(unsigned char)((unsigned int)scaled>>8);
                    }
                }
            }
        }
    OUTPUT:
        RETVAL

SV *
_echo(AV *left, AV *right, UV delay, double level, UV repeats)
    CODE:
        AV *pair;
        AV *channels[2];
        UV lengths[2], frames, tail, i, tap;
        int channel;
        if (!delay || delay>192000 || !isfinite(level) || level<0 || level>0.8 || !repeats || repeats>4)
            croak("Invalid native echo parameters");
        channels[0]=left; channels[1]=right;
        lengths[0]=av_len(left)+1; lengths[1]=av_len(right)+1;
        frames=lengths[0]>lengths[1] ? lengths[0] : lengths[1];
        tail=frames && level>0 ? delay*repeats : 0;
        if (frames>0x07ffffff-tail) croak("Echo render buffer too large");
        pair=newAV();
        RETVAL=newRV_noinc((SV *)pair);
        for (channel=0; channel<2; ++channel) {
            AV *out=newAV();
            av_push(pair,newRV_noinc((SV *)out));
            if (frames+tail) av_extend(out,frames+tail-1);
            for (i=0; i<frames+tail; ++i) {
                SV **slot=i<lengths[channel] ? av_fetch(channels[channel],i,0) : NULL;
                double value=slot && SvOK(*slot) ? SvNV(*slot) : 0;
                double gain=level;
                for (tap=1; tap<=repeats; ++tap) {
                    if (i>=tap*delay) {
                        UV index=i-tap*delay;
                        slot=index<lengths[channel] ? av_fetch(channels[channel],index,0) : NULL;
                        if (slot && SvOK(*slot)) value += gain*SvNV(*slot);
                    }
                    gain *= level;
                }
                av_push(out,newSVnv(value));
            }
        }
    OUTPUT:
        RETVAL

SV *
_lowpass(AV *left, AV *right, double b, double a)
    CODE:
        AV *pair;
        AV *channels[2];
        SSize_t lengths[2];
        SSize_t frames, i;
        int channel;
        if (!isfinite(b) || !isfinite(a) || b < 0 || b > 1 || a <= -1 || a >= 1)
            croak("Invalid native low-pass coefficients");
        pair=newAV();
        channels[0]=left; channels[1]=right;
        lengths[0]=av_len(left)+1; lengths[1]=av_len(right)+1;
        frames=lengths[0]>lengths[1] ? lengths[0] : lengths[1];
        RETVAL=newRV_noinc((SV *)pair);
        for (channel=0; channel<2; ++channel) {
            double previous_input=0, previous_output=0;
            AV *out=newAV();
            av_push(pair,newRV_noinc((SV *)out));
            if (frames) av_extend(out,frames-1);
            for (i=0; i<frames; ++i) {
                SV **slot=i<lengths[channel] ? av_fetch(channels[channel],i,0) : NULL;
                double input=slot && SvOK(*slot) ? SvNV(*slot) : 0;
                double value=b*(input+previous_input)-a*previous_output;
                av_push(out,newSVnv(value));
                previous_input=input; previous_output=value;
            }
        }
    OUTPUT:
        RETVAL

SV *
_kick(UV frames, double rate, double gain, double bend, double pitch_decay, double amp_decay, UV attack, UV tail)
    CODE:
        UV i;
        double phase=0;
        unsigned char *out;
        buffer_size(aTHX_ frames);
        if (frames > 288000 || !isfinite(rate) || rate < 8000 || rate > 192000 ||
            !isfinite(gain) || gain < 0 || gain > 26000 ||
            !isfinite(bend) || bend < 40 || bend > 180 ||
            !isfinite(pitch_decay) || pitch_decay <= 0 || pitch_decay >= 1 ||
            !isfinite(amp_decay) || amp_decay <= 0 || amp_decay >= 1 ||
            !attack || !tail || attack > frames || tail > frames)
            croak("Invalid native kick parameters");
        RETVAL=zero_buffer(aTHX_ frames*4);
        out=(unsigned char *)SvPVX(RETVAL);
        for (i=0;i<frames;++i) {
            double edge=i<attack ? (double)i/attack : 1;
            int value;
            if (frames-1-i<tail) edge=(double)(frames-1-i)/tail;
            value=(int)(sin(phase)*gain*edge);
            out[4*i]=out[4*i+2]=(unsigned char)value;
            out[4*i+1]=out[4*i+3]=(unsigned char)((unsigned int)value>>8);
            phase+=(45+bend)*6.283185307179586/rate;
            bend*=pitch_decay;
            gain*=amp_decay;
        }
    OUTPUT:
        RETVAL

SV *
_reverse_pcm(SV *input, UV channels)
    CODE:
        STRLEN bytes;
        const char *source=SvPVbyte(input,bytes);
        UV width, frames, i;
        char *out;
        if (channels != 1 && channels != 2) croak("Expected mono or stereo PCM");
        width=channels*2;
        if (bytes % width) croak("Expected complete PCM frames");
        frames=bytes/width;
        RETVAL=newSVpvn(source,bytes);
        out=SvPVX(RETVAL);
        for (i=0;i<frames;++i) Copy(source+(frames-1-i)*width,out+i*width,width,char);
    OUTPUT:
        RETVAL

SV *
_attenuate_pcm(SV *input, double gain)
    CODE:
        STRLEN bytes, i;
        const unsigned char *source=(const unsigned char *)SvPVbyte(input,bytes);
        unsigned char *out;
        if (!isfinite(gain) || gain<0 || gain>1) croak("Playback gain must be 0..1");
        if (bytes%4) croak("Expected complete stereo PCM frames");
        RETVAL=newSVpvn((const char *)source,bytes);
        out=(unsigned char *)SvPVX(RETVAL);
        for (i=0; i<bytes; i+=2) {
            int sample=(int)source[i]+((int)source[i+1]<<8);
            int value;
            if (sample>=32768) sample-=65536;
            value=(int)(sample*gain); /* truncate towards zero, matching Perl */
            out[i]=(unsigned char)value;
            out[i+1]=(unsigned char)((unsigned int)value>>8);
        }
    OUTPUT:
        RETVAL

void
_resample_pcm(pcm, channels, ratio, frames)
    SV *pcm
    int channels
    double ratio
    UV frames
    PPCODE:
        STRLEN length;
        const unsigned char *source = (const unsigned char *)SvPVbyte(pcm,length);
        UV count, i;
        SV *left, *right;
        double *l, *r;
        if ((channels != 1 && channels != 2) || length % (2*channels))
            croak("Expected complete 16-bit mono/stereo frames");
        if (!isfinite(ratio) || ratio <= 0) croak("Invalid sample tuning ratio");
        count = length/(2*channels);
        left = sv_2mortal(zero_buffer(aTHX_ buffer_size(aTHX_ frames)));
        right = sv_2mortal(zero_buffer(aTHX_ buffer_size(aTHX_ frames)));
        l = (double *)SvPVX(left); r = (double *)SvPVX(right);
        for (i=0; i<frames; ++i) {
            double position = i*ratio;
            UV index;
            int c;
            double fraction;
            if (position >= count) continue;
            index = (UV)position; fraction = position-index;
            for (c=0; c<channels; ++c) {
                UV offset = 2*(index*channels+c);
                int a = source[offset] | (source[offset+1]<<8);
                int b = 0;
                double value;
                if (a >= 32768) a -= 65536;
                if (index+1 < count) {
                    offset += 2*channels;
                    b = source[offset] | (source[offset+1]<<8);
                    if (b >= 32768) b -= 65536;
                }
                value = a+(b-a)*fraction;
                if (!c) {l[i] = value; if (channels==1) r[i] = value;}
                else r[i] = value;
            }
        }
        EXTEND(SP,2);
        PUSHs(left);
        PUSHs(right);
