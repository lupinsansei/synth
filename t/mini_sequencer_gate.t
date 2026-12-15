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
for my $mode (['Straight',0.5],['Light',0.6],['Triplet',2/3]) {
 for my $gate (10,50,90,100) {
    my ($seq,$frame,$clock,$onsets,$releases)=harness(swing=>$mode->[0],gate=>$gate,tempo=>137,play_cost=>0.002);
    $seq->{accents_enabled}=1;
    $seq->{model}->accent($_,1) for (0,3,7,12);
    my $pattern=$seq->{model}->steps;
    $seq->start;
    my $base=60/(137*4);
    if ($gate==100) {is(scalar keys %{$frame->{timers}},1,'100% uses only the original onset timer');}
    else {is(scalar keys %{$frame->{timers}},2,'short gate has independent release and onset timers');}
    $frame->fire while @$onsets<33;
    my ($worst_onset,$worst_gate)=(0,0);
    for my $i (0..31) {
        my $expected=int($i/2)*2*$base+($i%2 ? 2*$base*$mode->[1] : 0);
        my $error=abs($onsets->[$i]-$onsets->[0]-$expected);
        $worst_onset=$error if $error>$worst_onset;
        my $duration=2*$base*($i%2 ? 1-$mode->[1] : $mode->[1])*$gate/100;
        $error=abs($releases->[$i]-$onsets->[$i]-$duration);
        $worst_gate=$error if $error>$worst_gate;
    }
    cmp_ok($worst_onset,'<',0.00101,"$mode->[0] / $gate% leaves two bars' onset deadlines unchanged");
    cmp_ok($worst_gate,'<',0.00201,"$mode->[0] / $gate% follows each swung interval");
    is_deeply($seq->{model}->steps,$pattern,'gate never changes pitches');
    $seq->stop;is(scalar keys %{$frame->{timers}},0,'Stop cancels both timers');
 }
}
for my $bpm (40,240) {
 my ($s,$f,$c,$notes,$ends)=harness(gate=>10,tempo=>$bpm,swing=>'Triplet',refresh_cost=>0);
 $s->start;$f->fire while @$notes<3;
 my $base=60/($bpm*4);
 cmp_ok(abs($ends->[0]-$notes->[0]-2*$base*(2/3)*0.1),'<',0.00101,"10% long gate at $bpm BPM");
 cmp_ok(abs($ends->[1]-$notes->[1]-2*$base*(1/3)*0.1),'<',0.00101,"10% short gate at $bpm BPM");
 $s->stop;
}
my ($seq,$frame,$clock,$onsets,$releases)=harness(gate=>50,refresh_cost=>0);
$seq->start;
my $old_gate=$frame->{timers}{$seq->{gate_timer}}[1];
# Deliberately deliver the onset first, then the old release callback.
$frame->fire($seq->{timer});
my $count=@$releases;
$old_gate->();is(scalar @$releases,$count,'late old-step gate cannot release new note');
my $stale=$frame->{timers}{$seq->{gate_timer}}[1];
$seq->stop;$seq->start;$count=@$releases;
$stale->();is(scalar @$releases,$count,'cancelled release cannot stop restarted note');
is(scalar keys %{$frame->{timers}},2,'stale callback cannot alter new timers');
$seq->{gate}=10;
$frame->fire($seq->{gate_timer});
cmp_ok(abs($releases->[-1]-$onsets->[-1]-0.0625),'<',0.00101,'live gate edit leaves current release unchanged');
$frame->fire($seq->{timer});$frame->fire($seq->{gate_timer});
cmp_ok(abs($releases->[-1]-$onsets->[-1]-0.0125),'<',0.00101,'next note uses edited gate');
$seq->stop;
$seq->{model}{steps}[0]=undef;$seq->start;
ok(!exists $seq->{gate_timer},'rest creates no release timer');
$seq->stop;
for my $bad (9,101,'bad','50.5','') {
 $seq->{gate}=$bad;$seq->start;
 ok(!$seq->{running} && !keys %{$frame->{timers}},'invalid typed gate cannot start timers');
 like($seq->{status},qr/10 to 100/,'invalid gate explains valid range');
}
$seq->{gate}=50;$seq->{model}{steps}[0]=0;$seq->start;
$seq->{gate}=101;$frame->fire($seq->{timer});
ok(!$seq->{running} && !keys %{$frame->{timers}},'invalid live gate stops and cancels pending release');
my ($slow,$sf,$sc,$sn,$sr)=harness(gate=>10,play_cost=>0.03,refresh_cost=>0.03);
$slow->start;
is(scalar @$sr,1,'over-budget callback releases immediately when short gate elapsed');
is(scalar keys %{$sf->{timers}},1,'overdue gate adds no catch-up timer');
cmp_ok($slow->{next_step_at}-$sn->[0],'==',0.125,'overdue gate does not move next onset');
$slow->stop;
my ($broken,$bf,$bc)=harness(gate=>50);
$broken->start;$bc->{fail_stop}=1;$bf->fire($broken->{gate_timer});
ok(!$broken->{running} && !keys %{$bf->{timers}},'gate release failure cancels transport and both timers');
like($broken->{status},qr/Fixture release failure/,'gate release error remains visible');
$bc->{fail_stop}=0;$broken->stop;
done_testing;
