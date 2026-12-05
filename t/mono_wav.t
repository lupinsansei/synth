use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use Test::More;
use File::Temp qw(tempdir);
use Audio::Wav;
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import {no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}}
use Synth;
use Patch;
use Voice;
use VoiceSample;
use PatchBank;
my $dir=tempdir(CLEANUP=>1);
sub fixture {
 my($name,$channels)=@_;my $path="$dir/$name.wav";
 my $w=Audio::Wav->new->write($path,{bits_sample=>16,sample_rate=>8000,channels=>$channels});
 # Signed, changing values span the raw-reader chunk boundary. No recordings.
 for(0..4104){my $v=($_%11-5)*1000;$w->write(($v)x$channels);}
 $w->finish;return $path;
}
my $mono=fixture('fictional-mono',1);my $dual=fixture('fictional-dual',2);
my $voice=Voice->new(wave=>'file',file=>$mono);
my $patch=Patch->new(length=>0.02,voices=>[$voice]);
my $synth=Synth->new(samplerate=>8000,Patches=>{mono=>$patch});
is(VoiceSample->validate($mono,$synth),$mono,'mono accepted at current rate');
ok(VoiceSample->apply(synth=>$synth,patch=>$patch,voice=>$voice,wave=>'file',path=>$mono,render=>sub{$synth->render_patch_as_middle_c($patch)}),'mono import silently renders');
is_deeply($patch->rendered_sample->[0],$patch->rendered_sample->[1],'mono produces two equal audible channels');
ok((grep {$_!=0} @{$patch->rendered_sample->[1]}),'right channel contains signal');
for my $frames (1,16,4096,4105,4110) {
 for my $gains ([1,1],[0,1],[1,0],[0.3,0.8]) {
  for my $decay (0,0.0001) {
   my $m=Voice::make_wav_file(8000,16,$frames/8000,440,@$gains,0,undef,$decay,$mono);
   my $s=Voice::make_wav_file(8000,16,$frames/8000,440,@$gains,0,undef,$decay,$dual);
   is_deeply($m,$s,"mono equals equivalent stereo: frames=$frames gains=@$gains decay=$decay");
  }
 }
}
for my $pan (-1,-0.35,0,0.6,1) {
 my @patches=map {Patch->new(length=>0.02,attack=>0.001,decay=>0.1,voices=>[Voice->new(wave=>'file',file=>$_,volume_multiplier=>0.5,volume_decay=>0.0001,delay=>2,pan=>$pan)])} ($mono,$dual);
 my @samples=map {$_->render(220,8000,16)} @patches;
 is_deeply($samples[0],$samples[1],"gain, envelope, delay and pan=$pan match stereo");
 is(Synth::sample2wav($samples[0]),Synth::sample2wav($samples[1]),'stereo playback/export PCM remains identical');
}
my @fm=map {Patch->new(length=>0.02,voices=>[Voice->new(modulators=>[Voice->new(wave=>'file',file=>$_,volume_multiplier=>0.001)])])->render(220,8000,16)} ($mono,$dual);
is_deeply($fm[0],$fm[1],'mono FM modulator matches equivalent dual-channel input');
my $bank="$dir/mono.synth.json";my $pcm=$patch->rendered_wave;
ok(PatchBank->save_file($bank,$synth,selected_patch=>'mono'),'bank containing mono reference saves');
my $loaded=PatchBank->read_file($bank);my $restored=Synth->new(Patches=>$loaded->{patches},%{$loaded->{settings}});
is($loaded->{patches}{mono}->voices->[0]->file,$mono,'bank restores mono sample reference');
$restored->render_patch_as_middle_c($loaded->{patches}{mono});
is($loaded->{patches}{mono}->rendered_wave,$pcm,'bank reload produces exact same stereo PCM');
is_deeply($synth->Channels,[],'no playback device allocated');
is_deeply($synth->Keys,{},'no key played');
done_testing;
