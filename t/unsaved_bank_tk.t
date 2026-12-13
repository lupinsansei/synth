use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import {}}
use Synth;
use Patch;
use PatchBank::Tk;
my $mw=MainWindow->new;
my $dir=tempdir(CLEANUP=>1);
my $synth=Synth->new(Patches=>{
 one=>Patch->new(name=>'One',voices=>[Voice->new(modulators=>[Voice->new])]),
 two=>Patch->new(name=>'Two',voices=>[Voice->new])});
my($selected,$save_path,$open_path,$answer)=('one',undef,undef,'Cancel');
my(@errors,@prompts,$applied,$closed,$fail_apply);
my $banks=PatchBank::Tk->new(parent=>$mw,capture=>sub{($synth,$selected)},
 choose_save=>sub{$save_path},choose_open=>sub{$open_path},
 confirm=>sub{push @prompts,$_[0];$answer},error=>sub{push @errors,$_[0]},
 apply=>sub{die 'Fixture render failed' if $fail_apply;my $b=shift;
  $synth=Synth->new(Patches=>$b->{patches},%{$b->{settings}});$selected=$b->{selected_patch};++$applied});
ok(!$banks->is_dirty,'initial defaults clean');
$selected='two';$synth->Patches->{one}->rendered_wave('cache');$synth->Keys->{held}=[];
ok(!$banks->is_dirty,'navigation and runtime state are ignored');
my $voice=$synth->Patches->{one}->voices->[0]->modulators->[0];
my $original=$voice->freq_multiplier;
$voice->freq_multiplier(7);
ok($banks->is_dirty,'nested voice edit detected even in unselected patch');
$voice->freq_multiplier($original);
ok(!$banks->is_dirty,'reverting edit restores clean state');
$synth->chord_memory(1);ok($banks->is_dirty,'persisted playback setting is an edit');
$synth->chord_memory(0);
$synth->chord_inversion('First');ok($banks->is_dirty,'inversion change is an unsaved edit');
$synth->chord_inversion('Root');ok(!$banks->is_dirty,'restoring inversion restores clean state');
$save_path="$dir/saved.synth.json";
ok($banks->save,'save establishes on-disk baseline');
my $other=Synth->new(Patches=>{new=>Patch->new(name=>'New',voices=>[Voice->new])});
$open_path="$dir/other.synth.json";PatchBank->save_file($open_path,$other);
$synth->Patches->{one}->attack(0.25);
my $edited=$synth;
for my $legacy (0,1) {
 ok(!$banks->open(legacy=>$legacy),'Cancel blocks '.($legacy?'legacy import':'Open'));
 is($synth,$edited,'Cancel keeps exact active objects');
 ok($banks->is_dirty,'Cancel retains dirty status');
}
ok(!$applied,'cancel never calls apply');
ok(!$banks->request_close(sub{++$closed}),'Cancel blocks close');
ok(!$closed,'close callback not run');
# Force a real atomic-save failure, not a mocked success/failure result.
$save_path="$dir/absent/bank.synth.json";
my $unsaved=PatchBank::Tk->new(parent=>$mw,capture=>sub{($synth,$selected)},
 choose_save=>sub{$save_path},choose_open=>sub{$open_path},confirm=>sub{'Save'},
 apply=>sub{die 'must not apply'},error=>sub{push @errors,$_[0]});
$synth->Patches->{one}->attack(0.5);
ok(!$unsaved->open,'Save failure blocks Open');
ok(!$unsaved->open(legacy=>1),'Save failure blocks import');
ok(!$unsaved->request_close(sub{++$closed}),'Save failure blocks close');
ok($unsaved->is_dirty,'save failure retains dirty status');
ok(!defined $unsaved->current_file,'failed Save As does not set filename');
$save_path=undef;
ok(!$unsaved->open,'cancelled Save As blocks Open');
ok(!$unsaved->open(legacy=>1),'cancelled Save As blocks import');
ok(!$unsaved->request_close(sub{++$closed}),'cancelled Save As blocks close');
is($synth,$edited,'all failed saves preserve current sounds');
$answer='Save';
ok($banks->open,'Save then Open succeeds');
is(PatchBank->read_file("$dir/saved.synth.json")->{patches}{one}->attack,0.5,'latest edits saved before replacement');
is($synth->Patches->{new}->name,'New','replacement applied');
ok(!$banks->is_dirty,'opened bank becomes clean');
$synth->Patches->{new}->attack(0.1);$answer='Discard';
$fail_apply=1;
ok(!$banks->open,'load/render failure reported after Discard');
ok($banks->is_dirty,'failed load does not accept discarded baseline');
$fail_apply=0;
$open_path=undef;
ok(!$banks->open,'cancelled chooser does not discard edits');
ok($banks->is_dirty,'cancelled chooser retains edits');
$open_path="$dir/old.json";
open my $fh,'>',$open_path or die $!;
print {$fh} JSON::PP->new->encode({Patches=>{old=>{name=>'Imported',voices=>[{wave=>'sine'}]}}});close $fh;
ok($banks->open,'automatic standard JSON legacy import succeeds');
ok(!defined $banks->current_file,'import never targets original dump for Save');
ok($banks->is_dirty,'import prompts even without further edits');
$answer='Save';$save_path=undef;
ok(!$banks->request_close(sub{++$closed}),'import Save As cancellation keeps window');
$save_path="$dir/imported.synth.json";
ok($banks->request_close(sub{++$closed}),'successful Save As permits close');
is($closed,1,'only approved close callback ran');
ok(!$banks->is_dirty,'successful Save As clears dirty state');
# Exercise the real three-button Tk dialog without manual input or audio.
delete $banks->{confirm};
$synth->Patches->{old}->attack(0.2);
$mw->after(20,sub {
 my ($dialog)=grep{$_->isa('Tk::Dialog')} $mw->children;
 is_deeply([map{$dialog->Subwidget('B_'.$_)->cget('-text')}qw(Save Discard Cancel)],
  ['Save','Discard','Cancel'],'real dialog offers all choices');
 is($dialog->{default_button},$dialog->Subwidget('B_Cancel'),'default is non-destructive');
 $dialog->Subwidget('B_Cancel')->invoke;
});
ok(!$banks->request_close(sub{++$closed}),'real dialog Cancel blocks close');
$mw->destroy;
done_testing;
