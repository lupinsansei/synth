use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
BEGIN {
    $INC{'MIDI/Pitch.pm'}=__FILE__;
    package MIDI::Pitch;
    sub import {no strict 'refs'; *{caller().'::name2freq'}=sub {die 'No rendering in sustain tests'};}
}
{
    package Win32::Sound::WaveOut;
    our $fail_write;
    sub new {bless {rate=>$_[1],done=>0,paused=>0},$_[0]}
    sub Load {$_[0]{pcm}=$_[1]}
    sub Write {die 'Synthetic write failure' if $fail_write;$_[0]{writes}++}
    sub Status {$_[0]{done} || !$_[0]{writes}}
    sub Pause {$_[0]{paused}++;die 'Synthetic pause failure' if $_[0]{fail_pause};$_[0]{done}=1}
    package SustainPatch;
    sub rendered_frequency {440}
}
use Synth;
use PatchBank;
use Patch;
my $patch=bless {rendered_wave=>'UNCHANGED'},'SustainPatch';
my $s=Synth->new(Patches=>{});
ok(!$s->sustain,'sustain defaults off');
my $plain=$s->play_keyboard_patch($patch,'z',440);
$s->release_keyboard_note('z');
is($plain->[0]{paused},1,'default key release stops voice');
$s->sustain(1);
for my $mode ('Together','Arpeggio') {
    $s->chord_memory(1);$s->chord_mode($mode);
    my $first=$s->play_keyboard_patch($patch,'z',440);
    is(scalar @$first,4,"$mode all chord tones play");
    ok(!defined $s->play_keyboard_patch($patch,'z',440),"$mode held-key repeats suppressed");
    $s->release_keyboard_note('z');
    is_deeply([map{$_->{paused}}@$first],[(0)x4],"$mode release leaves full buffers running");
    ok(!exists $s->Keys->{z},"$mode key detached for retrigger");
    my $second=$s->play_keyboard_patch($patch,'z',440);
    isnt($second->[0],$first->[0],"$mode same key retriggers independently");
    $s->sustain(0);
    is_deeply([map{$_->{paused}}@$first],[(1)x4],"$mode disable releases deferred tones");
    is_deeply([map{$_->{paused}}@$second],[(0)x4],"$mode disable leaves held key playing");
    $s->release_keyboard_note('z');
    is_deeply([map{$_->{paused}}@$second],[(1)x4],"$mode held key releases normally afterwards");
    $s->sustain(1);
}
$s->chord_memory(0);
my $done=$s->play_keyboard_patch($patch,'z',440);
$s->release_keyboard_note('z');$done->[0]{done}=1;
my $fresh=$s->play_keyboard_patch($patch,'z',440);
is(scalar @{$s->{sustained_voices}},0,'naturally completed voices pruned before new note');
$s->sustain(0);
is($fresh->[0]{paused},0,'old completed slot never stops newly reused slot');
$s->release_keyboard_note('z');
$s->sustain(1);
my $melody=$s->play_patch($patch,'mini-sequencer',440);
my $kick=$s->play_patch($patch,'mini-kick',220);
my $slice=$s->play_slice(pack('s<*',1,2),'slice');
$s->stop_patch('slice');
is($slice->[0]{paused},1,'raw Slice release unaffected by sustain');
my $tail=$s->play_keyboard_patch($patch,'z',440);$s->release_keyboard_note('z');
my $held=$s->play_keyboard_patch($patch,'x',493);
$s->stop_keyboard;
is($tail->[0]{paused},1,'focus/mode cleanup releases deferred voices');
is($held->[0]{paused},1,'focus/mode cleanup releases held keyboard voices');
is($melody->[0]{paused},0,'keyboard cleanup leaves sequencer playing');
is($kick->[0]{paused},0,'keyboard cleanup leaves kick playing');
$s->stop_patch('mini-sequencer');$s->stop_patch('mini-kick');
is($melody->[0]{paused},1,'sequencer Stop unaffected');
my $bad=$s->play_keyboard_patch($patch,'z',440);$s->release_keyboard_note('z');
$bad->[0]{fail_pause}=1;
ok(!eval{$s->sustain(0);1},'release failure reported');
ok(!$s->sustain,'toggle is off even if release fails');
$bad->[0]{fail_pause}=0;$s->stop_all;
is($bad->[0]{paused},2,'Panic can retry failed deferred release');
is_deeply($s->Keys,{},'Panic clears held keys');
is(scalar(grep{defined $_}@{$s->Channels}),0,'Panic clears all channels');
$s->sustain(1);
for(1..20) {my $v=$s->play_keyboard_patch($patch,'z',440);$s->release_keyboard_note('z');$v->[0]{done}=1;}
$s->_prune_sustained;
is(scalar @{$s->{sustained_voices}},0,'finished repetitions do not accumulate deferred handles');
{
 local $Win32::Sound::WaveOut::fail_write=1;
 ok(!eval{$s->play_keyboard_patch($patch,'fail',440);1},'failed playback rejected');
 ok(!exists $s->Keys->{fail} && !exists $s->{keyboard_keys}{fail},'failed playback leaves no phantom held key');
}
$s->stop_all;
my $saved=Synth->new(Patches=>{test=>Patch->new(name=>'test',voices=>[Voice->new])},sustain=>1);
my $bank=PatchBank->capture($saved);
ok(!exists $bank->{synth}{sustain},'sustain excluded from saved banks');
is($patch->{rendered_wave},'UNCHANGED','sustain never changes source PCM');
done_testing;
