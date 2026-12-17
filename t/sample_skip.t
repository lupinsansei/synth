use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use Audio::Wav;
use JSON::PP;
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import{no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}}
use Voice;use Patch;use Synth;use SampleFrames;use FMPatchExplorer;use PatchBank;use VoiceSample;use SampleSlices;use WavExport;
my $dir=tempdir(CLEANUP=>1);
sub bytes {open my $f,'<:raw',$_[0] or die $!;local $/;return <$f>;}
sub fixture {
 my ($count,$channels,$rate)=@_;$rate//=8000;my $path="$dir/fictional-$count-$channels-$rate.wav";
 my $w=Audio::Wav->new->write($path,{bits_sample=>16,sample_rate=>$rate,channels=>$channels});
 $w->write($_+100,$channels==2 ? (-$_-500) : ()) for 0..$count-1;
 $w->finish;return $path;
}
for my $channels (1,2) {
 for my $count (17,4103) {
  my $file=fixture($count,$channels);my $original=sha256_hex(bytes($file));
  for my $skip_frames (0,1,8,$count-2,$count-1) {
   my $skip=$skip_frames/8;
   for my $reverse (0,1) {
    for my $window (0,1,8,$count+3) {
     my $remaining=$count-$skip_frames;
     my $frames=$window||$remaining;
     my $audible=$frames<$remaining ? $frames : $remaining-($reverse?0:1);
     my @indices=map{$reverse ? $count-$skip_frames-1-$_ : $skip_frames+$_}0..$audible-1;
     my @left=((map{$_+100}@indices),(0)x($frames-$audible));
     my @right=$channels==1 ? @left : ((map{-$_-500}@indices),(0)x($frames-$audible));
     my @rendered;
     for my $perl (0,1) {
      local $ENV{SYNTH_PERL_ONLY}=$perl;
      my $v=Voice->new(wave=>'file',file=>$file,reverse=>$reverse,skip_ms=>$skip);
      my $audio=$v->render(8000,16,$window/8000,440,1,1);
      is_deeply($audio,[\@left,\@right],"$channels channel, skip $skip_frames frames, reverse=$reverse, window=$window, Perl=$perl");
      push @rendered,Synth::sample2wav($audio);
     }
     is($rendered[0],$rendered[1],'native/referenced frame reversal produces exact same stereo PCM');
    }
   }
  }
  is(sha256_hex(bytes($file)),$original,'source WAV stays byte-identical');
 }
}
# Legacy non-raw reader formats must seek by source frame too.
for my $bits (8,24) {
 for my $channels (1,2) {
  my $path="$dir/fictional-fallback-$bits-$channels.wav";
  my $writer=Audio::Wav->new->write($path,{bits_sample=>$bits,sample_rate=>8000,channels=>$channels});
  $writer->write($_-8,$channels==2 ? (8-$_) : ()) for 0..16;$writer->finish;
  my $reader=Audio::Wav->new->read($path);my @frames;
  while(my @frame=$reader->read()){push @frames,[$frame[0],$channels==1 ? $frame[0] : $frame[1]];}
  for my $reverse (0,1) {
   my @indices=$reverse ? (12,11,10,9,8) : (4,5,6,7,8);
   my $expected=[[map{$frames[$_][0]}@indices],[map{$frames[$_][1]}@indices]];
   is_deeply(Voice->new(wave=>'file',file=>$path,skip_ms=>.5,reverse=>$reverse)->render(8000,16,5/8000,440,1,1),$expected,'fallback WAV reader seeks complete mono/stereo frames in both directions');
  }
 }
}
for my $case ([0.1,44100,4],[0.125,8000,1],[0.1875,8000,1],[0.249,8000,1],[0,8000,0]) {
 is(Voice::sample_skip_frames($case->[0],$case->[1],100),$case->[2],'skip rounds down to complete source frames');
}
for my $bad (-1,'NaN','Inf',undef,[],{},'bad') {
 ok(!eval{Voice->new(skip_ms=>$bad);1},'model rejects malformed/nonfinite/negative skip');
}
my $file=fixture(32,2);
for my $bad (4,5,1e300) {
 my $v=Voice->new(wave=>'file',file=>$file,skip_ms=>$bad);
 ok(!eval{$v->render(8000,16,.001,440,1,1);1},'EOF/past-EOF/enormous skip rejected before allocation');
}
my $v=Voice->new(wave=>'file',file=>$file,skip_ms=>0.1875,reverse=>1,delay=>0.25,volume_decay=>0.125);
my $audio=$v->render(8000,16,.002,440,1,0.5);
my @left=(0,0,map{$_<8?(130-$_)*(1-$_*0.125):0}0..13);
my @right=(0,0,map{$_<4?(-530+$_)*(0.5-$_*0.125):0}0..13);
is_deeply($audio,[\@left,\@right],'source skip comes before reverse-order gains/decay and voice delay');
my $long=fixture(9001,2);
my $long_voice=Voice->new(wave=>'file',file=>$long,skip_ms=>600);
my $short=$long_voice->render(8000,16,.001,440,1,1);
is_deeply($short,[[4900..4907],[-5300,-5301,-5302,-5303,-5304,-5305,-5306,-5307]],'skip may exceed the render window but stay within the source');
{
 no warnings qw(redefine once);
 my $original=Audio::Wav::Read->can('read_raw_samples');my @counts;
 local *Audio::Wav::Read::read_raw_samples=sub{push @counts,$_[1];return $original->(@_);};
 $long_voice->render(8000,16,.001,440,1,1);
 is_deeply(\@counts,[8],'forward seek does not read discarded leading audio');
 @counts=();$long_voice->reverse(1);$long_voice->render(8000,16,.001,440,1,1);
 is_deeply(\@counts,[8],'reverse seek reads only requested short render window');
}
# Verify sample-rate milliseconds use the SOURCE rate, not playback tuning.
my $rate_file=fixture(32,1,16000);
is(Voice->new(wave=>'file',file=>$rate_file,skip_ms=>0.5)->render(8000,16,.000125,440,1,1)->[0][0],108,'source-rate frame calculation for legacy rate-mismatched file');
my $p=Patch->new(name=>'Fictional skip',length=>.002,attack=>0,decay=>1,voices=>[Voice->new(wave=>'file',file=>$file)]);
my $s=Synth->new(Patches=>{fixture=>$p},samplerate=>8000);my $render=sub{$s->render_patch_as_middle_c($p)};$render->();
my $old_pcm=$p->rendered_wave;my $slices=SampleSlices->new(path=>$file,synth=>$s);my $raw_slice=$slices->slice(0,2,0);
my $manager=FMPatchExplorer->new;
$p->voices->[0]->skip_ms(1);ok(!$s->has_reference_render($p),'direct skip edit invalidates cache fingerprint');$p->voices->[0]->skip_ms(0);
$manager->set_sample_skip($p,$p->voices->[0],1,preview=>$render);
my $skipped=$p->rendered_wave;isnt($skipped,$old_pcm,'skip changes rendered PCM');ok($s->has_reference_render($p),'fresh skipped cache is certified');
is($slices->slice(0,2,0),$raw_slice,'raw Slice remains unshifted');
my $saved_cache=$p->{rendered_cache};my $saved_sample=$p->rendered_sample;my $history=$manager->can_undo($p);
ok(!eval{$manager->set_sample_skip($p,$p->voices->[0],.5,preview=>sub{$p->{rendered_wave}='partial';die 'Synthetic render failure'});1},'failed preview surfaced');
is($p->voices->[0]->skip_ms,1,'failed preview restores skip');is($p->rendered_wave,$skipped,'failed preview restores PCM');is($p->rendered_sample,$saved_sample,'failed preview restores exact sample reference');is_deeply($p->{rendered_cache},$saved_cache,'failed preview restores cache');is($manager->can_undo($p),$history,'failed preview adds no Undo entry');
my $before=0;
ok(!eval{$manager->set_sample_skip($p,$p->voices->[0],4,before=>sub{$before++},preview=>$render);1},'invalid source offset rejected');is($before,0,'invalid offset does not stop transport');is($p->rendered_wave,$skipped,'invalid source offset keeps sound');
$manager->undo($p,preview=>$render);is($p->voices->[0]->skip_ms,0,'Undo restores skip');is($p->rendered_wave,$old_pcm,'Undo restores exact old sound');
$manager->set_sample_skip($p,$p->voices->[0],1,preview=>$render);
$p->voices->[0]->modulators([Voice->new(wave=>'file',file=>$file,skip_ms=>.5)]);
my $bank="$dir/skip.synth.json";PatchBank->save_file($bank,$s,selected_patch=>'fixture');my $loaded=PatchBank->read_file($bank);
is($loaded->{patches}{fixture}->voices->[0]->skip_ms,1,'bank reload preserves root skip');is($loaded->{patches}{fixture}->voices->[0]->modulators->[0]->skip_ms,.5,'bank reload preserves nested skip');
my $dup=PatchBank->prepare_duplicate($s,'fixture');is($dup->{patch}->voices->[0]->skip_ms,1,'duplicate preserves root skip');is($dup->{patch}->voices->[0]->modulators->[0]->skip_ms,.5,'duplicate preserves nested skip');
$manager->set_sample_skip($p,$p->voices->[0]->modulators->[0],.75,preview=>$render);is($p->voices->[0]->modulators->[0]->skip_ms,.75,'nested file voice can be edited transactionally');
my $doc=PatchBank->capture($s,selected_patch=>'fixture');delete $doc->{patches}{fixture}{voices}[0]{skip_ms};delete $doc->{patches}{fixture}{voices}[0]{modulators}[0]{skip_ms};
sub write_doc {open my $f,'>',$bank or die $!;print {$f} JSON::PP->new->encode($doc);close $f;}
write_doc();my $legacy=PatchBank->read_file($bank);is($legacy->{patches}{fixture}->voices->[0]->skip_ms,0,'older bank defaults skip to zero');
for my $bad (-1,'NaN','Inf',undef,[],{},JSON::PP::true) {
 $doc->{patches}{fixture}{voices}[0]{skip_ms}=$bad;write_doc();ok(!eval{PatchBank->read_file($bank);1},'malformed saved skip rejected');
}
my $short_file=fixture(4,2);my $before_replace=$p->rendered_wave;my $before_path=$p->voices->[0]->file;
ok(!eval{VoiceSample->apply(voice=>$p->voices->[0],patch=>$p,synth=>$s,wave=>'file',path=>$short_file,render=>$render);1},'too-short replacement source fails with current skip');
is($p->voices->[0]->file,$before_path,'failed replacement keeps original path');is($p->rendered_wave,$before_replace,'failed replacement keeps previous PCM/cache');
my $export="$dir/rendered.wav";WavExport->export_patch($export,$s,$p);is(substr(bytes($export),44),$p->rendered_wave,'export uses current skipped render PCM');
for my $mode (0,1) {
 local $ENV{SYNTH_PERL_ONLY}=$mode;
 my $noise=Voice->new(wave=>'noise');srand(37);my $first=$noise->render(8000,16,.002,440,1,1);my $next=rand();
 $noise->skip_ms(1000);srand(37);is_deeply($noise->render(8000,16,.002,440,1,1),$first,'generated waveform ignores skip');is(rand(),$next,'skip consumes no random stream');
}
for my $perl (0,1) {
 local $ENV{SYNTH_PERL_ONLY}=$perl;
 my $noise_patch=Patch->new(name=>'Fictional generated skip',length=>.002,voices=>[Voice->new(wave=>'noise')]);
 srand(19);my $normal=$noise_patch->render(440,8000,16);my $next=rand();
 $noise_patch->voices->[0]->skip_ms(1000);srand(19);
 is_deeply($noise_patch->render(440,8000,16),$normal,'native/Perl generated patch ignores valid skip');is(rand(),$next,'native/Perl generated patch RNG unchanged');
 for my $bad (-1,undef,'NaN') {
  $noise_patch->voices->[0]{skip_ms}=$bad;
  ok(!eval{$noise_patch->render(440,8000,16);1},'hash-bypassed invalid skip fails equally across render backends');
 }
}
is_deeply($s->Channels,[],'no audio devices opened');is_deeply($s->Keys,{},'no keyboard playback');
done_testing;
