package ToneFilter;
use strict;
use warnings;
use Scalar::Util qw(looks_like_number);
use POSIX qw(isfinite);
use Synth::Native ();

sub validate_cutoff {
    my ($cutoff)=@_;
    die "Cutoff must be 0 (bypass) or 20..20000 Hz\n"
        unless defined($cutoff) && !ref($cutoff) && looks_like_number($cutoff)
        && isfinite($cutoff) && ($cutoff == 0 || ($cutoff >= 20 && $cutoff <= 20000));
    return 0+$cutoff;
}

# One-pole low-pass, bilinear transform; independent, initially silent channel
# histories. Bound the cutoff below Nyquist for banks with lower sample rates.
sub coefficients {
    my ($cutoff,$rate)=@_;
    validate_cutoff($cutoff);
    die "Invalid filter sample rate\n" unless defined($rate) && !ref($rate)
        && looks_like_number($rate) && isfinite($rate) && $rate > 0;
    $cutoff=$rate*0.49 if $cutoff > $rate*0.49;
    my $angle=3.14159265358979323846*$cutoff/$rate;
    my $g=sin($angle)/cos($angle);
    return ($g/(1+$g),($g-1)/(1+$g));
}

sub apply {
    my ($sample,$cutoff,$rate)=@_;
    validate_cutoff($cutoff);
    return $sample if $cutoff == 0; # Bypass preserves the original samples/PCM.
    my ($b,$a)=coefficients($cutoff,$rate);
    return Synth::Native::_lowpass($sample->[0],$sample->[1],$b,$a)
        if $Synth::Native::AVAILABLE && !$ENV{SYNTH_PERL_ONLY} && Synth::Native->can('_lowpass');
    return apply_perl($sample,$b,$a);
}

sub apply_perl {
    my ($sample,$b,$a)=@_;
    my $frames=@{$sample->[0]} > @{$sample->[1]} ? scalar @{$sample->[0]} : scalar @{$sample->[1]};
    my @output;
    for my $channel (0,1) {
        my ($previous_input,$previous_output)=(0,0);
        my @data;
        for my $i (0..$frames-1) {
            my $input=$sample->[$channel][$i] // 0;
            my $value=$b*($input+$previous_input)-$a*$previous_output;
            push @data,$value;
            ($previous_input,$previous_output)=($input,$value);
        }
        push @output,\@data;
    }
    return \@output;
}
1;
