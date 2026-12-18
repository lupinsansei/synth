use strict;use warnings;use Test::More;use FindBin;
use lib "$FindBin::Bin/..","$FindBin::Bin/../lib";
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import{no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}}
use Tk;use Synth;use Voice;use Patch;use VoiceSample::Tk;use FMPatchExplorer;
my$window=MainWindow->new;my$v=Voice->new(volume_multiplier=>.2);my$p=Patch->new(name=>'Synthetic waveform control',length=>.005,voices=>[$v]);my$s=Synth->new(samplerate=>8000,Patches=>{fixture=>$p});$s->render_patch_as_middle_c($p);
my$m=FMPatchExplorer->new;my($renders,$stops,$fail,@errors)=(0,0,0);
my$ui=VoiceSample::Tk->new(parent=>$window,voice=>$v,patch=>$p,synth=>$s,manager=>sub{$m},before=>sub{++$stops},render=>sub{++$renders;$s->render_patch_as_middle_c($p);die 'Synthetic render failure' if$fail;},error=>sub{push@errors,$_[0]});
$ui->widget->pack;$window->update;
my$old=$p->rendered_wave;
$ui->{menu}->cget('-menu')->invoke('triangle');$window->update;
is($v->wave,'triangle','real menu selects Triangle');is($ui->{wave},'triangle','menu displays active waveform');ok(!$ui->{file_frame}->ismapped,'file controls hidden for triangle');is($stops,1,'waveform change stops transport once');is($renders,1,'one render');is($m->can_undo($p),1,'waveform change enables shared Undo');isnt($p->rendered_wave,$old,'triangle PCM changes');
my$triangle=$p->rendered_wave;$fail=1;$ui->{menu}->cget('-menu')->invoke('noise');$window->update;$fail=0;
is($v->wave,'triangle','failure restores triangle');is($ui->{wave},'triangle','failure resets menu');is($p->rendered_wave,$triangle,'failure restores exact PCM');is(scalar@errors,1,'failure reported once');is($m->can_undo($p),1,'failure adds no Undo');
$m->undo($p,preview=>sub{$s->render_patch_as_middle_c($p)});is($p->voices->[0]->wave,'sine','shared Undo restores old waveform');is($p->rendered_wave,$old,'Undo restores exact old PCM');
# A rebuilt panel resolves the manager supplied by the current bank.
$ui->widget->destroy;$v=$p->voices->[0];$m=FMPatchExplorer->new;
$ui=VoiceSample::Tk->new(parent=>$window,voice=>$v,patch=>$p,synth=>$s,manager=>sub{$m},render=>sub{$s->render_patch_as_middle_c($p)});$ui->widget->pack;
$ui->{menu}->cget('-menu')->invoke('triangle');$window->update;
is($m->can_undo($p),1,'current manager owns Triangle after replacement');is_deeply($s->Channels,[],'no audio devices opened');$window->destroy;done_testing;
