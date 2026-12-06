use strict;use warnings;use FindBin;use lib "$FindBin::Bin/..","$FindBin::Bin/../lib";
use Test::More;use File::Temp qw(tempdir);use Audio::Wav;
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import {}}
{package Win32::Sound::WaveOut;
 sub new {bless {rate=>$_[1]},$_[0]}sub Status {!$_[0]{writes} || $_[0]{paused}}
 sub Load {$_[0]{pcm}=$_[1]}sub Write {$_[0]{writes}++}sub Pause {$_[0]{paused}=1}
}
use Synth;use SampleSlices;
my $dir=tempdir(CLEANUP=>1);my $synth=Synth->new(Patches=>{},samplerate=>8000,chord_memory=>1,chord_mode=>'Arpeggio');
for my $channels(1,2) {
 my $path="$dir/fictional-$channels.wav";my $writer=Audio::Wav->new->write($path,{bits_sample=>16,sample_rate=>8000,channels=>$channels});
 for(0..100) {$channels==1 ? $writer->write($_*100) : $writer->write($_*100,-$_*100);}$writer->finish;
 my $slices=SampleSlices->new(path=>$path,synth=>$synth);
 my $expected=pack('s<*',map {($_*100, $channels==1 ? $_*100 : -$_*100)} 0..100);
 for my $count(1,10,13,14) {
  my @pcm=map {$slices->slice($_,$count)} 0..$count-1;
  is(join('',@pcm),$expected,"$count equal divisions cover every frame once ($channels channels)");
  for(@pcm){ok(length($_)%4==0,'slice stays stereo-frame aligned');}
  my @length=sort{$a<=>$b}map{length($_)/4}@pcm;cmp_ok($length[-1]-$length[0],'<=',1,'segment lengths differ by at most one frame');
 }
 for my $bad([0,0],[0,15],[10,10],[-1,10],[0,'bad']) {ok(!eval{$slices->slice(@$bad);1},'invalid slice boundary rejected');}
 my $pcm=$slices->slice(9,10);my $handles=$synth->play_slice($pcm,'z');
 is(@$handles,1,'slice ignores chord/arpeggio expansion');is($handles->[0]{rate},8000,'original playback rate preserved');is($handles->[0]{pcm},$pcm,'exact selected stereo segment submitted');
 ok(!defined $synth->play_slice($pcm,'z'),'held-key repeats ignored');
 my $other=$synth->play_slice($slices->slice(0,10),'x');isnt($other->[0],$handles->[0],'overlapping slices get separate handles');
 $synth->stop_patch('z');ok($handles->[0]{paused},'key release stops its slice');ok(!$other->[0]{paused},'other slice keeps playing');
 $synth->stop_all;ok($other->[0]{paused},'Panic stops remaining slice');
}
done_testing;
