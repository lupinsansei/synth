package PatchEnvelope::Tk;
use strict;
use warnings;
use Tk;
use PatchEnvelope;
sub new {
    my ($class,%args)=@_;
    my $self=bless {%args,attack=>0,decay=>1,length=>0,
        status=>'Rendered envelope, not key-release ADSR. Render 0 = automatic sample duration.'},$class;
    my $frame=$self->{widget}=$args{parent}->Frame(-relief=>'groove',-borderwidth=>2);
    my $row=$frame->Frame->pack;
    for my $spec (['attack','Attack s'],['decay','Decay s']) {
        my ($key,$label)=@$spec;
        $row->Label(-text=>$label)->pack(-side=>'left');
        $self->{$key.'_entry'}=$row->Entry(-textvariable=>\$self->{$key},-width=>6)->pack(-side=>'left');
    }
    my $render=$frame->Frame->pack;
    $render->Label(-text=>'Render s')->pack(-side=>'left');
    $self->{length_entry}=$render->Entry(-textvariable=>\$self->{length},-width=>6)->pack(-side=>'left');
    $self->{apply}=$render->Button(-text=>'Apply envelope',-command=>sub{$self->run})->pack(-side=>'left');
    for my $key (@PatchEnvelope::KEYS) {$self->{$key.'_entry'}->bind('<Return>',sub{$self->run;Tk->break});}
    $frame->Label(-textvariable=>\$self->{status},-wraplength=>440)->pack;
    return $self;
}
sub widget {$_[0]{widget}}
sub refresh {
    my ($self)=@_;
    my $patch=$self->{patch}->() or return;
    $self->{$_}=$patch->$_ for @PatchEnvelope::KEYS;
    my $warning=PatchEnvelope::warning($patch,$self->{samplerate}->());
    $self->{status}=$warning ? 'Warning: '.$warning : 'Rendered envelope, not key-release ADSR. Render 0 = automatic sample duration.';
}
sub run {
    my ($self)=@_;
    return if $self->{busy};local $self->{busy}=1;
    my $ok=eval {
        my $settings=PatchEnvelope::validate({map {$_=>$self->{$_}} @PatchEnvelope::KEYS});
        my $patch=$self->{patch}->() or die "Choose a patch first\n";
        my $manager=$self->{manager}->();
        if (grep {$patch->$_ != $settings->{$_}} @PatchEnvelope::KEYS) {
            $self->{before}->() if $self->{before};
            $manager->set_envelope($patch,$settings,preview=>$self->{render});
        }
        1;
    };
    my $error=$@;
    eval {$self->{recover}->()} if !$ok && $self->{recover};
    $self->refresh;
    $self->{status}='Envelope unchanged: '.$error unless $ok;
    $self->{changed}->() if $self->{changed};
    return $ok ? 1 : 0;
}
1;
