use strict;use warnings;use Test::More;use FindBin;
use lib "$FindBin::Bin/..","$FindBin::Bin/../lib";
use File::Temp qw(tempdir);use Audio::Wav;
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import{no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}}
use Tk;use Voice;use Patch;use Synth;use FMPatchExplorer;use VoiceSample::Tk;
my $dir=tempdir(CLEANUP=>1);my $path="$dir/fictional-tuning.wav";
my $w=Audio::Wav->new->write($path,{bits_sample=>16,sample_rate=>8000,channels=>2});
$w->write($_+100,-$_-500)for 0..799;$w->finish;
my $voice=Voice->new(wave=>'file',file=>$path);my $patch=Patch->new(name=>'Fictional control',length=>.02,voices=>[$voice]);
my $synth=Synth->new(Patches=>{fixture=>$patch},samplerate=>8000);$synth->render_patch_as_middle_c($patch);
my ($renders,$before,$fail,@errors)=(0,0,0);my $manager=FMPatchExplorer->new;my $window=MainWindow->new;
my $ui=VoiceSample::Tk->new(parent=>$window,voice=>$voice,patch=>$patch,synth=>$synth,manager=>sub{$manager},
 before=>sub{$before++},render=>sub{$renders++;$synth->render_patch_as_middle_c($patch);die 'Synthetic render failure' if$fail;},error=>sub{push@errors,$_[0]});
$ui->widget->pack;$window->update;
ok($ui->{tuning_open}->ismapped,'Tune entry point visible for file voice');
sub dialog {
 my ($note,$enabled,$answer)=@_;
 $window->after(50,sub {
  my $d=$ui->{tuning_dialog};ok(Tk::Exists($d),'real modal dialog opened');
  is($ui->{root_entry}->get,Voice::sample_note_name($ui->{voice}->sample_root_note),'dialog starts from current original note');
  $ui->{root_entry}->delete(0,'end');$ui->{root_entry}->insert(0,$note);
  $ui->{tuning_button}->invoke if $ui->{sample_tuning}!=$enabled;
  $window->update;
  ok($ui->{root_entry}->ismapped && $ui->{root_entry}->rootx>=0 && $ui->{root_entry}->rootx+$ui->{root_entry}->width<=$window->screenwidth,'original-note entry fits screen at current DPI');
  $d->Subwidget('B_'.$answer)->invoke;
 });
 $ui->{tuning_open}->invoke;$window->update;
 ok(!exists($ui->{tuning_dialog}),'dialog destroyed after decision');
}
my $legacy=$patch->rendered_wave;
dialog('A4',1,'Cancel');is($voice->sample_tuning,0,'cancel leaves tuning disabled');is($voice->sample_root_note,48,'cancel preserves original note');is($renders,0,'cancel renders nothing');is($before,0,'cancel does not stop transport');
dialog('A4',1,'Apply');is($voice->sample_tuning,1,'actual Apply enables tuning');is($voice->sample_root_note,69,'actual Apply saves parsed A4');is($renders,1,'one render per commit');is($before,1,'one transport stop');is($manager->can_undo($patch),1,'shared history contains edit');isnt($patch->rendered_wave,$legacy,'tuning changes sound');
my $good=$patch->rendered_wave;my $cache=$patch->{rendered_cache};
dialog('A4',1,'Apply');is($renders,1,'unchanged settings do not render');is($before,1,'unchanged settings do not stop transport');
for my $bad ('H3','A10','C-2','G#9','440') {dialog($bad,1,'Apply');is($voice->sample_root_note,69,'invalid original note keeps model');is($patch->rendered_wave,$good,'invalid original note keeps PCM');}
is(scalar@errors,5,'one visible error per invalid entry');is($before,1,'invalid values do not stop transport');
$fail=1;dialog('C3',0,'Apply');$fail=0;
is($voice->sample_tuning,1,'render failure restores enable');is($voice->sample_root_note,69,'render failure restores note');is($patch->rendered_wave,$good,'render failure restores PCM');is_deeply($patch->{rendered_cache},$cache,'render failure restores cache');is($manager->can_undo($patch),1,'failed preview adds no Undo');
$manager=FMPatchExplorer->new;dialog('A3',1,'Apply');is($manager->can_undo($patch),1,'manager callback resolves current bank history');
$manager->undo($patch,preview=>sub{$synth->render_patch_as_middle_c($patch)});$ui->{voice}=$patch->voices->[0];$ui->refresh;
is($ui->{root_note},'A4','Undo refresh shows restored original note');
is_deeply($synth->Channels,[],'no audio device allocated');is_deeply($synth->Keys,{},'no notes played');
$window->destroy;done_testing;
