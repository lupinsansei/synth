package SampleFrames;
use strict;
use warnings;
use Synth::Native ();

# Reverse complete signed-16 PCM frames, never individual interleaved samples.
sub reverse_pcm {
    my ($pcm,$channels)=@_;
    die "Expected complete 16-bit mono/stereo frames\n" unless defined($pcm) && !ref($pcm)
        && defined($channels) && ($channels==1 || $channels==2) && length($pcm)%(2*$channels)==0;
    return Synth::Native::_reverse_pcm($pcm,$channels)
        if $Synth::Native::AVAILABLE && !$ENV{SYNTH_PERL_ONLY} && Synth::Native->can('_reverse_pcm');
    return reverse_perl($pcm,$channels);
}
sub reverse_perl {
    my ($pcm,$channels)=@_;
    my $width=2*$channels;
    return join('',reverse unpack("(a$width)*",$pcm));
}
1;
