use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Storable qw(dclone);
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import {no strict 'refs';*{caller().'::name2freq'}=sub {130.81278265}}}
use PatchEnvelope;
use FMPatchExplorer;
use Synth;
use Patch;
use PatchBank;
use Audio::Wav;
my $settings={attack=>0.01,decay=>0.02,length=>0.04};
is_deeply(PatchEnvelope::validate($settings),$settings,'seconds accepted without rescaling');
for my $key (@PatchEnvelope::KEYS) {
 for my $value (undef,'','bad','NaN','Inf','-Inf',-0.01,60.01,[],{}) {
  ok(!eval{PatchEnvelope::validate({%$settings,$key=>$value});1},"invalid $key rejected");
 }
}
ok(!eval{PatchEnvelope::validate({%$settings,extra=>1});1},'unknown fields rejected');
is(PatchEnvelope::validate({attack=>0,decay=>0,length=>0})->{length},0,'automatic length remains zero');
is(PatchEnvelope::validate({attack=>60,decay=>60,length=>60})->{attack},60,'existing bank upper limit accepted');
my $patch=Patch->new(name=>'Envelope fixture',length=>0.04,attack=>0,decay=>0.04,
 voices=>[Voice->new(volume_decay=>0,modulators=>[Voice->new(freq_multiplier=>2,volume_decay=>0)])]);
my $synth=Synth->new(Patches=>{fixture=>$patch},samplerate=>8000);
my $manager=FMPatchExplorer->new(rng=>sub{die 'Unexpected reroll'});
my $render=sub{$synth->render_patch_as_middle_c($_[0])};$render->($patch);
my $initial=$manager->snapshot($patch);my $pcm=$patch->rendered_wave;
$manager->keep($patch);
ok($manager->set_envelope($patch,$settings,preview=>$render),'envelope transaction renders');
is_deeply($manager->snapshot($patch)->{voices},$initial->{voices},'oscillators and FM untouched');
is_deeply([map{$patch->$_}@PatchEnvelope::KEYS],[0.01,0.02,0.04],'all three values applied together');
is(scalar @{$patch->rendered_sample->[0]},320,'requested render duration retained');
isnt($patch->rendered_wave,$pcm,'existing envelope renderer changes audio');
ok($synth->has_reference_render($patch),'render cache refreshed');
is($manager->can_undo($patch),1,'one shared Undo entry');
ok(!$manager->set_envelope($patch,$settings,preview=>sub{die 'No-op rendered'}),'unchanged Apply does not render');
$manager->undo($patch,preview=>$render);
is_deeply($manager->snapshot($patch),$initial,'Undo restores complete snapshot');
is($patch->rendered_wave,$pcm,'Undo restores exact PCM');
is($manager->can_undo($patch),0,'group restored with one Undo');
my $cache={map{$_=>$patch->{$_}}qw(rendered_wave rendered_sample rendered_frequency rendered_cache)};
my $anchor=dclone($manager->_state($patch)->{anchor});
ok(!eval{$manager->set_envelope($patch,$settings,preview=>sub{$_[0]->rendered_wave('partial');delete $_[0]{rendered_cache};die "Fixture render failure\n"});1},'render failure reported');
is_deeply($manager->snapshot($patch),$initial,'failed Apply restores settings');
is_deeply({map{$_=>$patch->{$_}}keys %$cache},$cache,'failure restores audio and cache metadata');
is_deeply($manager->_state($patch)->{anchor},$anchor,'failure preserves variation keeper');
is($manager->can_undo($patch),0,'failure adds no Undo entry');
is(PatchEnvelope::warning($patch,8000),'','fitting envelope has no warning');
$patch->attack(0.03);$patch->decay(0.03);
like(PatchEnvelope::warning($patch,8000),qr/exceeds.*render window/,'fixed-window truncation warning');
$manager->set_envelope($patch,$settings,preview=>$render);
my $dir=tempdir(CLEANUP=>1);my $path="$dir/fictional.synth.json";
PatchBank->save_file($path,$synth);
my $loaded=PatchBank->read_file($path)->{patches}{fixture};
is_deeply([map{$loaded->$_}@PatchEnvelope::KEYS],[map{$settings->{$_}}@PatchEnvelope::KEYS],'save/load keeps fields');
my $copy=PatchBank->prepare_duplicate($synth,'fixture')->{patch};
is_deeply([map{$copy->$_}@PatchEnvelope::KEYS],[map{$patch->$_}@PatchEnvelope::KEYS],'duplication keeps fields');
my $wav="$dir/fictional.wav";my $writer=Audio::Wav->new->write($wav,{bits_sample=>16,sample_rate=>8000,channels=>1});
$writer->write(2000) for 1..160;$writer->finish;
my $sample=Patch->new(name=>'Sample fixture',length=>0,attack=>0.002,decay=>0.03,
 voices=>[Voice->new(wave=>'file',file=>$wav,tuned=>0,volume_decay=>0)]);
my $auto=Synth->new(Patches=>{sample=>$sample},samplerate=>8000);
$auto->render_patch_as_middle_c($sample);
is(scalar @{$sample->rendered_sample->[0]},160,'automatic sample duration retained');
like(PatchEnvelope::warning($sample,8000),qr/0\.02 s render window/,'automatic sample truncation warning uses source duration');
$sample->echo_enabled(1);$sample->echo_ms(20);$sample->echo_level(0.5);$sample->echo_repeats(2);
$auto->render_patch_as_middle_c($sample);
like(PatchEnvelope::warning($sample,8000),qr/0\.02 s render window/,'echo tail is not mistaken for envelope headroom');
$manager->set_envelope($sample,{attack=>0.001,decay=>0.01,length=>0},preview=>sub{$auto->render_patch_as_middle_c($_[0])});
is($sample->length,0,'editing envelope never replaces automatic duration');
is(PatchEnvelope::warning($sample,8000),'','short auto-duration envelope fits');
$sample->attack(0);$sample->decay(0);
like(PatchEnvelope::warning($sample,8000),qr/will be silent/,'zero envelope warning');
done_testing;
