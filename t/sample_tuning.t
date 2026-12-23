use strict;use warnings;use Test::More;use FindBin;
use lib "$FindBin::Bin/..","$FindBin::Bin/../lib";
use File::Temp qw(tempdir);use Audio::Wav;use JSON::PP;use Digest::SHA qw(sha256_hex);
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import{no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}}
use Voice;use Patch;use Synth;use SampleFrames;use Synth::Native;use PatchBank;use FMPatchExplorer;use SampleSlices;
my $dir=tempdir(CLEANUP=>1);
sub bytes {open my $f,'<:raw',$_[0] or die $!;local $/;return <$f>;}
sub wav {
 my ($name,$channels,$count,$tone)=@_;my $path="$dir/fictional-$name.wav";
 my $w=Audio::Wav->new->write($path,{bits_sample=>16,sample_rate=>8000,channels=>$channels});
 for my $i (0..$count-1) {my $l=$tone?int(10000*sin(2*3.141592653589793*440*$i/8000)):$i+100;
 my $r=$tone?int(5000*sin(2*3.141592653589793*660*$i/8000)):-$l;
 $w->write($l,$channels==2?($r):());}$w->finish;return $path;
}
sub frequency {
 my($v)=@_;my @cross;
 for my $i (1..$#$v) {push @cross,$i-1+(-$v->[$i-1])/($v->[$i]-$v->[$i-1]) if $v->[$i-1]<0 && $v->[$i]>=0;}
 return 8000*($#cross)/($cross[-1]-$cross[0]);
}
is(Voice->new->sample_tuning,0,'default tuning disabled');is(Voice->new->sample_root_note,48,'default original note C3');
for my $note (0..127) {is(Voice::sample_note_number(Voice::sample_note_name($note)),$note,'MIDI note round trip');}
is(Voice::sample_note_number('a3'),57,'lowercase original note');is(Voice::sample_note_number('Db4'),61,'flat alias');
for my $bad ('A10','H3','C-2','G#9','440','A3 trailing',undef,[]) {ok(!eval{Voice::sample_note_number($bad);1},'malformed original note rejected');}
for my $bad (-1,128,.5,'NaN','Inf',undef,[],JSON::PP::true) {ok(!eval{Voice::validate_sample_root_note($bad);1},'invalid MIDI original note rejected');}
my $native=$Synth::Native::AVAILABLE && Synth::Native->can('_resample_pcm');
# Compare real native buffers to the reference at interpolation, EOF, mono/stereo and silence boundaries.
for my $channels (1,2) {
 my $pcm=pack('s<*',map{($_,$channels==2 ? (-$_) : ())}(-32768,-100,0,100,32767));
 for my $ratio (.125,.5,1,1.25,2,7,1e300) {
  for my $frames (0,1,8,43) {
   my $reference=SampleFrames::resample_perl($pcm,$channels,$ratio,$frames);
   my $got=SampleFrames::resample_pcm($pcm,$channels,$ratio,$frames);
   is_deeply($got,$reference,"channel=$channels ratio=$ratio frames=$frames parity");
   if ($native) {my($l,$r)=Synth::Native::_resample_pcm($pcm,$channels,$ratio,$frames);
    is($l,pack('d*',@{$reference->[0]}),'native left doubles exactly match reference');
    is($r,pack('d*',@{$reference->[1]}),'native right doubles exactly match reference');}
   is(Synth::sample2wav($got),Synth::sample2wav($reference),'output PCM parity');
  }
 }
}
for my $ratio (0,-1,'NaN','Inf',undef,[]) {ok(!eval{SampleFrames::resample_pcm('',1,$ratio,2);1},'invalid interpolation ratio rejected');}
for my $frames (-1,.5,'Inf',undef,0x08000000) {ok(!eval{SampleFrames::resample_pcm('',1,1,$frames);1},'invalid interpolation length rejected');}
srand(813);my $random=rand();srand(813);SampleFrames::resample_pcm(pack('s<*',1,2,3),1,.7,10);is(rand(),$random,'resampling consumes no random draws');
my $tone=wav('stereo-tone',2,3200,1);my $digest=sha256_hex(bytes($tone));
for my $target (220,440,880) {
 my $v=Voice->new(wave=>'file',file=>$tone,sample_tuning=>1,sample_root_note=>69);
 my @audio;
 for my $perl (0,1) {
  local $ENV{SYNTH_PERL_ONLY}=$perl;
  my $a=$v->render(8000,16,.125,$target,1,1);
  cmp_ok(abs(frequency($a->[0])-$target),'<',1,'known left pitch follows target');
  cmp_ok(abs(frequency($a->[1])-$target*1.5),'<',1,'right harmonic stays independent and correctly pitched');
  is(scalar(@{$a->[0]}),1000,'explicit render window retained');push @audio,$a;
 }
 is_deeply($audio[0],$audio[1],'full file render native/reference sample parity');
 my $auto=$v->render(8000,16,0,$target,1,1);is(scalar(@{$auto->[0]}),int(3200*440/$target),'automatic duration changes inversely with pitch');
}
is(sha256_hex(bytes($tone)),$digest,'original file unchanged');
my $ramp=wav('ramp',2,17,0);
my $v=Voice->new(wave=>'file',file=>$ramp,sample_tuning=>1,sample_root_note=>69,skip_ms=>.25,reverse=>1);
is_deeply($v->render(8000,16,4/8000,220,.5,.25),[[57,56.75,56.5,56.25],[-28.5,-28.375,-28.25,-28.125]],'skip then reverse, fractional interpolation and independent gains');
my $mono=wav('mono',1,17,0);
is_deeply(Voice->new(wave=>'file',file=>$mono,sample_tuning=>1,sample_root_note=>69)->render(8000,16,4/8000,880,1,.5),[[100,102,104,106],[50,51,52,53]],'mono expanded before channel gain');
# The tuned file can share a patch with an oscillator and honours voice pitch multipliers.
my $tuned_voice=Voice->new(wave=>'file',file=>$tone,sample_tuning=>1,sample_root_note=>69);
$tuned_voice->freq_multiplier(2);
cmp_ok(abs(frequency($tuned_voice->render(8000,16,.125,220,1,1)->[0])-440),'<',1,'voice frequency multiplier contributes to tuned target');
$tuned_voice->freq_multiplier(1);
my $mixed_patch=Patch->new(length=>.125,attack=>0,decay=>1,voices=>[$tuned_voice,Voice->new(volume_multiplier=>.25)]);
cmp_ok(abs(frequency($mixed_patch->render(440,8000,16)->[0])-440),'<',1,'file and generated layer share intended note');
# Baked chord rendering belongs to Synth; each reference render remains independently tuned.
my $chord_a=$tuned_voice->render(8000,16,.125,440,1,1);
my $chord_b=$tuned_voice->render(8000,16,.125,660,1,1);
cmp_ok(abs(frequency($chord_b->[0])/frequency($chord_a->[0])-1.5),'<',.005,'different chord reference notes retain correct interval');
for my $bad_pitch (0,-1,'NaN','Inf') {ok(!eval{$tuned_voice->render(8000,16,.01,$bad_pitch,1,1);1},'invalid enabled target pitch fails cleanly');}
ok(!eval{$tuned_voice->render(16000,16,.01,440,1,1);1},'enabled rate-mismatched legacy source fails with conversion guidance');
my $raw_bad=Voice->new(wave=>'file',file=>$tone);$raw_bad->{sample_tuning}=2;
ok(!eval{$raw_bad->render(8000,16,.01,440,1,1);1},'invalid direct enable metadata rejected');
my $disabled=Voice->new(wave=>'file',file=>$tone);
is_deeply($disabled->render(8000,16,.01,220,1,1),$disabled->render(8000,16,.01,880,1,1),'disabled feature preserves sequential legacy playback');
my $p=Patch->new(name=>'Fictional tuning',length=>.02,attack=>0,decay=>1,voices=>[$disabled]);
my $s=Synth->new(Patches=>{fixture=>$p},samplerate=>8000);my $render=sub{$s->render_patch_as_middle_c($p)};$render->();
my $old=$p->rendered_wave;my $manager=FMPatchExplorer->new;
my $slice=SampleSlices->new(path=>$tone,synth=>$s);my $raw=$slice->slice(0,2,0);
$manager->set_sample_tuning($p,$disabled,1,69,preview=>$render);
isnt($p->rendered_wave,$old,'enabled root mapping changes sound');ok($s->has_reference_render($p),'tuned render certified');
is($slice->slice(0,2,0),$raw,'raw Slice remains unchanged');
$disabled->sample_root_note(70);ok(!$s->has_reference_render($p),'direct original-note change invalidates cache');$disabled->sample_root_note(69);
$disabled->sample_tuning(0);ok(!$s->has_reference_render($p),'direct enable change invalidates cache');$disabled->sample_tuning(1);
my $good=$p->rendered_wave;my $cache=$p->{rendered_cache};my $sample=$p->rendered_sample;my $history=$manager->can_undo($p);
ok(!eval{$manager->set_sample_tuning($p,$disabled,0,60,preview=>sub{$p->{rendered_wave}='partial';die 'Synthetic render failure'});1},'render failure propagated');
is($disabled->sample_tuning,1,'rollback restores enable');is($disabled->sample_root_note,69,'rollback restores original note');
is($p->rendered_wave,$good,'rollback restores PCM');is($p->rendered_sample,$sample,'rollback restores exact sample object');is_deeply($p->{rendered_cache},$cache,'rollback restores cache');is($manager->can_undo($p),$history,'failed edit adds no history');
$manager->undo($p,preview=>$render);is($p->voices->[0]->sample_tuning,0,'Undo restores disabled');is($p->rendered_wave,$old,'Undo restores original sound');
$manager->set_sample_tuning($p,$p->voices->[0],1,69,preview=>$render);
$p->voices->[0]->modulators([Voice->new(wave=>'file',file=>$tone,sample_tuning=>1,sample_root_note=>57)]);
my $bank="$dir/tuning.synth.json";PatchBank->save_file($bank,$s,selected_patch=>'fixture');my $loaded=PatchBank->read_file($bank);
is($loaded->{patches}{fixture}->voices->[0]->sample_root_note,69,'bank saves root note');is($loaded->{patches}{fixture}->voices->[0]->sample_tuning,1,'bank saves enable');
is($loaded->{patches}{fixture}->voices->[0]->modulators->[0]->sample_root_note,57,'bank saves nested root');
my $dup=PatchBank->prepare_duplicate($s,'fixture');is($dup->{patch}->voices->[0]->sample_root_note,69,'duplication preserves root');is($dup->{patch}->voices->[0]->modulators->[0]->sample_tuning,1,'duplication preserves nested enable');
my $doc=PatchBank->capture($s,selected_patch=>'fixture');
sub write_doc {open my $f,'>',$bank or die $!;print {$f} JSON::PP->new->encode($doc);close $f;}
for my $key (qw(sample_tuning sample_root_note)) {delete $doc->{patches}{fixture}{voices}[0]{$key};}write_doc();
my $legacy=PatchBank->read_file($bank);is($legacy->{patches}{fixture}->voices->[0]->sample_tuning,0,'old banks remain untuned');is($legacy->{patches}{fixture}->voices->[0]->sample_root_note,48,'old banks use inactive C3 default');
for my $bad (-1,128,.5,'NaN',undef,[],JSON::PP::true) {$doc->{patches}{fixture}{voices}[0]{sample_root_note}=$bad;write_doc();ok(!eval{PatchBank->read_file($bank);1},'bad saved root rejected');}
is_deeply($s->Channels,[],'tests never allocate audio devices');
done_testing;
