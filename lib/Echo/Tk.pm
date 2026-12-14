package Echo::Tk;
use strict;
use warnings;
use Tk;
use Scalar::Util qw(looks_like_number);
use POSIX qw(isfinite);
use Echo;

sub new {
    my ($class,%args)=@_;
    my $self=bless {%args,enabled=>0,spacing=>180,level=>35,repeats=>2,
        status=>'Rendered echo: spacing transposes with playback; not tempo-locked.'},$class;
    my $frame=$self->{widget}=$args{parent}->Frame(-relief=>'groove',-borderwidth=>2);
    my $row=$frame->Frame->pack;
    $self->{toggle}=$row->Checkbutton(-text=>'Echo',-variable=>\$self->{enabled})->pack(-side=>'left');
    for my $spec (['spacing','Spacing ms',20,1000,5],['level','Level %',0,80,3],['repeats','Repeats',1,4,2]) {
        my ($key,$label,$min,$max,$width)=@$spec;
        $row->Label(-text=>$label)->pack(-side=>'left');
        $self->{$key.'_entry'}=$row->Spinbox(-from=>$min,-to=>$max,-increment=>1,-width=>$width,
            -textvariable=>\$self->{$key})->pack(-side=>'left');
        $self->{$key.'_entry'}->bind('<Return>',sub{$self->run;Tk->break});
    }
    my $buttons=$frame->Frame->pack;
    $self->{apply}=$buttons->Button(-text=>'Apply echo',-command=>sub{$self->run})->pack(-side=>'left');
    $self->{bypass}=$buttons->Button(-text=>'Bypass echo',-command=>sub{$self->{enabled}=0;$self->run})->pack(-side=>'left');
    $frame->Label(-text=>'Saved per patch. Apply commits all echo controls; Undo restores them.')->pack;
    $frame->Label(-textvariable=>\$self->{status},-wraplength=>440)->pack;
    return $self;
}
sub widget { $_[0]{widget} }
sub refresh {
    my $self=shift;
    my $patch=$self->{patch}->() or return;
    @{$self}{qw(enabled spacing level repeats)}=($patch->echo_enabled,$patch->echo_ms,100*$patch->echo_level,$patch->echo_repeats);
}
sub run {
    my $self=shift;
    return if $self->{busy};local $self->{busy}=1;
    my $ok=eval {
        die "Echo level must be 0..80 percent\n" unless defined($self->{level}) && !ref($self->{level})
            && looks_like_number($self->{level}) && isfinite($self->{level}) && $self->{level}>=0 && $self->{level}<=80;
        my $settings=Echo::validate_settings(echo_enabled=>$self->{enabled},echo_ms=>$self->{spacing},
            echo_level=>$self->{level}/100,echo_repeats=>$self->{repeats});
        my $patch=$self->{patch}->() or die "Choose a patch first\n";
        my $manager=ref($self->{manager}) eq 'CODE' ? $self->{manager}->() : $self->{manager};
        if (grep {$patch->$_ != $settings->{$_}} @Echo::KEYS) {
            $self->{before}->() if $self->{before};
            $manager->set_echo($patch,$settings,preview=>$self->{preview});
        }
        $self->{status}=$settings->{echo_enabled} ? 'Echo applied. Repeats fade; spacing transposes with playback.' : 'Echo bypassed; settings kept for next time.';
        1;
    };
    unless ($ok) {
        my $error=$@;
        eval {$self->{recover}->()} if $self->{recover};
        $self->{status}='Echo unchanged: '.$error;
    }
    $self->refresh;
    $self->{changed}->() if $self->{changed};
    return $ok ? 1 : 0;
}
1;
