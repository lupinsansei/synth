use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use JSON::PP;
use Storable qw(dclone);
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__; package MIDI::Pitch; sub import {no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265}}}
use Synth;use Patch;use ToneFilter;use PatchBank;use FMPatchExplorer;use Audio::Wav;
my $pi=4*atan2(1,1);
my $input=[[0,12000,-10000,3000],[4000,-2000,1000,500,-700,100]];
my $copy=dclone($input);
is(ToneFilter::apply($input,0,44100),$input,'bypass returns original sample reference');
for my $invalid (-1,1,19,20001,'NaN','Inf','abc',undef,[]) {
 ok(!eval {ToneFilter::validate_cutoff($invalid);1},'invalid cutoff rejected');
}
for my $rate (8000,44100,48000) {
 for my $cutoff (20,500,20000) {
  my ($b,$a)=ToneFilter::coefficients($cutoff,$rate);
  my $ref=ToneFilter::apply_perl($input,$b,$a);
  is_deeply([map{scalar @$_}@$ref],[6,6],'longer right buffer retained, left zero-padded');
  my $left=ToneFilter::apply([[0,0,0],[12000,500,-900]],$cutoff,$rate);
  is_deeply($left->[0],[0,0,0],'right audio never leaks into left');
  my $opposite=ToneFilter::apply([[12000,-900,400],[-12000,900,-400]],$cutoff,$rate);
  for my $i (0..2) {cmp_ok(abs($opposite->[0][$i]+$opposite->[1][$i]),'<',1e-9,'opposite phase stereo retained');}
  SKIP: {
   skip 'compiled low-pass not available before XS build',3 unless $Synth::Native::AVAILABLE && Synth::Native->can('_lowpass');
   local $ENV{SYNTH_PERL_ONLY}=0;
   my $xs=ToneFilter::apply($input,$cutoff,$rate);
   # Compilers may fuse multiply/add while Perl evaluates separate ops.
   # Compare raw doubles with a sub-PCM tolerance; playback bytes stay exact.
   my $error=0;
   for my $channel (0,1) {
    for my $i (0..$#{$ref->[$channel]}) {
     my $difference=abs($xs->[$channel][$i]-$ref->[$channel][$i]);
     $error=$difference if $difference>$error;
    }
   }
   cmp_ok($error,'<',1e-9,'XS and Perl samples match within floating-point precision');
   is(Synth::sample2wav($xs),Synth::sample2wav($ref),'XS and Perl PCM identical');
   is_deeply(ToneFilter::apply([[],[]],$cutoff,$rate),[[],[]],'empty channels supported');
  }
 }
}
is_deeply($input,$copy,'input samples are never changed');
my $first=ToneFilter::apply($input,500,44100);
is_deeply(ToneFilter::apply($input,500,44100),$first,'filter state resets between renders');
srand(81);my $random=rand();srand(81);ToneFilter::apply($input,500,44100);is(rand(),$random,'filter does not consume random stream');
for my $case ([100,0.96,1.01],[500,0.69,0.72],[10000,0,0.05]) {
 my ($hz,$minimum,$maximum)=@$case;
 my @signal=map {1000*sin(2*$pi*$hz*$_/44100)}0..22049;
 local $ENV{SYNTH_PERL_ONLY}=1;
 my $filtered=ToneFilter::apply([\@signal,[map{-$_}@signal]],500,44100);
 my ($in,$out)=(0,0);
 for my $i (4096..$#signal) {$in+=$signal[$i]**2;$out+=$filtered->[0][$i]**2;}
 my $gain=sqrt($out/$in);
 cmp_ok($gain,'>=',$minimum,"$hz Hz minimum gain");
 cmp_ok($gain,'<=',$maximum,"$hz Hz maximum gain");
}
my $patch=Patch->new(name=>'Fictional tone',length=>0.03,attack=>0.001,decay=>0.1,voices=>[
 Voice->new(volume_multiplier=>0.2,modulators=>[Voice->new(volume_multiplier=>0.001)]),
 Voice->new(pan=>1,freq_multiplier=>2,volume_multiplier=>0.1)]);
my $synth=Synth->new(Patches=>{tone=>$patch});
is($patch->tone_cutoff,0,'patch defaults to bypass');
for my $perl (1,0) {
 local $ENV{SYNTH_PERL_ONLY}=$perl;
 for my $frequencies ([130.81278265],[130.81278265,164.81377846,195.99771799]) {
  $patch->tone_cutoff(0);$synth->render_patch($patch,$frequencies);
  my $raw=dclone($patch->rendered_sample);my $rawpcm=$patch->rendered_wave;
  $patch->tone_cutoff(500);$synth->render_patch($patch,$frequencies);
  my $expected=ToneFilter::apply($raw,500,44100);
  is_deeply($patch->rendered_sample,$expected,'filter is applied after final voice/chord mix');
  is($patch->rendered_wave,Synth::sample2wav($expected),'cached PCM is filtered, not stale native PCM');
  isnt($patch->rendered_wave,$rawpcm,'audible output differs with tone enabled');
  $patch->tone_cutoff(0);$synth->render_patch($patch,$frequencies);
  is($patch->rendered_wave,$rawpcm,'returning to bypass restores exact PCM');
 }
}
my $manager=FMPatchExplorer->new;
$manager->set_tone_cutoff($patch,600,preview=>sub{$synth->render_patch_as_middle_c($_[0])});
is($patch->tone_cutoff,600,'transactional tone edit committed');
my $cache=$patch->rendered_wave;
ok(!eval{$manager->set_tone_cutoff($patch,900,preview=>sub{die "fictional failure\n"});1},'failed preview reported');
is($patch->tone_cutoff,600,'failed render restores previous cutoff');is($patch->rendered_wave,$cache,'failed render restores PCM cache');
$manager->undo($patch);is($patch->tone_cutoff,0,'Undo restores bypass');
$manager->set_tone_cutoff($patch,1000);$manager->set_pan($patch,0,0.2);$manager->undo($patch);is($patch->tone_cutoff,1000,'Undo of a different edit preserves cutoff');
my $dir=tempdir(CLEANUP=>1);my $path="$dir/tone.synth.json";
PatchBank->save_file($path,$synth);
my $restored=PatchBank->read_file($path);
is($restored->{patches}{tone}->tone_cutoff,1000,'bank reload retains cutoff');
my $duplicate=PatchBank->prepare_duplicate($synth,'tone');
is($duplicate->{patch}->tone_cutoff,1000,'duplicate retains cutoff');
$duplicate->{patch}->tone_cutoff(2000);is($patch->tone_cutoff,1000,'duplicate edit independent');
my $doc=PatchBank->capture($synth);delete $doc->{patches}{tone}{tone_cutoff};
sub write_doc {open my $f,'>:raw',$path or die $!;print {$f} JSON::PP->new->encode($_[0]);close $f;}
write_doc($doc);is(PatchBank->read_file($path)->{patches}{tone}->tone_cutoff,0,'old bank without cutoff bypasses');
for my $bad (-3,15,20001,'NaN',[]) {$doc->{patches}{tone}{tone_cutoff}=$bad;write_doc($doc);ok(!eval{PatchBank->read_file($path);1},'invalid persisted cutoff rejected');}
# Sample voices still get the same final tone stage; source PCM remains untouched.
my $wav="$dir/fictional-tone.wav";my $writer=Audio::Wav->new->write($wav,{bits_sample=>16,sample_rate=>44100,channels=>2});
$writer->write(7000,-3500) for 1..1323;$writer->finish;
my $filepatch=Patch->new(length=>0.03,decay=>1,voices=>[Voice->new(wave=>'file',file=>$wav)]);
$synth->render_patch($filepatch,[130.81278265]);my $raw=dclone($filepatch->rendered_sample);
$filepatch->tone_cutoff(500);$synth->render_patch($filepatch,[130.81278265]);
is_deeply($filepatch->rendered_sample,ToneFilter::apply($raw,500,44100),'sample patches use final stereo tone processing');
done_testing;
