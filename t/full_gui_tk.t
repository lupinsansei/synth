use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use Test::More;
BEGIN {
 $INC{'MIDI/Pitch.pm'}=__FILE__;
 package MIDI::Pitch;
 sub import {
  my $caller=caller; no strict 'refs';
  *{$caller.'::name2freq'}=sub{my $note=shift;die 'Fixture pitch supports c3 only' unless $note eq 'c3';return 130.81278265};
  *{$caller.'::pitch2name'}=sub { my @n=('c','c#','d','d#','e','f','f#','g','g#','a','a#','b'); my $p=shift; return $n[$p%12].(int($p/12)-1) };
  *{$caller.'::name2pitch'}=sub { return 48 };
 }
 $INC{'Win32/Sound.pm'}=__FILE__;
 package Win32::Sound; sub import {}
 package Win32::Sound::WaveOut;
 our $writes=0;
 sub new {bless {rate=>$_[1]},$_[0]}
 sub Status {!$_[0]{writes} || $_[0]{paused}}
 sub Load {$_[0]{pcm}=$_[1]}
 sub Write {$writes++;$_[0]{writes}++}
 sub Pause {die 'Simulated pause error' if $_[0]{fail_pause};$_[0]{paused}++}
}
use Tk;
use SuperSpinbox;
use File::Temp qw(tempdir);
use Cwd qw(abs_path);
use PatchBank::Tk;
use PatchBank;
use WavExport::Tk;
use VoiceSample::Tk;
use MiniSequencer::Tk;
use ToneFilter::Tk;
use Echo::Tk;
use PatchEnvelope::Tk;
my $envelope;
my $envelope_constructor=PatchEnvelope::Tk->can('new');
my $echo;
my $echo_constructor=Echo::Tk->can('new');
my $tone;
my $tone_constructor=ToneFilter::Tk->can('new');
my $dir=tempdir(CLEANUP=>1);
local $ENV{APPDATA}=$dir;
my $octave_file=File::Spec->catfile($dir,'perl-synth-sequencer-octave');
open my $pref,'>',$octave_file or die $!;
print {$pref} "5\n";
close $pref or die $!;
my $bank_path="$dir/round-trip.synth.json";
my $sample_choice=File::Spec->catfile($dir,'fictional-gui.wav');
my $sample_writer=Audio::Wav->new->write($sample_choice,{bits_sample=>16,sample_rate=>44100,channels=>2});
$sample_writer->write(1000,-1000) for 1..32;$sample_writer->finish;
my (@sample_controls,@sample_errors);
my $sample_constructor=VoiceSample::Tk->can('new');

my ($banks,@errors,$open_path,$duplicate_choice);
my $unsaved_answer='Discard';
$open_path=$bank_path;
my $bank_constructor=PatchBank::Tk->can('new');
my $captured;
my $exporter;
my $export_constructor=WavExport::Tk->can('new');
my @delay_controls;
my @number_controls;
my $sequencer;
my $sequencer_constructor=MiniSequencer::Tk->can('new');
my $spinbox_constructor=SuperSpinbox->can('new');
my $constructor=MainWindow->can('new');
{
 no warnings qw(redefine once);
 local *PatchBank::Tk::new=sub {my($class,%args)=@_;$banks=$bank_constructor->($class,%args,choose_save=>sub{$bank_path},choose_open=>sub{$open_path},choose_duplicate=>sub{$duplicate_choice},confirm=>sub{$unsaved_answer},error=>sub{push @errors,$_[0]});return $banks};
 local *PatchEnvelope::Tk::new=sub {my($class,%args)=@_;$envelope=$envelope_constructor->($class,%args);return $envelope};
 local *WavExport::Tk::new=sub {my($class,%args)=@_;$exporter=$export_constructor->($class,%args,choose_save=>sub{"$dir/gui.wav"},error=>sub{push @errors,$_[0]});return $exporter};
 local *SuperSpinbox::new=sub {
   my($class,%args)=@_;
   my $control=$spinbox_constructor->($class,%args);
   push @number_controls,$control;
   push @delay_controls,$control if $args{places}==3 && $args{min}==0;
   return $control;
 };
 local *Echo::Tk::new=sub { $echo=$echo_constructor->(@_); return $echo };
 local *ToneFilter::Tk::new=sub { $tone=$tone_constructor->(@_); return $tone };
 local *MiniSequencer::Tk::new=sub { $sequencer=$sequencer_constructor->(@_); return $sequencer };
 local *VoiceSample::Tk::new=sub {
   my($class,%args)=@_;
   my $control=$sample_constructor->($class,%args,choose_open=>sub{$sample_choice},error=>sub{push @sample_errors,$_[0]});
   push @sample_controls,$control;return $control;
 };
 local *MainWindow::new=sub {$captured=$constructor->(@_);return $captured};
 local *Tk::MainLoop=sub {
   my $window=$captured;
   ok($window, 'full synth GUI starts with real Tk and fake external audio');
   $window->update;
   ok(!$banks->is_dirty,'initial rendered GUI is clean');
   is($sequencer->{octave},5,'GUI restores the saved sequencer octave');
   $sequencer->shift_octave(-1);
   open my $updated,'<',$octave_file or die $!;
   chomp(my $saved_octave=<$updated>);
   close $updated;
   is($saved_octave,4,'octave button persists the new preference immediately');
   ok(@delay_controls,'voice Delay widgets use non-negative bounds');
   if (@delay_controls) {
     my $control=$delay_controls[0];
     ok($control->set(-1),'real Delay widget handles negative entry at its lower bound');
     is(${$control->{variable}},0,'real Delay widget clamps negative input to zero');
   }
   ok($tone->{apply}->ismapped && $tone->{entry}->ismapped,'low-pass control visible in actual GUI');
   is($tone->{value},0,'tone initially bypassed');
   my ($tone_synth,$tone_name)=$banks->{capture}->();
   my $tone_patch=$tone_synth->Patches->{$tone_name};
   my $bypass_pcm=$tone_patch->rendered_wave;
   $tone->{entry}->delete(0,'end');$tone->{entry}->insert(0,'700');
   $tone->{apply}->invoke;
   is($tone_patch->tone_cutoff,700,'Apply tone commits cutoff to selected patch');
   isnt($tone_patch->rendered_wave,$bypass_pcm,'GUI tone edits replace cached PCM');
   ok($banks->is_dirty,'tone edit marks bank dirty');
   my @tone_widgets;my $tone_walk;$tone_walk=sub {for my $w ($_[0]->children) {push @tone_widgets,$w;$tone_walk->($w)}};
   $tone_walk->($window);
   my ($tone_undo)=grep {$_->isa('Tk::Button') && ($_->cget('-text')//'') eq 'Undo'} @tone_widgets;
   is($tone_undo->cget('-state'),'normal','tone shares explorer Undo button');
   $tone_undo->invoke;
   is($tone_patch->tone_cutoff,0,'actual Undo restores bypass');
   is($tone->{value},0,'Undo refreshes tone field');
   is($tone_patch->rendered_wave,$bypass_pcm,'GUI Undo restores exact original PCM');
   ok(!$banks->is_dirty,'Undo of tone returns bank to clean state');
   $tone->{value}='invalid';$tone->{apply}->invoke;
   like($tone->{status},qr/Tone unchanged: Cutoff must/,'invalid cutoff shown inline');
   is($tone_patch->tone_cutoff,0,'invalid edit preserves cutoff');
   $tone->{value}=900;
   {no warnings 'redefine';local *Synth::render_patch_as_middle_c=sub {die "Fixture tone render failure\n"};$tone->{apply}->invoke;}
   like($tone->{status},qr/Fixture tone render failure/,'failed tone render shown inline');
   is($tone_patch->tone_cutoff,0,'failed GUI render rolls back cutoff');
   is($tone_patch->rendered_wave,$bypass_pcm,'failed GUI render retains cached sound');
   ok(!$banks->is_dirty,'failed tone edit keeps bank clean');
   my $envelope_tabs=$envelope->widget->parent->parent;
   $envelope_tabs->raise('envelope');$window->update;
   for my $control ($envelope->{apply},map{$envelope->{$_.'_entry'}}@PatchEnvelope::KEYS) {
     ok($control->ismapped && $control->rootx >= $window->rootx && $control->rootx+$control->width <= $window->rootx+$window->width && $control->rooty+$control->height <= $window->rooty+$window->height,'envelope control visible at current DPI');
   }
   my @original_envelope=map{$tone_patch->$_}@PatchEnvelope::KEYS;
   my $before_envelope_writes=$Win32::Sound::WaveOut::writes;
   my $before_envelope_pcm=$tone_patch->rendered_wave;
   $envelope->{attack_entry}->delete(0,'end');$envelope->{attack_entry}->insert(0,'0.02');
   $envelope->{decay_entry}->delete(0,'end');$envelope->{decay_entry}->insert(0,'0.2');
   $envelope->{length_entry}->delete(0,'end');$envelope->{length_entry}->insert(0,'0.1');
   is_deeply([map{$tone_patch->$_}@PatchEnvelope::KEYS],\@original_envelope,'typing envelope fields does not change patch');
   $envelope->{apply}->invoke;$window->update;
   is_deeply([map{$tone_patch->$_}@PatchEnvelope::KEYS],[0.02,0.2,0.1],'explicit Apply changes all three fields');
   like($envelope->{status},qr/Warning:.*exceeds/,'render-window warning is visible inline');
   is($Win32::Sound::WaveOut::writes,$before_envelope_writes,'Apply envelope renders silently');
   ok($banks->is_dirty,'applied envelope marks bank dirty');
   $tone_undo->invoke;$window->update;
   is_deeply([map{$tone_patch->$_}@PatchEnvelope::KEYS],\@original_envelope,'shared Undo restores entire envelope');
   is_deeply([map{$envelope->{$_}}@PatchEnvelope::KEYS],\@original_envelope,'shared Undo refreshes fields');
   is($tone_patch->rendered_wave,$before_envelope_pcm,'Undo restores exact envelope audio');
   ok(!$banks->is_dirty,'envelope Undo returns clean bank');
   $envelope->{attack}='NaN';$envelope->{apply}->invoke;
   like($envelope->{status},qr/Envelope unchanged: attack must/,'invalid number shown inline');
   $envelope->{attack}=0.02;
   {no warnings 'redefine';local *Synth::render_patch_as_middle_c=sub {$_[1]->rendered_wave('partial');die "Fixture envelope failure\n"};$envelope->{apply}->invoke;}
   like($envelope->{status},qr/Fixture envelope failure/,'render failure reported inline');
   is($tone_patch->rendered_wave,$before_envelope_pcm,'failed Apply retains old rendered audio');
   is_deeply([map{$tone_patch->$_}@PatchEnvelope::KEYS],\@original_envelope,'failed Apply rolls back all envelope fields');
   ok(!$banks->is_dirty,'failed Apply does not dirty bank');
   my $effects=$echo->widget->parent->parent;
   isa_ok($effects,'Tk::NoteBook','Tone and Echo share one compact effects area');
   $effects->raise('echo');$window->update;
   ok($echo->{apply}->ismapped && $echo->{toggle}->ismapped,'echo controls visible in real GUI');
   is($echo->{enabled},0,'echo starts off');
   $echo->{toggle}->invoke;
   $echo->{spacing_entry}->delete(0,'end');$echo->{spacing_entry}->insert(0,'20');
   $echo->{level_entry}->delete(0,'end');$echo->{level_entry}->insert(0,'50');
   $echo->{repeats_entry}->delete(0,'end');$echo->{repeats_entry}->insert(0,'2');
   $echo->{apply}->invoke;
   is($tone_patch->echo_enabled,1,'Apply echo commits enabled');
   is($tone_patch->echo_ms,20,'Apply echo commits spacing');
   is($tone_patch->echo_level,0.5,'percent maps to saved gain');
   isnt($tone_patch->rendered_wave,$bypass_pcm,'echo refreshes playback PCM');
   ok($banks->is_dirty,'echo edit makes bank dirty');
   is($tone_undo->cget('-state'),'normal','echo shares explorer Undo');
   $tone_undo->invoke;
   is($tone_patch->echo_enabled,0,'GUI Undo disables echo');
   is($echo->{spacing},180,'GUI Undo refreshes echo values');
   is($tone_patch->rendered_wave,$bypass_pcm,'GUI Undo restores original dry PCM');
   ok(!$banks->is_dirty,'Undo restores clean bank');
   $echo->{level}='invalid';$echo->{apply}->invoke;
   like($echo->{status},qr/Echo unchanged:/,'invalid echo edit reported inline');
   is($tone_patch->echo_enabled,0,'invalid echo edit leaves patch intact');
   $echo->{enabled}=1;$echo->{spacing}=20;
   {no warnings 'redefine';local *Synth::render_patch_as_middle_c=sub{die "Fixture echo render failure\n"};$echo->{apply}->invoke;}
   like($echo->{status},qr/Fixture echo render failure/,'failed echo render reported');
   is($tone_patch->echo_enabled,0,'failed echo render rolls back settings');
   is($tone_patch->rendered_wave,$bypass_pcm,'failed echo render restores PCM');
   ok(!$banks->is_dirty,'failed echo render keeps clean bank');
   $echo->{enabled}=1;$echo->{spacing}=20;$echo->{apply}->invoke;
   $echo->{bypass}->invoke;
   is($tone_patch->echo_enabled,0,'Bypass echo disables effect');
   is($tone_patch->echo_ms,20,'Bypass keeps chosen echo settings');
   is($tone_patch->rendered_wave,$bypass_pcm,'Bypass restores dry PCM');
   $tone_undo->invoke;
   is($tone_patch->echo_enabled,1,'Undo reverses Bypass');
   $tone_undo->invoke;
   ok(!$banks->is_dirty,'grouped echo controls are one undo step');
   my @widgets;
   my $walk;$walk=sub{for my $w($_[0]->children){push @widgets,$w;$walk->($w)}};$walk->($window);
   my ($list)=grep { $_->isa('Tk::Listbox') } @widgets;
   my ($duplicate)=grep { $_->isa('Tk::Button') && ($_->cget('-text')//'') eq 'Duplicate patch...' } @widgets;
   ok($duplicate && $duplicate->ismapped,'Duplicate patch action is beside the patch list');
   my ($dup_synth,$dup_source)=$banks->{capture}->();
   my $before_duplicate=PatchBank->capture($dup_synth,selected_patch=>$dup_source);
   my $duplicate_writes=$Win32::Sound::WaveOut::writes;
   $duplicate_choice=undef;$duplicate->invoke;
   is_deeply(PatchBank->capture($dup_synth,selected_patch=>$dup_source),$before_duplicate,'cancelled GUI duplication keeps bank intact');
   ok(!$banks->is_dirty,'cancelled duplication leaves clean bank');
   $duplicate_choice='bass copy';
   {
     no warnings 'redefine';
     local *Synth::render_patch_as_middle_c=sub{die "Fixture duplicate render failure\n"};
     $duplicate->invoke;
   }
   is(($banks->{capture}->())[1],$dup_source,'failed duplicate render preserves real selection');
   ok(!exists $dup_synth->Patches->{'bass copy'},'failed render inserts no list entry');
   like(pop @errors,qr/Fixture duplicate render failure/,'duplicate render failure reported once');
   {
     no warnings 'redefine';
     my $select=main->can('setSelectedPatchByName');
     local *main::setSelectedPatchByName=sub{die "Fixture duplicate GUI failure\n" if $_[0] eq 'bass copy';$select->(@_)};
     $duplicate->invoke;
   }
   ok(!exists $dup_synth->Patches->{'bass copy'},'failed GUI insertion rolls back staged patch');
   is(($banks->{capture}->())[1],$dup_source,'failed GUI insertion restores original selection');
   like(pop @errors,qr/Fixture duplicate GUI failure/,'GUI rollback reports original error');
   $duplicate->invoke;$window->update;
   is(($banks->{capture}->())[1],'bass copy','successful duplicate is selected in the real GUI');
   is($list->get(($list->curselection)[0]),'bass copy','listbox highlights the new copy');
   ok($banks->is_dirty,'new copy makes the bank unsaved');
   @widgets=();$walk->($window);
   my ($duplicate_undo)=grep{$_->isa('Tk::Button') && ($_->cget('-text')//'') eq 'Undo'} @widgets;
   is($duplicate_undo->cget('-state'),'disabled','new copy starts with disabled Undo');
   is($Win32::Sound::WaveOut::writes,$duplicate_writes,'duplicate action never auditions audio');
   my $copy=$dup_synth->Patches->{'bass copy'};
   $copy->voices->[0]->pan(0.73);
   isnt($dup_synth->Patches->{$dup_source}->voices->[0]->pan,0.73,'GUI duplicate is independently editable');
   main::setSelectedPatchByName($dup_source,1);
   is_deeply(PatchBank->capture($dup_synth,selected_patch=>$dup_source)->{patches}{$dup_source},$before_duplicate->{patches}{$dup_source},'original sound settings unchanged after duplication');
   @widgets=();$walk->($window);
   my ($mute_synth,$mute_name)=$banks->{capture}->();
   my $mute_patch=$mute_synth->Patches->{$mute_name};
   my @mutes=grep {$_->isa('Tk::Checkbutton') && ($_->cget('-text')//'') eq 'Mute'} @widgets;
   is(scalar @mutes,scalar @{$mute_patch->voices},'only root oscillators have Mute checkboxes');
   my $before_mute_writes=$Win32::Sound::WaveOut::writes;
   my $before_mute=FMPatchExplorer->new->snapshot($mute_patch);
   $mutes[0]->invoke;$window->update;
   is($mute_patch->voices->[0]->muted,1,'actual Mute checkbox silences root');
   is($Win32::Sound::WaveOut::writes,$before_mute_writes,'mute regenerates silently');
   @widgets=();$walk->($window);
   my ($mute_undo)=grep {$_->isa('Tk::Button') && ($_->cget('-text')//'') eq 'Undo'} @widgets;
   is($mute_undo->cget('-state'),'normal','mute enables shared Undo');
   $mute_undo->invoke;$window->update;
   is_deeply(FMPatchExplorer->new->snapshot($mute_patch),$before_mute,'actual Undo restores oscillator and modulators');
   @widgets=();$walk->($window);
   ($mutes[0])=grep {$_->isa('Tk::Checkbutton') && ($_->cget('-text')//'') eq 'Mute'} @widgets;
   {
     no warnings 'redefine';
     local *Synth::render_patch_as_middle_c=sub {die "Fixture mute render failure\n"};
     $mutes[0]->invoke;$window->update;
   }
   is_deeply(FMPatchExplorer->new->snapshot($mute_patch),$before_mute,'failed GUI mute leaves sound intact');
   @widgets=();$walk->($window);
   ($mutes[0])=grep {$_->isa('Tk::Checkbutton') && ($_->cget('-text')//'') eq 'Mute'} @widgets;
   my $mute_variable=$mutes[0]->cget('-variable');
   is($$mute_variable,0,'failed mute refreshes checkbox to original state');
   my @pan_sliders=grep { $_->isa('Tk::Scale') && $_->cget('-from') == -100 } @widgets;
   my ($pan_synth,$pan_name)=$banks->{capture}->();
   is(scalar @pan_sliders,scalar @{$pan_synth->Patches->{$pan_name}->voices},'only root oscillators get Pan controls');
   my $show_pan=sub {
     my $slider=shift;my $cell=$slider->parent;my $voice_table=$cell->parent;
     my ($row,$col)=$voice_table->Posn($cell);
     for (1..4) {
       $voice_table->xview('moveto',$col/$voice_table->totalColumns);
       $voice_table->yview('moveto',$row/$voice_table->totalRows);
       $window->update;
       last if $slider->ismapped;
     }
     return $slider;
   };
   $show_pan->($pan_sliders[0]);
   ok($pan_sliders[0]->ismapped,'pan control scrolled into view before real gestures');
   my $before_pan_playback=$Win32::Sound::WaveOut::writes;
   my $original_pan=$pan_synth->Patches->{$pan_name}->voices->[0]->pan;
   $pan_sliders[0]->set(35);$window->update;
   is($pan_synth->Patches->{$pan_name}->voices->[0]->pan,$original_pan,'dragging does not rebuild slider mid-gesture');
   $pan_sliders[0]->eventGenerate('<ButtonRelease-1>');$window->update;
   is($pan_synth->Patches->{$pan_name}->voices->[0]->pan,0.35,'real Pan slider sets intermediate stereo balance');
   is($Win32::Sound::WaveOut::writes,$before_pan_playback,'Pan edit renders silently');
   @widgets=();$walk->($window);
   my ($pan_undo)=grep { $_->isa('Tk::Button') && ($_->cget('-text')//'') eq 'Undo' } @widgets;
   is($pan_undo->cget('-state'),'normal','Pan edit enables Undo');
   $pan_undo->invoke;$window->update;
   is($pan_synth->Patches->{$pan_name}->voices->[0]->pan,$original_pan,'real Undo button restores pan');
   my $current_slider=sub {
     @widgets=();$walk->($window);
     return $show_pan->((grep { $_->isa('Tk::Scale') && $_->cget('-from') == -100 } @widgets)[0]);
   };
   my $slider=$current_slider->();
   $slider->focusForce;$window->update;
   $slider->set(-42);$slider->eventGenerate('<KeyRelease-Left>');$window->update;
   is($pan_synth->Patches->{$pan_name}->voices->[0]->pan,-0.42,'keyboard release commits intermediate left pan');
   is($window->focusCurrent,$current_slider->(),'keyboard focus follows rebuilt pan slider');
   my ($centre)=grep { $_->isa('Tk::Button') && $_->cget('-text') eq 'C' } $current_slider->()->parent->children;
   $centre->invoke;$window->update;
   is($pan_synth->Patches->{$pan_name}->voices->[0]->pan,0,'C resets pan to centre');
   {
     no warnings 'redefine';
     local *Synth::render_patch_as_middle_c=sub { die "Fixture pan slider render failure\n" };
     my $failed_slider=$current_slider->();
     $failed_slider->set(60);$failed_slider->eventGenerate('<ButtonRelease-1>');$window->update;
   }
   is($pan_synth->Patches->{$pan_name}->voices->[0]->pan,0,'failed slider render restores previous pan');
   is($current_slider->()->get,0,'failed slider render resets displayed position');
   @widgets=();$walk->($window);
   my @initial_order=$list->get(0,'end');
   is_deeply(\@initial_order,[sort @initial_order],'startup patch order is alphabetical');
   $list->focusForce;
   $window->update;
   my $before_z=$Win32::Sound::WaveOut::writes;
   my $key_output='';
   {
    open my $log,'>',\$key_output or die $!;
    local *STDOUT=$log;
    $list->eventGenerate('<KeyPress-0>') for 1..3;
    $list->eventGenerate('<KeyPress-3>');
    $list->eventGenerate('<KeyPress-z>');
   }
   is($key_output,'','note and repeated octave shortcuts stay quiet');
   is($Win32::Sound::WaveOut::writes,$before_z+1,'Z plays C3 from the patch list');
   my ($playing)=$banks->{capture}->();
   $list->eventGenerate('<KeyRelease-z>');
   ok(!exists $playing->Keys->{z},'releasing Z clears the held note');
   my ($sustain_button)=grep {$_->isa('Tk::Checkbutton') && eval{($_->cget('-text')//'') eq 'Sustain'}} @widgets;
   ok($sustain_button && $sustain_button->ismapped,'Sustain visible beside keyboard controls');
   ok(!$playing->sustain,'GUI sustain initially off');
   my $before_sustain_dirty=$banks->is_dirty;
   $sustain_button->invoke;
   ok($playing->sustain,'real Sustain control enables keyboard sustain');
   is($banks->is_dirty,$before_sustain_dirty,'performance toggle does not dirty bank');
   $list->eventGenerate('<KeyPress-z>');
   my $gui_tail=$playing->Keys->{z};
   $list->eventGenerate('<KeyRelease-z>');
   is($gui_tail->[0]{paused}//0,0,'real key release lets sustained note ring');
   $list->eventGenerate('<KeyPress-z>');
   my $gui_retrigger=$playing->Keys->{z};
   isnt($gui_retrigger->[0],$gui_tail->[0],'real key retriggers sustained pitch');
   $list->eventGenerate('<KeyRelease-z>');
   $sustain_button->focusForce;$window->update;
   is($gui_tail->[0]{paused}//0,0,'focus moves inside synth do not cut sustained notes');
   my $outside=$window->Toplevel;
   my $outside_entry=$outside->Entry->pack;
   $outside_entry->focusForce;$window->update;
   is($gui_tail->[0]{paused},1,'leaving synth focus releases first deferred note');
   is($gui_retrigger->[0]{paused},1,'leaving synth focus releases repeated note');
   $outside->destroy;$list->focusForce;$window->update;
   $sustain_button->invoke;
   ok(!$playing->sustain,'Sustain turns off without changing keyboard mode');

   my ($voice_table)=grep {$_->isa('Tk::Table')} @widgets;
   $voice_table->xview('moveto',0);$voice_table->yview('moveto',0);$window->update;
   my ($entry)=grep { $_->isa('Tk::Entry') && $_->ismapped } @widgets;
   $entry->focusForce;
   $window->update;
   my $original_value = $entry->get;
   my $before_editor_z=$Win32::Sound::WaveOut::writes;
   $entry->eventGenerate('<KeyPress-z>');
   is($Win32::Sound::WaveOut::writes,$before_editor_z,'typing Z in an editor leaves playback idle');
   $entry->delete(0,'end');
   $entry->insert(0,$original_value);
   my ($control)=grep { Tk::Exists($_->{digits}{0}) && $_->{digits}{0}->ismapped } @number_controls;
   my $digit=$control->{digits}{0};
   $digit->focusForce; $window->update;
   $digit->eventGenerate('<F2>'); $window->update;
   is(($banks->{capture}->())[1],'bass','selecting spinbox text preserves the active patch');
   $control->{entry}->eventGenerate('<Escape>'); $window->update;
   my $before_return=$Win32::Sound::WaveOut::writes;
   $window->focusCurrent->eventGenerate('<KeyPress-z>');
   $window->focusCurrent->eventGenerate('<KeyRelease-z>');
   is($Win32::Sound::WaveOut::writes,$before_return+1,'Escape from the editor returns to musical shortcuts');
   $digit->focusForce; $window->update;
   $digit->eventGenerate('<F2>'); $window->update;
   $list->selectionClear(0,'end');
   my ($piano)=grep { $_->isa('Tk::Button') && lc($_->cget('-text') // '') eq 'c3' } @widgets;
   $piano->eventGenerate('<ButtonPress-1>',-x=>3,-y=>3);
   $window->update;
   $piano->invoke;
   is($window->focusCurrent,$piano,'clicking a piano key takes focus from the editor');
   is($Win32::Sound::WaveOut::writes,$before_return+2,'piano key plays the active patch with no list highlight');
   my ($active,$selected)=$banks->{capture}->();
   # Real keyboard routing, using the entire file rather than a transposed patch.
   my ($keyboard_mode_control)=grep {$_->isa('Tk::Optionmenu') && eval{($_->cget('-text')//'') eq 'Pitch'}} @widgets;
   ok($keyboard_mode_control,'Pitch/Slice toggle integrated');
   my $slice_voice=$active->Patches->{$selected}->voices->[0];
   my ($old_wave,$old_file)=($slice_voice->wave,$slice_voice->file);
   $sustain_button->invoke;
   my $mode_tail=$active->play_keyboard_patch($active->Patches->{$selected},'z',440);
   $active->release_keyboard_note('z');
   $slice_voice->wave('file');$slice_voice->file($sample_choice);
   $keyboard_mode_control->cget('-menu')->invoke('Slice');$window->update;
   is($mode_tail->[0]{paused},1,'switching to Slice releases deferred pitched notes');
   $window->eventGenerate('<KeyPress-z>');$window->update;
   my $slice_handles=$active->Keys->{z};
   is(scalar @$slice_handles,1,'computer key starts one slice, ignoring chord memory');
   is($slice_handles->[0]{rate},44100,'slice plays at original sample rate');
   is($slice_handles->[0]{pcm},pack('s<*',1000,-1000,1000,-1000),'first key plays first two of 32 stereo frames');
   $window->eventGenerate('<KeyRelease-z>');$window->update;
   ok(!exists $active->Keys->{z},'physical key release clears slice ownership');
   my ($smoothing)=grep{$_->isa('Tk::Checkbutton') && ($_->cget('-text')//'') eq 'Smooth slice edges'}@widgets;
   ok($smoothing && $smoothing->ismapped,'Smooth slice edges toggle visible');
   $smoothing->invoke;
   $window->eventGenerate('<KeyPress-z>');$window->update;
   is($active->Keys->{z}[0]{pcm},"\0"x8,'smoothing applies to real tiny keyboard slice without extending it');
   $window->eventGenerate('<KeyRelease-z>');$window->update;
   $smoothing->invoke;
   $window->eventGenerate('<KeyPress-z>');$window->update;
   is($active->Keys->{z}[0]{pcm},pack('s<*',1000,-1000,1000,-1000),'toggle off restores unchanged hard-cut playback');
   $window->eventGenerate('<KeyRelease-z>');$window->update;

   my ($count_control)=grep{$_->isa('Tk::Spinbox') && $_->cget('-to')==14}@widgets;
   ok($count_control,'slice count control available');
   $count_control->delete(0,'end');$count_control->insert(0,'10');$count_control->eventGenerate('<KeyRelease>');
   $window->eventGenerate('<KeyPress-n>');$window->update;
   is(length($active->Keys->{n}[0]{pcm}),16,'tenth key plays last tenth including remainder frames');
   $window->eventGenerate('<KeyRelease-n>');$window->update;
   my $before_unused=$Win32::Sound::WaveOut::writes;
   $window->eventGenerate('<KeyPress-period>');$window->update;
   is($Win32::Sound::WaveOut::writes,$before_unused,'keys beyond selected slice count do not play');
   $count_control->delete(0,'end');$count_control->insert(0,'14');
   $keyboard_mode_control->cget('-menu')->invoke('Pitch');$window->update;
   is($piano->cget('-text'),'c3','Pitch mode restores piano note labels');
   $sustain_button->invoke;ok(!$active->sustain,'Slice playback did not change Sustain preference');
   $slice_voice->wave($old_wave);$slice_voice->file($old_file);
   for my $text ('New sound','Like this','Variation','Undo') {
    my ($button)=grep{$_->isa('Tk::Button') && eval{($_->cget('-text') // '') eq $text}}@widgets;
    ok($button,"$text control integrated into full GUI");
    die "Missing $text" unless $button;
    ok($button->ismapped && $button->rooty >= $window->rooty && $button->rooty+$button->height <= $window->rooty+$window->height, "$text visible without resizing or a programmatic click");
    $button->invoke; $window->update;
   }
   cmp_ok($Win32::Sound::WaveOut::writes,'>=',3,'New, Variation and Undo each reach actual playback dispatch');

   my ($panic_button)=grep{$_->isa('Tk::Button') && eval{($_->cget('-text')//'') eq 'Panic / All notes off'}}@widgets;
   ok($panic_button && $panic_button->ismapped,'Panic button visible in full GUI');
   my $tap_control=$sequencer->{tap_button};
   ok($tap_control->ismapped && $tap_control->rootx >= $window->rootx && $tap_control->rootx+$tap_control->width <= $window->rootx+$window->width && $tap_control->rooty+$tap_control->height <= $window->rooty+$window->height,'Tap tempo fits full GUI without resizing');
   for my $control (map {$sequencer->{$_}} qw(tempo_entry swing_menu octave_down octave_up randomise play_button stop_button scale_menu)) {
    ok($control->ismapped && $control->rootx >= $window->rootx && $control->rootx+$control->width <= $window->rootx+$window->width && $control->rooty+$control->height <= $window->rooty+$window->height,'Tap tempo leaves existing transport controls visible');
   }
   is($sequencer->{accents_enabled},0,'integrated accents default off');
   for my $control ($sequencer->{accents_toggle},@{$sequencer->{accent_buttons}}) {
    ok($control->ismapped && $control->rootx >= $window->rootx && $control->rootx+$control->width <= $window->rootx+$window->width && $control->rooty >= $window->rooty && $control->rooty+$control->height <= $window->rooty+$window->height,'Accent control visible in full GUI without resizing');
   }
   $sequencer->{accents_toggle}->invoke;
   my $drums_toggle=$sequencer->{drums_toggle};
   for my $control (@{$sequencer->{kick_buttons}},$sequencer->{kick_reset},$drums_toggle,map{$sequencer->{$_.'_entry'}}qw(kick_volume kick_punch kick_decay)) {
    ok($control->ismapped && $control->rootx >= $window->rootx && $control->rootx+$control->width <= $window->rootx+$window->width && $control->rooty+$control->height <= $window->rooty+$window->height,'Kick control visible in full GUI without resizing');
   }
   for my $lock_control (@{$sequencer->{lock_buttons}}) {
    ok($lock_control->ismapped && $lock_control->rootx >= $window->rootx && $lock_control->rootx+$lock_control->width <= $window->rootx+$window->width && $lock_control->rooty+$lock_control->height <= $window->rooty+$window->height,'Lock control fits full GUI at current DPI');
   }
   for my $control ($sequencer->{randomise_drums_button},$sequencer->{randomise_both_button}) {
    ok($control->ismapped && $control->rootx >= $window->rootx && $control->rootx+$control->width <= $window->rootx+$window->width && $control->rooty+$control->height <= $window->rooty+$window->height,'Drum randomisation action fits full GUI at current DPI');
   }
   my $loop_control=$sequencer->{loop_menu};
   ok($loop_control->ismapped && $loop_control->rootx >= $window->rootx && $loop_control->rootx+$loop_control->width <= $window->rootx+$window->width && $loop_control->rooty+$loop_control->height <= $window->rooty+$window->height,'Loop selector fits full GUI without resizing');
   $loop_control->menu->invoke('4*');is($sequencer->_loop_length,4,'full GUI loop menu selects four steps');
   is($sequencer->{buttons}[15]->cget('-foreground'),'#777777','full GUI dims retained inactive step');
   $loop_control->menu->invoke('16*');
   is($sequencer->{drums},0,'drums default off, preserving ordinary playback');
   my $before_drum_randomise=$sequencer->{model}->steps;my $drum_randomise_writes=$Win32::Sound::WaveOut::writes;
   $sequencer->{randomise_drums_button}->invoke;
   is_deeply($sequencer->{model}->steps,$before_drum_randomise,'actual Randomise drums preserves melody');
   is($Win32::Sound::WaveOut::writes,$drum_randomise_writes,'actual Randomise drums does not start audio');
   $sequencer->{kick_reset}->invoke;

   $drums_toggle->invoke;
   $active->chord_memory(1); $active->chord_mode('Arpeggio');
   my $gate_control=$sequencer->{gate_entry};
   ok($gate_control->ismapped && $gate_control->rootx >= $window->rootx && $gate_control->rootx+$gate_control->width <= $window->rootx+$window->width && $gate_control->rooty+$gate_control->height <= $window->rooty+$window->height,'Gate control fits the full GUI without resizing');
   $gate_control->delete(0,'end');$gate_control->insert(0,'10');
   $sequencer->{tempo}=40;$sequencer->{model}{steps}[0]=0;
   $sequencer->start;
   my $drum_handle=$active->Keys->{'mini-kick'};
   is(scalar @$drum_handle,1,'kick bypasses four-voice chord and arpeggio expansion');
   is($drum_handle->[0]{rate},$active->samplerate,'kick bypasses melody transposition');
   like($drum_handle->[0]{pcm},qr/./s,'kick has a generated PCM buffer');
   my $quiet_chord=$active->Keys->{'mini-sequencer'};
   my $quiet_kick_pcm=$drum_handle->[0]{pcm};
   my $original_pcm=$active->Patches->{$selected}{rendered_wave};
   for my $i (0..$#$quiet_chord) {
    my $frames=int(int($quiet_chord->[$i]{rate})*$active->arpeggio_ms*$i/1000+0.5);
    is(Digest::SHA::sha256_hex($quiet_chord->[$i]{pcm}),Digest::SHA::sha256_hex(("\0"x($frames*4)).PlaybackGain::apply_perl($original_pcm,0.5)),'GUI sequencer dispatch halves every unaccented arpeggio voice');
   }
   $sequencer->stop;
   $sequencer->{accent_buttons}[0]->invoke;
   $sequencer->start;
   is($active->Keys->{'mini-sequencer'}[0]{pcm},$original_pcm,'GUI marked step uses unchanged full-volume PCM');
   is($active->Keys->{'mini-kick'}[0]{pcm},$quiet_kick_pcm,'melody accent leaves kick PCM unchanged');
   is($active->Patches->{$selected}{rendered_wave},$original_pcm,'sequencer accents preserve patch render/export PCM');
   my $gated_chord=$active->Keys->{'mini-sequencer'};
   is(scalar @$gated_chord,4,'sequencer gate owns all four arpeggio voices');
   my $gate_wait=0;$window->after(80,sub{$gate_wait=1});$window->DoOneEvent(0) until $gate_wait;
   ok(!exists $active->Keys->{'mini-sequencer'},'real gate releases complete chord key before next step');
   is_deeply([map{$_->{paused}}@$gated_chord],[(1)x4],'gate pauses even arpeggio tones still in lead-in');
   ok(exists $active->Keys->{'mini-kick'},'melody gate leaves kick sounding');
   $drums_toggle->invoke;
   ok(!exists $active->Keys->{'mini-kick'},'turning drums off releases the current kick immediately');
   ok($sequencer->{running},'drums off does not stop melody');
   $drums_toggle->invoke;
   $sequencer->stop;
   my $kick_volume=$sequencer->{kick_volume_entry};
   $kick_volume->delete(0,'end');$kick_volume->insert(0,'101');
   my $before_bad_drums=$Win32::Sound::WaveOut::writes;
   $sequencer->start;
   ok(!$sequencer->{running} && !exists $sequencer->{timer},'invalid kick setting blocks Play without starting a timer');
   like($sequencer->{status},qr/kick volume/,'invalid typed kick setting has visible error');
   is($Win32::Sound::WaveOut::writes,$before_bad_drums,'invalid drums never trigger melody or kick playback');
   $kick_volume->delete(0,'end');$kick_volume->insert(0,'25');
   $sequencer->start;
   ok($sequencer->{running},'valid drum edit recovers playback');
   isnt($active->Keys->{'mini-kick'}[0]{pcm},$drum_handle->[0]{pcm},'actual volume control updates generated PCM');
   $sequencer->stop;$sequencer->{gate}=50;$sequencer->{tempo}=120;
   my $held=$active->play_patch($active->Patches->{$selected},'z',440);
   my $audition=$active->play_patch($active->Patches->{$selected},undef,440);
   $sequencer->{swing_menu}->menu->invoke('Triplet');
   $sequencer->{lock_buttons}[7]->invoke;
   $sequencer->{lock_buttons}[0]->invoke;
   $loop_control->menu->invoke('4*');
   $sequencer->{randomise_both_button}->invoke;
   is($sequencer->{current},0,'actual combined randomise restarts at a shared step zero');
   $loop_control->menu->invoke('8*');
   $window->idletasks;
   ok($sequencer->{loop_label}->rootx+$sequencer->{loop_label}->width <= $window->rootx+$window->width,'pending loop notice fits full GUI at current DPI');
   my $panic_kick=$active->Keys->{'mini-kick'};
   my $token=$sequencer->{token};
   my $steps=$sequencer->{model}->steps;
   my $generated_kicks=[map{$sequencer->{model}->kick_step($_)}0..15];
   $panic_button->invoke;
   ok(!$sequencer->{running} && !exists $sequencer->{timer} && !exists $sequencer->{gate_timer},'Panic stops sequencer and cancels onset and gate timers');
   is_deeply($active->Keys,{},'GUI Panic clears held keys');
   is($sequencer->_loop_length,8,'Panic settles pending loop length without deleting pattern');
   is($sequencer->{loop_notice},'','Panic clears loop-change notice');
   is($sequencer->{model}->lock(7),1,'Panic retains melody step lock');
   is($panic_kick->[0]{paused},1,'Panic releases the kick channel too');
   is_deeply([map{$_->{paused}}(@$held,@$audition)],[(1)x8],'real GUI button pauses keyed and one-shot arpeggio handles');
   is(scalar(grep{defined $_}@{$active->Channels}),0,'GUI Panic includes unkeyed auditions');
   is_deeply($sequencer->{model}->steps,$steps,'Panic preserves sequencer pattern');
   is_deeply([map{$sequencer->{model}->kick_step($_)}0..15],$generated_kicks,'Panic retains generated drum pattern');
   is($sequencer->{model}->accent(0),1,'Panic preserves accent marks');
   my $writes=$Win32::Sound::WaveOut::writes;
   $sequencer->_tick($token);
   my $wait=0;$window->after(160,sub{$wait=1});$window->DoOneEvent(0) until $wait;
   is($Win32::Sound::WaveOut::writes,$writes,'stale callbacks and real timer cannot restart playback after Panic');
   $sequencer->start;
   cmp_ok($Win32::Sound::WaveOut::writes,'>',$writes,'explicit Play works after Panic');
   $panic_button->invoke;
   $sequencer->{lock_buttons}[0]->invoke;
   $sequencer->{lock_buttons}[7]->invoke;
   $loop_control->menu->invoke('16*');
   $sequencer->{accents_toggle}->invoke;
   $sequencer->{gate}=100;
   $drums_toggle->invoke;
   $sequencer->start;
   my ($failing)=grep{defined $_}@{$active->Channels};
   $failing->{fail_pause}=1;
   my $extra=$active->play_patch($active->Patches->{$selected},undef,440);
   my @panic_errors;
   {
     no warnings 'redefine';
     local *Tk::messageBox=sub {my($widget,%args)=@_;push @panic_errors,$args{-message};return 'OK'};
     $panic_button->invoke;
   }
   ok(!$sequencer->{running} && !exists $sequencer->{timer},'sequencer remains stopped even if its release fails');
   is_deeply([map{$_->{paused}}@$extra],[(1)x4],'sequencer release error does not skip audition cleanup');
   is(scalar @panic_errors,1,'Panic reports device error once after cleanup');
   like($panic_errors[0],qr/Simulated pause error/,'Panic dialog contains device error');
   $failing->{fail_pause}=0;
   $panic_button->invoke;
   is(scalar(grep{defined $_}@{$active->Channels}),0,'GUI Panic retries failed device');
   $active->chord_memory(0); $active->chord_mode('Together');

   my ($sample_control)=grep{Tk::Exists($_->widget) && $_->{patch}==$active->Patches->{$selected} && $_->{voice}==$active->Patches->{$selected}->voices->[0]}reverse @sample_controls;
   ok($sample_control,'sample chooser connected to current full-GUI voice');
   my $pre_triangle_pcm=$active->Patches->{$selected}->rendered_wave;
   $sample_control->{menu}->cget('-menu')->invoke('triangle');$window->update;
   is($active->Patches->{$selected}->voices->[0]->wave,'triangle','full GUI menu selects Triangle');
   @widgets=();$walk->($window);
   my ($triangle_undo)=grep {$_->isa('Tk::Button') && ($_->cget('-text')//'') eq 'Undo'} @widgets;
   is($triangle_undo->cget('-state'),'normal','Triangle enables actual shared Undo');
   $triangle_undo->invoke;$window->update;
   is($active->Patches->{$selected}->rendered_wave,$pre_triangle_pcm,'actual shared Undo restores pre-Triangle PCM');
   ($sample_control)=grep{Tk::Exists($_->widget) && $_->{patch}==$active->Patches->{$selected} && $_->{voice}==$active->Patches->{$selected}->voices->[0]}reverse @sample_controls;

   my $before_sample_writes=$Win32::Sound::WaveOut::writes;
   ok($sample_control->choose,'full GUI chooser renders chosen fictional WAV');
   is($active->Patches->{$selected}->voices->[0]->file,$sample_choice,'full GUI updates selected voice path');
   is($Win32::Sound::WaveOut::writes,$before_sample_writes,'choosing a sample does not audition automatically');
   $sample_control->{reverse_button}->invoke;
   is($active->Patches->{$selected}->voices->[0]->reverse,1,'full GUI Reverse toggles active sample voice');
   is($Win32::Sound::WaveOut::writes,$before_sample_writes,'Reverse regenerates silently');
   @widgets=();$walk->($window);
   my ($reverse_undo)=grep {$_->isa('Tk::Button') && ($_->cget('-text')//'') eq 'Undo'} @widgets;
   is($reverse_undo->cget('-state'),'normal','Reverse enables shared Undo button');
   $reverse_undo->invoke;$window->update;
   is($active->Patches->{$selected}->voices->[0]->reverse,0,'actual Undo restores forward sample');
   ($sample_control)=grep{Tk::Exists($_->widget) && $_->{patch}==$active->Patches->{$selected} && $_->{voice}==$active->Patches->{$selected}->voices->[0]}reverse @sample_controls;
   is($sample_control->{reverse},0,'Undo rebuilds checkbox against current voice object');
   my $sample_table=$sample_control->widget->parent;
   my ($sample_row,$sample_col)=$sample_table->Posn($sample_control->widget);
   $sample_table->xview('moveto',$sample_col/$sample_table->totalColumns);
   $sample_table->yview('moveto',$sample_row/$sample_table->totalRows);$window->update;
   my $skip_entry=$sample_control->{skip_entry};
   ok($skip_entry->ismapped && $skip_entry->rootx >= $window->rootx && $skip_entry->rootx+$skip_entry->width <= $window->rootx+$window->width && $skip_entry->rooty+$skip_entry->height <= $window->rooty+$window->height,'Skip entry reachable in full GUI at current DPI');
   my $tune_button=$sample_control->{tuning_open};
   ok($tune_button->ismapped && $tune_button->rootx >= $window->rootx && $tune_button->rootx+$tune_button->width <= $window->rootx+$window->width && $tune_button->rooty+$tune_button->height <= $window->rooty+$window->height,'Tune button reachable in full GUI at current DPI');
   $window->after(50,sub {
       my $entry=$sample_control->{root_entry};
       ok($entry->ismapped && $entry->rootx>=0 && $entry->rootx+$entry->width<=$window->screenwidth && $entry->rooty+$entry->height<=$window->screenheight,'Original note fits modal at current DPI');
       $sample_control->{tuning_dialog}->Subwidget('B_Cancel')->invoke;
   });
   $tune_button->invoke;$window->update;
   is($active->Patches->{$selected}->voices->[0]->sample_tuning,0,'full GUI cancelled tuning keeps legacy sound');
   my $before_skip_writes=$Win32::Sound::WaveOut::writes;
   $skip_entry->focusForce;$window->update;$skip_entry->delete(0,'end');$skip_entry->insert(0,'0.1');$skip_entry->eventGenerate('<Return>');$window->update;
   is($active->Patches->{$selected}->voices->[0]->skip_ms,0.1,'full GUI Skip commits through actual Return binding');
   is($Win32::Sound::WaveOut::writes,$before_skip_writes,'Skip regenerates without audition');
   @widgets=();$walk->($window);
   my ($skip_undo)=grep {$_->isa('Tk::Button') && ($_->cget('-text')//'') eq 'Undo'} @widgets;
   $skip_undo->invoke;$window->update;
   is($active->Patches->{$selected}->voices->[0]->skip_ms,0,'actual shared Undo restores zero Skip');
   ($sample_control)=grep{Tk::Exists($_->widget) && $_->{patch}==$active->Patches->{$selected} && $_->{voice}==$active->Patches->{$selected}->voices->[0]}reverse @sample_controls;
   $sample_control->{skip_ms}=0.1;ok($sample_control->change_skip,'Skip can be reapplied before bank save');

   my $chosen_pcm=$active->Patches->{$selected}->rendered_wave;
   {
     local *Synth::render_patch_as_middle_c=sub {$_[1]->rendered_wave('partial render');die "GUI render failure\n"};
     ok(!$sample_control->choose,'full GUI catches sample render error');
   }
   is($active->Patches->{$selected}->rendered_wave,$chosen_pcm,'full GUI sample error keeps previous waveform');
   is(scalar @sample_errors,1,'full GUI reports sample error once');
   ok($sample_control->choose,'full GUI remains usable after sample render error');

   $sample_control->{reverse_button}->invoke;
   my $saved_slider=$current_slider->();
   $saved_slider->set(37);$saved_slider->eventGenerate('<ButtonRelease-1>');$window->update;
   ok($banks->save,'full GUI Save writes settings bank');
   my($original_synth,$original_selection)=$banks->{capture}->();
   my $original=PatchBank->capture($original_synth,selected_patch=>$original_selection);
   $original_synth->Patches->{$original_selection}->voices->[0]->freq_multiplier(9);
   $sustain_button->invoke;
   my $bank_tail=$original_synth->play_keyboard_patch($original_synth->Patches->{$original_selection},'z',440);
   $original_synth->release_keyboard_note('z');
   $unsaved_answer='Cancel';
   ok(!$banks->open,'full GUI Cancel blocks bank replacement');
   is(($banks->{capture}->())[0],$original_synth,'Cancel retains active synth and explorer');
   $unsaved_answer='Discard';
   ok($banks->open,'full GUI Open restores bank and selected patch');
   my($restored,$selection)=$banks->{capture}->();
   is($bank_tail->[0]{paused},1,'bank load clears deferred notes in previous synth');
   ok(!$restored->sustain,'loaded bank starts with session-only Sustain off');
   $sustain_button->invoke;ok($restored->sustain,'Sustain control targets new synth after bank load');
   $sustain_button->invoke;

   is($current_slider->()->get,37,'loaded bank restores intermediate slider position');
   my @loaded_envelope=map{$restored->Patches->{$selection}->$_}@PatchEnvelope::KEYS;
   $envelope->{attack}=0.003;$envelope->{apply}->invoke;
   is($restored->Patches->{$selection}->attack,0.003,'envelope Apply targets freshly loaded synth');
   @widgets=();$walk->($window);
   my ($envelope_undo)=grep {$_->isa('Tk::Button') && ($_->cget('-text')//'') eq 'Undo'} @widgets;
   $envelope_undo->invoke;$window->update;
   is_deeply([map{$restored->Patches->{$selection}->$_}@PatchEnvelope::KEYS],\@loaded_envelope,'loaded bank envelope uses current shared Undo manager');

   is($restored->Patches->{$selection}->voices->[0]->reverse,1,'full GUI bank save/load retains reverse');
   is($restored->Patches->{$selection}->voices->[0]->skip_ms,0.1,'full GUI bank save/load retains Skip');
   my ($loaded_sample)=grep{Tk::Exists($_->widget) && $_->{patch}==$restored->Patches->{$selection} && $_->{voice}==$restored->Patches->{$selection}->voices->[0]}reverse @sample_controls;
   $loaded_sample->{skip_ms}=0.2;ok($loaded_sample->change_skip,'Skip uses new bank manager');
   @widgets=();$walk->($window);
   my ($loaded_undo)=grep {$_->isa('Tk::Button') && ($_->cget('-text')//'') eq 'Undo'} @widgets;
   $loaded_undo->invoke;$window->update;
   is($restored->Patches->{$selection}->voices->[0]->skip_ms,0.1,'new bank shared Undo owns Skip change');

   isnt($restored,$original_synth,'load replaces synth with freshly reconstructed objects');
   my $round_trip=PatchBank->capture($restored,selected_patch=>$selection);
   # Bank paths are intentionally relative on disk. Compare referenced files,
   # not the spelling of an absolute path containing parent-directory segments.
   my $canonical_voice;$canonical_voice=sub {
     my $voice=shift;
     $voice->{file}=abs_path($voice->{file}) || $voice->{file} if $voice->{file};
     $canonical_voice->($_) for @{$voice->{modulators} || []};
   };
   for my $doc ($original,$round_trip) {
     for my $patch (values %{$doc->{patches}}) { $canonical_voice->($_) for @{$patch->{voices}}; }
   }
   is_deeply($round_trip,$original,'GUI bank round trip preserves settings and sample references');
   {
    open my $valid_fh,'<:raw',$bank_path or die $!;local $/;my $valid_bytes=<$valid_fh>;close $valid_fh;
    my $bad_doc=JSON::PP->new->utf8->decode($valid_bytes);
    $bad_doc->{patches}{$selection}{voices}[0]{skip_ms}=1000;
    open my $bad_fh,'>:raw',$bank_path or die $!;print {$bad_fh} JSON::PP->new->utf8->encode($bad_doc);close $bad_fh;
    my $before_bad_load=$restored->Patches->{$selection}->rendered_wave;
    my $before_skip_load_errors=scalar @errors;
    ok(!$banks->open,'bank containing out-of-source Skip fails before replacing active bank');
    is(scalar @errors,$before_skip_load_errors+1,'out-of-source bank error reported exactly once');
    like(pop @errors,qr/Skip ms.*end/,'out-of-source bank error explains the invalid offset');
    is(($banks->{capture}->())[0],$restored,'failed bank load retains original synth');
    is($restored->Patches->{$selection}->rendered_wave,$before_bad_load,'failed bank load retains rendered PCM');
    is($restored->Patches->{$selection}->voices->[0]->skip_ms,0.1,'failed bank load retains valid Skip');
    open my $restore_fh,'>:raw',$bank_path or die $!;print {$restore_fh} $valid_bytes;close $restore_fh;
    @widgets=();$walk->($window);
   }

   ok(-f $restored->Patches->{amen}->voices->[0]->file,'portable bundled sample remains accessible after bank load');
   ok(!$restored->Keys || !keys %{$restored->Keys},'loading does not start playback');
   $restored->play_patch($restored->Patches->{$selection},undef,440);
   $panic_button->invoke;
   is(scalar(grep{defined $_}@{$restored->Channels}),0,'Panic targets current synth after loading bank');
   my($chord_button)=grep{$_->isa('Tk::Checkbutton') && eval{($_->cget('-text')//'') eq 'Chord memory'}}@widgets;
   ok($chord_button,'playback chord toggle found');
   if($chord_button) {
    my $before=$restored->chord_memory;$chord_button->invoke;
    is($restored->chord_memory,!$before?1:0,'chord control rebinds to loaded synth');
   }
   my ($mode_control)=grep{$_->isa('Tk::Optionmenu') && eval{($_->cget('-text')//'') eq 'Together'}}@widgets;
   ok($mode_control,'chord playback selector integrated');
   $mode_control->cget('-menu')->invoke('Arpeggio');
   is($restored->chord_mode,'Arpeggio','mode selector rebinds after bank load');
   my ($inversion_control)=grep{$_->isa('Tk::Optionmenu') && eval{($_->cget('-text')//'') eq 'Root'}}@widgets;
   ok($inversion_control,'inversion selector integrated');
   $restored->chord_type('Major 7th');
   $inversion_control->cget('-menu')->invoke('First');
   is($restored->chord_inversion,'First','inversion selector rebinds after bank load');
   my ($type_control)=grep{$_->isa('Tk::Optionmenu') && eval{($_->cget('-text')//'') eq 'Major 7th'}}@widgets;
   $type_control->cget('-menu')->invoke('Major 7th');
   $inversion_control->cget('-menu')->invoke('Third');
   is($restored->chord_inversion,'Third','seventh allows third inversion');
   $type_control->cget('-menu')->invoke('Major');
   is($restored->chord_inversion,'Root','switching to triad resets unsupported inversion');
   is($inversion_control->cget('-menu')->index('end'),2,'triad offers only three inversion choices');
   $echo->{enabled}=1;$echo->{spacing}=20;$echo->{apply}->invoke;
   is($restored->Patches->{$selection}->echo_enabled,1,'echo targets bank loaded into GUI');
   is($tone_undo->cget('-state'),'normal','echo uses new bank Undo manager');
   $tone_undo->invoke;
   is($restored->Patches->{$selection}->echo_enabled,0,'Undo works after bank load');
   is($echo->{enabled},0,'echo refreshes after loaded-bank Undo');
   my ($arp_step)=grep{$_->isa('Tk::Spinbox') && eval{$_->cget('-to')==1000}}@widgets;
   $arp_step->delete(0,'end');$arp_step->insert(0,'180');
   is($restored->arpeggio_ms,180,'arpeggio timing control rebinds after load');
   for my $label ('Octave -','Octave +') {
    my ($control)=grep{$_->isa('Tk::Button') && eval{($_->cget('-text')//'') eq $label}}@widgets;
    ok($control && $control->ismapped,"$label visible in full GUI");
   }
   my $writes_before=$Win32::Sound::WaveOut::writes;
   my $menubar=$window->cget('-menu');
   my ($file_index)=grep { $menubar->type($_) eq 'cascade' } 0..$menubar->index('end');
   my $filemenu=$menubar->entrycget($file_index,'-menu');
   my ($export_index)=grep { eval { $filemenu->entrycget($_,'-label') eq 'Export sound as WAV...' } } 0..$filemenu->index('end');
   ok(defined $export_index,'File menu offers WAV export');
   my ($settings_index)=grep {eval{$filemenu->entrycget($_,'-label') eq 'Settings...'}} 0..$filemenu->index('end');
   ok(defined $settings_index,'File menu offers Settings');
   $filemenu->invoke($settings_index);$window->update;
   my ($settings_window)=grep {$_->isa('Tk::Toplevel') && eval{$_->title eq 'Synth Settings'}} $window->children;
   ok($settings_window && Tk::Exists($settings_window),'Settings menu opens actual settings dialog');
   $settings_window->destroy if $settings_window;

   ok($filemenu->invoke($export_index),'full GUI menu exports selected sound after bank load');
   open my $wav,'<:raw',"$dir/gui.wav" or die $!;
   local $/;my $wav_bytes=<$wav>;close $wav;
   is(substr($wav_bytes,0,4),'RIFF','GUI export has WAV header');
   is(substr($wav_bytes,44),$restored->Patches->{$selection}->rendered_wave,'export uses loaded selected patch, not old bank');
   is($Win32::Sound::WaveOut::writes,$writes_before,'GUI export never starts playback');
   is($banks->current_file,$bank_path,'WAV export does not change patch-bank Save target');
   # The actual menu must preserve the same random sound sent to playback.
   {
    my $p=$restored->Patches->{$selection};
    my $settings=FMPatchExplorer->new->snapshot($p);
    $p->voices([Voice->new(wave=>'noise',volume_multiplier=>0.1)]);
    main::changePatch();
    my $pcm=$p->rendered_wave;
    my $heard=$restored->play_patch($p,undef,130.81278265);
    is($heard->[0]{pcm},$pcm,'noise audition dispatches cached reference PCM');
    my $writes=$Win32::Sound::WaveOut::writes;
    {no warnings 'redefine';local *Synth::render_patch_as_middle_c=sub {die "Valid GUI export must not render\n"};
     ok($filemenu->invoke($export_index),'real menu exports noise without rendering again');}
    open my $noise,'<:raw',"$dir/gui.wav" or die $!;local $/;my $bytes=<$noise>;close $noise;
    is(substr($bytes,44),$pcm,'GUI export contains exact auditioned noise');
    is($p->rendered_wave,$pcm,'GUI export keeps audition cache unchanged');
    is($Win32::Sound::WaveOut::writes,$writes,'cached GUI export starts no new audio');
    FMPatchExplorer->new->_apply($p,$settings);main::changePatch();
   }
   # A missing selected sample must fail before changing the active bank.
   my $bad=Synth->new(Patches=>{missing=>Patch->new(name=>'Missing sample',voices=>[Voice->new(wave=>'file',file=>"$dir/missing.wav")])});
   $open_path="$dir/missing.synth.json";PatchBank->save_file($open_path,$bad);
   ok(!$banks->open,'selected missing WAV rejects GUI load');
   my($unchanged)=$banks->{capture}->();
   is($unchanged,$restored,'failed render leaves original synth active');
   is($banks->current_file,$bank_path,'failed load preserves previous save filename');
   is(scalar @errors,1,'failed load reported exactly once without dialog');
   $window->update;
   is_deeply([$list->get(0,'end')],\@initial_order,'bank reload preserves patch order');
   my $renders=0;
   my $render=Synth->can('render_patch_as_middle_c');
   local *Synth::render_patch_as_middle_c=sub { ++$renders; $render->(@_) };
   for my $name (qw(hihat snare hihat)) {
       my ($i)=grep { $initial_order[$_] eq $name } 0..$#initial_order;
       my ($x,$y,$width,$height)=$list->bbox($i);
       for my $event ('<ButtonPress-1>','<ButtonRelease-1>') {
           $list->eventGenerate($event,-x=>$x+1,-y=>$y+int($height/2));
       }
       $window->update;
       is_deeply([$list->curselection],[$i],"click on $name highlights exactly one row");
       is($list->index('active'),$i,"keyboard navigation starts from $name");
       is(($banks->{capture}->())[1],$name,"active sound follows the click on $name");
   }
   is($renders,2,'returning to a rendered patch reuses its audio');
   my $voices = $restored->Patches->{hihat}->voices;
   my @original = @$voices;
   @widgets=(); $walk->($window);
   my ($add)=grep { $_->isa('Tk::Button') && $_->cget('-text') eq 'Add' && $_->parent->isa('Tk::Table') } @widgets;
   $add->invoke;
   is(scalar @$voices, @original+1, 'adding an oscillator updates the selected patch');
   is($voices->[-1]->wave,'sine','added oscillator starts as a sine wave');
   my $operator_button = sub {
       my ($name,$action)=@_;
       @widgets=(); $walk->($window);
       my ($label)=grep { $_->isa('Tk::Label') && $_->cget('-text') eq $name } reverse @widgets;
       my ($button)=grep { $_->isa('Tk::Button') && $_->cget('-text') eq $action } $label->parent->children;
       $button->invoke;
   };
   my $carrier = 'Oscillator '.scalar(@$voices);
   $operator_button->($carrier,'Add');
   my $mods = $voices->[-1]->modulators;
   is(scalar @$mods,1,'carrier gains a modulator');
   $operator_button->('Modulator 1','Add');
   is(scalar @{$mods->[0]->modulators},1,'modulator gains a nested modulator');
   my $answer = 'No';
   my %prompt;
   local *Tk::messageBox = sub { my $widget=shift; %prompt=@_; return $answer };
   $operator_button->($carrier,'Remove');
   is(scalar @$voices,@original+1,'declining removal keeps oscillator');
   like($prompt{-message},qr/all its modulators/,'confirmation includes attached modulators');
   $answer = 'Yes';
   $operator_button->('Modulator 1','Remove');
   is(scalar @{$mods->[0]->modulators},0,'nested modulator removed independently');
   $operator_button->($carrier,'Remove');
   is_deeply($voices,\@original,'removing that oscillator preserves the original voices');
   my $bank = $restored->Patches;
   my $padding = 255 - PatchBank->voice_count($bank);
   $bank->{padding} = Patch->new(name=>'padding',voices=>[
       Voice->new(modulators=>[map { Voice->new } 2..$padding])
   ]);
   main::changePatch('no-render');
   my $add_buttons = sub {
       @widgets=(); $walk->($window);
       return grep { $_->isa('Tk::Button') && $_->cget('-text') eq 'Add' } @widgets;
   };
   my ($patch_add) = grep { $_->parent->isa('Tk::Table') } $add_buttons->();
   is($patch_add->cget('-state'),'normal','oscillator Add enabled at 255 across patches');
   $patch_add->invoke;
   is(PatchBank->voice_count($bank),256,'oscillator fills last bank slot');
   my @at_limit = $add_buttons->();
   ok(@at_limit > 1 && !(grep { $_->cget('-state') ne 'disabled' } @at_limit),
       'both kinds of Add disabled at capacity');
   $_->invoke for @at_limit;
   ok(PatchBank->capture($restored),'bank at limit still passes save validation');
   $operator_button->('Oscillator '.scalar(@$voices),'Remove');
   $operator_button->('Oscillator 1','Add');
   is(PatchBank->voice_count($bank),256,'removal frees a slot for a modulator');
   push @{$bank->{padding}->voices}, Voice->new;
   ok(!eval { PatchBank->capture($restored); 1 },'save validator rejects 257 across patches');
   my $close=$window->protocol('WM_DELETE_WINDOW');
   ok($close,'window manager close handler installed');
   $unsaved_answer='Save';
   $close->Call;
   ok(Tk::Exists($window),'failed close-time save of invalid bank keeps window');
   is(scalar @errors,2,'close-time save error reported');
   $unsaved_answer='Cancel';
   $sequencer->start;
   $close->Call;
   ok(Tk::Exists($window) && $sequencer->{running},'cancelled window close leaves window and sequencer running');
   $unsaved_answer='Discard';
   $close->Call;
   ok(!Tk::Exists($window),'Discard closes actual synth window');
   ok(!$sequencer->{running},'accepted close stops sequencer');
   is(scalar(grep{defined $_}@{$restored->Channels}),0,'accepted close releases audio channels');
 };
 do "$FindBin::Bin/../GUI.pl";
 die $@ if $@;
}

done_testing;
