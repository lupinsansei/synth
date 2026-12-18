use strict;use warnings;use Test::More;use FindBin;
use lib "$FindBin::Bin/..","$FindBin::Bin/../lib";
use File::Temp qw(tempdir);use Storable qw(dclone);
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import{no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}}
use Synth;use Patch;use Voice;use PatchBank;use PatchRenderCache;use FMPatchExplorer;use VoiceSample;
my $pi=4*atan2(1,1);
sub amplitude {
 my($data,$bin)=@_;my($s,$c)=(0,0);my$n=@$data;
 for my$i(0..$n-1){$s+=$data->[$i]*sin(2*$pi*$bin*$i/$n);$c+=$data->[$i]*cos(2*$pi*$bin*$i/$n);}
 return 2*sqrt($s*$s+$c*$c)/$n;
}
my $voice=Voice->new(wave=>'triangle');
my $wave=$voice->render(16000,16,0.032,500,1,1);
is(scalar@{$wave->[0]},512,'exact duration');is_deeply($wave->[0],$wave->[1],'generated triangle dual mono');
my $fund=amplitude($wave->[0],16);
cmp_ok(abs($fund/32768-8/($pi*$pi)),'<',1e-10,'precisely tuned fundamental and fixed triangle gain');
cmp_ok(abs(amplitude($wave->[0],48)/$fund-1/9),'<',1e-10,'third harmonic follows 1/n squared');
cmp_ok(abs(amplitude($wave->[0],80)/$fund-1/25),'<',1e-10,'fifth harmonic follows 1/n squared');
cmp_ok(amplitude($wave->[0],32)/$fund,'<',1e-10,'no even harmonic');
my $dc=0;$dc+=$_ for@{$wave->[0]};cmp_ok(abs($dc),'<',1e-6,'no DC offset');
cmp_ok(abs($wave->[0][8]/32768-1),'<',.04,'rounded triangle reaches a bounded near-unit peak');
my $high=$voice->render(16000,16,.032,3000,1,1);
cmp_ok(amplitude($high->[0],224),'<',1e-6,'third harmonic above Nyquist does not fold to 7000 Hz');
cmp_ok(abs(amplitude($high->[0],96)/32768-8/($pi*$pi)),'<',1e-10,'high note retains its fundamental');
my $edge=$voice->render(16000,16,.025,7800,1,1);
cmp_ok(abs(amplitude($edge->[0],195)/32768/(8/($pi*$pi))-.125),'<',1e-9,'fundamental tapers smoothly near Nyquist');
for my$f(8000,9000,16000) {my$w=$voice->render(16000,16,.005,$f,1,1);is(scalar(grep{abs($_)>1e-10}@{$w->[0]}),0,'at/above Nyquist silences instead of folding');}
is_deeply($voice->render(16000,16,0,440,1,1),[[],[]],'zero duration');
srand(61);my$next=rand();srand(61);$voice->render(8000,16,.01,220,1,1);is(rand(),$next,'no random draws');
my $delayed=Voice->new(wave=>'triangle',delay=>1)->render(16000,16,.032,500,1,1);
is_deeply([@{$delayed->[0]}[0..15]],[(0)x16],'whole-frame delay');is($delayed->[0][24],$wave->[0][8],'delay preserves phase/envelope onset');
my $gains=$voice->render(16000,16,.032,500,.5,.25);
cmp_ok(abs($gains->[0][8]-$wave->[0][8]*.5),'<',1e-8,'left gain');cmp_ok(abs($gains->[1][8]-$wave->[1][8]*.25),'<',1e-8,'right gain');
my $env=Voice->new(wave=>'triangle',volume_decay=>.1)->render(16000,16,.032,500,1,1);
is($env->[0][100],0,'volume envelope expires');
my $pitchfall=Voice->new(wave=>'triangle',freq_decay=>1)->render(16000,16,.032,500,1,1);
cmp_ok(abs($pitchfall->[0][100]-$wave->[0][100]),'>',100,'frequency decay changes pitch');
# Native parity covers nested modulation, clipping, negative FM, gain/frequency
# crossing, delay, pan, final envelopes, chords and unchanged random streams.
for my $case (
 ['plain',Voice->new(wave=>'triangle')],
 ['zero pitch',Voice->new(wave=>'triangle',freq_multiplier=>0)],
 ['negative pitch',Voice->new(wave=>'triangle',freq_multiplier=>-1)],
 ['cropped delay',Voice->new(wave=>'triangle',delay=>100)],
 ['silent gain',Voice->new(wave=>'triangle',volume_multiplier=>0)],
 ['clipping',Voice->new(wave=>'triangle',volume_multiplier=>5)],
 ['envelopes',Voice->new(wave=>'triangle',freq_decay=>.4,volume_decay=>.0008,delay=>.5,pan=>.7)],
 ['crossing',Voice->new(wave=>'triangle',freq_decay=>70,volume_decay=>.04,delay=>2)],
 ['above Nyquist',Voice->new(wave=>'triangle',freq_multiplier=>60)],
 ['FM triangle',Voice->new(wave=>'triangle',modulators=>[Voice->new(wave=>'triangle',volume_multiplier=>.007,freq_multiplier=>3),Voice->new(volume_multiplier=>.01,freq_multiplier=>2)])],
 ['triangle modulator',Voice->new(volume_multiplier=>3,pan=>-1,modulators=>[Voice->new(wave=>'triangle',volume_multiplier=>.02,delay=>1)])],
 ['random modulator',Voice->new(wave=>'triangle',modulators=>[Voice->new(wave=>'noise',volume_multiplier=>.1)])],
) {
 my($name,$v)=@$case;
 for my$root(220,[220,330]) {
  my$p=Patch->new(length=>.012,attack=>.001,decay=>.003,voices=>[$v]);
  srand(71);my$ref;{local$ENV{SYNTH_PERL_ONLY}=1;$ref=ref($root) ? Patch::mix_samples([map{$p->render($_,16000,16)}@$root]) : $p->render($root,16000,16)}my$r=rand();
  SKIP: {
   skip 'compiled Triangle not available before build',5 unless $Synth::Native::AVAILABLE && Synth::Native->can('_triangle');
   local$ENV{SYNTH_PERL_ONLY}=0;srand(71);my$pcm;my$actual=ref($root) ? Synth::Native::render($p,$root,16000,16,\$pcm) : $p->render($root,16000,16,\$pcm);
   is(rand(),$r,"$name random stream");ok(defined$pcm,"$name actually used native renderer");
   is($pcm,Synth::sample2wav($ref),"$name PCM parity");
   for my$c(0,1){my$max=0;for my$i(0..$#{$ref->[$c]}){my$d=abs($actual->[$c][$i]-$ref->[$c][$i]);$max=$d if$d>$max;}cmp_ok($max,'<',1e-6,"$name raw channel$c parity");}
  }
 }
}
{
 local *Synth::Native::_triangle;
 ok(!Synth::Native::_eligible(Voice->new(wave=>'triangle')),'old XS without Triangle selects Perl fallback');
 ok(!Synth::Native::_eligible(Voice->new(modulators=>[Voice->new(wave=>'triangle')])),'nested Triangle also falls back on old XS');
}
my$dir=tempdir(CLEANUP=>1);my$p=Patch->new(name=>'Fictional triangle',length=>.01,voices=>[Voice->new(wave=>'triangle',modulators=>[Voice->new(wave=>'triangle',volume_multiplier=>.001)])]);
my$s=Synth->new(samplerate=>8000,Patches=>{fixture=>$p});$s->render_patch_as_middle_c($p);
PatchBank->save_file("$dir/triangle.json",$s);my$loaded=PatchBank->read_file("$dir/triangle.json")->{patches}{fixture};
is($loaded->voices->[0]->wave,'triangle','bank restores root waveform');is($loaded->voices->[0]->modulators->[0]->wave,'triangle','bank restores nested triangle');
is_deeply($loaded->render(220,8000,16),$p->render(220,8000,16),'restored render identical');
my$m=FMPatchExplorer->new;my$copy=PatchBank->prepare_duplicate($s,'fixture')->{patch};is($copy->voices->[0]->wave,'triangle','duplication preserves triangle');
$s->render_patch_as_middle_c($p);my$before=$p->rendered_wave;my$before_sample=$p->rendered_sample;my$old_voice=$p->voices->[0];
ok(PatchRenderCache::valid($s,$p,[130.81278265]),'initial cache certified');
ok($m->set_wave($p,$old_voice,'sine',synth=>$s,preview=>sub{$s->render_patch_as_middle_c($p)}),'waveform edit is transactional');
is($p->voices->[0],$old_voice,'edit preserves GUI voice object');isnt($p->rendered_wave,$before,'new waveform replaces PCM');
ok(PatchRenderCache::valid($s,$p,[130.81278265]),'new waveform cache certified');
ok($m->undo($p,preview=>sub{$s->render_patch_as_middle_c($p)}),'shared Undo restores triangle');is($p->voices->[0]->wave,'triangle','Undo waveform');is($p->rendered_wave,$before,'Undo exact PCM');
my$stereo_mod=[[ (0)x160 ],[ (100)x160 ]];
my$mono_mod=[[ (50)x160 ]];
is_deeply(Voice::make_sine(8000,16,.02,220,1,1,0,$stereo_mod,0,1),Voice::make_sine(8000,16,.02,220,1,1,0,$mono_mod,0,1),'Triangle averages right-only stereo FM like sine');
my$opposite_mod=[[ (100)x160 ],[ (-100)x160 ]];
is_deeply(Voice::make_sine(8000,16,.02,220,1,1,0,$opposite_mod,0,1),Voice::make_sine(8000,16,.02,220,1,1,0,undef,0,1),'opposite-phase Triangle FM cancels');
my$history=$m->can_undo($p);my$cache=$p->{rendered_cache};
ok(!eval{$m->set_wave($p,$p->voices->[0],'noise',synth=>$s,preview=>sub{$p->rendered_wave('partial');die "Synthetic render failure\n"});1},'failed render reported');
is($p->voices->[0]->wave,'triangle','failure retains waveform');is($p->rendered_wave,$before,'failure restores PCM');is_deeply($p->{rendered_cache},$cache,'failure restores exact cache');is($m->can_undo($p),$history,'failed edit adds no Undo');
my$signature=PatchRenderCache::signature($s,$p,[220]);$p->voices->[0]->wave('sine');isnt(PatchRenderCache::signature($s,$p,[220]),$signature,'waveform participates in cache fingerprint');
is_deeply($s->Channels,[],'silent tests allocate no devices');done_testing;
