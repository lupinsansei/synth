package VoiceSample::Tk;
use strict;
use warnings;
use Tk;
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
    $self->{menu} = $frame->Optionmenu(-variable=>\$self->{wave}, -options=>[qw(sine noise file)],
        -command=>sub { $self->change_wave })->pack(-fill=>'x');
    $self->{file_frame} = $frame->Frame;
    $self->{choose_button} = $self->{file_frame}->Button(-text=>'Choose sample...', -command=>sub { $self->choose })->pack(-fill=>'x');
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
    return $self->_apply('file', $path) unless $path =~ /\.mp3\z/i;
    my $destination;
    if ($self->{choose_save}) { $destination = $self->{choose_save}->($path); }
    else {
        (my $name = basename($path)) =~ s/\.mp3\z/.wav/i;
        $destination = $self->{parent}->getSaveFile(-title=>'Save converted WAV sample (original MP3 is kept)',
            -defaultextension=>'.wav', -filetypes=>[['WAV audio','.wav']],
            -initialdir=>dirname($path), -initialfile=>$name);
    }
    return 0 unless defined($destination) && length($destination);
    my $synth = ref($self->{synth}) eq 'CODE' ? $self->{synth}->() : $self->{synth};
    my $converted = SampleImport->mp3_to_wav(source=>$path, destination=>$destination, synth=>$synth);
    my $ok = eval { $self->_apply('file', $converted); 1 };
    unless ($ok) {
        my $error = $@;
        unlink $converted; # Only the exclusively created import, never an existing file.
        die $error;
    }
    return 1;
}
sub _apply {
    my ($self, $wave, $path) = @_;
    my $synth = ref($self->{synth}) eq 'CODE' ? $self->{synth}->() : $self->{synth};
    return VoiceSample->apply(voice=>$self->{voice}, patch=>$self->{patch}, synth=>$synth,
        wave=>$wave, path=>$path, before=>$self->{before}, render=>$self->{render});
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
