use strict;
use FindBin;
use lib "$FindBin::Bin", "$FindBin::Bin/lib";
use SuperSpinbox;
use MiniSequencer::Tk;
use FMPatchExplorer::Tk;
use ToneFilter::Tk;
use Echo::Tk;
use PatchEnvelope::Tk;
use Tk::NoteBook;
use PatchBank;
use PatchBank::Tk;
use WavExport::Tk;
use VoiceSample::Tk;
use SynthSettings::Tk;
use SampleSlices;
use KickDrum;
use File::Spec;
use File::Temp qw(tempfile);
use File::Basename qw(dirname);
use ChordMemory qw(chord_names inversion_names);
use warnings;
use Data::Dumper;

use Tk;
use Tk::Balloon;
use Tk::Table;
use Tk::Dialog;
use Tk::Spinbox;
use Tk::Scale;
use Tk::Checkbutton;

use Synth;
use Patch;
use Voice;
use MIDI::Pitch qw(name2freq pitch2name name2pitch);
use Win32::Sound;

use feature qw(switch);
no warnings 'experimental';

my $synth = new Synth(
	Patches => {
		"snare" => new Patch(
			name => "snare",
			length => 1,
			voices => [
				new Voice( wave => 'sine', freq_decay => 0.004, volume_decay => 0.000005 ),
				new Voice( wave => 'noise', delay => 1000, tuned => 0, volume_decay => 0.0002 ),
			],
			#decay => 0.15
		),
		"hihat" => new Patch(
			name => "hihat",
			length => 1,
			voices => [
				new Voice( wave => 'noise', tuned => 0, volume_decay => 0.00025 )
			],
			#decay => 0.25
		),
		'bass' => new Patch(
			name => "bass",
			length => 1,
			chord => 0,
			voices => [
				 new Voice( freq_multiplier => 2.00, freq_decay => 0.0004, volume_decay => 0.0001,
				 modulators => [
						new Voice( freq_multiplier => 6, freq_decay => 0.0002, volume_multiplier => 0.055, volume_decay => 0.000006 ),
						new Voice( freq_multiplier => 12, freq_decay => 0.0002, volume_multiplier => 0.03, volume_decay => 0.0000001 ),
						#new Voice( freq_multiplier => 4.1, volume_multiplier => 0.40, volume_decay => 0.00005 ),
					 ]
				 )
			]
		),
		"amen" => new Patch(
			name => "amen",
			decay => 4,
			voices => [
				new Voice( wave => 'file', file => File::Spec->rel2abs(File::Spec->catfile(dirname(__FILE__), 'WAV', 'cw_amen02_165.wav')), freq_decay => 0.04 )
			],
			#decay => 0.25
		),
	}
);

my $mw = MainWindow->new;
my $tips = $mw->Balloon(-state => 'balloon');
#my $c = $mw->Canvas(-width => 300, -height => 200); # set width https://www.perlmonks.org/?node_id=624997
#$c->pack;

$mw->Label(-text => 'Synth Gui')->pack;

# Playback-only harmony: never calls OnPatchChange or regenerates a sample.
my $harmony = $mw->Frame->pack(-fill => 'x');
my $chord_toggle = $harmony->Checkbutton(-text => 'Chord memory', -variable => \$synth->{chord_memory})->pack(-side => 'left');
my $inversion_selector;
my $refresh_inversions = sub {
    my $options = inversion_names($synth->chord_type);
    $synth->chord_inversion('Root') unless grep { $_ eq $synth->chord_inversion } @$options;
    $inversion_selector->configure(-options => $options) if $inversion_selector;
};
my $chord_selector = $harmony->Optionmenu(-variable => \$synth->{chord_type}, -options => chord_names(), -command => $refresh_inversions)->pack(-side => 'left');
$harmony->Label(-text => 'Inversion')->pack(-side => 'left');
$inversion_selector = $harmony->Optionmenu(-variable => \$synth->{chord_inversion}, -options => inversion_names($synth->chord_type))->pack(-side => 'left');
my $chord_mode = $harmony->Optionmenu(-variable => \$synth->{chord_mode}, -options => ['Together','Arpeggio'])->pack(-side => 'left');
$harmony->Label(-text=>'Arpeggio step (ms)')->pack(-side=>'left');
my $arpeggio_step = $harmony->Spinbox(-from=>40,-to=>1000,-increment=>10,-width=>5,-textvariable=>\$synth->{arpeggio_ms})->pack(-side=>'left');

# Create a frame to hold the top section (patches and waveform side by side)
my $top_frame = $mw->Frame()->pack(-side => 'top', -fill => 'x', -padx => 10, -pady => 5);

# Left side - Patch selector
my $left_frame = $top_frame->Frame()->pack(-side => 'left', -anchor => 'nw');
$left_frame->Label(-text => 'Patches')->pack(-anchor => 'w');
my $lbox = $left_frame->Listbox(-height => 8, -exportselection => 0)->pack(-anchor => 'nw', -pady => 5);
$lbox->insert('end', sort keys %{$synth->Patches});
my $displayed_patch;
my $selected_patch_name;
$lbox->bind('<<ListboxSelect>>' => sub {
    my ($index) = $lbox->curselection;
    return unless defined $index;
    my $name = $lbox->get($index);
    my $patch = $synth->Patches->{$name};
    return if $displayed_patch && $displayed_patch == $patch;
    unless (eval {
        $synth->render_patch_as_middle_c($patch) unless defined $patch->rendered_wave;
        1;
    }) {
        my $error = $@;
        highlight_patch($selected_patch_name);
        $mw->messageBox(-title=>'Cannot load patch', -icon=>'error', -type=>'OK', -message=>$error);
        return;
    }
    setSelectedPatchByName($name,1);
});

# Waveform and FM explorer share the top row.
my $explorer_frame = $top_frame->Frame()->pack(-side => 'right', -anchor => 'ne', -padx => 4);
my $waveform_frame = $top_frame->Frame()->pack(-side => 'right', -fill => 'both', -expand => 1);
my $waveform_canvas = $waveform_frame->Canvas(-height => 150, -bg => 'black', -relief => 'sunken', -bd => 2)->pack(-side => 'left', -fill => 'both', -expand => 1, -padx => 5);

my $displayed_sample;
sub redraw_waveform {
    $displayed_sample = shift if @_;
    return unless $waveform_canvas->width > 1 && $waveform_canvas->height > 1;
    draw_waveform($waveform_canvas,$displayed_sample);
}
my $resize_redraw;
my $after_layout = sub {
    return if defined $resize_redraw;
    $resize_redraw = $waveform_canvas->afterIdle(sub {
        undef $resize_redraw;
        redraw_waveform();
    });
};
$waveform_canvas->CanvasBind('<Configure>' => $after_layout);

# $mw->Button(
#     -text    => 'Quit',
#     -command => sub { exit },
# )->pack;

my $table = $mw->Table(-rows => 10, -columns => 11, -fixedrows => 1, -scrollbars => 'se');

my $dialog = $mw->Dialog(-text => 'Save File?', -bitmap => 'question', -title => 'Save File Dialog', -default_button => 'Yes', -buttons => [qw/Yes No Cancel/]);

my @voices = qw();

# we want to model a single patch in a patch panel and that has multiple voices
# we can change the patch later by selecting one from a list box



my $selected_octave = 3;
my $pref_dir = $ENV{APPDATA} || $ENV{HOME};
my $octave_file = defined($pref_dir) ? File::Spec->catfile($pref_dir,'perl-synth-sequencer-octave') : undef;
my $sequencer_octave = 3;
if (defined $octave_file && open(my $saved,'<',$octave_file)) {
    my $value = <$saved>;
    $sequencer_octave = int($value) if defined($value) && $value =~ /\A[0-7]\s*\z/;
    close $saved;
}
my $bottom_frame = $mw->Frame()->pack(-side => 'top', -fill => 'x', -padx => 10, -pady => 5);
my $kick_drum = KickDrum->new;
my $sequencer = MiniSequencer::Tk->new(parent => $bottom_frame,
    octave => $sequencer_octave,
    prepare_kick => sub { $kick_drum->pcm($synth->samplerate,@_); },
    kick => sub {
        my $pcm=$kick_drum->pcm($synth->samplerate,@_);
        $synth->stop_patch('mini-kick');
        $synth->play_slice($pcm,'mini-kick');
    },
    stop_kick => sub { $synth->stop_patch('mini-kick'); },
    prepare => sub { $synth->prepare_notes(getSelectedPatch(), @_); },
    octave_changed => sub {
        return unless defined $octave_file;
        my ($octave) = @_;
        eval {
            my ($fh,$tmp) = tempfile('synth-octave-XXXXXX',DIR=>$pref_dir,UNLINK=>1);
            print {$fh} "$octave\n" or die $!;
            close $fh or die $!;
            rename $tmp,$octave_file or die $!;
            1;
        } or warn "Could not save sequencer octave: $@";
    },
    play => sub { $synth->play_patch(getSelectedPatch(), 'mini-sequencer', $_[0], undef, undef, $_[1]); },
    stop => sub { $synth->stop_patch('mini-sequencer'); });
$sequencer->widget->pack(-side => 'right', -fill => 'x', -expand => 1, -padx => 6, -pady => 6);
$harmony->Button(-text => 'Panic / All notes off', -command => sub {
    # Cancel the producer first; attempt all channels even if its release fails.
    my @errors;
    eval { $sequencer->stop; 1 } or push @errors, $@;
    eval { $synth->stop_all; 1 } or push @errors, $@;
    $mw->messageBox(-title => 'Panic playback error', -icon => 'error',
        -message => join("\n", @errors), -type => 'OK') if @errors;
})->pack(-side => 'left');

my $explorer = FMPatchExplorer::Tk->new(parent => $explorer_frame,
    patch => sub { getSelectedPatch() },
    before => sub { $sequencer->stop },
    context => sub { {samplerate=>$synth->samplerate, bits=>$synth->bits} },
    preview => sub {
        my $patch = shift;
        changePatch();
        $synth->play_patch($patch, undef, name2freq('c' . $selected_octave));
    },
    recover => sub { changePatch('no-render'); });
$explorer->widget->pack(-fill => 'both', -expand => 1);
# Share one effects area instead of stacking panels above the voice table.
my $effects_tabs = $explorer_frame->NoteBook()->pack(-fill=>'x');
my $tone_page = $effects_tabs->add('tone',-label=>'Tone');
my $echo_page = $effects_tabs->add('echo',-label=>'Echo');
my $envelope_page = $effects_tabs->add('envelope',-label=>'Envelope');
my $tone_control = ToneFilter::Tk->new(parent=>$tone_page,
    manager=>$explorer->{manager}, patch=>sub {getSelectedPatch()},
    before=>sub {$sequencer->stop},
    preview=>sub {my $patch=shift;changePatch();$synth->play_patch($patch,undef,name2freq('c'.$selected_octave));},
    recover=>sub {changePatch('no-render')},
    changed=>sub {$explorer->{buttons}{undo}->configure(-state=>$explorer->{manager}->can_undo(getSelectedPatch()) ? 'normal' : 'disabled')});
$tone_control->widget->pack(-fill=>'x');
my $echo_control = Echo::Tk->new(parent=>$echo_page,
    manager=>sub {$explorer->{manager}}, patch=>sub {getSelectedPatch()},
    before=>sub {$sequencer->stop},
    preview=>sub {my $patch=shift;changePatch();$synth->play_patch($patch,undef,name2freq('c'.$selected_octave));},
    recover=>sub {changePatch('no-render')},
    changed=>sub {$explorer->{buttons}{undo}->configure(-state=>$explorer->{manager}->can_undo(getSelectedPatch()) ? 'normal' : 'disabled')});
$echo_control->widget->pack(-fill=>'x');
my $envelope_control=PatchEnvelope::Tk->new(parent=>$envelope_page,
    manager=>sub {$explorer->{manager}}, patch=>sub {getSelectedPatch()},
    samplerate=>sub {$synth->samplerate}, before=>sub {$sequencer->stop},
    render=>sub {changePatch()}, recover=>sub {changePatch('no-render')},
    changed=>sub {$explorer->{buttons}{undo}->configure(-state=>$explorer->{manager}->can_undo(getSelectedPatch()) ? 'normal' : 'disabled')});
$envelope_control->widget->pack(-fill=>'x');


my $keyboard_mode='Pitch';
my $sustain_enabled=0;
my $slice_count=14;
my $smooth_slices=0;
my ($slice_cache,$slice_stamp);
my @slice_keys=qw(z s x d c v g b h n j m comma period);
my @piano_buttons;
my $slice_status='Slice uses the full WAV from the first root file voice, without patch effects.';
my $keyboard_panel=$bottom_frame->Frame->pack(-side=>'top',-fill=>'x');
my $keyboard_options=$keyboard_panel->Frame->pack(-fill=>'x');
$keyboard_options->Optionmenu(-variable=>\$keyboard_mode,-options=>['Pitch','Slice'], -command=>sub {
    $synth->stop_patch($_) for grep {$_ ne 'mini-sequencer' && $_ ne 'mini-kick'} keys %{$synth->Keys};
    $synth->stop_keyboard;
    undef $slice_cache; undef $slice_stamp;
    refresh_slice_labels();
})->pack(-side=>'left');
$keyboard_options->Checkbutton(-text=>'Sustain',-variable=>\$sustain_enabled,
    -command=>sub { $synth->sustain($sustain_enabled) })->pack(-side=>'left');
$keyboard_options->Label(-text=>'Slices')->pack(-side=>'left');
my $slice_entry=$keyboard_options->Spinbox(-from=>1,-to=>14,-increment=>1,-width=>3,-textvariable=>\$slice_count,
    -validate=>'key',-validatecommand=>sub {$_[0] eq '' || ($_[0]=~/\A\d+\z/ && $_[0]>=1 && $_[0]<=14)},
    -command=>sub{refresh_slice_labels()})->pack(-side=>'left');
$slice_entry->bind('<KeyRelease>'=>sub{refresh_slice_labels()});
my $slice_options=$keyboard_panel->Frame->pack(-fill=>'x');
$slice_options->Checkbutton(-text=>'Smooth slice edges',-variable=>\$smooth_slices)->pack(-side=>'left');
$slice_options->Label(-textvariable=>\$slice_status,-wraplength=>200)->pack(-side=>'left');
build_keyboard($bottom_frame);
sub refresh_slice_labels {
    my $count=$slice_count=~/\A\d+\z/ ? $slice_count : 0;
    for my $i (0..$#piano_buttons) {
        next unless $piano_buttons[$i];
        my ($button,$note)=@{$piano_buttons[$i]};
        $button->configure(-text=>$keyboard_mode eq 'Pitch' ? $note : ($i<$count ? 'Slice '.($i+1) : '-'));
    }
}
sub play_keyboard_slice {
    my ($index,$key)=@_;
    return if $slice_count=~/\A\d+\z/ && $index >= $slice_count;
    my $ok=eval {
        my ($voice)=grep {$_->wave eq 'file'} @{getSelectedPatch()->voices};
        die "Choose a sample for a root file voice first\n" unless $voice;
        my $path=$voice->file;my @stat=stat($path);
        die "Sample file is missing\n" unless @stat;
        my $stamp=join('|',$path,$synth->samplerate,@stat[7,9,10]);
        if (!$slice_cache || !defined($slice_stamp) || $stamp ne $slice_stamp) {
            $slice_cache=SampleSlices->new(path=>$path,synth=>$synth);$slice_stamp=$stamp;
        }
        $synth->play_slice($slice_cache->slice($index,$slice_count,$smooth_slices),$key);
        $slice_status='Slice '.($index+1).' of '.$slice_count.' (original pitch)';
        1;
    };
    $slice_status=$@ unless $ok;
    return $ok;
}

# Reserve space for transport/explorer first; scroll the larger voice table.
$table->pack(-fill => 'both', -expand => 1);

$mw->bind('<KeyPress>' => \&handle_keyboard_press);
$mw->bind('<KeyRelease>' => sub { my $widget = shift; my $key=lc $widget->XEvent->K;
    if($keyboard_mode eq 'Pitch') {$synth->release_keyboard_note($key)} else {$synth->stop_patch($key)} });

# Focus can move between controls inside this window without releasing notes.
# Wait until Tk settles focus; leaving the synth clears only keyboard voices.
$mw->bind('<FocusOut>' => sub {
    $mw->afterIdle(sub {
        return unless Tk::Exists($mw);
        my $focus=$mw->focusCurrent;
        $synth->stop_keyboard unless $focus && $focus->toplevel eq $mw;
    });
});

sub handle_keyboard_press {

    # Typing a value is editing, not a request to play the keyboard.
    my $widget = shift;
    return if $widget->isa('Tk::Entry') && $widget->cget('-state') ne 'readonly';

	# based on https://www.perlmonks.org/?node_id=144722

   my $e = $widget->XEvent;
   my $keysym_text = lc $e->K;

	if( $keysym_text =~ /^([0-5])$/ ) {
        return if $keyboard_mode eq 'Slice';
        return if $selected_octave == $1;
		$selected_octave = $1;
        prepare_keyboard(getSelectedPatch()) unless $sequencer->{running};
        return;
	}
	
    if ($keyboard_mode eq 'Slice') {
        for my $i (0..$#slice_keys) {
            if ($keysym_text eq $slice_keys[$i]) {play_keyboard_slice($i,$keysym_text);return;}
        }
        return;
    }
	my $note = "";

	given($keysym_text) {

		$note = "c$selected_octave" when ("z");
		$note = "c#$selected_octave" when ("s");
	 	$note = "d$selected_octave" when ("x");
		$note = "d#$selected_octave" when ("d");
		$note = "e$selected_octave" when ("c");
		$note = "f$selected_octave" when ("v");
		$note = "f#$selected_octave" when ("g");
		$note = "g$selected_octave" when ("b");
		$note = "g#$selected_octave" when ("h");
		$note = "a$selected_octave" when ("n");
		$note = "a#$selected_octave" when ("j");
		$note = "b$selected_octave" when ("m");
		$note = "c".($selected_octave+1) when ("comma");
		$note = "d".($selected_octave+1) when ("period");
	}

	if( $note ) {
		$synth->play_keyboard_patch(getSelectedPatch(), $keysym_text, name2freq($note));
	}
}

# Settings-only bank files: no device handles, rendered buffers or GUI objects.
my $banks = PatchBank::Tk->new(parent => $mw,
    capture => sub { return ($synth, $selected_patch_name); },
    insert_duplicate => sub {
        my $candidate=shift;
        my ($name,$patch)=@{$candidate}{qw(name patch)};
        die 'A patch with that name already exists' if exists $synth->Patches->{$name};
        my $previous_name=$selected_patch_name;
        my $previous_status=$explorer->{status};
        # Rendering has already succeeded without changing the active sound.
        $sequencer->stop;
        $synth->stop_all;
        $synth->Patches->{$name}=$patch;
        my $ok=eval {
            $lbox->delete(0,'end');$lbox->insert('end',sort keys %{$synth->Patches});
            setSelectedPatchByName($name,1);
            $explorer->{buttons}{undo}->configure(-state=>'disabled');
            $explorer->{status}='Independent copy selected. Save the bank to keep both patches.';
            1;
        };
        unless($ok) {
            my $error=$@;
            delete $synth->Patches->{$name};
            $lbox->delete(0,'end');$lbox->insert('end',sort keys %{$synth->Patches});
            setSelectedPatchByName($previous_name,1);
            $explorer->{status}=$previous_status;
            die $error;
        }
    },
    apply => sub {
        my $bank = shift;
        my $candidate = Synth->new(Patches => $bank->{patches}, %{$bank->{settings}});
        # Validate/render before touching the active synth. Missing WAVs or render
        # errors leave the old bank and its controls available.
        $candidate->render_patch_as_middle_c($candidate->Patches->{$bank->{selected_patch}});
        $sequencer->stop;
        $synth->stop_all;
        my $previous = $synth;
        my $previous_name = $selected_patch_name;
        my $ok = eval {
            $synth = $candidate;
            $sustain_enabled=$synth->sustain;
            $lbox->delete(0, 'end'); $lbox->insert('end', sort keys %{$synth->Patches});
            $chord_toggle->configure(-variable => \$synth->{chord_memory});
            $chord_selector->configure(-variable => \$synth->{chord_type});
            $inversion_selector->configure(-variable => \$synth->{chord_inversion});
            $refresh_inversions->();
            $chord_mode->configure(-variable => \$synth->{chord_mode});
            $arpeggio_step->configure(-textvariable => \$synth->{arpeggio_ms});
            setSelectedPatchByName($bank->{selected_patch}, 1);
            1;
        };
        unless ($ok) {
            my $error = $@; $synth = $previous;
            $sustain_enabled=$synth->sustain;
            $lbox->delete(0, 'end'); $lbox->insert('end', sort keys %{$synth->Patches});
            $chord_toggle->configure(-variable => \$synth->{chord_memory});
            $chord_selector->configure(-variable => \$synth->{chord_type});
            $inversion_selector->configure(-variable => \$synth->{chord_inversion});
            $refresh_inversions->();
            $chord_mode->configure(-variable => \$synth->{chord_mode});
            $arpeggio_step->configure(-textvariable => \$synth->{arpeggio_ms});
            setSelectedPatchByName($previous_name, 1);
            die $error;
        }
        # Undo/keeper state from another bank must not leak into the loaded one.
        $explorer->{manager} = FMPatchExplorer->new;
        $explorer->{buttons}{undo}->configure(-state=>'disabled');
        $explorer->{status} = 'Patch bank loaded. Like this can set a new variation starting point.';
    });
$left_frame->Button(-text=>'Duplicate patch...',-command=>sub{$banks->duplicate})->pack(-anchor=>'w');
$mw->configure(-menu => my $menubar = $mw->Menu);
my $file = $menubar->cascade(-label => '~File');
$file->command(-label=>'Open...', -command=>sub{$banks->open});
$file->command(-label=>'Save', -command=>sub{$banks->save});
$file->command(-label=>'Save As...', -command=>sub{$banks->save_as});
my $wav_export = WavExport::Tk->new(parent=>$mw, capture=>sub { return ($synth, getSelectedPatch()); });
$file->command(-label=>'Export sound as WAV...', -command=>sub{$wav_export->export});
my $settings_dialog = SynthSettings::Tk->new(parent=>$mw);
$file->command(-label=>'Settings...', -command=>sub{$settings_dialog->open});
$file->separator;
$file->command(-label=>'Import legacy JSON...', -command=>sub{$banks->open(legacy=>1)});
$mw->bind('<Control-o>' => sub{$banks->open; Tk->break});
$mw->bind('<Control-s>' => sub{$banks->save; Tk->break});
$mw->protocol('WM_DELETE_WINDOW' => sub {
    $banks->request_close(sub {
        $sequencer->stop;
        $synth->stop_all;
        $mw->destroy;
    });
});

setSelectedPatchByName("bass");
# Fit the requested controls at the current font/DPI before assigning the
# remaining space to the scrollable voice table. A fixed 650px window can
# completely unmap that table at higher display DPI.
$mw->idletasks;
my $startup_height=$mw->reqheight > 650 ? $mw->reqheight : 650;
$startup_height=$mw->screenheight-60 if $startup_height > $mw->screenheight-60;
CenterWindow($mw, 1200, $startup_height);


prepare_keyboard(getSelectedPatch());
$banks->mark_clean;

MainLoop;

sub getSelectedPatch {
	return $synth->{Patches}->{$selected_patch_name};
}

sub highlight_patch {
    my ($name) = @_;
    my @names = $lbox->get(0,'end');
    for my $index (0..$#names) {
        next unless $names[$index] eq $name;
        $lbox->selectionClear(0,'end');
        $lbox->selectionSet($index);
        $lbox->selectionAnchor($index);
        $lbox->activate($index);
        $lbox->see($index);
        return;
    }
    die "Unknown patch: $name";
}

sub setSelectedPatchByName {
    my ($name,$skip_render) = @_;
    highlight_patch($name);
    $selected_patch_name = $name;
    changePatch($skip_render ? 'no-render' : ());
}

sub changePatch {
    my $skip_render = defined $_[0] && !ref($_[0]) && $_[0] eq 'no-render';

	# called when we change the patch in the listbox on the side

	my $selected_patch = getSelectedPatch();
    $tone_control->refresh if $tone_control;
    $echo_control->refresh if $echo_control;

	# clear the voice table
	$table->clear();

	my $row_index = 0;

	# patch widgets

	# chord
	$table->put($row_index, 0,
		"Baked chord"
	);

	$table->put($row_index, 1,
		$table->Checkbutton(-variable => \$selected_patch->{chord}, -command => sub{ OnPatchChange($selected_patch) } )
	);

    $table->put($row_index, 2, $table->Optionmenu(
        -variable => \$selected_patch->{baked_chord_type},
        -options => chord_names(),
        -command => sub { OnPatchChange($selected_patch) if $selected_patch->chord },
    ));

    my $limit = PatchBank::MAX_VOICES;
    my $capacity_message = PatchBank->voice_count($synth->Patches) >= $limit
        ? "This bank has reached its $limit-voice limit. Remove an oscillator or modulator to add another."
        : '';
    my $voices = $selected_patch->voices;
    my $add = $table->Button(
        -text => 'Add',
        -state => !$capacity_message && @$voices < 32 ? 'normal' : 'disabled',
        -command => sub {
            push @$voices, Voice->new;
            changePatch();
        },
    );
    $tips->attach($add, -balloonmsg => $capacity_message || 'Add an oscillator to this patch. Its sound is mixed with the other oscillators.');
    $table->put($row_index, 3, $add);

    $row_index = AddVoiceRows($table, $row_index, $selected_patch, $voices, 0, $capacity_message);

	$synth->render_patch_as_middle_c($selected_patch) unless $skip_render;
	
	# Update waveform visualization
    $displayed_patch = $selected_patch;
	redraw_waveform($selected_patch->rendered_sample);
    $envelope_control->refresh if $envelope_control;

}

sub AddVoiceRows {
    my ($table, $row, $patch, $voices, $depth, $capacity_message) = @_;
    for my $index (0..$#$voices) {
        my $voice = $voices->[$index];
        my $header = $table->Frame;
        my $label = $depth ? 'Modulator' : 'Oscillator';
        my $name = "$label " . ($index + 1);
        $header->Label(-text => $name)->pack(-side => 'left');
        if (!$depth) {
            my $muted = $voice->muted;
            my $mute = $header->Checkbutton(-text => 'Mute', -variable => \$muted,
                -command => sub {
                    my $ok = eval {
                        $sequencer->stop;
                        $explorer->{manager}->set_mute($patch,$index,$muted,
                            preview => sub { OnPatchChange($patch) });
                        1;
                    };
                    my $error = $@;
                    changePatch('no-render');
                    $explorer->{buttons}{undo}->configure(-state => $explorer->{manager}->can_undo($patch) ? 'normal' : 'disabled');
                    $explorer->{status} = $ok ? 'Oscillator mute changed. Undo restores its previous state.' : 'Sound unchanged: '.$error;
                })->pack(-side => 'left');
            $tips->attach($mute, -balloonmsg => 'Silence this oscillator without changing its settings, modulators, mix level or render length.');
        }
        my $remove = $header->Button(
            -text => 'Remove',
            -state => $depth || @$voices > 1 ? 'normal' : 'disabled',
            -command => sub {
                my $target = $name;
                $target .= ' and all its modulators' if @{$voice->modulators || []};
                my $answer = $mw->messageBox(-title => "Remove $name", -icon => 'question',
                    -type => 'YesNo', -default => 'No', -message => "Remove $target from this patch?");
                return unless lc($answer // '') eq 'yes';
                splice @$voices, $index, 1;
                changePatch();
            },
        )->pack(-side => 'left');
        $tips->attach($remove, -balloonmsg => "Remove $name and any modulators attached to it.");
        my $add_mod = $header->Button(
            -text => 'Add',
            -state => !$capacity_message && $depth < 8 ? 'normal' : 'disabled',
            -command => sub {
                $voice->modulators([]) unless $voice->modulators;
                push @{$voice->modulators}, Voice->new(volume_multiplier => 0.01);
                changePatch();
            },
        )->pack(-side => 'left');
        $tips->attach($add_mod, -balloonmsg => $capacity_message || "Add an FM modulator to vary the frequency of $name.");
        AddTableHeader($table, ++$row, [$header, 'Tuned', 'f X', 'v X', 'f Decay', 'v Decay', 'Delay', ($depth ? () : 'Pan')], $depth);
        AddVoicePanel($table, ++$row, $patch, $voice, $depth, $index);
        $row = AddVoiceRows($table, $row, $patch, $voice->modulators, $depth+1, $capacity_message) if $voice->modulators;
    }
    return $row;
}

sub AddVoicePanel {
    my ($table, $row_index, $patch, $voice, $col, $voice_index) = @_;
    my $col_depth = $col;

	# wave menu
    my $sample_control = VoiceSample::Tk->new(parent=>$table, voice=>$voice, patch=>$patch,
        synth=>sub { $synth }, before=>sub { $sequencer->stop },
        manager=>sub {$explorer->{manager}},
        changed=>sub { $explorer->{buttons}{undo}->configure(-state=>$explorer->{manager}->can_undo($patch) ? 'normal' : 'disabled'); },
        render=>sub { OnPatchChange($patch) },
        recover=>sub { redraw_waveform($patch->rendered_sample); });
    $table->put($row_index,$col++, $sample_control->widget);

	# Tuned	
	$table->put($row_index, $col++,
		$table->Checkbutton(-variable => \$voice->{tuned}, -command => sub{ OnPatchChange($patch) } )
	);

	# f multiplier
	$table->put($row_index, $col++,
		build_super_number_picker($table, 4, \$voice->{freq_multiplier}, sub{ OnPatchChange($patch) } )
	);

	# v multiplier
	$table->put($row_index, $col++,
		build_super_number_picker($table, 4, \$voice->{volume_multiplier}, sub{ OnPatchChange($patch) } )
	);

	# f Decay
	$table->put($row_index, $col++,
		build_super_number_picker($table, 6, \$voice->{freq_decay}, sub{ OnPatchChange($patch) } )
	);

	# v Decay
	$table->put($row_index, $col++,
		build_super_number_picker($table, 8, \$voice->{volume_decay}, sub{ OnPatchChange($patch) } )
	);

	# delay
	$table->put($row_index, $col++,
		build_super_number_picker($table, 3, \$voice->{delay}, sub{ OnPatchChange($patch) }, 0 )
	);

    if (!$col_depth) {
        my $pan_value = $voice->pan * 100;
        my $pan_column = $col;
        my $pan = $table->Frame;
        my $slider = $pan->Scale(-from => -100, -to => 100,
            -resolution => 1, -orient => 'horizontal', -length => 120,
            -label => 'L      Pan      R', -variable => \$pan_value)->pack(-side => 'left');
        # Commit once per gesture. Rebuilding the voice panel on every Scale
        # callback destroys the slider mid-drag and fills Undo with tiny steps.
        my $commit = sub {
            return if $pan_value / 100 == $patch->voices->[$voice_index]->pan;
            my $keep_focus = $slider->focusCurrent && $slider->focusCurrent == $slider;
            my $ok = eval {
                $sequencer->stop;
                $explorer->{manager}->set_pan($patch, $voice_index, $pan_value / 100,
                    preview => sub { OnPatchChange($patch) });
                1;
            };
            my $error = $@;
            changePatch('no-render');
            $table->xview('moveto',$pan_column/$table->totalColumns);
            $table->yview('moveto',$row_index/$table->totalRows);
            $mw->idletasks;
            if ($keep_focus) {
                my ($replacement) = grep { $_->isa('Tk::Scale') } $table->get($row_index,$pan_column)->children;
                if ($replacement) {
                    for (1..3) {
                        last if $replacement->ismapped;
                        $table->xview('moveto',$pan_column/$table->totalColumns);
                        $table->yview('moveto',$row_index/$table->totalRows);
                        $mw->idletasks;
                    }
                    $replacement->focusForce;
                }
            }
            $explorer->{buttons}{undo}->configure(-state => $explorer->{manager}->can_undo($patch) ? 'normal' : 'disabled');
            $explorer->{status} = $ok ? 'Oscillator pan changed. Undo restores its previous position.' : 'Sound unchanged: '.$error;
        };
        $slider->bind('<ButtonRelease-1>' => $commit);
        $slider->bind('<KeyRelease>' => $commit);
        my $centre = $pan->Button(-text => 'C', -width => 2,
            -command => sub { $pan_value = 0; $commit->(); })->pack(-side => 'left');
        $tips->attach($slider, -balloonmsg => 'Stereo balance: -100 is fully left, 0 is centre, +100 is fully right. Drag or use arrow keys; applies when released.');
        $tips->attach($centre, -balloonmsg => 'Reset pan to centre.');
        $table->put($row_index, $col++, $pan);
    }

}

sub GetVoiceList {
  return [qw(sine noise file)];
}

sub OnPatchChange {

	# this is called when a voice parameter has changed and we need to re-render the patch

	my($patch) = @_;

	#print Dumper( $synth );	# this works and dumps out the whole set of patches
	#print Dumper( $patch->{voices} );

	$synth->render_patch_as_middle_c($patch);
    # During parameter edits, let playback load the new PCM for each pitch on demand.
	
	# Update waveform visualization
	redraw_waveform($patch->rendered_sample);


	# Removed automatic playback - user can play manually with keyboard
	#$synth->play_patch($patch, undef, name2freq('c' . $selected_octave));
}

sub prepare_keyboard {
    my ($patch) = @_;
    return unless Win32::Sound::WaveOut->can('Reset');
    my @names = map { $_ . $selected_octave } split ' ', 'c c# d d# e f f# g g# a a# b';
    push @names, 'c'.($selected_octave+1), 'd'.($selected_octave+1);
    $synth->prepare_notes($patch,map { name2freq($_) } @names);
}

sub AddTableHeader {

	my($table, $row_index, $label_list_ref, $indent) = @_;

	$indent = 0 unless defined($indent);

  for( my $i=0; $i<@$label_list_ref; $i++) {
    $table->put( $row_index, $i + $indent, $label_list_ref->[$i] );
  }
}

sub CenterWindow
{
	# https://www.perlmonks.org/?node_id=356942

    my($window, $width, $height) = @_;
    $window->idletasks unless $width && $height;
    $width  = $window->reqwidth  unless $width;
    $height = $window->reqheight unless $height;
    my $x = int(($window->screenwidth  / 2) - ($width  / 2));
    my $y = int(($window->screenheight / 2) - ($height / 2));
    #$window->geometry("+" . $x . "+" .$y);
    $window->geometry($width . "x" . $height . "+" . $x . "+" .$y);
}

# on Spinbox we had this option that would send values through -command => sub{ show_set($index, @_)
#sub show_set{
#  my( $index, $value, $direction ) = @_;
#   print "$index, $value, $direction\n";
#}

sub build_keyboard {

	my( $mw ) = @_;

	my $keys = 13; # include the next octave's C so UI matches keyboard shortcuts
	my $start_pitch = name2pitch('c' . $selected_octave);

	my @notes = map { pitch2name($start_pitch + $_) } 0 .. ($keys - 1);

	my $white_key_width = 50;
	my $white_key_height = 140;
	my $black_key_width = 30;
	my $black_key_height = 80;

	my $white_key_count = scalar grep { $_ !~ /#/ } @notes;
	my $keyboard_width = $white_key_count * $white_key_width;

	my $keyboard = $mw->Frame(-width => $keyboard_width, -height => $white_key_height)
		->pack(-side => 'top', -padx => 10, -pady => 10);
	$keyboard->packPropagate(0);

	my $white_index = 0;
	my $index = 0;
	while( $index < @notes ) {

		my $white_note = $notes[$index];

		my $key_frame = $keyboard->Frame(-width => $white_key_width, -height => $white_key_height)->pack(-side => 'left', -padx => 0, -pady => 0);
		$key_frame->packPropagate(0);

		my $white_button = build_key($key_frame, $white_note, 4, "white", $index);
		$white_button->pack(-side => 'bottom', -fill => 'both', -expand => 1);

		if( $index + 1 < @notes && $notes[$index + 1] =~ /#/ ) {
			my $black_note = $notes[$index + 1];
			my $black_button = build_key($keyboard, $black_note, 3, "black", $index+1);

			my $center_x = ($white_index + 1) * $white_key_width;
			my $left_x = int($center_x - ($black_key_width / 2));

			$black_button->place(-x => $left_x, -y => 0, -width => $black_key_width, -height => $black_key_height, -bordermode => 'outside');
			$black_button->raise;
			$index++;
		}

		$white_index++;
		$index++;
	}
}

sub build_key {

	my( $table, $note, $height, $background, $slice_index ) = @_;

	my $bt = $table->Button(
		-text		=> $note,
		-width		=> ($background eq 'black' ? 2 : 3),
		-height		=> $height,
		-background => $background,
		-foreground => ($background eq 'black' ? 'white' : 'black'),
		-command => sub {
			if ($keyboard_mode eq 'Slice') {play_keyboard_slice($slice_index,undef)}
            else {play_selected_patch($note)};			# note is kind of like a closure?
		}
	);

    $piano_buttons[$slice_index]=[$bt,$note];
    $bt->bind('<ButtonPress-1>' => sub { $bt->focus });

	return $bt;
}

sub play_selected_patch {

	my($note) = @_;
	
	$synth->play_patch(getSelectedPatch(), undef, name2freq($note));	# note is kind of like a closure
}

sub draw_waveform {
	my($canvas, $sample) = @_;

    unless ($sample && ( @{$sample->[0] // []} || @{$sample->[1] // []} )) {
        $canvas->delete('all');
        delete $canvas->{waveform_size};
        return;
    }
    my $canvas_width = $canvas->width;
    my $canvas_height = $canvas->height;
    return unless $canvas_width > 1 && $canvas_height > 1;
    my $center_y = $canvas_height / 2;
    my $size = "${canvas_width}x${canvas_height}";
    if (($canvas->{waveform_size} // '') ne $size) {
        $canvas->delete('all');
        draw_waveform_grid($canvas,$canvas_width,$canvas_height);
        $canvas->{waveform_size} = $size;
    }
    my @channels = ($sample->[0] // [], $sample->[1] // []);
    my $sample_count = @{$channels[0]} > @{$channels[1]}
        ? scalar @{$channels[0]} : scalar @{$channels[1]};

    # Trim only after the last audible sample in either channel. Never sum
    # stereo: opposite-phase signals are audible even when their sum is zero.
    my $last_nonzero = -1;
    for my $channel (@channels) {
        for (my $i=$#$channel; $i>=0; --$i) {
            if (abs($channel->[$i]) > 100) {
                $last_nonzero = $i if $i > $last_nonzero;
                last;
            }
        }
    }
    my $active_sample_count = $last_nonzero >= 0 ? $last_nonzero+1 : $sample_count;
    my $max_amplitude = 0;
    for my $channel (@channels) {
        for my $i (0..$active_sample_count-1) {
            my $amplitude = abs($channel->[$i] // 0);
            $max_amplitude = $amplitude if $amplitude > $max_amplitude;
        }
    }
    if (!$max_amplitude) {
        $canvas->delete('trace');
        return;
    }

    # Shared time/amplitude scales preserve the balance between channels.
    # Keep each pixel's extrema so narrow peaks and stereo tails aren't skipped.
    my $height = $canvas_height/2-10 > 0 ? $canvas_height/2-10 : 1;
    for my $channel_index (0,1) {
        my $tag = $channel_index ? 'trace_right' : 'trace_left';
        my $channel = $channels[$channel_index];
        my @points;
        my $nonzero = 0;
        for my $x (0..$canvas_width-1) {
            my $first = int($x*$active_sample_count/$canvas_width);
            my $last = int(($x+1)*$active_sample_count/$canvas_width)-1;
            $last = $first if $last < $first;
            my ($low,$high);
            for my $i ($first..$last) {
                my $value = $channel->[$i] // 0;
                $low = $value if !defined($low) || $value < $low;
                $high = $value if !defined($high) || $value > $high;
            }
            $nonzero ||= $low != 0 || $high != 0;
            push @points, $x, $center_y-$high/$max_amplitude*$height,
                          $x, $center_y-$low/$max_amplitude*$height;
        }
        unless ($nonzero) {
            $canvas->delete($tag);
            next;
        }
        my @lines = $canvas->find('withtag',$tag);
        if (@lines) {
            $canvas->coords($_,@points) for @lines;
        } else {
            $canvas->createLine(@points,-width=>2,
                -fill=>($channel_index ? '#00ccff' : '#00ff00'),
                ($channel_index ? (-dash=>[4,3]) : ()),
                -joinstyle=>'bevel',-tags=>['trace',$tag]);
        }
    }
    # Keep dashed right on top even after a silent channel reappears.
    $canvas->raise('trace_right');
    $canvas->raise('waveform_legend');
}

sub draw_waveform_grid {
    my ($canvas,$canvas_width,$canvas_height) = @_;
    my $center_y = $canvas_height / 2;
	# Draw background gradient effect
	for my $y (0..$canvas_height) {
		my $intensity = int(20 * (1 - abs($y - $center_y) / $center_y));
		my $color = sprintf("#%02x%02x%02x", 0, $intensity, 0);
		$canvas->createLine(0, $y, $canvas_width, $y, -fill => $color, -width => 1);
	}

	# Draw grid lines
	$canvas->createLine(0, $center_y, $canvas_width, $center_y, -fill => '#006600', -width => 2);
	for my $i (1..4) {
		my $y = ($canvas_height / 4) * $i;
		$canvas->createLine(0, $y, $canvas_width, $y, -fill => '#003300', -width => 1);
	}

	# Add vertical grid lines
	for my $i (1..9) {
		my $x = ($canvas_width / 10) * $i;
		$canvas->createLine($x, 0, $x, $canvas_height, -fill => '#002200', -width => 1);
	}
    $canvas->createText(8,8,-anchor=>'nw',-text=>'L solid',-fill=>'#00ff00',-tags=>['waveform_legend']);
    $canvas->createText(70,8,-anchor=>'nw',-text=>'R dashed',-fill=>'#00ccff',-tags=>['waveform_legend']);
}

sub build_super_number_picker {
    my ($parent, $places, $variable, $command, $minimum) = @_;
    $minimum //= -1000;
    my $control = SuperSpinbox->new(parent => $parent, variable => $variable,
        integers => 4, places => $places, min => $minimum, max => 1000, command => $command);
    return $control->widget;
}
