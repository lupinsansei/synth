use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use Test::More;
use File::Temp qw(tempdir);
use Audio::Wav;
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import {no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}}
use Tk;
use VoiceSample::Tk;
use Synth;
use Patch;
use Voice;
my $decoder=eval {SampleImport->ffmpeg};
plan skip_all=>'Optional FFmpeg not installed (CI installs it)' unless $decoder;
my $dir=tempdir(CLEANUP=>1);
my $input="$dir/fictional 48k stereo.wav";
my $writer=Audio::Wav->new->write($input,{bits_sample=>16,sample_rate=>48000,channels=>2});
$writer->write(int(8000*sin($_*0.02)),int(6000*sin($_*0.04))) for 0..4799;$writer->finish;
my $window=MainWindow->new;
my $voice=Voice->new(volume_multiplier=>0.1);my $patch=Patch->new(length=>0.02,voices=>[$voice]);
my $synth=Synth->new(Patches=>{fixture=>$patch},samplerate=>44100);
$synth->render_patch_as_middle_c($patch);my $original=$patch->rendered_wave;
my ($chosen,$destination,$fail,$renders,$before,@errors);
my $consent=0;
my $ui=VoiceSample::Tk->new(parent=>$window,voice=>$voice,patch=>$patch,synth=>sub{$synth},
 choose_open=>sub{$chosen},confirm_convert=>sub{is_deeply([@_],[48000,44100],'prompt describes source and bank rate');return $consent},choose_save=>sub{$destination},before=>sub{$before++},
 render=>sub{$renders++;$synth->render_patch_as_middle_c($patch);die 'Fictional render failure' if $fail;},error=>sub{push @errors,$_[0]});
$ui->widget->pack;$window->update;
$chosen=$input;$destination="$dir/not-created.wav";
$ui->{menu}->cget('-menu')->invoke('file');
is($voice->wave,'sine','declining Convert a copy keeps original waveform');
ok(!-e $destination,'decline creates no file');
$consent=1;$destination=undef;
$ui->{menu}->cget('-menu')->invoke('file');
is($voice->wave,'sine','cancel converted-WAV save keeps generated waveform');
is($renders||0,0,'cancel never renders');is($before||0,0,'cancel leaves transport untouched');
is($patch->rendered_wave,$original,'cancel preserves PCM');
{
 local $ENV{SYNTH_FFMPEG}="$dir/missing.exe";$destination="$dir/missing-output.wav";
 ok(!$ui->choose,'missing decoder handled by real chooser');
 like($errors[-1],qr/SYNTH_FFMPEG/,'chooser explains how to configure decoder');
 ok(!-e $destination,'missing decoder leaves no conversion');
 is($voice->wave,'sine','missing decoder keeps original waveform');
}
{
    no warnings qw(redefine once);
    local *SampleImport::wav_to_wav=sub{die "Fictional conversion failure\n"};
    $destination="$dir/conversion-failure.wav";
    ok(!$ui->choose,'converter failure handled by chooser');
    is($voice->wave,'sine','converter failure keeps generated waveform');
    is($patch->rendered_wave,$original,'converter failure preserves PCM');
    ok(!-e $destination,'converter failure publishes no copy');
}
$destination="$dir/converted stereo.wav";
ok($ui->choose,'real chooser converts WAV');
is($voice->file,$destination,'voice references durable WAV, not original WAV or temporary file');
ok(-f $destination,'converted WAV retained');
isnt(join(',',@{$patch->rendered_sample->[0]}),join(',',@{$patch->rendered_sample->[1]}),'stereo channels remain separate');
ok((grep {$_!=0} @{$patch->rendered_sample->[1]}),'imported WAV audible on right');
my $good=$patch->rendered_wave;my $good_path=$voice->file;
$destination="$dir/render-failure.wav";$fail=1;
ok(!$ui->choose,'render failure reported');$fail=0;
is($voice->file,$good_path,'render failure keeps previous reference');
is($patch->rendered_wave,$good,'render failure keeps previous PCM');
ok(!-e $destination,'render failure removes only its own conversion');
$destination=$good_path;
ok(!$ui->choose,'existing destination refused');
ok(-f $good_path,'existing WAV preserved');
is($patch->rendered_wave,$good,'overwrite refusal preserves sound');
ok($ui->{manager}->can_undo($patch),'conversion participates in shared Undo');
$ui->{manager}->undo($patch,preview=>sub{$synth->render_patch_as_middle_c($patch)});
is($patch->voices->[0]->wave,'sine','Undo restores generated voice');
is($patch->rendered_wave,$original,'Undo restores previous sound');
ok(-f $good_path,'Undo does not delete durable converted file');
is_deeply($synth->Channels,[],'import UI never starts playback');
# Exercise the actual modal controls without showing audio or real user files.
{
    no warnings qw(redefine once);
    my $show=Tk::Dialog->can('Show');
    for my $choice ('Cancel','Convert a copy') {
        local $ui->{confirm_convert};
        local *Tk::Dialog::Show=sub {
            my $dialog=shift;
            is($dialog->{'default_button'}->cget('-text'),'Cancel','dialog default never authorises conversion');
            $dialog->after(20,sub{$dialog->Subwidget("B_$choice")->invoke});
            return $show->($dialog,@_);
        };
        is($ui->_confirm_conversion(48000,44100)?1:0,$choice eq 'Cancel'?0:1,'real conversion dialog returns explicit choice');
    }
}
$window->destroy;
done_testing;
