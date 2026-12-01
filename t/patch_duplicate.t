use strict;use warnings;use utf8;use Test::More;use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use Scalar::Util qw(refaddr);use File::Temp qw(tempdir);
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import{no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265}}}
use Synth;use Patch;use PatchBank;use FMPatchExplorer;
my $patch=Patch->new(name=>'Favourite',length=>0.01,attack=>0.001,decay=>0.002,chord=>1,baked_chord_type=>'Minor 7th',voices=>[
 Voice->new(pan=>0.37,tuned=>1,freq_multiplier=>2,volume_multiplier=>0.1,delay=>1,
 modulators=>[Voice->new(pan=>-0.2,freq_multiplier=>-0.5,volume_multiplier=>0.01,
 modulators=>[Voice->new(freq_multiplier=>3,volume_decay=>0.000001)])])]);
my $synth=Synth->new(Patches=>{Favourite=>$patch});my $explorer=FMPatchExplorer->new;
$explorer->set_pan($patch,0,0.42);$explorer->keep($patch);
$patch->rendered_wave('ORIGINAL CACHE');$patch->rendered_sample([[11],[22]]);$patch->rendered_frequency(100);
$patch->voices->[0]{sample}=['VOICE CACHE'];$patch->{private_runtime}='not sound settings';
my $original=PatchBank->capture($synth);my $renders=0;
my $candidate=PatchBank->prepare_duplicate($synth,'Favourite',render=>sub{
 my $copy=shift;++$renders;
 ok(!exists $copy->{rendered_wave} && !exists $copy->{rendered_sample} && !exists $copy->{rendered_frequency},'render receives no source audio caches');
 ok(!exists $copy->{private_runtime},'unrelated runtime data is not copied');
 ok(!exists $copy->voices->[0]{sample},'voice caches are not copied');
 $synth->render_patch_as_middle_c($copy);
});
is($renders,1,'candidate is rendered exactly once before insertion');
is($candidate->{name},'Favourite copy','unique default name');
is(scalar keys %{$synth->Patches},1,'staging never inserts the copy');
is($patch->rendered_wave,'ORIGINAL CACHE','original PCM cache untouched');
is_deeply($patch->rendered_sample,[[11],[22]],'original sample reference is unchanged');
is_deeply(PatchBank->capture($synth),$original,'original settings unchanged during staging');
my $copy=$candidate->{patch};
is($copy->name,'Favourite copy','copy has the new bank/display name');
ok(defined $copy->rendered_wave,'candidate has its own fresh rendered audio');
is_deeply($explorer->snapshot($copy),$explorer->snapshot($patch),'all sound settings and nested modulators copied');
isnt(refaddr($copy),refaddr($patch),'patch is independent');
isnt(refaddr($copy->voices),refaddr($patch->voices),'root voice array is independent');
isnt(refaddr($copy->voices->[0]),refaddr($patch->voices->[0]),'voice object is independent');
isnt(refaddr($copy->voices->[0]->modulators->[0]->modulators->[0]),refaddr($patch->voices->[0]->modulators->[0]->modulators->[0]),'deepest modulator independent');
is($explorer->can_undo($copy),0,'source Undo history is not copied');is($explorer->can_undo($patch),1,'source Undo retained');
$copy->voices->[0]->modulators->[0]->modulators->[0]->freq_multiplier(7);
is($patch->voices->[0]->modulators->[0]->modulators->[0]->freq_multiplier,3,'deep edit does not affect original');
$patch->voices->[0]->pan(-0.7);is($copy->voices->[0]->pan,0.42,'original edits do not affect duplicate');
$synth->Patches->{$candidate->{name}}=$copy;
is(PatchBank->duplicate_name($synth,'Favourite'),'Favourite copy 2','second default avoids existing copy');
$synth->Patches->{'Favourite copy 2'}=$copy;
is(PatchBank->duplicate_name($synth,'Favourite'),'Favourite copy 3','suffix skips multiple collisions');delete $synth->Patches->{'Favourite copy 2'};
my $dir=tempdir(CLEANUP=>1);my $path="$dir/copies.synth.json";
PatchBank->save_file($path,$synth,selected_patch=>'Favourite copy');my $loaded=PatchBank->read_file($path);
my $restored=Synth->new(Patches=>$loaded->{patches},%{$loaded->{settings}});
is_deeply(PatchBank->capture($restored,selected_patch=>'Favourite copy'),PatchBank->capture($synth,selected_patch=>'Favourite copy'),'both independently edited sounds survive save/load');
is($loaded->{selected_patch},'Favourite copy','duplicated selection round-trips');
$loaded->{patches}{'Favourite copy'}->voices->[0]->modulators->[0]->freq_multiplier(9);
is($loaded->{patches}{Favourite}->voices->[0]->modulators->[0]->freq_multiplier,-0.5,'loaded copy remains independent');
for my $name ('Favourite', '', '   ',"bad\nname",'x'x1025) {
 my $rendered=0;
 ok(!eval{PatchBank->prepare_duplicate($synth,'Favourite',name=>$name,render=>sub{$rendered++});1},'invalid or duplicate name rejected');
 is($rendered,0,'bad name rejected before rendering');
}
ok(!eval{PatchBank->prepare_duplicate($synth,'absent');1},'missing source rejected');
my $count=scalar keys %{$synth->Patches};
ok(!eval{PatchBank->prepare_duplicate($synth,'Favourite',name=>'Failed',render=>sub{$_[0]->voices->[0]->pan(1);die 'Fixture render failure'});1},'render failure propagates');
is(scalar keys %{$synth->Patches},$count,'failed render cannot insert a patch');
is($patch->voices->[0]->pan,-0.7,'failed candidate mutations do not affect original');
my $small=Patch->new(name=>'Small',length=>0.001,voices=>[Voice->new]);
my $many=Synth->new(Patches=>{map{("p$_"=>$small)}1..128});
ok(!eval{PatchBank->prepare_duplicate($many,'p1',render=>sub{die 'Render must not run'});1},'129th patch rejected');like($@,qr/1\.\.128/,'patch-limit error is specific');
my $padding=Patch->new(name=>'Padding',voices=>[Voice->new(modulators=>[map{Voice->new}1..253])]);
my $full=Synth->new(Patches=>{Small=>$small,Padding=>$padding});
my $last=PatchBank->prepare_duplicate($full,'Small',render=>sub{});
is(PatchBank->voice_count($full->Patches),255,'capacity fixture has 255 voices');
$full->Patches->{Last}=$last->{patch};is(PatchBank->voice_count($full->Patches),256,'copy may fill last voice slot');
ok(!eval{PatchBank->prepare_duplicate($full,'Small',render=>sub{die 'Must not render'});1},'257th total voice rejected');like($@,qr/too many/,'voice-limit error is specific');
my $missing=Patch->new(name=>'Missing WAV',voices=>[Voice->new(wave=>'file',file=>"$dir/absent.wav")]);
my $samples=Synth->new(Patches=>{Sample=>$missing});
my $sample_copy=PatchBank->prepare_duplicate($samples,'Sample',render=>sub{});
is($sample_copy->{patch}->voices->[0]->file,$missing->voices->[0]->file,'WAV reference copied, not file contents');
ok(!eval{PatchBank->prepare_duplicate($samples,'Sample');1},'missing WAV fails the silent render before insertion');
is(scalar keys %{$samples->Patches},1,'missing asset leaves bank intact');
my $long_name='x'x1024;my $long_bank=Synth->new(Patches=>{$long_name=>$small});
is(length(PatchBank->duplicate_name($long_bank,$long_name)),1024,'suggested name respects maximum name length');
my $unicode=Synth->new(Patches=>{'Cloche café'=>$small});
is(PatchBank->prepare_duplicate($unicode,'Cloche café',render=>sub{})->{name},'Cloche café copy','Unicode names duplicate normally');
my $nested=Voice->new;for(1..8){$nested=Voice->new(modulators=>[$nested]);}
my $deep=Synth->new(Patches=>{Deep=>Patch->new(name=>'Deep',voices=>[$nested])});
ok(PatchBank->prepare_duplicate($deep,'Deep',render=>sub{}),'maximum permitted modulator depth can be copied');
$nested=Voice->new(modulators=>[$nested]);$deep->Patches->{Deep}->voices([$nested]);
ok(!eval{PatchBank->prepare_duplicate($deep,'Deep',render=>sub{die 'Must not render'});1},'excessive modulator depth rejected before rendering');
like($@,qr/deeply nested/,'depth failure is explained');
done_testing;
