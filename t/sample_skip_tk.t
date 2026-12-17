use strict;use warnings;use Test::More;use FindBin;
use lib "$FindBin::Bin/..","$FindBin::Bin/../lib";
use Tk;use File::Temp qw(tempdir);use Audio::Wav;
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import{no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}}
use Synth;use Patch;use Voice;use VoiceSample::Tk;use FMPatchExplorer;
my $dir=tempdir(CLEANUP=>1);my $path="$dir/fictional-entry.wav";my $w=Audio::Wav->new->write($path,{bits_sample=>16,sample_rate=>8000,channels=>2});$w->write($_+100,-$_-500)for 0..127;$w->finish;
my $voice=Voice->new(wave=>'file',file=>$path);my $patch=Patch->new(name=>'Fictional control',length=>.002,voices=>[$voice]);my $synth=Synth->new(Patches=>{fixture=>$patch},samplerate=>8000);$synth->render_patch_as_middle_c($patch);
my ($renders,$before,$fail,@errors)=(0,0,0);my $manager=FMPatchExplorer->new;my $window=MainWindow->new;
my $ui=VoiceSample::Tk->new(parent=>$window,voice=>$voice,patch=>$patch,synth=>$synth,manager=>sub{$manager},
 before=>sub{$before++},render=>sub{$renders++;$synth->render_patch_as_middle_c($patch);die 'Synthetic render failure' if$fail;},error=>sub{push@errors,$_[0]});
$ui->widget->pack;$window->update;ok($ui->{skip_entry}->ismapped,'Skip ms entry visible for file voice');is($ui->{skip_ms},0,'Skip defaults zero');
sub enter {my($text)=@_;$ui->{skip_entry}->focusForce;$window->update;$ui->{skip_entry}->delete(0,'end');$ui->{skip_entry}->insert(0,$text);$ui->{skip_entry}->eventGenerate('<Return>');$window->update;}
enter('1.25');is($voice->skip_ms,1.25,'actual Return commits fractional milliseconds');is($renders,1,'one render per commit');is($before,1,'valid changed value stops transport once');is($manager->can_undo($patch),1,'shared manager gets Undo entry');
my $pcm=$patch->rendered_wave;my $cache=$patch->{rendered_cache};
enter('1.25');is($renders,1,'unchanged value does not render');is($before,1,'unchanged value does not stop transport');
for my $bad ('-1','NaN','bad','16','1e300') {
 enter($bad);is($voice->skip_ms,1.25,'invalid entry preserves model');is($ui->{skip_ms},1.25,'invalid entry resets visible value');is($patch->rendered_wave,$pcm,'invalid entry preserves PCM');
}
is($before,1,'invalid entries never stop transport');is(scalar@errors,5,'invalid entries each show one error');
$fail=1;enter('0.5');$fail=0;is($voice->skip_ms,1.25,'render failure restores model');is($patch->rendered_wave,$pcm,'render failure restores PCM');is_deeply($patch->{rendered_cache},$cache,'render failure restores cache');is($manager->can_undo($patch),1,'render failure adds no Undo');
# Resolving the manager at commit time avoids retaining an old bank's history.
$manager=FMPatchExplorer->new;enter('0.5');is($manager->can_undo($patch),1,'current manager callback used after replacement');
$ui->{skip_entry}->delete(0,'end');$ui->{skip_entry}->insert(0,'0.75');$ui->{reverse_button}->focusForce;$window->update;
is($voice->skip_ms,.75,'leaving entry commits the edit');
is_deeply($synth->Channels,[],'no audio devices used');$window->destroy;done_testing;
