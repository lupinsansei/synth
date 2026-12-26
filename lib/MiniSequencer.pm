package MiniSequencer;
use strict;
use warnings;
my %scales = ('Minor pentatonic' => [0,3,5,7,10], 'Minor' => [0,2,3,5,7,8,10], 'Major' => [0,2,4,5,7,9,11]);
sub new {
    my ($class,%args)=@_;
    my $self=bless {rng=>$args{rng}||sub{rand()},scale=>'Minor pentatonic',steps=>[],locks=>[(0)x16]},$class;
    $self->reset_kick; $self->randomise; return $self;
}
sub scales { return ['Minor pentatonic','Minor','Major']; }
sub scale {
    my ($self,$name)=@_;
    if(defined $name) { die 'Unknown scale' unless exists $scales{$name}; $self->{scale}=$name; }
    return $self->{scale};
}
sub _pick {
    my ($self,$length)=@_;
    my $random=$self->{rng}->();
    die 'Random source must return 0..1 (exclusive)' unless defined $random && $random >= 0 && $random < 1;
    return int($random*$length);
}
sub _note {
    my $self=shift; my $scale=$scales{$self->{scale}};
    return $scale->[$self->_pick(scalar @$scale)] + 12*$self->_pick(2);
}
# Locks protect melody generation only, never direct note/accent/kick edits.
sub lock {
    my ($self,$index,$value)=@_;
    die 'Step out of range' unless defined $index && !ref($index) && $index =~ /\A[0-9]+\z/ && $index<16;
    if (@_>2) {
        die 'Lock must be 0 or 1' unless defined $value && !ref($value) && $value =~ /\A[01]\z/;
        $self->{locks}[$index]=0+$value;
    }
    return $self->{locks}[$index]//0;
}
sub randomise {
    my $self=shift;
    my @steps=@{$self->{steps}};
    my @accents=@{$self->{accents} || []};
    my %muted=%{$self->{muted_notes} || {}};
    for my $i (0..15) {
        next if $self->lock($i);
        $steps[$i]=$i==0 || $self->_pick(5)>0 ? $self->_note : undef;
        $accents[$i]=0;
        delete $muted{$i};
    }
    # Never fill a deliberately locked rest at a usual anchor position.
    for my $i (4,8,12) { $steps[$i]=$self->_note unless $self->lock($i) || defined $steps[$i]; }
    $self->{steps}=\@steps;
    $self->{accents}=\@accents;
    $self->{muted_notes}=\%muted;
    return $self->steps;
}
sub steps { return [@{$_[0]{steps}}]; }
# Accent is independent of pitch/rest, so muting and queued pitch edits retain it.
sub accent {
    my ($self,$index,$value)=@_;
    die 'Step out of range' unless defined $index && !ref($index) && $index =~ /\A[0-9]+\z/ && $index<16;
    if (@_>2) {
        die 'Accent must be 0 or 1' unless defined $value && !ref($value) && $value =~ /\A[01]\z/;
        $self->{accents}[$index]=0+$value;
    }
    return $self->{accents}[$index]//0;
}
# Session-only drum rhythm is independent of melody randomisation and edits.
sub kick_step {
    my ($self,$index,$value)=@_;
    die 'Step out of range' unless defined $index && !ref($index) && $index =~ /\A[0-9]+\z/ && $index<16;
    if (@_>2) {
        die 'Kick must be 0 or 1' unless defined $value && !ref($value) && $value =~ /\A[01]\z/;
        $self->{kick_steps}[$index]=0+$value;
    }
    return $self->{kick_steps}[$index]//0;
}
# Keep a clear downbeat, favour quarter notes and at most one offbeat per beat.
sub randomise_drums {
    my $self=shift;
    my @hits=(0)x16;
    for my $beat (0..3) {
        my $step=$beat*4;
        $hits[$step]=$beat==0 || $self->_pick(100)<80 ? 1 : 0;
        if ($self->_pick(100)<45) {
            my @offbeat=(2,2,1,3); # Eighth-note offbeats are twice as likely.
            $hits[$step+$offbeat[$self->_pick(4)]]=1;
        }
    }
    $self->{kick_steps}=\@hits;
    return [@hits];
}
sub randomise_both {
    my $self=shift;
    my @keys=qw(steps accents muted_notes kick_steps);
    my %previous=map{$_=>$self->{$_}}@keys;
    my $ok=eval {$self->randomise;$self->randomise_drums;1};
    unless ($ok) {my $error=$@;@{$self}{@keys}=@previous{@keys};die $error;}
    return $self->steps;
}
sub reset_kick {
    my $self=shift;
    $self->{kick_steps}=[map { $_%4==0 ? 1 : 0 } 0..15];
    return [@{$self->{kick_steps}}];
}
sub step_gain {
    my ($self,$index,$enabled)=@_;
    my $accent=$self->accent($index);
    return !$enabled || $accent ? 1 : 0.5;
}
sub toggle {
    my ($self,$index)=@_;
    die 'Step out of range' unless defined $index && $index =~ /^\d+$/ && $index<16;
    if (defined $self->{steps}[$index]) {
        $self->{muted_notes}{$index}=$self->{steps}[$index];
        return $self->{steps}[$index]=undef;
    }
    # A saved zero is a real pitch. Only an original rest needs a new note.
    return $self->{steps}[$index]=exists $self->{muted_notes}{$index}
        ? delete $self->{muted_notes}{$index} : $self->_note;
}
sub valid_pitch {
    my ($self,$pitch)=@_;
    return defined $pitch && !ref($pitch) && $pitch =~ /\A(?:0|[1-9][0-9]*)\z/ && $pitch<=23;
}
sub set_pitch {
    my ($self,$index,$pitch)=@_;
    die 'Step out of range' unless defined $index && !ref($index) && $index =~ /\A[0-9]+\z/ && $index<16;
    die 'Pitch must be 0..23 semitones above the root' unless $self->valid_pitch($pitch);
    delete $self->{muted_notes}{$index};
    return $self->{steps}[$index]=0+$pitch;
}
sub pitch_options {
    my ($self,$root)=@_; $root=48 unless defined $root;
    die 'Root out of range' unless !ref($root) && $root =~ /\A[0-9]+\z/ && $root<=103;
    my @names=('C','C#','D','D#','E','F','F#','G','G#','A','A#','B');
    return [map { my $midi=$root+$_; [$names[$midi%12].(int($midi/12)-1),$_] } 0..23];
}
sub midi {
    my ($self,$index,$root)=@_; $root=48 unless defined $root;
    die 'Step out of range' unless defined $index && $index =~ /^\d+$/ && $index<16;
    die 'Root out of range' unless $root =~ /^\d+$/ && $root<=103;
    return defined $self->{steps}[$index] ? $root+$self->{steps}[$index] : undef;
}
sub frequency { my ($self,$index,$root)=@_; my $note=$self->midi($index,$root); return defined $note ? 440*2**(($note-69)/12) : undef; }
sub label {
    my ($self,$index,$root)=@_; my $note=$self->midi($index,$root);
    return '--' unless defined $note;
    my @names=('C','C#','D','D#','E','F','F#','G','G#','A','A#','B');
    return $names[$note%12].(int($note/12)-1);
}
1;
