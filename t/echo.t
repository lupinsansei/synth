use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use Storable qw(dclone);
use File::Temp qw(tempdir);
use JSON::PP;
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__; package MIDI::Pitch;sub import {no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265}}}
use Echo;use Synth;use Patch;use PatchBank;use FMPatchExplorer;use ToneFilter;use Audio::Wav;use WavExport;use SampleSlices;
my $input=[[1000,-200,0,40],[0,700,-300,0,80,20]];
my $copy=dclone($input);
my $on={echo_enabled=>1,echo_ms=>20,echo_level=>0.5,echo_repeats=>2};
is(Echo::apply($input,8000),$input,'default bypass preserves sample reference');
is(Echo::apply($input,8000,%$on,echo_enabled=>0),$input,'disabled returns unchanged reference');
is(Echo::apply($input,8000,%$on,echo_level=>0),$input,'zero level adds no silent tail');
is_deeply(Echo::validate_settings(),\%Echo::DEFAULTS,'default settings');
for my $case (
 ['echo_enabled',2],['echo_enabled',-1],['echo_ms',19],['echo_ms',1001],['echo_ms',20.5],
 ['echo_level',-0.01],['echo_level',0.81],['echo_repeats',0],['echo_repeats',5],['echo_repeats',1.5]) {
 ok(!eval{Echo::validate_settings($case->[0]=>$case->[1]);1},'invalid setting rejected');
}
for my $key (@Echo::KEYS) {
 for my $bad (undef,'NaN','Inf','bad',[],{}) {
  ok(!eval{Echo::validate_settings($key=>$bad);1},"reject malformed $key");
 }
}
ok(!eval{Echo::validate_settings(echo_unknown=>1);1},'unknown field rejected');
for my $bad (0,7999,192001,'NaN',undef,[]) {
 ok(!eval{Echo::apply($input,$bad,%$on);1},'invalid rate rejected');
}
for my $rate (8000,44100,48000,192000) {
 my $actual=Echo::apply([[8000],[0]],$rate,%$on);
 my $delay=int($rate*20/1000+0.5);
 is(scalar @{$actual->[0]},1+$delay*2,'spacing follows sample rate and bounded repeats');
 is($actual->[0][$delay],4000,'first tap level');
 is($actual->[0][$delay*2],2000,'second tap fades geometrically');
 is(scalar(grep{$_!=0}@{$actual->[1]}),0,'right-only/left-only isolation');
}
for my $delay (1,5,160) {
 for my $level (0,0.25,0.5,0.8) {
  for my $repeats (1..4) {
   my $ref=Echo::apply_perl($input,$delay,$level,$repeats);
   my $frames=6+($level>0 ? $delay*$repeats : 0);
   is_deeply([map{scalar @$_}@$ref],[$frames,$frames],'longer right input retained, equal stereo tail lengths');
   SKIP: {
    skip 'compiled echo unavailable before rebuild',2 unless $Synth::Native::AVAILABLE && Synth::Native->can('_echo');
    my $xs=Synth::Native::_echo($input->[0],$input->[1],$delay,$level,$repeats);
    my $error=0;
    for my $c (0,1) {for my $i (0..$frames-1) {my $d=abs($ref->[$c][$i]-$xs->[$c][$i]);$error=$d if $d>$error;}}
    cmp_ok($error,'<',1e-9,'XS/Perl raw samples agree');
    is(Synth::sample2wav($xs),Synth::sample2wav($ref),'XS/Perl stereo PCM identical');
   }
  }
 }
}
for my $perl (0,1) {
 local $ENV{SYNTH_PERL_ONLY}=$perl;
 is_deeply(Echo::apply([[],[]],44100,%$on),[[],[]],'empty stereo has no tail');
 my $right=Echo::apply([[0,0],[9000]],8000,%$on);
 is(scalar(grep{$_!=0}@{$right->[0]}),0,'right-only input does not leak left');
 my $opposite=Echo::apply([[8000],[-8000]],8000,%$on);
 is_deeply($opposite->[0],[map{-$_}@{$opposite->[1]}],'opposite-phase stereo is not collapsed');
 srand(37);my $next=rand();srand(37);Echo::apply($input,8000,%$on);is(rand(),$next,'echo never consumes random stream');
}
is_deeply($input,$copy,'source arrays untouched');
my $rounding=Echo::apply([[1],[0]],11025,%$on,echo_ms=>21,echo_repeats=>1);
is($rounding->[0][232],0.5,'spacing rounds to nearest complete sample frame');
my $peaks=Echo::apply_perl([[30000,30000,30000],[-30000,-30000,-30000]],1,0.5,2);
cmp_ok($peaks->[0][1],'>',32767,'mix retains headroom until final PCM conversion');
my @clipped=unpack('s<*',Synth::sample2wav($peaks));
is($clipped[2],32767,'positive echo peaks clip at normal PCM limit');
is($clipped[3],-32768,'negative echo peaks clip at normal PCM limit');
my $max=Echo::apply([[1],[2]],192000,%$on,echo_ms=>1000,echo_repeats=>4);
is_deeply([map{scalar @$_}@$max],[768001,768001],'maximum tail is four seconds');
undef $max;
for my $params ([0,0.5,2],[192001,0.5,2],[1,-0.1,2],[1,0.81,2],[1,0.5,0],[1,0.5,5]) {
 ok(!eval{Echo::apply_perl($input,@$params);1},'Perl rejects unsafe tap parameters');
 SKIP: {
  skip 'compiled echo unavailable before rebuild',1 unless $Synth::Native::AVAILABLE && Synth::Native->can('_echo');
  ok(!eval{Synth::Native::_echo($input->[0],$input->[1],@$params);1},'XS rejects unsafe tap parameters');
 }
}
# Whole-patch render applies echo once, after mixing (including baked chords)
# and tone shaping. Native PCM from mixing must not bypass the final effect.
my $patch=Patch->new(name=>'Fictional echo bell',length=>0.004,attack=>0,decay=>0.02,voices=>[
 Voice->new(volume_multiplier=>0.1),Voice->new(pan=>1,volume_multiplier=>0.1,freq_multiplier=>2)]);
my $synth=Synth->new(Patches=>{bell=>$patch},samplerate=>8000);
for my $perl (0,1) {
 local $ENV{SYNTH_PERL_ONLY}=$perl;
 for my $notes ([130.81278265],[130.81278265,164.81377846,195.99771799]) {
  $patch->tone_cutoff(500);$patch->echo_enabled(0);$synth->render_patch($patch,$notes);
  my $dry=dclone($patch->rendered_sample);my $drypcm=$patch->rendered_wave;
  $patch->echo_enabled(1);$patch->echo_ms(20);$patch->echo_level(0.5);$patch->echo_repeats(2);
  $synth->render_patch($patch,$notes);
  my $expected=Echo::apply($dry,8000,%$on);
  is_deeply($patch->rendered_sample,$expected,'echo applied once after final mix and tone');
  is($patch->rendered_wave,Synth::sample2wav($expected),'rendered PCM includes echo tail');
  isnt($patch->rendered_wave,$drypcm,'enabled echo changes cached PCM');
  $patch->echo_enabled(0);$synth->render_patch($patch,$notes);
  is($patch->rendered_wave,$drypcm,'bypass restores exact dry PCM');
 }
}
my $manager=FMPatchExplorer->new;
$synth->render_patch_as_middle_c($patch);
my $drypcm=$patch->rendered_wave;
$manager->set_echo($patch,$on,preview=>sub{$synth->render_patch_as_middle_c($_[0])});
is($patch->echo_enabled,1,'transactional echo edit commits');
ok($synth->has_reference_render($patch),'echo PCM is certified for export');
my $wetpcm=$patch->rendered_wave;
my $meta=dclone($patch->{rendered_cache});
ok(!eval{$manager->set_echo($patch,{%$on,echo_ms=>30},preview=>sub{$synth->render_patch_as_middle_c($_[0]);die "Fictional render failure\n"});1},'render failure reported');
is($patch->echo_ms,20,'failed edit restores spacing');
is($patch->rendered_wave,$wetpcm,'failed edit restores PCM');
is_deeply($patch->{rendered_cache},$meta,'failed edit restores cache certification');
$manager->undo($patch,preview=>sub{$synth->render_patch_as_middle_c($_[0])});is($patch->echo_enabled,0,'Undo restores bypass');is($patch->rendered_wave,$drypcm,'Undo restores exact dry audio');
$manager->set_echo($patch,$on,preview=>sub{$synth->render_patch_as_middle_c($_[0])});
for my $change (['echo_enabled',0],['echo_ms',21],['echo_level',0.4],['echo_repeats',3]) {
 my ($key,$value)=@$change;my $old=$patch->$key;
 $patch->$key($value);ok(!$synth->has_reference_render($patch),'direct echo edit invalidates cached reference');
 $patch->$key($old);ok($synth->has_reference_render($patch),'restoring setting restores cache validity');
}
$manager->set_pan($patch,0,0.2);$manager->undo($patch);
is_deeply([map{$patch->$_}@Echo::KEYS],[map{$on->{$_}}@Echo::KEYS],'unrelated Undo preserves echo');
my $dir=tempdir(CLEANUP=>1);my $path="$dir/fictional.synth.json";
PatchBank->save_file($path,$synth);
my $loaded=PatchBank->read_file($path)->{patches}{bell};
is_deeply([map{$loaded->$_}@Echo::KEYS],[map{$on->{$_}}@Echo::KEYS],'bank retains all echo settings');
my $duplicate=PatchBank->prepare_duplicate($synth,'bell')->{patch};
is_deeply([map{$duplicate->$_}@Echo::KEYS],[map{$on->{$_}}@Echo::KEYS],'duplicate retains echo');
$duplicate->echo_ms(50);is($patch->echo_ms,20,'duplicate independently editable');
my $doc=PatchBank->capture($synth);delete @{$doc->{patches}{bell}}{@Echo::KEYS};
sub write_doc {open my $f,'>:raw',$path or die $!;print {$f} JSON::PP->new->encode($_[0]);close $f;}
write_doc($doc);my $old=PatchBank->read_file($path)->{patches}{bell};
is_deeply([map{$old->$_}@Echo::KEYS],[map{$Echo::DEFAULTS{$_}}@Echo::KEYS],'older banks default to bypass');
for my $case (['echo_enabled',2],['echo_ms',0],['echo_level',1],['echo_repeats',5],['echo_ms',[]],['echo_level','NaN']) {
 my $bad=dclone($doc);$bad->{patches}{bell}{$case->[0]}=$case->[1];write_doc($bad);
 ok(!eval{PatchBank->read_file($path);1},'invalid saved echo rejected');
}
my $wav="$dir/fictional-echo.wav";my $writer=Audio::Wav->new->write($wav,{bits_sample=>16,sample_rate=>8000,channels=>2});
$writer->write(1000,-2000) for 1..32;$writer->finish;
my $file=Patch->new(name=>'Fictional WAV',length=>0.004,decay=>1,voices=>[Voice->new(wave=>'file',file=>$wav)]);
$synth->render_patch($file,[130.81278265]);my $filedry=dclone($file->rendered_sample);
$file->$_($on->{$_}) for @Echo::KEYS;$synth->render_patch($file,[130.81278265]);
is_deeply($file->rendered_sample,Echo::apply($filedry,8000,%$on),'WAV voices receive final stereo echo');
my $reader=Audio::Wav->new->read($wav);
is_deeply([$reader->read],[1000,-2000],'WAV source file unchanged');
my $slices=SampleSlices->new(path=>$wav,synth=>$synth);
is($slices->slice(0,1),pack('s<2',1000,-2000)x32,'raw Slice mode bypasses patch echo');
$synth->render_patch_as_middle_c($patch);
my $export_pcm=$patch->rendered_wave;
WavExport->export_patch("$dir/export.wav",$synth,$patch);
open my $export,'<:raw',"$dir/export.wav" or die $!;
my $bytes=do {local $/;<$export>};close $export;
is(substr($bytes,44),$export_pcm,'WAV export includes exact auditioned echo and tail');
is(unpack('V',substr($bytes,40,4)),length($export_pcm),'export header includes complete tail');
my $legacy={Patches=>PatchBank->capture($synth)->{patches}};write_doc($legacy);
is(PatchBank->read_file($path)->{patches}{bell}->echo_ms,20,'legacy import retains echo settings');
my $sparse=[[undef,100],[]];$sparse->[0][5]=-200;
my $sparse_ref=Echo::apply_perl($sparse,1,0.5,2);
SKIP: {
 skip 'compiled echo unavailable before rebuild',1 unless $Synth::Native::AVAILABLE && Synth::Native->can('_echo');
 is_deeply(Synth::Native::_echo($sparse->[0],$sparse->[1],1,0.5,2),$sparse_ref,'sparse/undefined samples zero-filled identically');
}
for my $perl (0,1) {
 local $ENV{SYNTH_PERL_ONLY}=$perl;
 my $noise=Patch->new(name=>'Fictional noise',length=>0.004,attack=>0,decay=>0.02,voices=>[Voice->new(wave=>'noise',volume_multiplier=>0.1)]);
 srand(54);$synth->render_patch_as_middle_c($noise);my $after_dry=rand();
 $noise->$_($on->{$_}) for @Echo::KEYS;
 srand(54);$synth->render_patch_as_middle_c($noise);is(rand(),$after_dry,'echo render preserves noise RNG consumption');
}

done_testing;
