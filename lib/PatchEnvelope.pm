package PatchEnvelope;
use strict;
use warnings;
use Scalar::Util qw(looks_like_number);
use POSIX qw(isfinite);
our @KEYS=qw(attack decay length);
sub validate {
    my ($settings)=@_;
    die "Expected envelope settings\n" unless ref($settings) eq 'HASH';
    my %known=map {$_=>1} @KEYS;
    die "Unknown envelope setting\n" if grep {!$known{$_}} keys %$settings;
    my %out;
    for my $key (@KEYS) {
        my $value=$settings->{$key};
        die "$key must be a finite number from 0 to 60 seconds\n" unless defined($value) && !ref($value)
            && looks_like_number($value) && isfinite($value) && $value>=0 && $value<=60;
        $out{$key}=0+$value;
    }
    return \%out;
}
sub warning {
    my ($patch,$rate)=@_;
    return '' unless $patch && defined($rate) && $rate>0;
    return 'Attack and decay are both 0; the rendered sound will be silent.' if $patch->attack+$patch->decay==0;
    my $window;
    if ($patch->length>0) { $window=int($rate*$patch->length)/$rate; }
    elsif (my $sample=$patch->rendered_sample) {
        my $frames=@{$sample->[0]} > @{$sample->[1]} ? scalar @{$sample->[0]} : scalar @{$sample->[1]};
        # Echo appends a tail after envelope shaping; it is not extra attack time.
        $frames-=int($rate*$patch->echo_ms/1000+0.5)*$patch->echo_repeats
            if $frames && $patch->echo_enabled && $patch->echo_level>0;
        $window=$frames>0 ? $frames/$rate : 0;
    }
    return '' unless defined $window;
    return 'The render window is empty. Oscillators need a positive render length.' unless $window>0;
    return sprintf('Attack + decay exceeds the %.3g s render window; the envelope will be cut short.',$window)
        if $patch->attack+$patch->decay > $window+1/$rate;
    return '';
}
1;
