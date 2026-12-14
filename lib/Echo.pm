package Echo;
use strict;
use warnings;
use Scalar::Util qw(looks_like_number);
use POSIX qw(isfinite);
use Synth::Native ();
our @KEYS = qw(echo_enabled echo_ms echo_level echo_repeats);
our %DEFAULTS = (echo_enabled=>0, echo_ms=>180, echo_level=>0.35, echo_repeats=>2);

sub validate_settings {
    my %args=@_;
    my %allowed=map {$_=>1} @KEYS;
    die "Unknown echo setting\n" if grep {!$allowed{$_}} keys %args;
    my %settings=(%DEFAULTS,%args);
    for my $key (@KEYS) {
        my $value=$settings{$key};
        die "Invalid echo setting: $key\n" unless defined($value) && !ref($value)
            && looks_like_number($value) && isfinite($value);
        $settings{$key}=0+$value;
    }
    die "Echo enabled must be 0 or 1\n" unless $settings{echo_enabled}==0 || $settings{echo_enabled}==1;
    die "Echo spacing must be 20..1000 whole milliseconds\n"
        unless $settings{echo_ms}>=20 && $settings{echo_ms}<=1000 && int($settings{echo_ms})==$settings{echo_ms};
    die "Echo level must be 0..0.8\n" unless $settings{echo_level}>=0 && $settings{echo_level}<=0.8;
    die "Echo repeats must be 1..4\n"
        unless $settings{echo_repeats}>=1 && $settings{echo_repeats}<=4 && int($settings{echo_repeats})==$settings{echo_repeats};
    return \%settings;
}

sub apply {
    my ($sample,$rate,%args)=@_;
    my $settings=validate_settings(%args);
    return $sample unless $settings->{echo_enabled} && $settings->{echo_level}>0;
    die "Echo sample rate must be 8000..192000 Hz\n" unless defined($rate) && !ref($rate)
        && looks_like_number($rate) && isfinite($rate) && $rate>=8000 && $rate<=192000;
    my $delay=int($rate*$settings->{echo_ms}/1000+0.5);
    my ($level,$repeats)=@{$settings}{qw(echo_level echo_repeats)};
    return Synth::Native::_echo($sample->[0],$sample->[1],$delay,$level,$repeats)
        if $Synth::Native::AVAILABLE && !$ENV{SYNTH_PERL_ONLY} && Synth::Native->can('_echo');
    return apply_perl($sample,$delay,$level,$repeats);
}

# Finite feed-forward taps from the ORIGINAL dry signal. No feedback history,
# cross-channel mixing, random draws or source mutation. Maximum appended tail
# is four seconds at supported sample rates; empty/zero-level input adds no tail.
sub apply_perl {
    my ($sample,$delay,$level,$repeats)=@_;
    die "Invalid echo tap parameters\n" unless defined($delay) && !ref($delay)
        && looks_like_number($delay) && isfinite($delay) && $delay>=1 && $delay<=192000 && int($delay)==$delay
        && defined($level) && !ref($level) && looks_like_number($level) && isfinite($level) && $level>=0 && $level<=0.8
        && defined($repeats) && !ref($repeats) && looks_like_number($repeats) && isfinite($repeats)
        && $repeats>=1 && $repeats<=4 && int($repeats)==$repeats;
    my $frames=@{$sample->[0]} > @{$sample->[1]} ? scalar @{$sample->[0]} : scalar @{$sample->[1]};
    my $tail=$frames && $level>0 ? $delay*$repeats : 0;
    die "Echo render buffer too large\n" if $frames>0x07ffffff-$tail;
    my @output;
    for my $channel (0,1) {
        my @data;
        my $source=$sample->[$channel];
        for my $i (0..$frames+$tail-1) {
            my $value=$source->[$i] // 0;
            my $gain=$level;
            for my $tap (1..$repeats) {
                my $index=$i-$tap*$delay;
                $value += $gain*($source->[$index] // 0) if $index>=0;
                $gain *= $level;
            }
            push @data,$value;
        }
        push @output,\@data;
    }
    return \@output;
}
1;
