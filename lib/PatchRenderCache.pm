package PatchRenderCache;
use strict;
use warnings;
use JSON::PP;
use Digest::SHA qw(sha256_hex);
use FMPatchExplorer;
use Scalar::Util qw(looks_like_number);
use POSIX qw(isfinite);

our @KEYS = qw(rendered_sample rendered_wave rendered_frequency rendered_cache);

# Settings, render format/root notes and the contents of every WAV dependency
# identify a reference render. Names, GUI state and playback chords are excluded.
# Hashing happens on render/export, never on ordinary keypresses.
sub signature {
    my ($synth,$patch,$frequencies)=@_;
    my $settings=FMPatchExplorer->new->snapshot($patch);
    # GUI entries can leave numeric strings/dual-valued scalars. Canonicalise
    # their values so render-time numeric coercion cannot stale a fresh cache.
    my $numeric=sub {
        my ($data,@keys)=@_;
        for my $key (@keys) {
            next unless exists $data->{$key};
            my $value=$data->{$key};
            die "Invalid cached render setting: $key\n" unless defined($value)
                && !ref($value) && looks_like_number($value) && isfinite($value);
            $data->{$key}=0+$value;
        }
    };
    $numeric->($settings,qw(length attack decay chord tone_cutoff echo_enabled echo_ms echo_level echo_repeats));
    my @files;
    my $walk; $walk=sub {
        my ($voice)=@_;
        $numeric->($voice,qw(tuned reverse skip_ms sample_tuning sample_root_note muted freq_multiplier volume_multiplier freq_decay volume_decay delay pan));
        if (($voice->{wave}//'sine') eq 'file') {
            my $path=$voice->{file}//'';
            open my $fh,'<:raw',$path or die "Cannot fingerprint sample: $path\n";
            my $hash=Digest::SHA->new(256)->addfile($fh)->hexdigest;
            close $fh or die "Cannot finish sample fingerprint: $path\n";
            push @files,[$path,$hash];
        }
        $walk->($_) for @{$voice->{modulators}||[]};
    };
    $walk->($_) for @{$settings->{voices}};
    return sha256_hex(JSON::PP->new->utf8->canonical->encode({
        settings=>$settings, files=>\@files, frequencies=>[map {0+$_} @$frequencies],
        format=>[$synth->samplerate,$synth->bits,$synth->channels]
    }));
}

sub valid {
    my ($synth,$patch,$frequencies)=@_;
    my $meta=$patch->{rendered_cache};
    my $pcm=$patch->{rendered_wave};
    return 0 unless ref($meta) eq 'HASH' && defined($pcm) && !ref($pcm)
        && length($pcm) && length($pcm)%4==0 && !utf8::is_utf8($pcm)
        && defined($patch->{rendered_frequency}) && $patch->{rendered_frequency}==$frequencies->[0];
    return 0 unless ($meta->{pcm_digest}//'') eq sha256_hex($pcm);
    my $signature=eval {signature($synth,$patch,$frequencies)};
    return defined($signature) && ($meta->{signature}//'') eq $signature ? 1 : 0;
}
1;
