use strict;use warnings;use Test::More;use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import{no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265}}}
use Tk;use Synth;use Patch;use PatchBank::Tk;
my $mw=MainWindow->new;my $patch=Patch->new(name=>'Source',length=>0.001,voices=>[Voice->new]);my $synth=Synth->new(Patches=>{Source=>$patch});
my ($selected,$choice,@errors,$inserted)=('Source',undef);
my $banks=PatchBank::Tk->new(parent=>$mw,capture=>sub{($synth,$selected)},apply=>sub{},error=>sub{push @errors,$_[0]},choose_duplicate=>sub{$choice},insert_duplicate=>sub{my $c=shift;$synth->Patches->{$c->{name}}=$c->{patch};$selected=$c->{name};++$inserted});
ok(!$banks->duplicate,'cancel duplicate returns without insertion');ok(!$banks->is_dirty,'cancel does not dirty the bank');is(scalar @errors,0,'cancel gives no error');
$choice='Source';ok(!$banks->duplicate,'duplicate existing name rejected');is(scalar keys %{$synth->Patches},1,'duplicate name leaves bank untouched');
$choice='Source copy';
{no warnings 'redefine';local *Synth::render_patch_as_middle_c=sub{die 'Fixture silent render failure'};
ok(!$banks->duplicate,'render failure handled by controller');}
is($selected,'Source','render failure keeps original selection');ok(!$banks->is_dirty,'render failure keeps clean bank');
like($errors[-1],qr/Fixture silent render failure/,'render failure explained');
ok($banks->duplicate,'successful duplication inserted after rendering');is($inserted,1,'insertion callback called once');is($selected,'Source copy','new copy selected');ok($banks->is_dirty,'copy is unsaved bank content');
# Exercise the actual name dialog, including typing focus, not just injected choices.
delete $banks->{choose_duplicate};
for my $answer ('Cancel','Duplicate','close') {
 $mw->after(30,sub{
  my($dialog)=grep{$_->isa('Tk::DialogBox')} $mw->children;
  ok($dialog,'real name dialog is open');
  my $entry=$dialog->Subwidget('entry');
  is($entry->get,'Suggested copy','name field starts with unique suggestion');
  is($dialog->cget('-focus'),$entry,'typing focus belongs to name entry, not synth keyboard');
  $entry->delete(0,'end');$entry->insert(0,'Chosen name');
  if($answer eq 'close'){$dialog->protocol('WM_DELETE_WINDOW')->Call;}
  else {$dialog->Subwidget('B_'.$answer)->invoke;}
 });
 my $name=$banks->_duplicate_name('Suggested copy');
 is($name,$answer eq 'Duplicate'?'Chosen name':undef,'dialog choice or close behaves as expected');
}
$mw->destroy;done_testing;
