use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use MiniSequencer::Tk;
{
    package GateFrame;
    sub after {
        my ($self,$ms,$callback)=@_;
        die 'Expected positive millisecond delay' unless $ms>=1 && $ms==int($ms);
        my $id=++$self->{serial};
        $self->{timers}{$id}=[$self->{clock}{now}+$ms/1000,$callback];return $id;
    }
    sub afterCancel { delete $_[0]{timers}{$_[1]} }
    sub fire {
        my ($self,$id,$late)=@_;$late//=0;
        ($id)=sort {$self->{timers}{$a}[0]<=>$self->{timers}{$b}[0] || $a<=>$b} keys %{$self->{timers}} unless defined $id;
        my $timer=delete $self->{timers}{$id} or die 'No pending timer';
        $self->{clock}{now}=$timer->[0] if $self->{clock}{now}<$timer->[0];
        $self->{clock}{now}+=$late;$timer->[1]->();
    }
    package GateSequencer;
    our @ISA=('MiniSequencer::Tk');
    sub refresh { $_[0]{test_clock}{now}+=$_[0]{test_clock}{refresh_cost} }
}
no warnings 'redefine';
local *Tk::Exists=sub { $_[0]{alive} };
sub harness {
    my (%args)=@_;
    my $clock={now=>0,refresh_cost=>$args{refresh_cost}//0.003};
    my $frame=bless {clock=>$clock,timers=>{},serial=>0,alive=>1},'GateFrame';
    my (@onsets,@releases);my $active=0;
    my $seq=bless {model=>MiniSequencer->new(rng=>sub{0.9}),widget=>$frame,
        clock=>sub{$clock->{now}},test_clock=>$clock,octave=>3,
        tempo=>$args{tempo}//120,swing=>$args{swing}//'Straight',gate=>$args{gate}//100,token=>0,running=>0,
        play=>sub{push @onsets,$clock->{now};$active=1;$clock->{now}+=$args{play_cost}//0},
        stop=>sub{die 'Fixture release failure' if $clock->{fail_stop};push @releases,$clock->{now} if $active;$active=0}},'GateSequencer';
    return ($seq,$frame,$clock,\@onsets,\@releases);
}

for my $swing ('Straight','Light','Triplet') {
 for my $tempo (40,120,240) {
    my ($seq,$frame,$clock,$notes,$ends)=harness(swing=>$swing,tempo=>$tempo,gate=>10,refresh_cost=>0);
    my (@kicks,$drum_stops);
    @{$seq}{qw(drums kick_volume kick_punch kick_decay)}=(1,35,60,180);
    $seq->{kick}=sub{push @kicks,[$clock->{now},@_]};
    $seq->{stop_kick}=sub{$drum_stops++};
    $seq->{model}{steps}=[(undef)x16]; # A kick must not require a melody note.
    $seq->start;
    $frame->fire while @kicks<9;
    my $error=0;
    for my $i (0..8) {my $e=abs($kicks[$i][0]-$kicks[0][0]-$i*60/$tempo);$error=$e if $e>$error;}
    cmp_ok($error,'<',0.0011,"$swing $tempo BPM: quarter-note kicks across two bars, even on rests");
    is_deeply([@{$kicks[0]}[1..3]],[35,60,180],'settings passed to independent drum player');
    is(scalar @$notes,0,'drums do not create melody notes for rests');
    my $old=$frame->{timers}{$seq->{timer}}[1];
    $seq->stop;is(scalar keys %{$frame->{timers}},0,'Stop leaves no pending timers');
    cmp_ok($drum_stops,'>=',2,'Stop releases accompaniment separately');
    my $count=@kicks;$old->();is(scalar @kicks,$count,'stale tick cannot restart drums after Stop');
    $seq->start;is(scalar @kicks,$count+1,'restart begins on a downbeat');
    $seq->randomise;is(scalar @kicks,$count+2,'Randomise replaces loop with exactly one downbeat');
    is(scalar keys %{$frame->{timers}},2,'one onset and melody gate, no competing drum clock');
    $seq->stop;
 }
}
my ($s,$f,$c,$n,$r)=harness(gate=>10,refresh_cost=>0);
my (@kicks,$stops);
@{$s}{qw(drums kick_volume kick_punch kick_decay)}=(1,35,60,180);
$s->{kick}=sub {push @kicks,$c->{now}};
$s->{stop_kick}=sub {$stops++};
$s->start;
my $count=$stops;$f->fire($s->{gate_timer});is($stops,$count,'melody gate never releases kick tail');
$s->{drums}=0; $f->fire while $s->{current}<8;
is(scalar @kicks,1,'disabled drums do not trigger additional hits');
$s->{drums}=1; $f->fire while @kicks<2;
is($s->{current}%4,0,'live enable waits for next beat, not a new clock');
# Stalls rebase the shared transport without a catch-up drum burst.
my $before=@kicks;$f->fire($s->{timer},3);
cmp_ok(scalar(@kicks)-$before,'<=',1,'long stall never emits a burst of missed beats');
$s->stop;
$s->{kick}=sub{die "Fictional kick failure"};$s->start;
ok(!$s->{running} && !keys %{$f->{timers}},'kick playback failure cancels all transport timers');
like($s->{status},qr/Fictional kick failure/,'kick error visible');
$s->{kick}=sub{};$s->{prepare_kick}=sub{die "Invalid kick settings"};$s->start;
ok(!$s->{running} && !keys %{$f->{timers}},'preparation failure cannot start clock');
like($s->{status},qr/Invalid kick settings/,'preparation error visible');
$s->{prepare_kick}=sub{};$s->{stop}=sub{die 'Melody stop failed'};
$before=$stops;eval{$s->stop};is($stops,$before+1,'drums still release if melody release fails');
# Manual rhythm is independent of melody state and clock ownership.
for my $swing ('Straight','Light','Triplet') {
    my ($seq,$frame,$clock,$notes)=harness(swing=>$swing,refresh_cost=>0);
    my @hits;
    $seq->{drums}=1;
    $seq->{kick}=sub{push @hits,[$seq->{current},$clock->{now}]};
    $seq->{model}{steps}=[(undef)x16];
    $seq->{model}->kick_step($_,0) for 0..15;
    $seq->{model}->kick_step($_,1) for (1,7,14);
    $seq->start;
    my ($token,$timer,$deadline)=@{$seq}{qw(token timer next_step_at)};
    $seq->{model}->kick_step(2,1); # Live edit before the next onset.
    is_deeply([@{$seq}{qw(token timer next_step_at)}],[$token,$timer,$deadline],'live kick edit preserves transport');
    $frame->fire($seq->{timer}) for 1..15;
    is_deeply([map {$_->[0]} @hits],[1,2,7,14],"$swing: programmed hits follow shared grid including rests");
    my $ratio=$swing eq 'Straight'?0.5:$swing eq 'Light'?0.6:2/3;
    cmp_ok(abs($hits[0][1]-0.25*$ratio),'<',0.0011,'offbeat follows swing');
    is(scalar @$notes,0,'kick pattern never changes melody rests');
    my $stale=$frame->{timers}{$seq->{timer}}[1];
    $seq->stop;my $n=@hits;$stale->();is(scalar @hits,$n,'stale callback after Stop/Panic cannot emit hit');
    is(scalar keys %{$frame->{timers}},0,'all scheduled work cleared');
    my $pattern=[map{$seq->{model}->kick_step($_)}0..15];
    $seq->{model}->randomise;
    is_deeply([map{$seq->{model}->kick_step($_)}0..15],$pattern,'melody randomisation retains drum rhythm');
    my $melody=$seq->{model}->steps;
    $seq->{model}->reset_kick;
    is_deeply([map{$seq->{model}->kick_step($_)}0..15],[map{$_%4==0?1:0}0..15],'preset restores four on floor');
    is_deeply($seq->{model}->steps,$melody,'reset leaves melody untouched');
    for my $bad (-1,16,'1x',undef) {ok(!eval{$seq->{model}->kick_step($bad,1);1},'invalid step rejected')}
    for my $bad (-1,2,'yes',undef) {ok(!eval{$seq->{model}->kick_step(0,$bad);1},'invalid hit rejected')}
}
done_testing;
