use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use MiniSequencer;
my $n=0;
my $seq=MiniSequencer->new(rng=>sub{(($n++*7)%31)/31});
is(scalar @{$seq->steps},16,'sixteen steps');
my $first=join(',',map{defined $_?$_:'rest'}@{$seq->steps});
$seq->randomise;
isnt(join(',',map{defined $_?$_:'rest'}@{$seq->steps}),$first,'another click produces another phrase');
for my $scale (@{MiniSequencer->scales}) {
 $seq->scale($scale); $seq->randomise;
 my %allowed=map{$_=>1}($scale eq 'Major'?(0,2,4,5,7,9,11):$scale eq 'Minor'?(0,2,3,5,7,8,10):(0,3,5,7,10));
 ok(!grep({defined $_ && !$allowed{$_%12}}@{$seq->steps}),"notes stay in $scale");
 cmp_ok(scalar(grep{defined $_}@{$seq->steps}),'>=',4,'always has notes, not a silent random loop');
}
my $root=MiniSequencer->new(rng=>sub{0});
is($root->frequency(0,69),440,'MIDI pitch to frequency');
is($root->label(0,48),'C3','readable note names');
is($root->label(1,48),'--','rest label');
$root->toggle(0); ok(!defined $root->frequency(0,48),'click can mute a step');
$root->toggle(0); is($root->frequency(0,69),440,'click restores a scale note');
my $copy=$root->steps; $copy->[0]=99;
is($root->midi(0,48),48,'returned pattern cannot mutate model');
ok(!eval{$root->toggle(16);1},'invalid step rejected');
ok(!eval{$root->scale('invalid');1},'invalid scale rejected');
# Change the random source after generating the phrase: restoring is not rerolling.
my ($random,$draws)=(0,0);
my $muting=MiniSequencer->new(rng=>sub{$draws++;return $random});
my $phrase=$muting->steps;
$muting->toggle(0);
is($muting->label(0,48),'--','muted root is displayed as a rest');
my $before_restore=$draws;
$random=0.99;
$muting->toggle(0);
is($muting->steps->[0],0,'zero-semitone pitch is restored, not treated as absent');
is($draws,$before_restore,'unmute consumes no random numbers');
is_deeply($muting->steps,$phrase,'muting and restoring preserves the full phrase');
$muting->toggle(1);
is($muting->steps->[1],22,'an original rest still generates a note in the selected scale');
my $generated=$muting->steps;
$muting->toggle(0);$muting->toggle(1);
$muting->scale('Major');$random=0;
$before_restore=$draws;
$muting->toggle(1);$muting->toggle(0);
is_deeply($muting->steps,$generated,'separate steps restore their own pitches in either order, even after changing scale');
is($draws,$before_restore,'restoring multiple notes does not advance random source');
$muting->toggle(1);$muting->toggle(1);
is($muting->steps->[1],22,'repeated mute cycles retain the generated pitch');
$muting->toggle(1); # remember 22, then replace the entire phrase with one containing a rest here
$muting->randomise;
ok(!defined $muting->steps->[1],'new random phrase has its own rest');
$random=0.99;
$muting->toggle(1);
is($muting->steps->[1],23,'randomising discards remembered pitches instead of resurrecting the old phrase');
is($muting->steps->[0],0,'another step in the new phrase stays unchanged');
# Manual edits are chromatic offsets in the same two-octave range, not random draws.
my $edit_draws=0;
my $editable=MiniSequencer->new(rng=>sub{$edit_draws++;0});
my $untouched=$editable->steps;
my $draws_before_edit=$edit_draws;
for my $pitch (0..23) {
    is($editable->set_pitch(2,$pitch),$pitch,"select pitch offset $pitch");
    is($editable->midi(2,48),48+$pitch,'selected note has the requested MIDI pitch');
}
my $expected=[@$untouched];$expected->[2]=23;
is_deeply($editable->steps,$expected,'only the selected step changes');
is($edit_draws,$draws_before_edit,'manual pitch editing never consumes randomness');
$editable->toggle(2);$editable->set_pitch(2,1);
is($editable->steps->[2],1,'choosing a pitch replaces a muted note and enables it');
$editable->toggle(2);$editable->toggle(2);
is($editable->steps->[2],1,'mute/restore remembers the manually selected chromatic pitch');
is($editable->scale,'Minor pentatonic','manual chromatic editing leaves the randomisation scale unchanged');
my $valid=$editable->steps;
for my $bad (undef,-1,24,'1.5','1e1',"2\n",'no',[]) {
    ok(!eval{$editable->set_pitch(2,$bad);1},'invalid manual pitch rejected');
    is_deeply($editable->steps,$valid,'rejected pitch leaves the phrase unchanged');
}
for my $bad (undef,-1,16,'1.5',"2\n",[]) {
    ok(!eval{$editable->set_pitch($bad,3);1},'invalid manual step rejected');
    is_deeply($editable->steps,$valid,'rejected index leaves the phrase unchanged');
}
my $choices=$editable->pitch_options(48);
is(scalar @$choices,24,'picker exposes exactly two chromatic octaves');
is_deeply($choices->[0],['C3',0],'picker starts at the root');
is_deeply($choices->[-1],['B4',23],'picker ends below the next root octave');
is_deeply($editable->pitch_options(96)->[-1],['B8',23],'labels follow the upper supported octave');
ok(!eval{$editable->pitch_options(104);1},'invalid picker root rejected');
done_testing;
