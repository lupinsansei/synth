package VoiceSample::Tk;
use strict;
use warnings;
use Tk;
use Tk::Dialog;
use Tk::DialogBox;
use File::Basename qw(basename dirname);
use VoiceSample;
use SampleImport;
use FMPatchExplorer;

sub new {
    my ($class, %args) = @_;
    die 'parent, voice, patch, synth and render required' unless $args{parent} && $args{voice} && $args{patch} && $args{synth} && $args{render};
    my $self = bless \%args, $class;
    $self->{manager} ||= FMPatchExplorer->new;
    my $frame = $self->{widget} = $args{parent}->Frame;
    $self->{wave} = $args{voice}->wave;
    $self->{menu} = $frame->Optionmenu(-variable=>\$self->{wave}, -options=>[qw(sine triangle noise file)],
        -command=>sub { $self->change_wave })->pack(-fill=>'x');
    $self->{file_frame} = $frame->Frame;
    my $choice=$self->{file_frame}->Frame->pack(-fill=>'x');
    $self->{choose_button} = $choice->Button(-text=>'Choose...', -command=>sub { $self->choose })->pack(-side=>'left',-fill=>'x',-expand=>1);
    $self->{tuning_open} = $choice->Button(-text=>'Tune...', -command=>sub { $self->tuning_dialog })->pack(-side=>'right');
    $self->{file_frame}->Label(-textvariable=>\$self->{filename}, -width=>18, -anchor=>'w')->pack(-fill=>'x');
    my $position=$self->{file_frame}->Frame->pack(-fill=>'x');
    $self->{reverse_button}=$position->Checkbutton(-text=>'Reverse',
        -variable=>\$self->{reverse},-command=>sub{$self->change_reverse})->pack(-side=>'left');
    $position->Label(-text=>'Skip ms')->pack(-side=>'left');
    $self->{skip_entry}=$position->Entry(-width=>7,-textvariable=>\$self->{skip_ms})->pack(-side=>'left');
    $self->{skip_entry}->bind('<Return>'=>sub{$self->change_skip;Tk->break;});
    $self->{skip_entry}->bind('<FocusOut>'=>sub{$self->change_skip;});
    $self->refresh;
    return $self;
}
sub widget { return $_[0]{widget}; }
sub refresh {
    my $self = shift;
    $self->{wave} = $self->{voice}->wave;
    $self->{reverse} = $self->{voice}->reverse;
    $self->{skip_ms} = $self->{voice}->skip_ms;
    $self->{sample_tuning} = $self->{voice}->sample_tuning;
    $self->{root_note} = Voice::sample_note_name($self->{voice}->sample_root_note);
    my $name = length($self->{voice}->file) ? basename($self->{voice}->file) : 'No sample chosen';
    $self->{filename} = length($name) > 18 ? substr($name,0,6).'...'.substr($name,-9) : $name;
    if ($self->{wave} eq 'file') { $self->{file_frame}->pack(-fill=>'x'); }
    else { $self->{file_frame}->packForget; }
}
sub _path {
    my $self = shift;
    return $self->{choose_open}->() if $self->{choose_open};
    my %initial;
    my $old = $self->{voice}->file;
    %initial = (-initialdir=>dirname($old), -initialfile=>basename($old)) if length($old) && -d dirname($old);
    return $self->{parent}->getOpenFile(-title=>'Choose WAV or MP3 sample',
        -filetypes=>[['Audio samples',['.wav','.mp3']],['WAV audio','.wav'],['MP3 audio','.mp3'],['All files','*']], %initial);
}
sub _import {
    my ($self, $path) = @_;
    my $synth = ref($self->{synth}) eq 'CODE' ? $self->{synth}->() : $self->{synth};
    my $mp3 = $path =~ /\.mp3\z/i;
    unless ($mp3) {
        my $details = VoiceSample->details($path);
        return $self->_apply('file', $path) if $details->{sample_rate} == $synth->samplerate;
        return 0 unless $self->_confirm_conversion($details->{sample_rate}, $synth->samplerate);
    }
    my $destination;
    if ($self->{choose_save}) { $destination = $self->{choose_save}->($path); }
    else {
        (my $name = basename($path)) =~ s/\.(?:mp3|wav)\z/-converted.wav/i;
        $destination = $self->{parent}->getSaveFile(-title=>'Save converted WAV copy (original is kept)',
            -defaultextension=>'.wav', -filetypes=>[['WAV audio','.wav']],
            -initialdir=>dirname($path), -initialfile=>$name);
    }
    return 0 unless defined($destination) && length($destination);
    my $method = $mp3 ? 'mp3_to_wav' : 'wav_to_wav';
    my $converted = SampleImport->$method(source=>$path, destination=>$destination, synth=>$synth);
    my $ok = eval { $self->_apply('file', $converted); 1 };
    unless ($ok) {
        my $error = $@;
        unlink $converted; # Only the exclusively created import, never an existing file.
        die $error;
    }
    return 1;
}
sub _confirm_conversion {
    my ($self, $source_rate, $target_rate) = @_;
    return $self->{confirm_convert}->($source_rate,$target_rate) if $self->{confirm_convert};
    my $dialog = $self->{parent}->Dialog(-title=>'WAV sample rate',
        -text=>"This WAV is $source_rate Hz; the bank uses $target_rate Hz. Convert a copy with FFmpeg? The original is kept.",
        -buttons=>['Convert a copy','Cancel'], -default_button=>'Cancel', -cancel_button=>'Cancel');
    $dialog->bind('<Escape>'=>sub{$dialog->Subwidget('B_Cancel')->invoke});
    my $answer = $dialog->Show;
    $dialog->destroy;
    return defined($answer) && $answer eq 'Convert a copy';
}
sub _apply {
    my ($self, $wave, $path) = @_;
    my $synth = ref($self->{synth}) eq 'CODE' ? $self->{synth}->() : $self->{synth};
    return $self->_manager->set_wave($self->{patch},$self->{voice},$wave,
        synth=>$synth,path=>$path,before=>$self->{before},preview=>$self->{render});
}
sub _run {
    my ($self, $operation) = @_;
    return 0 if $self->{busy};
    local $self->{busy} = 1;
    my $result;
    my $ok = eval { $result = $operation->(); 1; };
    my $error = $@;
    $self->refresh;
    unless ($ok) {
        eval { $self->{recover}->() } if $self->{recover};
        my $message = 'Sample change failed; the previous sound was kept. '.$error;
        if ($self->{error}) { $self->{error}->($message); }
        else { $self->{parent}->messageBox(-title=>'Audio sample', -message=>$message, -type=>'OK', -icon=>'error'); }
        return 0;
    }
    $self->{changed}->() if $result && $self->{changed};
    return $result;
}
sub _manager {
    my $self=shift;
    return ref($self->{manager}) eq 'CODE' ? $self->{manager}->() : $self->{manager};
}
sub tuning_dialog {
    my $self=shift;
    return 0 if $self->{busy} || $self->{dialog_open};
    local $self->{dialog_open}=1;
    $self->refresh;
    my $dialog=$self->{tuning_dialog}=$self->{parent}->DialogBox(-title=>'Sample tuning',
        -buttons=>['Apply','Cancel'],-default_button=>'Cancel',-cancel_button=>'Cancel');
    $self->{tuning_button}=$dialog->add('Checkbutton',-text=>'Sample tuning',
        -variable=>\$self->{sample_tuning})->pack(-anchor=>'w');
    my $row=$dialog->add('Frame')->pack(-fill=>'x');
    $row->Label(-text=>'Original note')->pack(-side=>'left');
    $self->{root_entry}=$row->Entry(-width=>6,-textvariable=>\$self->{root_note})->pack(-side=>'left');
    $dialog->add('Label',-text=>"Use C-1 to G9, for example A3 or C#4.\nChanges speed and duration, not time-stretch.\nRaw Slice playback is unchanged.",-justify=>'left')->pack;
    $dialog->bind('<Escape>'=>sub{$dialog->Subwidget('B_Cancel')->invoke});
    my $answer=$dialog->Show;
    my $result=defined($answer) && $answer eq 'Apply' ? $self->change_tuning : 0;
    $dialog->destroy;
    delete @{$self}{qw(tuning_dialog tuning_button root_entry)};
    $self->refresh;
    return $result;
}
sub change_tuning {
    my $self=shift;
    my ($enabled,$name)=@{$self}{qw(sample_tuning root_note)};
    return $self->_run(sub {
        my $root=Voice::sample_note_number($name);
        return $self->_manager->set_sample_tuning($self->{patch},$self->{voice},$enabled,$root,
            before=>$self->{before},preview=>sub{$self->{render}->()});
    });
}
sub change_skip {
    my $self=shift;
    my $skip=$self->{skip_ms};
    return $self->_run(sub {
        return $self->_manager->set_sample_skip($self->{patch},$self->{voice},$skip,
            before=>$self->{before},preview=>sub{$self->{render}->()});
    });
}
sub change_reverse {
    my $self=shift;
    my $reverse=$self->{reverse};
    return $self->_run(sub {
        $self->{before}->() if $self->{before};
        return $self->_manager->set_sample_reverse($self->{patch},$self->{voice},$reverse,
            preview=>sub{$self->{render}->()});
    });
}
sub choose {
    my $self = shift;
    return $self->_run(sub {
        my $path = $self->_path;
        return 0 unless defined($path) && length($path);
        return $self->_import($path);
    });
}
sub change_wave {
    my $self = shift;
    my $wave = $self->{wave};
    return $self->_run(sub {
        my $path = $self->{voice}->file;
        if ($wave eq 'file' && (!length($path) || !-f $path)) {
            $path = $self->_path;
            return 0 unless defined($path) && length($path);
        }
        return $wave eq 'file' ? $self->_import($path) : $self->_apply($wave,$path);
    });
}
1;
