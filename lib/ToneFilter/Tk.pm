package ToneFilter::Tk;
use strict;
use warnings;
use Tk;
use ToneFilter;

sub new {
    my ($class,%args)=@_;
    my $self=bless {%args,value=>0,status=>'Rendered tone: cutoff transposes with playback; not a live sweep.'},$class;
    my $frame=$self->{widget}=$args{parent}->Frame(-relief=>'groove',-borderwidth=>2);
    my $row=$frame->Frame->pack;
    $row->Label(-text=>'Low-pass Hz')->pack(-side=>'left');
    $self->{entry}=$row->Entry(-textvariable=>\$self->{value},-width=>7)->pack(-side=>'left');
    $self->{entry}->bind('<Return>',sub{$self->run;Tk->break});
    $self->{apply}=$row->Button(-text=>'Apply tone',-command=>sub{$self->run})->pack(-side=>'left');
    $self->{bypass}=$row->Button(-text=>'Bypass tone',-command=>sub{$self->{value}=0;$self->run})->pack(-side=>'left');
    $frame->Label(-text=>'0 = bypass; 20–20000 Hz. Saved per patch. Undo restores tone.')->pack;
    $frame->Label(-textvariable=>\$self->{status},-wraplength=>440)->pack;
    return $self;
}
sub widget { $_[0]{widget} }
sub refresh {
    my $self=shift;
    my $patch=$self->{patch}->();
    $self->{value}=$patch ? $patch->tone_cutoff : 0;
}
sub run {
    my $self=shift;
    return if $self->{busy};local $self->{busy}=1;
    my $ok=eval {
        my $cutoff=ToneFilter::validate_cutoff($self->{value});
        my $patch=$self->{patch}->() or die "Choose a patch first\n";
        if ($patch->tone_cutoff != $cutoff) {
            $self->{before}->() if $self->{before};
            $self->{manager}->set_tone_cutoff($patch,$cutoff,preview=>$self->{preview});
        }
        $self->{status}=$cutoff ? 'Low-pass applied. Cutoff transposes with playback; no live sweep.' : 'Tone bypassed; original sound unchanged.';
        1;
    };
    unless ($ok) {
        my $error=$@;
        eval {$self->{recover}->()} if $self->{recover};
        $self->{status}='Tone unchanged: '.$error;
    }
    $self->refresh;
    $self->{changed}->() if $self->{changed};
    return $ok ? 1 : 0;
}
1;
