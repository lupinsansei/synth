package PatchBank::Tk;
use strict;
use warnings;
use Tk;
use Tk::Dialog;
use PatchBank;
sub new {
 my($class,%args)=@_;
 die 'parent, capture and apply callbacks required' unless $args{parent} && $args{capture} && $args{apply};
 my $self=bless \%args,$class;
 $self->mark_clean;
 return $self;
}
sub current_file {return $_[0]{path};}
# Compare only settings written to banks, not caches, playback handles or UI
# state. Switching the selected patch alone is navigation, not a sound edit.
sub _snapshot {
 my($self)=@_;
 my($synth,$selected)=$self->{capture}->();
 my $doc=PatchBank->capture($synth,selected_patch=>$selected);
 delete $doc->{selected_patch};
 return JSON::PP->new->canonical->encode($doc);
}
sub mark_clean {my $self=shift;$self->{saved_snapshot}=$self->_snapshot;return 1;}
sub is_dirty {
 my $self=shift;
 return 1 unless defined $self->{saved_snapshot};
 my $current=eval{$self->_snapshot};
 # Invalid/incomplete edits must never silently permit a destructive action.
 return 1 if $@;
 return $current ne $self->{saved_snapshot};
}
sub confirm_discard {
 my($self,$action)=@_;
 return 1 unless $self->is_dirty;
 my $answer;
 if($self->{confirm}) {$answer=$self->{confirm}->($action);}
 else {
  my $dialog=$self->{parent}->Dialog(-title=>'Unsaved sounds',
   -text=>"Save changes to the current patch bank before $action?",
   -bitmap=>'question',-default_button=>'Cancel',-cancel_button=>'Cancel',-buttons=>['Save','Discard','Cancel']);
  $answer=$dialog->Show;
  $dialog->destroy;
 }
 return 0 unless defined $answer;
 return $self->save if $answer eq 'Save';
 return $answer eq 'Discard' ? 1 : 0;
}
sub request_close {
 my($self,$close)=@_;
 return 0 unless $self->confirm_discard('closing');
 $close->();
 return 1;
}
sub _error {
 my($self,$message)=@_;
 if($self->{error}) {$self->{error}->($message);}
 else {$self->{parent}->messageBox(-title=>'Patch bank',-message=>$message,-type=>'OK',-icon=>'error');}
}
sub save_as {
 my $self=shift;
 my $path=$self->{choose_save}?$self->{choose_save}->():$self->{parent}->getSaveFile(-title=>'Save patch bank',-defaultextension=>'.synth.json',-initialfile=>'patch-bank.synth.json',-filetypes=>[['Synth JSON bank',['.synth.json','.json']],['All files','*']]);
 return 0 unless defined $path && length $path;
 return $self->_save($path);
}
sub save {my $self=shift;return $self->{path}?$self->_save($self->{path}):$self->save_as;}
sub _save {
 my($self,$path)=@_;
 my $snapshot;
 my $ok=eval{$snapshot=$self->_snapshot;my($synth,$selected)=$self->{capture}->();PatchBank->save_file($path,$synth,selected_patch=>$selected);1};
 unless($ok) {$self->_error('Save failed; your previous file was kept. '.$@);return 0;}
 $self->{path}=$path;$self->{saved_snapshot}=$snapshot;return 1;
}
sub open {
 my($self,%args)=@_;
 my $path=$self->{choose_open}?$self->{choose_open}->():$self->{parent}->getOpenFile(-title=>$args{legacy}?'Import old JSON dump':'Open patch bank',-filetypes=>[['Synth JSON bank',['.synth.json','.json']],['All files','*']]);
 return 0 unless defined $path && length $path;
 return 0 unless $self->confirm_discard($args{legacy}?'importing legacy JSON':'opening another bank');
 my $imported_legacy;
 my $ok=eval{my $bank=PatchBank->read_file($path,legacy=>$args{legacy});$imported_legacy=$bank->{imported_legacy};$self->{apply}->($bank);1};
 unless($ok) {$self->_error('Load failed; the current bank was kept. '.$@);return 0;}
 # Imported old files must be saved under a NEW name, not overwritten automatically.
 $self->{path}=$imported_legacy?undef:$path;
 if($imported_legacy) {delete $self->{saved_snapshot};}
 else {$self->mark_clean;}
 return 1;
}
1;
