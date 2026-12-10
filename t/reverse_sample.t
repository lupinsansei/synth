use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use Audio::Wav;
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import{no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}}
use Voice;use Patch;use Synth;use SampleFrames;use FMPatchExplorer;use PatchBank;use SampleSlices;
my $dir=tempdir(CLEANUP=>1);
my $native=$Synth::Native::AVAILABLE && Synth::Native->can('_reverse_pcm');
for my $channels (1,2) {
 for my $frames (0,1,2,4103) {
    my @source=map{pack('s<*',$_+1,($channels==2 ? (-$_-500) : ()))}0..$frames-1;
    my $pcm=join('',@source);my $expected=join('',reverse @source);
    local $ENV{SYNTH_PERL_ONLY}=1;
    is(SampleFrames::reverse_pcm($pcm,$channels),$expected,'Perl reverses complete frames');
    is($pcm,join('',@source),'source PCM never modified');
    is(SampleFrames::reverse_pcm($expected,$channels),$pcm,'reversing twice restores exact source');
    SKIP: {
     skip 'native reversal unavailable before XS build',1 unless $native;
     local $ENV{SYNTH_PERL_ONLY}=0;
     is(SampleFrames::reverse_pcm($pcm,$channels),$expected,'compiled XS frame order/PCM exactly matches Perl');
    }
 }
}
for my $channels (0,3) {ok(!eval{SampleFrames::reverse_pcm("\0"x4,$channels);1},'invalid channel count rejected');}
ok(!eval{SampleFrames::reverse_pcm('abc',2);1},'partial stereo frame rejected');
SKIP: {
 skip 'native unavailable',2 unless $native;
 ok(!eval{Synth::Native::_reverse_pcm('abc',2);1},'native rejects incomplete frames');
 ok(!eval{Synth::Native::_reverse_pcm('',9);1},'native rejects unsupported channels');
}
sub fixture {
 my ($frames,$channels)=@_;my $path="$dir/source-$frames-$channels.wav";
 my $writer=Audio::Wav->new->write($path,{bits_sample=>16,sample_rate=>8000,channels=>$channels});
 $writer->write($_+100,($channels==2 ? (-$_-500) : ())) for 0..$frames-1;
 $writer->finish;return $path;
}
for my $channels (1,2) {
 for my $count (1,17,4103) {
  my $path=fixture($count,$channels);
  open my $fh,'<:raw',$path or die $!;local $/;my $original=<$fh>;close $fh;
  for my $window (1,8,$count,$count+3) {
   for my $perl (1,0) {
    local $ENV{SYNTH_PERL_ONLY}=$perl;
    my $voice=Voice->new(wave=>'file',file=>$path,reverse=>1);
    my $audio=$voice->render(8000,16,$window/8000,440,1,1);
    my @indices=reverse 0..$count-1;
    my @left=map{defined($indices[$_]) ? $indices[$_]+100 : 0}0..$window-1;
    my @right=$channels==1 ? @left : map{defined($indices[$_]) ? -$indices[$_]-500 : 0}0..$window-1;
    is_deeply($audio,[\@left,\@right],"$channels channels/$count source/$window window/backend $perl reverses source BEFORE trimming and pads EOF");
   }
  }
  open $fh,'<:raw',$path or die $!;my $after=<$fh>;close $fh;
  is(sha256_hex($after),sha256_hex($original),'source file remains byte-identical');
 }
}
my $path=fixture(32,2);
my $voice=Voice->new(wave=>'file',file=>$path,reverse=>1,volume_decay=>0.125,delay=>0.25);
my $audio=$voice->render(8000,16,16/8000,440,1,0.5);
my @left=(0,0,map{$_<8 ? (131-$_)*(1-$_*0.125) : 0}0..13);
my @right=(0,0,map{$_<4 ? (-531+$_)*(0.5-$_*0.125) : 0}0..13);
is_deeply($audio,[\@left,\@right],'channel decay and delay follow reversed playback order');
my $p=Patch->new(name=>'Fictional reverse',length=>0.002,attack=>0,decay=>1,voices=>[Voice->new(wave=>'file',file=>$path)]);
my $synth=Synth->new(Patches=>{fixture=>$p},samplerate=>8000);
my $render=sub{$synth->render_patch_as_middle_c($p)};$render->();
my $forward=$p->rendered_wave;
my $slices=SampleSlices->new(path=>$path,synth=>$synth);my $slice=$slices->slice(0,2,0);
my $manager=FMPatchExplorer->new;
ok($synth->has_reference_render($p),'forward cache certified');
$p->voices->[0]->reverse(1);ok(!$synth->has_reference_render($p),'direct reverse edit invalidates cached render');
$p->voices->[0]->reverse(0);
$manager->set_sample_reverse($p,$p->voices->[0],1,preview=>$render);
my $backwards=$p->rendered_wave;
isnt($backwards,$forward,'reverse changes actual rendered waveform');
ok($synth->has_reference_render($p),'reverse render certified with new setting');
is($slices->slice(0,2,0),$slice,'raw Slice mode remains forward and unchanged');
my $history=$manager->can_undo($p);
my $cache=$p->{rendered_cache};my $samples=$p->rendered_sample;
ok(!eval{$manager->set_sample_reverse($p,$p->voices->[0],0,preview=>sub{$p->{rendered_wave}='partial';die 'Fictional render failure'});1},'failed toggle reported');
is($p->voices->[0]->reverse,1,'failed toggle restores direction');
is($p->rendered_wave,$backwards,'failed toggle restores exact PCM');
is($p->rendered_sample,$samples,'failed toggle restores sample identity');
is_deeply($p->{rendered_cache},$cache,'failed toggle restores cache certification');
is($manager->can_undo($p),$history,'failed toggle adds no Undo entry');
$manager->undo($p,preview=>$render);
is($p->voices->[0]->reverse,0,'Undo restores forward flag');is($p->rendered_wave,$forward,'Undo restores exact forward sound');
$manager->set_sample_reverse($p,$p->voices->[0],1,preview=>$render);
$p->voices->[0]->modulators([Voice->new(wave=>'file',file=>$path,reverse=>1)]);
my $bank="$dir/reverse.synth.json";PatchBank->save_file($bank,$synth,selected_patch=>'fixture');
my $loaded=PatchBank->read_file($bank);
is($loaded->{patches}{fixture}->voices->[0]->reverse,1,'bank reload preserves root reverse');
is($loaded->{patches}{fixture}->voices->[0]->modulators->[0]->reverse,1,'bank reload preserves nested reverse');
my $copy=PatchBank->prepare_duplicate($synth,'fixture');
is($copy->{patch}->voices->[0]->reverse,1,'duplication preserves reverse');
is($copy->{patch}->voices->[0]->modulators->[0]->reverse,1,'duplication preserves nested reverse');
my $old=FMPatchExplorer->new->snapshot($p);
delete $old->{voices}[0]{reverse};delete $old->{voices}[0]{modulators}[0]{reverse};
my $document={format=>'perl-synth-patch-bank',version=>1,patches=>{fixture=>$old},synth=>{samplerate=>8000}};
use JSON::PP;
sub write_doc {open my $f,'>',$bank or die $!;print {$f} JSON::PP->new->encode($document);close $f;}
write_doc();my $legacy=PatchBank->read_file($bank);
is($legacy->{patches}{fixture}->voices->[0]->reverse,0,'old bank defaults to forward');
for my $bad (2,-1,[],{},'yes',undef) {
 $document->{patches}{fixture}{voices}[0]{reverse}=$bad;write_doc();
 ok(!eval{PatchBank->read_file($bank);1},'malformed saved reverse rejected');
}
my $noise=Voice->new(wave=>'noise');srand(34);my $a=$noise->render(8000,16,.002,440,1,1);my $rng=rand();
$noise->reverse(1);srand(34);my $b=$noise->render(8000,16,.002,440,1,1);
is_deeply($a,$b,'reverse has no effect on generated noise');is(rand(),$rng,'reverse never changes noise RNG stream');
done_testing;
