package PlaybackGain;
use strict;
use warnings;
use Scalar::Util qw(looks_like_number);
use POSIX qw(isfinite);
use Synth::Native;

# Playback-only signed 16-bit stereo attenuation. No growth, channel mixing,
# random draws or boosts. Unity preserves the exact original bytes.
sub validate_gain {
    my ($gain)=@_;
    die 'Playback gain must be 0..1' unless defined $gain && !ref($gain)
        && looks_like_number($gain) && isfinite($gain) && $gain>=0 && $gain<=1;
}
sub _validate {
    my ($pcm,$gain)=@_;
    validate_gain($gain);
    die 'Expected complete stereo PCM frames' unless defined $pcm && !ref($pcm)
        && !utf8::is_utf8($pcm) && length($pcm)%4==0;
}
sub apply {
    my ($pcm,$gain)=@_;
    _validate($pcm,$gain);
    return $pcm if $gain==1 || !length($pcm);
    return Synth::Native::_attenuate_pcm($pcm,$gain)
        if $Synth::Native::AVAILABLE && !$ENV{SYNTH_PERL_ONLY} && Synth::Native->can('_attenuate_pcm');
    return apply_perl($pcm,$gain);
}
sub apply_perl {
    my ($pcm,$gain)=@_;
    _validate($pcm,$gain);
    return $pcm if $gain==1 || !length($pcm);
    # Block processing bounds temporary allocations even for long sample banks.
    my $out='';
    for (my $i=0;$i<length($pcm);$i+=16384) {
        $out.=pack('s<*',map {int($_*$gain)} unpack('s<*',substr($pcm,$i,16384)));
    }
    return $out;
}
1;
