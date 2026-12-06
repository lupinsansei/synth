use strict;use warnings;use FindBin;use lib "$FindBin::Bin/..","$FindBin::Bin/../lib";
use Test::More;use File::Temp qw(tempdir);use Audio::Wav;
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import {}}
use Synth;use SampleSlices;
my $dir=tempdir(CLEANUP=>1);my $path="$dir/fictional-edge.wav";
my $w=Audio::Wav->new->write($path,{bits_sample=>16,sample_rate=>48000,channels=>2});
$w->write(12000,-6000) for 1..960;$w->finish;
my $synth=Synth->new(Patches=>{},samplerate=>48000);
my $slices=SampleSlices->new(path=>$path,synth=>$synth);
my $raw=$slices->slice(0,1);my $cached=$slices->{pcm};
is($slices->slice(0,1,0),$raw,'toggle off is byte-identical');
my $reference;
{local $ENV{SYNTH_PERL_ONLY}=1;$reference=$slices->slice(0,1,1);}
my @pcm=unpack('s<*',$reference);
is(length($reference),length($raw),'stereo frame count and duration unchanged');
is_deeply([@pcm[0,1,-2,-1]],[0,0,0,0],'both stereo endpoints reach zero');
is_deeply([@pcm[2*95,2*95+1,2*864,2*864+1]],[12000,-6000,12000,-6000],'2 ms fades reach original stereo level');
is(substr($reference,96*4,(960-192)*4),substr($raw,96*4,(960-192)*4),'interior is byte-identical');
for my $frame(1,20,50,94) {
 cmp_ok($pcm[$frame*2],'>',0,'left retains positive polarity');
 cmp_ok($pcm[$frame*2+1],'<',0,'right retains negative polarity');
 cmp_ok(abs($pcm[$frame*2]+2*$pcm[$frame*2+1]),'<=',1,'stereo balance preserved to integer precision');
}
is($slices->{pcm},$cached,'smoothing never changes cached source');
is($slices->slice(0,1),$raw,'turning smoothing back off restores exact hard cut');
open my $fh,'<:raw',$path or die $!;local $/;my $file=<$fh>;close $fh;
for my $frames(0,1,2,3,4,5,10,31,100) {
 my $input=pack('s<*',map {($_%2 ? -32768 : 32767, $_%2 ? 12345 : -23456)}0..$frames-1);
 my $copy=$input;my $out=SampleSlices::smooth_perl($input,96);
 is(length($out),$frames*4,"tiny/short $frames-frame slice keeps length");
 is($input,$copy,'input PCM untouched');
 if($frames) {is(substr($out,0,4),"\0"x4,'tiny first frame zero');is(substr($out,-4),"\0"x4,'tiny last frame zero');}
}
SKIP: {
 skip 'Rebuild optional XS to test smoothing parity',1 unless $Synth::Native::AVAILABLE && Synth::Native->can('_smooth_slice');
 local $ENV{SYNTH_PERL_ONLY}=0;
 is($slices->slice(0,1,1),$reference,'compiled slice smoother equals Perl PCM');
 for my $frames(0,1,2,3,4,5,31,100,500) {
  for my $fade(0,1,2,16,96,1000) {
   my $input=pack('s<*',map{(($_*733)%65536)-32768}0..$frames*2-1);
   is(Synth::Native::_smooth_slice($input,$fade),SampleSlices::smooth_perl($input,$fade),"native PCM parity frames=$frames fade=$fade");
  }
 }
}
srand(712);my $expected=rand();srand(712);$slices->slice(0,1,1);is(rand(),$expected,'smoothing consumes no random draws');
open $fh,'<:raw',$path or die $!;my $after=<$fh>;close $fh;is($after,$file,'source WAV bytes untouched');
done_testing;
