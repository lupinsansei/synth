package MiniSequencer::Tk;
use strict;
use warnings;
use Tk;
use Tk::Spinbox;
use MiniSequencer;
use TapTempo;
use Time::HiRes ();
use POSIX qw(ceil);

sub _default_clock {
    my $id = eval { Time::HiRes::CLOCK_MONOTONIC() };
    if (defined $id && defined eval { Time::HiRes::clock_gettime($id) }) {
        return sub { Time::HiRes::clock_gettime($id) };
    }
    if ($^O eq 'MSWin32') {
        if (eval { require Win32::API; 1 }) {
            my $frequency = Win32::API->new('kernel32','QueryPerformanceFrequency','P','I');
            my $counter = Win32::API->new('kernel32','QueryPerformanceCounter','P','I');
            my $buffer = pack('q<',0);
            if ($frequency && $counter && $frequency->Call($buffer)) {
                my $ticks_per_second = unpack('q<',$buffer);
                return sub {
                    $counter->Call($buffer);
                    return unpack('q<',$buffer) / $ticks_per_second;
                };
            }
        }
        require Win32;
        my $previous = Win32::GetTickCount();
        my $elapsed = 0;
        return sub {
            my $now = Win32::GetTickCount();
            # The Windows millisecond counter wraps every 2^32 ticks.
            $elapsed += ($now - $previous) % 4294967296;
            $previous = $now;
            return $elapsed / 1000;
        };
    }
    return \&Time::HiRes::time;
}

sub new {
    my ($class,%args)=@_;
    die 'parent, play and stop callbacks required' unless $args{parent} && ref($args{play}) eq 'CODE' && ref($args{stop}) eq 'CODE';
    my $self=bless {model=>MiniSequencer->new(rng=>$args{rng}),clock=>$args{clock}//_default_clock(),play=>$args{play},stop=>$args{stop},octave=>$args{octave}//3,key=>'C',key_offset=>0,key_notice=>'',loop_length=>16,loop_choice=>16,loop_notice=>'',tempo=>120,swing=>'Straight',gate=>100,accents_enabled=>0,token=>0,running=>0,status=>'Stopped'},$class;
    die 'clock must be a callback' unless ref($self->{clock}) eq 'CODE';
    $self->{octave_changed}=$args{octave_changed};
    $self->{prepare}=$args{prepare};
    @{$self}{qw(kick prepare_kick stop_kick)}=@args{qw(kick prepare_kick stop_kick)};
    @{$self}{qw(drums kick_volume kick_punch kick_decay)}=(0,35,60,180);
    if ($^O eq 'MSWin32' && eval { require Win32::API; 1 }) {
        $self->{begin_period}=Win32::API->new('winmm','timeBeginPeriod','I','I');
        $self->{end_period}=Win32::API->new('winmm','timeEndPeriod','I','I');
    }
    die 'Octave must be 0..7' unless $self->{octave} =~ /\A[0-7]\z/;
    my $frame=$self->{widget}=$args{parent}->Frame(-relief=>'groove',-borderwidth=>2);
    $frame->Label(-text=>'Mini sequencer — find a pattern by ear')->pack;
    my $transport=$frame->Frame->pack;
    $self->{randomise}=$transport->Button(-text=>'Randomise & Play',-command=>sub{$self->randomise})->pack(-side=>'left');
    $self->{play_button}=$transport->Button(-text=>'Play',-command=>sub{$self->start})->pack(-side=>'left');
    $self->{stop_button}=$transport->Button(-text=>'Stop',-command=>sub{$self->stop})->pack(-side=>'left');
    $transport->Label(-text=>'BPM')->pack(-side=>'left');
    $self->{tempo_entry}=$transport->Spinbox(-from=>40,-to=>240,-width=>4,-textvariable=>\$self->{tempo})->pack(-side=>'left');
    $self->{tap_button}=$transport->Button(-text=>'Tap tempo',-command=>sub{$self->tap_tempo})->pack(-side=>'left');
    $transport->Label(-text=>'Swing')->pack(-side=>'left');
    $self->{swing_menu}=$transport->Optionmenu(-variable=>\$self->{swing},
        -options=>['Straight','Light','Triplet'])->pack(-side=>'left');
    $transport->Label(-text=>'Octave')->pack(-side=>'left');
    $self->{octave_down}=$transport->Button(-text=>'Octave -',-command=>sub{$self->shift_octave(-1)})->pack(-side=>'left');
    $transport->Label(-textvariable=>\$self->{octave})->pack(-side=>'left');
    $self->{octave_up}=$transport->Button(-text=>'Octave +',-command=>sub{$self->shift_octave(1)})->pack(-side=>'left');
    my $scale=$self->{model}->scale;
    $self->{scale_menu}=$transport->Optionmenu(-variable=>\$scale,-options=>MiniSequencer->scales,-command=>sub{$self->{model}->scale($scale)})->pack(-side=>'left');
    my $articulation=$frame->Frame->pack;
    $articulation->Label(-text=>'Key')->pack(-side=>'left');
    $self->{key_menu}=$articulation->Optionmenu(-variable=>\$self->{key},
        -options=>[('C','C#','D','D#','E','F','F#','G','G#','A','A#','B')],
        -command=>sub{$self->set_key($_[0]) if $self->{key_ready}})->pack(-side=>'left');
    $articulation->Label(-textvariable=>\$self->{key_notice})->pack(-side=>'left');
    $articulation->Label(-text=>'Gate (%)')->pack(-side=>'left');
    $self->{gate_entry}=$articulation->Spinbox(-from=>10,-to=>100,-increment=>1,
        -width=>4,-textvariable=>\$self->{gate})->pack(-side=>'left');
    $articulation->Label(-text=>'100% = full step; shorter gates can cut off arpeggio tones')->pack(-side=>'left');
    $self->{accents_toggle}=$articulation->Checkbutton(-text=>'Accents',
        -variable=>\$self->{accents_enabled},-command=>sub{$self->refresh})->pack(-side=>'left');
    my $drums=$frame->Frame->pack;
    $self->{drums_toggle}=$drums->Checkbutton(-text=>'Kick',
        -variable=>\$self->{drums},-command=>sub {
            unless (eval { $self->{stop_kick}->() if !$self->{drums} && $self->{stop_kick}; 1 }) {
                my $error=$@;
                eval { $self->stop };
                $self->{status}='Playback stopped: '.$error.$@;
            }
        })->pack(-side=>'left');
    for my $spec (['Volume %','kick_volume',0,100],['Punch','kick_punch',0,100],['Decay ms','kick_decay',80,500]) {
        $drums->Label(-text=>$spec->[0])->pack(-side=>'left');
        $self->{$spec->[1].'_entry'}=$drums->Spinbox(-from=>$spec->[2],-to=>$spec->[3],
            -width=>4,-textvariable=>\$self->{$spec->[1]})->pack(-side=>'left');
    }
    $self->{kick_reset}=$drums->Button(-text=>'Four-on-the-floor',-command=>sub{ $self->{model}->reset_kick; $self->refresh })->pack(-side=>'left');
    $self->{randomise_drums_button}=$drums->Button(-text=>'Randomise drums',-padx=>0,
        -command=>sub{$self->randomise_drums})->pack(-side=>'left');
    $self->{randomise_both_button}=$drums->Button(-text=>'Randomise both & Play',-padx=>0,
        -command=>sub{$self->randomise_both})->pack(-side=>'left');
    $drums->Label(-text=>'Loop')->pack(-side=>'left');
    $self->{loop_menu}=$drums->Optionmenu(-width=>2,-variable=>\$self->{loop_choice},
        -options=>[4,8,16],-command=>sub{$self->set_loop_length($_[0]) if $self->{loop_ready}})->pack(-side=>'left');
    $self->{loop_label}=$drums->Label(-textvariable=>\$self->{loop_notice})->pack(-side=>'left');
    my $steps=$frame->Frame->pack;
    for my $i (0..15) {
        my $index=$i;
        my $cell=$steps->Frame->grid(-row=>int($i/8),-column=>$i%8);
        my $hit_row=$cell->Frame->pack;
        my $button=$hit_row->Button(-width=>6,-padx=>0,-command=>sub{$self->toggle_step($index)})->pack(-side=>'left');
        $self->{kick_values}[$index]=$self->{model}->kick_step($index);
        my $kick=$hit_row->Checkbutton(-text=>'K',-variable=>\$self->{kick_values}[$index],
            -command=>sub{$self->{model}->kick_step($index,$self->{kick_values}[$index])})->pack(-side=>'left');
        push @{$self->{kick_buttons}},$kick;
        push @{$self->{buttons}},$button;
        # Optionmenu initialisation can invoke its callback; never edit the phrase here.
        local $self->{refreshing_pitches}=1;
        $self->{pitch_labels}[$index]='--';
        my $note_row=$cell->Frame->pack;
        my $picker=$note_row->Optionmenu(-width=>4,-variable=>\$self->{pitch_values}[$index],
            -textvariable=>\$self->{pitch_labels}[$index],-options=>$self->{model}->pitch_options($self->_root),
            -command=>sub{ $self->set_pitch($index,$_[0]) unless $self->{refreshing_pitches} })->pack(-side=>'left');
        push @{$self->{pitch_pickers}},$picker;
        $self->{accent_values}[$index]=0;
        my $accent=$note_row->Checkbutton(-text=>'A',-variable=>\$self->{accent_values}[$index],
            -command=>sub{$self->{model}->accent($index,$self->{accent_values}[$index])})->pack(-side=>'left');
        push @{$self->{accent_buttons}},$accent;
        $self->{lock_values}[$index]=$self->{model}->lock($index);
        my $lock=$hit_row->Checkbutton(-text=>'L',-indicatoron=>0,-width=>1,-padx=>0,
            -selectcolor=>'#b8d9f5',-variable=>\$self->{lock_values}[$index],
            -command=>sub{$self->{model}->lock($index,$self->{lock_values}[$index])})->pack(-side=>'left');
        push @{$self->{lock_buttons}},$lock;
    }
    $frame->Label(-text=>'Click = mute; menus tune; * = next loop; A = accent; K = kick; L = lock melody.')->pack;
    $frame->Label(-textvariable=>\$self->{status})->pack;
    $frame->OnDestroy(sub{$self->{destroying}=1; $self->stop});
    $self->{loop_ready}=1;
    $self->{key_ready}=1;
    $self->refresh; return $self;
}
# Use the same monotonic clock as transport, but do not touch its timers,
# playhead, swing pair, pending pitch/key edits, gate or held voices.
sub tap_tempo {
    my $self=shift;
    my $bpm=($self->{tap_estimator} ||= TapTempo->new)->tap($self->{clock}->());
    if (defined $bpm) {
        $self->{tempo}=$bpm;
        $self->{status}="Tapped $bpm BPM (speed only, not beat alignment)";
    } else {
        $self->{status}='Tap again on each quarter-note beat';
    }
    return $bpm;
}
sub _loop_length { return $_[0]{loop_length}//16; }
sub set_loop_length {
    my ($self,$length)=@_;
    unless (defined($length) && !ref($length) && $length =~ /\A(?:4|8|16)\z/) {
        $self->{loop_choice}=$self->{pending_loop_length}//$self->_loop_length;
        $self->{status}='Choose a loop of 4, 8 or 16 steps';return 0;
    }
    $self->{loop_choice}=0+$length;
    if ($self->{running}) {
        if ($length==$self->_loop_length) {delete $self->{pending_loop_length};$self->{loop_notice}='';}
        else {$self->{pending_loop_length}=0+$length;$self->{loop_notice}='(next loop)';}
    } else {
        $self->{pending_loop_length}=0+$length;$self->_apply_loop_length;
    }
    $self->refresh;
    return 1;
}
sub _apply_loop_length {
    my $self=shift;
    return 0 unless exists $self->{pending_loop_length};
    my $length=delete $self->{pending_loop_length};
    my $changed=$length!=$self->_loop_length;
    $self->{loop_length}=$self->{loop_choice}=$length;$self->{loop_notice}='';
    return $changed;
}
sub _root { return ($_[0]{octave}+1)*12+($_[0]{key_offset}//0); }
sub _key_number {
    my ($name)=@_;
    my @names=('C','C#','D','D#','E','F','F#','G','G#','A','A#','B');
    for my $i (0..$#names) { return $i if defined $name && !ref($name) && $name eq $names[$i]; }
    die 'Choose a key from C to B';
}
sub set_key {
    my ($self,$name)=@_;
    my $offset=eval { _key_number($name) };
    if (!defined $offset || ($self->{octave}+1)*12+$offset>103) {
        $self->{key}=$self->{pending_key}//$self->{active_key}//'C';
        $self->{status}='Choose C to G in octave 7; lower the octave for higher keys';
        return;
    }
    $self->{key}=$name;
    if ($self->{running}) {
        $self->{pending_key}=$name;
        $self->{key_notice}=$offset==($self->{key_offset}//0) ? '' : '(next loop)';
    } else {
        $self->{pending_key}=$name;
        $self->_apply_key;
    }
    $self->refresh;
}
sub _apply_key {
    my $self=shift;
    return 0 unless exists $self->{pending_key};
    my $name=delete $self->{pending_key};
    my $offset=_key_number($name);
    my $changed=$offset!=($self->{key_offset}//0);
    $self->{key_offset}=$offset;
    $self->{active_key}=$self->{key}=$name;
    $self->{key_notice}='';
    return $changed;
}
sub shift_octave {
    my ($self,$direction)=@_;
    my $next=$self->{octave}+$direction;
    return if $next<0 || $next>7 || ($next+1)*12+_key_number($self->{key}//'C')>103 || ($next+1)*12+($self->{key_offset}//0)>103;
    $self->{octave}=$next;
    $self->{octave_changed}->($next) if $self->{octave_changed};
    # Keep the pattern and transport; the next step uses the new register.
    $self->refresh;
}
sub widget { return $_[0]{widget}; }
sub set_pitch {
    my ($self,$index,$pitch)=@_;
    die 'Step out of range' unless defined $index && !ref($index) && $index =~ /\A[0-9]+\z/ && $index<16;
    die 'Pitch must be 0..23 semitones above the root' unless $self->{model}->valid_pitch($pitch);
    if ($self->{running}) {
        $self->{pitch_edits}{$index}={pitch=>0+$pitch,muted=>0};
    } else {
        $self->{model}->set_pitch($index,$pitch);
    }
    $self->refresh;
}
sub toggle_step {
    my ($self,$index)=@_;
    if (my $edit=$self->{pitch_edits}{$index}) {
        $edit->{muted}=!$edit->{muted};
        # Muting remains immediate. Restoring a queued note waits for the loop.
        $self->{model}->toggle($index) if $edit->{muted} && defined $self->{model}->steps->[$index];
    } else { $self->{model}->toggle($index); }
    $self->refresh;
}
sub _apply_pitch_edits {
    my $self=shift;
    my $edits=delete $self->{pitch_edits} || {};
    for my $index (sort {$a<=>$b} keys %$edits) {
        $self->{model}->set_pitch($index,$edits->{$index}{pitch});
        $self->{model}->toggle($index) if $edits->{$index}{muted};
    }
    return scalar keys %$edits;
}
sub refresh {
    my ($self,$playhead_only)=@_;
    if ($playhead_only) {
        my $previous=delete $self->{highlighted_step};
        $self->{buttons}[$previous]->configure(-relief=>'raised') if defined $previous;
        $self->{buttons}[$self->{current}]->configure(-relief=>'sunken');
        $self->{highlighted_step}=$self->{current};
        return;
    }
    $self->{octave_down}->configure(-state=>$self->{octave}==0?'disabled':'normal');
    $self->{octave_up}->configure(-state=>$self->{octave}==7 || ($self->{octave}+2)*12+_key_number($self->{key}//'C')>103 || ($self->{octave}+2)*12+($self->{key_offset}//0)>103?'disabled':'normal');
    local $self->{refreshing_pitches}=1;
    my $options=$self->{model}->pitch_options($self->_root);
    for my $i (0..15) {
        $self->{kick_values}[$i]=$self->{model}->kick_step($i);
        $self->{accent_values}[$i]=$self->{model}->accent($i);
        $self->{lock_values}[$i]=$self->{model}->lock($i);
        $self->{accent_buttons}[$i]->configure(-state=>$self->{accents_enabled}?'normal':'disabled');
        for my $widget ($self->{buttons}[$i],$self->{pitch_pickers}[$i],$self->{kick_buttons}[$i],$self->{accent_buttons}[$i],$self->{lock_buttons}[$i]) {
            my $key="$widget";
            $self->{step_foregrounds}{$key}//=$widget->cget('-foreground');
            $widget->configure(-foreground=>$i<$self->_loop_length ? $self->{step_foregrounds}{$key} : '#777777');
        }
        my $edit=$self->{pitch_edits}{$i};
        if (!defined $self->{pitch_root} || $self->{pitch_root}!=$self->_root) {
            $self->{pitch_pickers}[$i]->configure(-options=>$options);
        }
        my $pitch=$edit ? $edit->{pitch} : $self->{model}->steps->[$i];
        $pitch=$self->{model}{muted_notes}{$i} unless defined $pitch;
        $self->{pitch_values}[$i]=$pitch;
        $self->{pitch_labels}[$i]=defined $pitch ? $options->[$pitch][0] : '--';
        my $label=$edit ? ($edit->{muted} ? '--' : $options->[$edit->{pitch}][0]).'*' : $self->{model}->label($i,$self->_root);
        $self->{buttons}[$i]->configure(-text=>($i+1).' '.$label,
            -relief=>($self->{running} && defined $self->{current} && $self->{current}==$i ? 'sunken':'raised'));
    }
    $self->{highlighted_step}=$self->{running} ? $self->{current} : undef;
    $self->{pitch_root}=$self->_root;
}
sub _cancel_gate {
    my $self=shift;
    $self->{gate_serial}=($self->{gate_serial}//0)+1;
    if(my $timer=delete $self->{gate_timer}) { eval{$self->{widget}->afterCancel($timer)}; }
}
sub _gate_percent {
    my $self=shift;
    my $gate=$self->{gate}//100;
    die 'Choose a gate from 10 to 100 percent' unless $gate =~ /\A[0-9]+\z/ && $gate>=10 && $gate<=100;
    return 0+$gate;
}
sub stop {
    my $self=shift;
    $self->{running}=0; $self->{token}++;
    $self->_cancel_gate;
    $self->_apply_pitch_edits;
    $self->_apply_key;
    $self->_apply_loop_length;
    $self->{end_period}->Call(1) if delete $self->{period_active};
    delete $self->{next_step_at};
    delete $self->{pair_swing};
    if(my $timer=delete $self->{timer}) { eval{$self->{widget}->afterCancel($timer)}; }
    my @errors;
    eval { $self->{stop}->(); 1 } or push @errors,$@;
    eval { $self->{stop_kick}->() if $self->{stop_kick}; 1 } or push @errors,$@;
    $self->{status}='Stopped';
    die join('',@errors) if @errors;
    if(!$self->{destroying} && Tk::Exists($self->{widget})) {$self->refresh;}
}
sub start {
    my $self=shift;
    $self->stop;
    unless($self->{tempo}=~/^\d+$/ && $self->{tempo}>=40 && $self->{tempo}<=240) {
        $self->{status}='Choose a tempo from 40 to 240 BPM'; return;
    }
    unless (eval { $self->_swing_ratio; 1 }) {
        $self->{status}='Choose Straight, Light or Triplet swing'; return;
    }
    unless (eval { $self->_gate_percent; 1 }) {
        $self->{status}='Choose a gate from 10 to 100 percent'; return;
    }
    if ($self->{drums}) {
        unless (eval {
            die "Kick playback unavailable\n" unless $self->{kick};
            $self->{prepare_kick}->($self->_kick_settings) if $self->{prepare_kick};
            1;
        }) { $self->{status}='Playback stopped: '.$@; return; }
    }
    if ($self->{prepare}) {
        $self->{prepare}->(map { $self->{model}->frequency($_,$self->_root) } 0..15);
    }
    $self->{running}=1; $self->{current}=0;
    if ($self->{begin_period} && $self->{end_period}) {
        $self->{period_active}=($self->{begin_period}->Call(1)==0);
    }
    $self->{next_step_at}=$self->{clock}->();
    $self->_tick($self->{token});
}
sub randomise_drums {
    my $self=shift;
    $self->{model}->randomise_drums;
    $self->refresh;
}
sub randomise { return $_[0]->_randomise_and_play(0); }
sub randomise_both { return $_[0]->_randomise_and_play(1); }
sub _randomise_and_play {
    my ($self,$both)=@_;
    # Restart applies locked queued edits at step one, discarding only the
    # unlocked edits whose melody is intentionally being replaced.
    my $method=$both ? 'randomise_both' : 'randomise';
    $self->{model}->$method;
    for my $index (keys %{$self->{pitch_edits} || {}}) {
        delete $self->{pitch_edits}{$index} unless $self->{model}->lock($index);
    }
    $self->start;
}
sub _swing_ratio {
    my $self=shift;
    my %ratios=(Straight=>0.5,Light=>0.6,Triplet=>2/3);
    my $mode=$self->{swing}//'Straight';
    die 'Choose Straight, Light or Triplet swing' unless exists $ratios{$mode};
    return $ratios{$mode};
}
sub _kick_settings {
    my $self=shift;
    return @{$self}{qw(kick_volume kick_punch kick_decay)};
}
sub _tick {
    my ($self,$token)=@_;
    return unless $self->{running} && $self->{token}==$token;
    my $ok=eval {
        $self->_cancel_gate;
        my $gate=$self->_gate_percent;
        my $edited=0;
        if ($self->{current}==0) {
            $edited=$self->_apply_loop_length;
            $edited=$self->_apply_pitch_edits || $edited;
            $edited=$self->_apply_key || $edited;
        }
        $self->{stop}->();
        my $frequency=$self->{model}->frequency($self->{current},$self->_root);
        my $onset=$self->{clock}->();
        # Programmed kicks share the swung sixteenth clock, including melody rests.
        $self->{kick}->($self->_kick_settings) if $self->{drums} && $self->{model}->kick_step($self->{current});
        $self->{play}->($frequency,$self->{model}->step_gain($self->{current},$self->{accents_enabled})) if defined $frequency;
        $self->{status}='Playing step '.($self->{current}+1).' / '.$self->_loop_length;
        $self->refresh($edited ? 0 : 1);
        # Sixteenth-note timing; changes to BPM take effect on the next tick.
        die 'Choose a tempo from 40 to 240 BPM' unless $self->{tempo}=~/^\d+$/ && $self->{tempo}>=40 && $self->{tempo}<=240;
        return unless $self->{running} && $self->{token}==$token;
        my $ratio=$self->_swing_ratio;
        # Latch swing for each pair so live edits cannot stretch/shorten a pair.
        # Step parity (including rests) resets naturally on Play and loop wrap.
        $self->{pair_swing}=$ratio if $self->{current}%2==0;
        my $share=$self->{pair_swing}//$ratio;
        my $period=60/($self->{tempo}*4)*2*
            ($self->{current}%2 ? 1-$share : $share);
        my $now=$self->{clock}->();
        my $next=$self->{next_step_at}+$period;
        # Keep fractional deadlines: callback work and Tk's millisecond rounding
        # must not accumulate into a slower tempo. After a missed deadline,
        # rebase rather than firing catch-up notes back-to-back.
        $next=$now+$period if $next<=$now;
        $self->{next_step_at}=$next;
        my $delay=ceil(($next-$now)*1000);
        $self->{timer}=$self->{widget}->after($delay,sub {
            return unless $self->{running} && $self->{token}==$token;
            $self->{current}=($self->{current}+1)%$self->_loop_length;
            $self->_tick($token);
        });
        if (defined($frequency) && $gate<100) {
            my $release=$onset+$period*$gate/100;
            $release=$next if $release>$next;
            my $serial=$self->{gate_serial};
            my $release_note=sub {
                return unless $self->{running} && $self->{token}==$token && $self->{gate_serial}==$serial;
                delete $self->{gate_timer};
                unless (eval { $self->{stop}->(); 1 }) {
                    my $error=$@;
                    eval { $self->stop }; # Cancel both timers even if audio release fails.
                    $self->{status}='Playback stopped: '.$error;
                }
            };
            # Callback work can already exceed a short gate. Release now in
            # that case, without shifting or catching up the onset schedule.
            my $remaining=ceil(($release-$self->{clock}->())*1000);
            if ($remaining>0) {
                $self->{gate_timer}=$self->{widget}->after($remaining,$release_note);
            } else { $release_note->(); }
        }
        1;
    };
    unless($ok) { my $error=$@; eval { $self->stop }; $self->{status}='Playback stopped: '.$error.$@; }
}
1;
