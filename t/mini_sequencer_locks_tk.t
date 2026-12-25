use strict;use warnings;use Test::More;use FindBin;use lib "$FindBin::Bin/../lib";
use Tk;use MiniSequencer::Tk;
my $w=MainWindow->new;my(@played,$stops);my $s=MiniSequencer::Tk->new(parent=>$w,rng=>sub{.9},play=>sub{push@played,[@_]},stop=>sub{$stops++});$s->widget->pack;$w->update;
is(scalar@{$s->{lock_buttons}},16,'one compact lock control per step');
for my $i(0..15){ok($s->{lock_buttons}[$i]->ismapped,'lock control mapped');is($s->{lock_values}[$i],0,'lock control defaults off');}
$s->{lock_buttons}[1]->invoke;is($s->{model}->lock(1),1,'actual checkbox locks model');
$s->{model}->set_pitch(4,7);$s->{model}->toggle(4);$s->{model}->accent(4,1);$s->{lock_buttons}[4]->invoke;
$s->{model}->set_pitch(8,10);$s->{model}->toggle(8);$s->{model}->accent(8,1);$s->{lock_buttons}[8]->invoke;
$s->{model}->kick_step(15,1);my $kicks=[map{$s->{model}->kick_step($_)}0..15];
$s->set_loop_length(4);$s->start;
$s->set_pitch(1,6);$s->{model}->accent(1,1);
$s->set_pitch(2,23);$s->set_pitch(4,5);$s->toggle_step(4);
$s->{model}{rng}=sub{0};$s->{randomise}->invoke;$w->update;
is($s->{model}->steps->[1],6,'locked queued pitch survives Randomise and applies on restart');is($s->{model}->accent(1),1,'locked queued pitch retains accent');
ok(!defined$s->{model}->steps->[4],'locked queued muted edit remains a rest');is($s->{model}{muted_notes}{4},5,'locked queued muted pitch retained');is($s->{model}->accent(4),1,'locked rest keeps accent');
ok(!defined$s->{model}->steps->[8],'locked inactive anchor rest stays silent');is($s->{model}{muted_notes}{8},10,'inactive remembered pitch retained');
ok(!defined$s->{model}->steps->[2],'unlocked queued edit discarded rather than overwriting fresh generation');
ok(!exists$s->{pitch_edits}{2},'no stale unlocked edit remains queued');
is_deeply([map{$s->{model}->kick_step($_)}0..15],$kicks,'Randomise leaves custom kick pattern intact');
is($s->_loop_length,4,'Randomise retains short loop choice');ok($s->{running},'Randomise and Play still starts transport');
$s->stop;$s->toggle_step(4);is($s->{model}->steps->[4],5,'locked muted pitch can still be restored manually');
for my $i(0..15){$s->{lock_buttons}[$i]->invoke unless $s->{model}->lock($i);}
my $steps=$s->{model}->steps;$s->{model}{rng}=sub{die 'Unexpected RNG'};$s->{randomise}->invoke;$w->update;
is_deeply($s->{model}->steps,$steps,'all-locked Randomise preserves all notes/rests');ok($s->{running},'all-locked pattern can still play');
$s->stop;
for my $i(0..15){is($s->{lock_values}[$i],1,'Stop/refresh retain session locks');}
my $other=MiniSequencer::Tk->new(parent=>$w,play=>sub{},stop=>sub{});is($other->{model}->lock(1),0,'new sequencer starts unlocked');$other->widget->destroy;
$w->destroy;done_testing;
