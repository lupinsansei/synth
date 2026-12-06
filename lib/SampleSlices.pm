package SampleSlices;
use strict;
use warnings;
use Audio::Wav;
use VoiceSample;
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
 return bless {pcm=>$pcm,frames=>$frames},$class;
}
sub slice {
 my($self,$index,$count)=@_;
 die "Slice count must be 1..14 and no larger than the sample\n" unless defined($count) && $count=~/\A\d+\z/ && $count>=1 && $count<=14 && $count<=$self->{frames};
 die "Slice key out of range\n" unless defined($index) && $index=~/\A\d+\z/ && $index<$count;
 my $start=int($self->{frames}*$index/$count);my $end=int($self->{frames}*($index+1)/$count);
 return substr($self->{pcm},$start*4,($end-$start)*4);
}
1;
