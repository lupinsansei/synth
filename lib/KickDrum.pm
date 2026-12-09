package KickDrum;
use strict;
use warnings;
use Synth::Native ();

# Session-only accompaniment, independent of the selected patch and its RNG.
sub new { bless {}, shift }
sub parameters {
    my ($rate,$volume,$punch,$decay)=@_;
    for my $spec ([$rate,8000,192000,'sample rate'],[$volume,0,100,'kick volume'],
                  [$punch,0,100,'kick punch'],[$decay,80,500,'kick decay (ms)']) {
        die "Choose $spec->[3] from $spec->[1] to $spec->[2]\n"
            unless defined($spec->[0]) && !ref($spec->[0]) && $spec->[0]=~/\A[0-9]+\z/
            && $spec->[0]>=$spec->[1] && $spec->[0]<=$spec->[2];
    }
    my $frames=int($rate*$decay*3/1000+0.5);
    return ($frames,0+$rate,$volume/100*26000,40+$punch*1.4,
        exp(-1/($rate*0.025)),exp(-1/($rate*$decay/1000)),
        int($rate*0.002),int($rate*0.01));
}
sub pcm {
    my ($self,$rate,$volume,$punch,$decay)=@_;
    my @parameters=parameters($rate,$volume,$punch,$decay);
    my $key=join('/', $rate,$volume,$punch,$decay,
        $Synth::Native::AVAILABLE && !$ENV{SYNTH_PERL_ONLY} && Synth::Native->can('_kick') ? 'xs' : 'perl');
    return $self->{pcm} if defined($self->{key}) && $self->{key} eq $key;
    my $pcm=$key=~/xs\z/ ? Synth::Native::_kick(@parameters) : render_perl(@parameters);
    # Replace cache only after successful generation; keep just the current hit.
    @{$self}{qw(key pcm)}=($key,$pcm);
    return $pcm;
}
sub render_perl {
    my ($frames,$rate,$gain,$bend,$pitch_decay,$amp_decay,$attack,$tail)=@_;
    my ($phase,$pcm)=(0,'');
    for my $i (0..$frames-1) {
        my $edge=$i<$attack ? $i/$attack : 1;
        $edge=($frames-1-$i)/$tail if $frames-1-$i<$tail;
        my $value=int(sin($phase)*$gain*$edge);
        $pcm.=pack('s<2',$value,$value);
        $phase+=(45+$bend)*6.283185307179586/$rate;
        $bend*=$pitch_decay; $gain*=$amp_decay;
    }
    return $pcm;
}
1;
