package Voice;

use Moose; # automatically turns on strict and warnings
use Storable qw(dclone);
use feature qw(switch);
use Data::Dumper;
use Audio::Wav;
use SampleFrames ();
use Scalar::Util qw(looks_like_number);
use POSIX qw(isfinite);
use Moose::Util::TypeConstraints;

subtype 'VoiceDelayMilliseconds', as 'Num',
    where { isfinite($_) && $_ >= 0 },
    message { 'Voice delay must be finite and non-negative (milliseconds)' };

subtype 'SampleSkipMilliseconds', as 'Num',
    where { !ref($_) && isfinite($_) && $_ >= 0 },
    message { 'Sample skip must be finite and non-negative (milliseconds)' };

sub validate_sample_skip_ms {
    my ($value)=@_;
    die "Sample skip must be finite and non-negative (milliseconds)\n"
        unless defined($value) && !ref($value) && looks_like_number($value) && isfinite($value) && $value>=0;
    return 0+$value;
}
sub sample_skip_frames {
    my ($milliseconds,$rate,$frames)=@_;
    $milliseconds=validate_sample_skip_ms($milliseconds);
    return 0 unless $milliseconds;
    die "Invalid sample source rate\n" unless defined($rate) && $rate>0 && isfinite($rate);
    my $offset=$rate*($milliseconds/1000);
    die sprintf("Skip ms must be before the end of the sample (%.3f ms)\n",$frames/$rate*1000)
        if !isfinite($offset) || $offset >= $frames;
    return int($offset); # Whole source frames, rounded down in either direction.
}

sub validate_sample_root_note {
    my ($note)=@_;
    die "Original note must be a MIDI note from 0 to 127\n"
        unless defined($note) && !ref($note) && looks_like_number($note) && isfinite($note)
            && $note==int($note) && $note>=0 && $note<=127;
    return 0+$note;
}
sub sample_note_number {
    my ($name)=@_;
    die "Use an original note such as C3 or A#4 (C-1 to G9)\n"
        unless defined($name) && !ref($name) && $name =~ /\A([A-Ga-g])([#b]?)(-?\d)\z/;
    my %pitch=(C=>0,D=>2,E=>4,F=>5,G=>7,A=>9,B=>11);
    return validate_sample_root_note(12*($3+1)+$pitch{uc($1)}+($2 eq '#' ? 1 : $2 eq 'b' ? -1 : 0));
}
sub sample_note_name {
    my ($note)=@_; $note=validate_sample_root_note($note);
    return (split / /, 'C C# D D# E F F# G G# A A# B')[$note%12].(int($note/12)-1);
}
subtype 'SampleRootNote', as 'Int', where { $_>=0 && $_<=127 },
    message { 'Original note must be a MIDI note from 0 to 127' };

subtype 'VoicePan', as 'Num',
    where { isfinite($_) && $_ >= -1 && $_ <= 1 },
    message { 'Voice pan must be finite and between -1 (Left) and 1 (Right)' };

use experimental qw( switch );

has 'wave'					=> ( is => 'rw', isa => 'Str', default => 'sine' );
has 'file'					=> ( is => 'rw', isa => 'Str', default => '' );
has 'muted' => (is => 'rw', isa => 'Bool', default => 0); # root mixing only
has 'skip_ms' => (is => 'rw', isa => 'SampleSkipMilliseconds', default => 0);
has 'sample_tuning' => (is => 'rw', isa => 'Bool', default => 0);
has 'sample_root_note' => (is => 'rw', isa => 'SampleRootNote', default => 48); # C3
has 'reverse' => (is => 'rw', isa => 'Bool', default => 0); # file voices only
has 'tuned'					=> ( is => 'rw', isa => 'Bool', default => 0 );	# noise only

has 'volume_multiplier'		=> ( is => 'rw', isa => 'Num', default => 1 );
has 'freq_multiplier'		=> ( is => 'rw', isa => 'Num', default => 1 );

has 'volume_decay'		=> ( is => 'rw', isa => 'Num', default => 0 );
has 'freq_decay'		=> ( is => 'rw', isa => 'Num', default => 0 );

# delay in ms until the sounds starts - can be used to play 2 sounds at once in one patch with the mixing
has 'delay'				=> ( is => 'rw', isa => 'VoiceDelayMilliseconds', default => 0 );

has 'pan' => (is => 'rw', isa => 'VoicePan', default => 0);

has 'modulators'		=> ( is => 'rw', isa => 'ArrayRef[Voice]', required => 0 );

# Stereo balance belongs to root oscillators, never the FM modulation signal.
# Centre retains the existing gain and preserves both channels of stereo WAVs.
sub pan_gains {
    my ($self) = @_;
    my $pan = $self->pan;
    die "Voice pan must be finite and between -1 (Left) and 1 (Right)"
        unless defined($pan) && looks_like_number($pan) && isfinite($pan) && $pan >= -1 && $pan <= 1;
    return ($pan > 0 ? 1-$pan : 1, $pan < 0 ? 1+$pan : 1);
}

sub mutate {
	my $self = shift;

	$self->volume_multiplier( mutate_within_percent($self->volume_multiplier, 0.15, 0.05) );
	$self->freq_multiplier( mutate_within_percent($self->freq_multiplier, 0.10, 0.05) );

	if( defined $self->volume_decay && $self->volume_decay > 0 ) {
		$self->volume_decay( mutate_within_percent($self->volume_decay, 0.25, 0) );
	}

	if( defined $self->freq_decay && $self->freq_decay > 0 ) {
		$self->freq_decay( mutate_within_percent($self->freq_decay, 0.25, 0) );
	}

	if( defined $self->delay && $self->delay > 0 ) {
		$self->delay( mutate_within_percent($self->delay, 0.20, 0) );
	}

	if( $self->modulators && scalar @{$self->modulators} ) {
		foreach my $voice (@{$self->modulators}) {
			$voice->mutate();
		}
	}

	return;
}



# Delay the complete voice (including its modulation subtree) without extending
# the render window. Child delays are relative to the parent's audible onset.
sub render {
    my ($self, $samplerate, @args) = @_;
    # GUI bindings write the backing hash directly, bypassing Moose accessors.
    my $delay = $self->delay;
    die "Voice delay must be finite and non-negative (milliseconds)"
        unless defined($delay) && looks_like_number($delay) && isfinite($delay) && $delay >= 0;
    validate_sample_skip_ms($self->skip_ms);
    validate_sample_root_note($self->sample_root_note);
    my $sample_tuning=$self->sample_tuning;
    die "Sample tuning must be 0 or 1\n" unless defined($sample_tuning) && !ref($sample_tuning) && $sample_tuning =~ /\A[01]\z/;
    my $wave = $self->_render_undelayed($samplerate, @args);
    return $wave unless $delay;
    my $frames = scalar @{$wave->[0]};
    # Clamp before integer conversion/allocation, even for enormous delays.
    my $offset = ($samplerate * $delay) / 1000;
    $offset = $offset >= $frames ? $frames : int($offset + 0.5);
    return $wave unless $offset;
    for my $channel (@$wave) {
        splice @$channel, $frames - $offset, $offset;
        unshift @$channel, (0) x $offset;
    }
    return $wave;
}

sub _render_undelayed {
	my ($self, $samplerate, $bits, $length, $frequency, $left_volume, $right_volume) = @_;

	my $modulator_wave_ref = undef;

	# recursive part for modulating
	if( $self->modulators && scalar @{$self->modulators} ) {

		# could run this across lots of CPUs
		my @waves = ();
		foreach my $voice (@{$self->modulators}) {

			my $samples = $voice->render($samplerate, $bits, $length, $frequency, 1, 1);

			push( @waves, $samples );
		}

		$modulator_wave_ref = @waves == 1 ? $waves[0] : Patch::mix_samples(\@waves);
	}


	given($self->wave) {

		when ("sine") {

			return make_sine( $samplerate, $bits, $length,
				$frequency * $self->freq_multiplier,
				$left_volume * $self->volume_multiplier,
				$right_volume * $self->volume_multiplier,
				$self->freq_decay,
				$modulator_wave_ref,
				$self->volume_decay
			);
		}

		when ("triangle") {

			return make_sine( $samplerate, $bits, $length,
				$frequency * $self->freq_multiplier,
				$left_volume * $self->volume_multiplier,
				$right_volume * $self->volume_multiplier,
				$self->freq_decay,
				$modulator_wave_ref,
				$self->volume_decay,
                1 # band-limited triangle, sharing the sine envelope/FM pipeline
			);
		}

		when ("noise") {
			return make_noise( $samplerate, $bits, $length,
				$frequency * $self->freq_multiplier,
				$left_volume * $self->volume_multiplier,
				$right_volume * $self->volume_multiplier,
				$self->freq_decay,
				$self->volume_decay,
				$self->tuned
			);
		}

		when ("file") {

			return make_wav_file( $samplerate, $bits, $length,
				$frequency * $self->freq_multiplier,
				$left_volume * $self->volume_multiplier,
				$right_volume * $self->volume_multiplier,
				$self->freq_decay,
				$modulator_wave_ref,
				$self->volume_decay,
				$self->file,
                $self->reverse,
                $self->skip_ms,
                $self->sample_tuning ? $self->sample_root_note : undef
			);
		}
	}
}

# Finite odd-harmonic synthesis avoids the folded corners of a naive triangle.
# At most 16 partials (1..31); taper each partial from 80% Nyquist to zero at
# Nyquist using the instantaneous FM frequency. Extreme FM can still create
# sidebands: this is not an oversampled, brick-wall-limited FM instrument.
sub triangle_sample {
    my ($phase,$increment)=@_;
    my $step=abs($increment);
    return 0 unless isfinite($phase) && isfinite($step) && $step < 0.5;
    my $sum=0;
    my $sign=1;
    for (my $n=1;$n<=31;$n+=2) {
        my $partial=$step*$n;
        last if $partial>=0.5;
        my $weight=$partial>0.4 ? (0.5-$partial)/0.1 : 1;
        $sum += $sign * sin(6.283185307179586*$n*$phase) * $weight / ($n*$n);
        $sign=-$sign;
    }
    return $sum*0.8105694691387022; # 8 / pi**2
}

sub make_sine {
	my( $samplerate, $bits, $length, $frequency, $left_volume, $right_volume, $freq_decay, $modulator_wave_ref, $volume_decay, $triangle ) = @_;

	my $samples = int($samplerate * $length);

	my $scale = (2**$bits)/2;

	my $carrier_counter = 0;
	
	my $frequency_divided_by_samplerate = $frequency/$samplerate;
	# FM is mono control data. Average stereo channels, preserving identical
    # mono signals and accepting right-only WAV modulators. As with any mono
    # downmix, exactly opposite-phase channels cancel intentionally.
    my $linked_gains = $left_volume == $right_volume;
    my $modulation;
    if ($modulator_wave_ref) {
        my ($left,$right) = @$modulator_wave_ref;
        if (defined $right) {
            my $frames = @$left > @$right ? scalar @$left : scalar @$right;
            $modulation = [map { (($left->[$_] // 0)+($right->[$_] // 0))/2 } 0..$frames-1];
        } else {
            $modulation = $left; # Legacy mono control buffer.
        }
    }

	# fill the arrays with zeros to start
	my @data_l = (0) x $samples;
	my @data_r = (0) x $samples;	
	
	for my $i (0 .. $samples-1) {

		# Calculate the pitch, but only bother if volume greater than zero else you can't hear it
        my $increment;
        if ($triangle) {
            $increment = ($frequency + ($modulation ? ($modulation->[$i] // 0) : 0))/$samplerate;
        }
        my $v = ($triangle ? triangle_sample($carrier_counter,$increment) : sin($carrier_counter *6.28)) * $scale;

		# An exhausted channel must not invert while the other keeps sounding.
        $data_l[$i] = $v * ($linked_gains || $left_volume > 0 ? $left_volume : 0);
        $data_r[$i] = $v * ($linked_gains || $right_volume > 0 ? $right_volume : 0);

		# modulate the carrier frequency with the current level of modulator_v
        if ($triangle) {
            $carrier_counter += $increment;
        } elsif( $modulation ) {
			$carrier_counter += ($frequency + ($modulation->[$i] // 0))/$samplerate;
		} else {
			$carrier_counter += $frequency_divided_by_samplerate;
		}

        $carrier_counter -= POSIX::floor($carrier_counter) if $triangle;

        # Keep the historical final crossing sample when both gains expire
        # together (and therefore retain native oscillator parity).
        last if $left_volume <= 0 && $right_volume <= 0;
        $left_volume -= $volume_decay if $left_volume > 0;
        $right_volume -= $volume_decay if $right_volume > 0;

		# frequency decay
		if( $frequency > 0 ) {
			$frequency -= $freq_decay;
		} else {
			last;
		}
	}

	return [ \@data_l, \@data_r ];
}

sub make_noise {
	my( $samplerate, $bits, $length, $frequency, $left_volume, $right_volume, $freq_decay, $volume_decay, $tuned ) = @_;

	my $samples = int($samplerate * $length);
	my @data_l = (0) x $samples;
	my @data_r = (0) x $samples;

	my $scale = (2**$bits)/2;
	# Remove the unipolar DC component without doubling the random range:
	# 16-bit noise stays within -16384..16383 before gain/envelopes. This
	# preserves the old noise's AC energy rather than adding a 6 dB boost.
	my $noise_midpoint = $scale/2;

	my $last_v = 0;

	for my $i (0 .. $samples-1) {
		last if $left_volume <= 0 && $right_volume <= 0;
		my $v;
		if( $tuned ) {
			# Buffers are already zero-filled: stop before dividing or drawing
			# once initial pitch or frequency decay reaches nonpositive pitch.
			last if $frequency <= 0;
			my $step = $samplerate/$frequency;
			if ($i % $step == 0) {
				$last_v = int(rand($scale)) - $noise_midpoint;
			}
			$v = $last_v;
		} else {
			$v = int(rand($scale)) - $noise_midpoint;
		}

		$data_l[$i] = $v * $left_volume;
		$data_r[$i] = $v * $right_volume;

		# volume decay
		if( $left_volume > 0 && $volume_decay > 0) {
			$left_volume -= $volume_decay;
		}

		if( $right_volume > 0 && $volume_decay > 0 ) {
			$right_volume -= $volume_decay;
		}

		# frequency decay
		if( $tuned && $frequency > 0 && $freq_decay > 0 ) {
			$frequency -= $freq_decay;
		}
	}

	return [ \@data_l, \@data_r ];
}

sub make_wav_file {

	my( $samplerate, $bits, $length, $frequency, $left_volume, $right_volume, $freq_decay, $modulator_wave_ref, $volume_decay, $file, $reverse, $skip_ms, $root_note ) = @_;

	# open the wav file and get the samples
	my $wav = new Audio::Wav;
	my $read = $wav->read($file);

    my $file_frames = $read->length_samples;
    $skip_ms=0 unless defined $skip_ms; # Backwards-compatible direct renderer calls.
    my $skip_frames=sample_skip_frames($skip_ms,$read->details->{sample_rate},$file_frames);
    my $remaining=$file_frames-$skip_frames;
    if (defined $root_note) {
        validate_sample_root_note($root_note);
        my $original=440 * 2 ** (($root_note-69)/12);
        my $ratio=$frequency/$original;
        die "Sample tuning needs a finite positive pitch\n" unless isfinite($ratio) && $ratio>0;
        my $frames=$length==0 ? POSIX::ceil($remaining/$ratio) : int($samplerate*$length);
        die "Tuned sample render is too large\n" if $frames<0 || $frames>0x07ffffff;
        my $format=$read->details;
        die "Sample tuning needs a WAV at $samplerate Hz; convert a copy first\n" unless $format->{sample_rate}==$samplerate;
        die "Sample tuning needs standard 16-bit mono/stereo PCM WAV audio\n"
            unless $format->{bits_sample}==16 && ($format->{channels}==1 || $format->{channels}==2)
                && $format->{block_align}==2*$format->{channels} && !$format->{'wave-ex'};
        my $needed=$frames ? POSIX::ceil(($frames-1)*$ratio)+2 : 0;
        $needed=$remaining if $needed>$remaining;
        die "Tuned sample source window is too large\n" if $needed>0x07ffffff;
        my $offset=$reverse ? $file_frames-$skip_frames-$needed : $skip_frames;
        $read->move_to_sample($offset) or die "Cannot seek sample $file" if $needed && $offset;
        my $pcm=$needed ? $read->read_raw_samples($needed) : '';
        die "Short PCM read from $file" unless defined($pcm) && length($pcm)==2*$format->{channels}*$needed;
        $pcm=SampleFrames::reverse_pcm($pcm,$format->{channels}) if $reverse;
        my $wave=SampleFrames::resample_pcm($pcm,$format->{channels},$ratio,$frames);
        for (my $i=0;$i<$frames;$i++) {
            if ($left_volume<=0 && $right_volume<=0) {$wave->[0][$i]=$wave->[1][$i]=0;next;}
            $wave->[0][$i]*=$left_volume; $wave->[1][$i]*=$right_volume;
            $left_volume-=$volume_decay if $volume_decay && $left_volume>0;
            $right_volume-=$volume_decay if $volume_decay && $right_volume>0;
        }
        return $wave;
    }
    my $frames = $length == 0 ? $remaining : int($samplerate * $length);
    my @data_l = (0) x $frames;
    my @data_r = (0) x $frames;
    # Preserve the existing silent last frame when rendering through EOF.
    my $end = $frames < $remaining ? $frames : $reverse ? $remaining : $remaining - 1;
    my $format = $read->details;
    my $channels = $format->{channels};
    my $pcm = $format->{bits_sample} == 16 && ($channels == 1 || $channels == 2)
        && $format->{block_align} == 2 * $channels && !$format->{'wave-ex'};

    if (!$reverse && $skip_frames) {
        $read->move_to_sample($skip_frames) or die "Cannot seek sample $file";
    }
    for (my $start = 0; $start < $end; $start += 4096) {
        last if $left_volume <= 0 && $right_volume <= 0;
        my $count = $end - $start;
        $count = 4096 if $count > 4096;
        my @pcm;
        if ($pcm) {
            # Seek from the source's END, not the render window's end. Read
            # bounded blocks so a short reverse swell never loads a whole song.
            $read->move_to_sample($file_frames-$skip_frames-$start-$count) or die "Cannot seek sample $file" if $reverse;
            my $bytes = $read->read_raw_samples($count);
            die "Short PCM read from $file" unless defined $bytes && length($bytes) == 2 * $channels * $count;
            $bytes = SampleFrames::reverse_pcm($bytes,$channels) if $reverse;
            @pcm = unpack('s<*',$bytes);
        }
        for my $i (0 .. $count-1) {
            last if $left_volume <= 0 && $right_volume <= 0;
            my ($left,$right);
            if ($pcm) {
                $left = $pcm[$channels*$i];
                $right = $channels == 1 ? $left : $pcm[2*$i+1];
            } else {
                $read->move_to_sample($file_frames-$skip_frames-1-$start-$i) or die "Cannot seek sample $file" if $reverse;
                ($left,$right) = $read->read();
                $right = $left if $channels == 1;
            }
            # Expand mono before independent channel gain/decay, pan, delay
            # and use as an FM modulator. Stereo samples remain separate.
            $data_l[$start+$i] = $left * $left_volume;
            $data_r[$start+$i] = $right * $right_volume;
            $left_volume -= $volume_decay if $volume_decay && $left_volume > 0;
            $right_volume -= $volume_decay if $volume_decay && $right_volume > 0;
        }
    }

	return [ \@data_l, \@data_r ];
}

sub mutate_within_percent {
	my ($value, $percent, $minimum) = @_;

	return $value unless defined $value;
	return $value if $value == 0;

	my $delta = (rand() * 2 * $percent) - $percent;
	my $mutated = $value * (1 + $delta);

	if( defined $minimum ) {
		$mutated = $minimum if $mutated < $minimum;
	} elsif( $mutated < 0 ) {
		$mutated = 0;
	}

	return $mutated;
}

return 1;
