use strict;use warnings;use Test::More;use FindBin;use lib "$FindBin::Bin/../lib";
use MiniSequencer::Tk;use Storable qw(dclone);
{
 package LoopTimers;
 sub after {my($s,$ms,$cb)=@_;die 'invalid timer' unless $ms>=1 && $ms==int($ms);my $id=++$s->{serial};$s->{timers}{$id}=[$s->{clock}{now}+$ms/1000,$cb];return $id;}
 sub afterCancel {delete $_[0]{timers}{$_[1]};}
 sub fire {my $s=shift;my($id)=sort {$s->{timers}{$a}[0]<=>$s->{timers}{$b}[0] || $a<=>$b} keys %{$s->{timers}};die 'no timer' unless defined$id;my $t=delete $s->{timers}{$id};$s->{clock}{now}=$t->[0];$t->[1]->();}
 package LoopSequencer;our @ISA=('MiniSequencer::Tk');sub refresh {}
}
no warnings 'redefine';local *Tk::Exists=sub{$_[0]{alive}};
sub harness {
 my($swing,$gate)=@_;my $clock={now=>0,played=>[],kicks=>[],stops=>0,kick_stops=>0};
 my $frame=bless{clock=>$clock,timers=>{},serial=>0,alive=>1},'LoopTimers';my $seq;
 $seq=bless{model=>MiniSequencer->new(rng=>sub{.9}),widget=>$frame,clock=>sub{$clock->{now}},octave=>3,
  tempo=>120,swing=>$swing//'Straight',gate=>$gate//100,token=>0,running=>0,drums=>1,
  play=>sub{push@{$clock->{played}},[$clock->{now},$seq->{current},$_[0],$seq->_loop_length]},
  kick=>sub{push@{$clock->{kicks}},[$clock->{now},$seq->{current}]},
  stop=>sub{$clock->{stops}++},stop_kick=>sub{$clock->{kick_stops}++}},'LoopSequencer';
 return($seq,$frame,$clock);
}
sub next_onset {my($frame,$clock)=@_;my $n=@{$clock->{played}};my $guard=0;$frame->fire while @{$clock->{played}}==$n && ++$guard<10;die 'no onset' if @{$clock->{played}}==$n;}
for my $swing ('Straight','Light','Triplet') {
 my($s,$f,$c)=harness($swing,50);my $before=dclone({map{$_=>$s->{model}{$_}}grep{$_ ne 'rng'}keys%{$s->{model}}});$s->start;
 is($s->_loop_length,16,'default loop remains sixteen');
 next_onset($f,$c)for 1..2;$s->set_loop_length(4);
 is($s->_loop_length,16,'mid-loop shortening leaves active length');is($s->{loop_notice},'(next loop)','pending change explained');
 next_onset($f,$c)for 1..14;
 is_deeply([map{$_->[1]}@{$c->{played}}],[0..15,0],"$swing finishes old loop before shortening");
 is($s->_loop_length,4,'new length applied at step zero');is($s->{loop_notice},'','notice clears at boundary');
 next_onset($f,$c)for 1..8;
 is_deeply([map{$_->[1]}@{$c->{played}}[16..24]],[0..3,0..3,0],'short loop wraps both tracks');
 my @expected_kicks=map{[$_->[0],$_->[1]]}grep{$s->{model}->kick_step($_->[1])}@{$c->{played}};
 is_deeply($c->{kicks},\@expected_kicks,'kick uses exactly the same loop index and deadlines');
 my %share=(Straight=>.5,Light=>.6,Triplet=>2/3);
 for my $i(1..$#{$c->{played}}) {my $expected=.25*($c->{played}[$i-1][1]%2?1-$share{$swing}:$share{$swing});
  cmp_ok(abs($c->{played}[$i][0]-$c->{played}[$i-1][0]-$expected),'<',.00101,'swing pair timing preserved across boundary');}
 $s->set_loop_length(8);next_onset($f,$c)for 1..4;
 is($s->_loop_length,8,'lengthening waits for old four-step boundary');
 my $start=$#{$c->{played}};next_onset($f,$c)for 1..8;
 is_deeply([map{$_->[1]}@{$c->{played}}[$start..$#{$c->{played}}]],[0..7,0],'eight-step loop covers retained steps');
 $s->set_loop_length(16);next_onset($f,$c)for 1..8;
 is($s->_loop_length,16,'sixteen restored at eight-step boundary');
 $start=$#{$c->{played}};next_onset($f,$c)for 1..16;
 is_deeply([map{$_->[1]}@{$c->{played}}[$start..$#{$c->{played}}]],[0..15,0],'all retained steps playable again');
 is_deeply({map{$_=>$s->{model}{$_}}grep{$_ ne 'rng'}keys%{$s->{model}}},$before,'length changes preserve notes, muted notes, accents and kick settings');
 $s->stop;
}
my($s,$f,$c)=harness();$s->start;
$s->set_loop_length(4);$s->set_loop_length(8);$s->set_loop_length(16);
ok(!exists$s->{pending_loop_length},'reselecting active length cancels pending change');
is(scalar keys %{$f->{timers}},1,'length edits never add/reset timers');
for my $bad (0,3,5,32,'4.0','NaN',undef,[],{}) {ok(!$s->set_loop_length($bad),'invalid length rejected');is($s->_loop_length,16,'invalid length leaves active loop');is($s->{loop_choice},16,'invalid selection restores UI choice');}
$s->set_loop_length(4);my @stale=map{$_->[1]}values%{$f->{timers}};$s->stop;
is($s->_loop_length,4,'Stop settles queued length while stopped');is(scalar keys %{$f->{timers}},0,'Stop cancels onset timers');
my $count=@{$c->{played}};$_->()for@stale;is(scalar@{$c->{played}},$count,'stale callbacks cannot restart after Stop');
$s->start;is($s->{current},0,'Play starts chosen loop at zero');next_onset($f,$c)for 1..4;is($s->{current},0,'Play retains chosen length');
$s->set_loop_length(8);$s->set_key('D');$s->set_pitch(0,7);next_onset($f,$c)for 1..4;
is($s->_loop_length,8,'length and note/key changes share boundary');is($s->{key_offset},2,'key applied at boundary');is($s->{model}->steps->[0],7,'queued pitch applied at boundary');
$s->{tempo}=240;next_onset($f,$c);my $t=$c->{played}[-1][0];next_onset($f,$c);
cmp_ok(abs($c->{played}[-1][0]-$t-.0625),'<',.00101,'tempo edits work inside short loops');
$s->stop;
my($g,$gf,$gc)=harness('Triplet',50);$g->set_loop_length(4);$g->start;$g->set_loop_length(8);
my @callbacks=map{$_->[1]}values%{$gf->{timers}};
$g->stop;is(scalar keys%{$gf->{timers}},0,'Stop cancels gate and onset timers with pending length');
is($g->_loop_length,8,'stopped pending eight-step choice retained');my $stops=$gc->{stops};$_->()for@callbacks;
is($gc->{stops},$stops,'stale gate callback cannot release another voice');ok($gc->{kick_stops}>0,'Stop releases kick ownership');
my($r,$rf,$rc)=harness();
$r->{model}->toggle($_)for 0..15;
$r->{model}->kick_step($_,$_==2 || $_==7 ? 1 : 0)for 0..15;
$r->set_loop_length(4);$r->start;$rf->fire for 1..11;
is(scalar@{$rc->{played}},0,'all-rest melody never triggers a note');
is_deeply([map{$_->[1]}@{$rc->{kicks}}],[2,2,2],'kick-only loop follows short length and retains excluded kick');
$r->set_loop_length(8);$rf->fire for 1..8;
ok(scalar(grep{$_->[1]==7}@{$rc->{kicks}}),'restoring length brings retained kick back');$r->stop;
done_testing;
