package SynthSettings::Tk;
use strict;
use warnings;
use Tk;
use SynthSettings;
use SampleImport;
sub new {my($class,%args)=@_;return bless \%args,$class;}
sub open {
 my $self=shift;
 if ($self->{window} && Tk::Exists($self->{window})) {$self->{window}->raise;return $self->{window};}
 my $w=$self->{window}=$self->{parent}->Toplevel(-title=>'Synth Settings');
 $self->{path}=SynthSettings->load->{ffmpeg}//'';$self->{status}='';
 $w->Label(-text=>'FFmpeg executable path (blank = automatic discovery)')->pack(-anchor=>'w',-padx=>10,-pady=>6);
 my $row=$w->Frame->pack(-fill=>'x',-padx=>10);
 $self->{entry}=$row->Entry(-textvariable=>\$self->{path},-width=>55)->pack(-side=>'left',-fill=>'x',-expand=>1);
 $self->{browse}=$row->Button(-text=>'Browse...',-command=>sub {
  my $p=$self->{choose} ? $self->{choose}->() : $w->getOpenFile(-title=>'Choose ffmpeg.exe',-filetypes=>[['Executable',['.exe','*']],['All files','*']]);
  $self->{path}=$p if defined($p) && length($p);
 })->pack(-side=>'left');
 $w->Label(-text=>'Saved on this computer, not in patch banks. SYNTH_FFMPEG overrides this setting.')->pack(-padx=>10,-pady=>6);
 $w->Label(-textvariable=>\$self->{status},-wraplength=>520)->pack(-fill=>'x',-padx=>10);
 my $buttons=$w->Frame->pack(-pady=>8);
 $self->{save}=$buttons->Button(-text=>'Save',-command=>sub {
  if(eval{SynthSettings->save($self->{path});1}) {$self->{status}='Saved. Used for the next audio import.';}
  else {$self->{status}=$@;}
 })->pack(-side=>'left',-padx=>6);
 $buttons->Button(-text=>'Cancel / Close',-command=>sub{$w->destroy})->pack(-side=>'left');
 return $w;
}
1;
