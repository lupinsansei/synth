package TapTempo;
use strict;
use warnings;
use Scalar::Util qw(looks_like_number);
use POSIX qw(isfinite);

sub new { return bless {intervals=>[]},$_[0]; }
sub tap {
    my ($self,$now)=@_;
    die 'Tap time must be finite' unless defined $now && !ref($now)
        && looks_like_number($now) && isfinite($now);
    my $previous=$self->{last};
    if (!defined($previous) || $now<$previous || $now-$previous>2) {
        $self->{last}=$now;
        $self->{intervals}=[];
        return;
    }
    my $interval=$now-$previous;
    # Ignore switch bounce/double clicks without moving the accepted anchor.
    return if $interval<0.125;
    $self->{last}=$now;
    push @{$self->{intervals}},$interval;
    shift @{$self->{intervals}} while @{$self->{intervals}}>4;
    my $sum=0; $sum+=$_ for @{$self->{intervals}};
    my $bpm=int(60*@{$self->{intervals}}/$sum+0.5);
    return $bpm<40 ? 40 : $bpm>240 ? 240 : $bpm;
}
1;
