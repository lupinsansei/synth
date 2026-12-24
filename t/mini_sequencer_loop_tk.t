use strict;use warnings;use Test::More;use FindBin;use lib "$FindBin::Bin/../lib";
use Tk;use MiniSequencer::Tk;use Storable qw(dclone);
my $window=MainWindow->new;my(@played,$stops);my $seq=MiniSequencer::Tk->new(parent=>$window,rng=>sub{.9},play=>sub{push@played,[@_]},stop=>sub{$stops++});
$seq->widget->pack;$window->update;
is($seq->_loop_length,16,'fresh session uses full sixteen steps');ok($seq->{loop_menu}->ismapped,'actual loop selector visible');
$seq->{model}->set_pitch(15,7);$seq->{model}->accent(15,1);$seq->{model}->kick_step(15,1);$seq->{model}->toggle(14);$seq->refresh;
my $saved=dclone({map{$_=>$seq->{model}{$_}}qw(steps accents kick_steps muted_notes)});
my $normal=$seq->{buttons}[15]->cget('-foreground');
$seq->{loop_menu}->menu->invoke('4*');$window->update;
is($seq->_loop_length,4,'actual menu applies while stopped');is($seq->{loop_choice},4,'choice matches active length');
is(scalar @played,0,'selector does not audition notes');
for my $i(0..15) {
 is($seq->{buttons}[$i]->cget('-foreground'),$i<4?$normal:'#777777','active range clear and unused steps dim');
 is($seq->{buttons}[$i]->cget('-state'),'normal','unused steps remain editable');
}
for my $widget($seq->{pitch_pickers}[15],$seq->{kick_buttons}[15],$seq->{accent_buttons}[15]) {is($widget->cget('-foreground'),'#777777','inactive pitch/kick/accent also dim');}
is_deeply({map{$_=>$seq->{model}{$_}}qw(steps accents kick_steps muted_notes)},$saved,'shrinking changes no pattern data');
$seq->{loop_menu}->menu->invoke('16*');$window->update;
is($seq->{buttons}[15]->cget('-foreground'),$normal,'restoring length restores normal style');is($seq->{pitch_labels}[15],'G3','hidden notes retained');
is($seq->{model}->accent(15),1,'hidden accent retained');is($seq->{model}->kick_step(15),1,'hidden kick retained');ok(!defined$seq->{model}->steps->[14],'hidden rest retained');
$seq->{loop_menu}->menu->invoke('4*');$seq->start;$window->afterCancel($seq->{timer});
my($timer,$token,$deadline)=@{$seq}{qw(timer token next_step_at)};
$seq->{loop_menu}->menu->invoke('8*');
is($seq->_loop_length,4,'live menu waits for boundary');is($seq->{loop_choice},8,'requested length visible');is($seq->{loop_notice},'(next loop)','pending notice visible');
is($seq->{timer},$timer,'live length selection keeps timer');is($seq->{token},$token,'live length selection keeps generation');is($seq->{next_step_at},$deadline,'live selection preserves deadline');
is($seq->{buttons}[7]->cget('-foreground'),'#777777','pending expansion does not imply active steps yet');
# The playhead refresh must clear step 4 rather than step 16 after a short wrap.
$seq->{current}=3;$seq->refresh(1);$seq->{current}=0;$seq->refresh(1);
is($seq->{buttons}[3]->cget('-relief'),'raised','short wrap clears previous fourth-step highlight');
is($seq->{buttons}[0]->cget('-relief'),'sunken','short wrap highlights first step');
is(scalar(grep{$_->cget('-relief') eq 'sunken'}@{$seq->{buttons}}),1,'only one active step is highlighted');
$seq->stop;
is($seq->_loop_length,8,'Stop settles chosen length');is($seq->{loop_notice},'','Stop clears pending notice');
is($seq->{buttons}[7]->cget('-foreground'),$normal,'Stop updates newly active steps');
is(scalar(grep{$_->cget('-relief') eq 'sunken'}@{$seq->{buttons}}),0,'Stop clears playhead');
$seq->randomise;is($seq->_loop_length,8,'Randomise and Play retains session loop choice');
is(scalar@{$seq->{model}->steps},16,'Randomise still prepares all sixteen stored steps');$seq->stop;
my $other=MiniSequencer::Tk->new(parent=>$window,play=>sub{},stop=>sub{});is($other->_loop_length,16,'new session does not inherit runtime choice');
$other->widget->destroy;$window->destroy;done_testing;
