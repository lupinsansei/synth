package SampleFrames;
use strict;
use warnings;
use Synth::Native ();
use POSIX qw(isfinite);
use Scalar::Util qw(looks_like_number);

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
# Linear interpolation changes speed and duration; channels never cross.
# Out-of-range neighbours are zero, with a finite source and no looping.
sub resample_pcm {
    my ($pcm,$channels,$ratio,$frames)=@_;
    die "Expected complete 16-bit mono/stereo frames\n" unless defined($pcm) && !ref($pcm)
        && defined($channels) && ($channels==1 || $channels==2) && length($pcm)%(2*$channels)==0;
    die "Invalid sample tuning ratio\n" unless defined($ratio) && !ref($ratio)
        && looks_like_number($ratio) && isfinite($ratio) && $ratio>0;
    die "Invalid resampled frame count\n" unless defined($frames) && !ref($frames)
        && looks_like_number($frames) && isfinite($frames) && $frames>=0 && $frames==int($frames) && $frames<=0x07ffffff;
    if ($Synth::Native::AVAILABLE && !$ENV{SYNTH_PERL_ONLY} && Synth::Native->can('_resample_pcm')) {
        my ($left,$right)=Synth::Native::_resample_pcm($pcm,$channels,$ratio,$frames);
        return [[unpack('d*',$left)],[unpack('d*',$right)]];
    }
    return resample_perl($pcm,$channels,$ratio,$frames);
}
sub resample_perl {
    my ($pcm,$channels,$ratio,$frames)=@_;
    my @source=unpack('s<*',$pcm); my $count=@source/$channels;
    my (@left,@right);
    for (my $i=0;$i<$frames;$i++) {
        my $position=$i*$ratio;
        if ($position>=$count) {push @left,0;push @right,0;next;}
        my $index=int($position);my $fraction=$position-$index;
        my @pair;
        for my $c (0..$channels-1) {
            my $a=$source[$index*$channels+$c];
            my $b=$index+1<$count ? $source[($index+1)*$channels+$c] : 0;
            push @pair,$a+($b-$a)*$fraction;
        }
        push @left,$pair[0];push @right,$pair[$channels-1];
    }
    return [\@left,\@right];
}
1;
