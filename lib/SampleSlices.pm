package SampleSlices;
use strict;
use warnings;
use Audio::Wav;
use VoiceSample;
use Synth::Native;
sub new {
 my($class,%args)=@_;my $path=VoiceSample->validate($args{path},$args{synth});
 my $read=Audio::Wav->new->read($path);my $channels=$read->details->{channels};my $frames=$read->length_samples;my $pcm='';
 for(my $n=0;$n<$frames;$n+=4096) {
  my $count=$frames-$n;$count=4096 if $count>4096;
  my $bytes=$read->read_raw_samples($count);
  die "Incomplete sample file\n" unless defined($bytes) && length($bytes)==$count*$channels*2;
  $bytes=join('',map{$_.$_}unpack('(a2)*',$bytes)) if $channels==1;
  $pcm.=$bytes;
 }
 return bless {pcm=>$pcm,frames=>$frames,rate=>$args{synth}->samplerate},$class;
}
sub slice {
 my($self,$index,$count,$smooth)=@_;
 die "Slice count must be 1..14 and no larger than the sample\n" unless defined($count) && $count=~/\A\d+\z/ && $count>=1 && $count<=14 && $count<=$self->{frames};
 die "Slice key out of range\n" unless defined($index) && $index=~/\A\d+\z/ && $index<$count;
 my $start=int($self->{frames}*$index/$count);my $end=int($self->{frames}*($index+1)/$count);
 my $pcm=substr($self->{pcm},$start*4,($end-$start)*4);
 return $pcm unless $smooth;
 my $fade=int($self->{rate}*0.002+0.5);$fade=1 if $fade<1;
 return Synth::Native::_smooth_slice($pcm,$fade)
     if $Synth::Native::AVAILABLE && !$ENV{SYNTH_PERL_ONLY} && Synth::Native->can('_smooth_slice');
 return smooth_perl($pcm,$fade);
}
# Reference path: modify only the two short edges, never the source/cache.
sub smooth_perl {
 my($pcm,$fade)=@_;die "Slice PCM must contain complete stereo frames" if length($pcm)%4;
 my $frames=length($pcm)/4;
 return "\0"x4 if $frames==1 && $fade;
 $fade=int($frames/2) if $fade>int($frames/2);
 for my $i(0..$fade-1) {
  my $gain=$fade>1 ? $i/($fade-1) : 0;
  for my $frame($i,$frames-1-$i) {
   my @samples=unpack('s<2',substr($pcm,$frame*4,4));
   substr($pcm,$frame*4,4)=pack('s<2',map{int($_*$gain)}@samples);
  }
 }
 return $pcm;
}
1;
