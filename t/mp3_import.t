use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use Test::More;
use File::Temp qw(tempdir);
use Audio::Wav;
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import {no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}}
use SampleImport;
use Synth;
use Patch;
use Voice;
use PatchBank;
my $dir=tempdir(CLEANUP=>1);
my $synth=Synth->new(samplerate=>16000,Patches=>{});
{
 local $ENV{SYNTH_FFMPEG}="$dir/missing decoder.exe";
 ok(!eval {SampleImport->ffmpeg;1},'configured missing decoder gives an error');
 like($@,qr/SYNTH_FFMPEG/,'error explains Windows executable path');
}
my $decoder=eval {SampleImport->ffmpeg};
unless ($decoder) {note('FFmpeg unavailable: optional conversion checks skipped; CI installs FFmpeg');done_testing;exit;}
my $source_wav="$dir/fictional stereo.wav";
my $writer=Audio::Wav->new->write($source_wav,{bits_sample=>16,sample_rate=>8000,channels=>2});
$writer->write(int(8000*sin($_*0.2)),int(6000*sin($_*0.37))) for 0..799;
$writer->finish;
my $mp3="$dir/fictional sample & variation.mp3";
system {$decoder} $decoder,'-nostdin','-loglevel','quiet','-y','-i',$source_wav,'-c:a','libmp3lame',$mp3;
is($?,0,'real FFmpeg encodes fictional MP3 fixture');
sub contents {open my $f,'<:raw',$_[0] or die $!;local $/;return <$f>;}
my $original=contents($mp3);
my $out="$dir/imported sample.wav";
my $converted=SampleImport->mp3_to_wav(source=>$mp3,destination=>$out,synth=>$synth);
is($converted,$out,'converted WAV is durable at selected path');
is(contents($mp3),$original,'original MP3 untouched');
is(VoiceSample->validate($out,$synth),$out,'conversion matches target sample rate and PCM format');
my $wav=Audio::Wav->new->read($out);
is($wav->details->{sample_rate},16000,'MP3 resampled to synth rate');
is($wav->details->{channels},2,'conversion contains both channels');
is($wav->details->{bits_sample},16,'conversion uses 16-bit PCM');
my $voice=Voice->new(wave=>'file',file=>$out,volume_multiplier=>0.5);
my $patch=Patch->new(length=>0.04,voices=>[$voice]);$synth->Patches->{mp3}=$patch;
$synth->render_patch_as_middle_c($patch);
ok((grep {$_!=0} @{$patch->rendered_sample->[0]}),'converted MP3 renders left');
ok((grep {$_!=0} @{$patch->rendered_sample->[1]}),'converted MP3 renders right');
isnt(join(',',@{$patch->rendered_sample->[0]}),join(',',@{$patch->rendered_sample->[1]}),'stereo separation preserved');
my $pcm=$patch->rendered_wave;
my $bank="$dir/import.synth.json";PatchBank->save_file($bank,$synth,selected_patch=>'mp3');
{
 local $ENV{SYNTH_FFMPEG}="$dir/no decoder.exe";
 my $loaded=PatchBank->read_file($bank);my $s=Synth->new(Patches=>$loaded->{patches},%{$loaded->{settings}});
 $s->render_patch_as_middle_c($loaded->{patches}{mp3});
 is($loaded->{patches}{mp3}->rendered_wave,$pcm,'bank reload/playback does not need FFmpeg');
}
my $saved=contents($out);
ok(!eval {SampleImport->mp3_to_wav(source=>$mp3,destination=>$out,synth=>$synth);1},'existing WAV never overwritten');
is(contents($out),$saved,'existing destination bytes preserved');
my $bad="$dir/broken.mp3";open my $f,'>',$bad or die $!;print {$f} 'fictional invalid audio';close $f;
ok(!eval {SampleImport->mp3_to_wav(source=>$bad,destination=>"$dir/failed.wav",synth=>$synth);1},'corrupt MP3 fails conversion');
ok(!-e "$dir/failed.wav",'failed decoder publishes no WAV');
my @temporary=glob("$dir/synth-import-*");is_deeply(\@temporary,[],'temporary conversion files cleaned');
is_deeply($synth->Channels,[],'conversion starts no audio device');
done_testing;
