use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use MiniSequencer;
use PlaybackGain;
use Storable qw(dclone);
BEGIN {
    $INC{'MIDI/Pitch.pm'}=__FILE__;
    package MIDI::Pitch;
    sub import {no strict 'refs';*{caller().'::name2freq'}=sub{die 'Unexpected render'}}
}
{
    package Win32::Sound::WaveOut;
    our $fail_write;
    sub new {bless {rate=>$_[1]},$_[0]}
    sub Load {$_[0]{pcm}=$_[1]}
    sub Write {die 'Fixture write failure' if $fail_write;$_[0]{writes}++}
    sub Status {!$_[0]{writes} || $_[0]{paused}}
    sub Pause {$_[0]{paused}++}
    package AccentPatch;
    sub rendered_frequency {440}
    sub rendered_sample {[[1001,-1001,32767],[-701,701,-32768]]}
}
use Synth;
my $model=MiniSequencer->new(rng=>sub{0.9});
my $notes=$model->steps;
for my $i (0..15) {
    is($model->accent($i),0,'new steps unmarked');
    is($model->step_gain($i,0),1,'default gain unchanged');
    is($model->step_gain($i,1),0.5,'ordinary note attenuated');
    $model->accent($i,1);is($model->step_gain($i,1),1,'marked note never boosted');
    $model->toggle($i);$model->toggle($i);is($model->accent($i),1,'mute/restore retains mark');
    $model->set_pitch($i,0);is($model->accent($i),1,'pitch change retains mark');
}
for my $bad (-1,16,undef,[],{},'1x',1.5) {
    ok(!eval{$model->accent($bad,1);1},'invalid step rejected');
}
for my $bad (undef,2,-1,0.5,[],{},'yes') {
    ok(!eval{$model->accent(0,$bad);1},'invalid accent rejected');
}
$model->randomise;is_deeply([map{$model->accent($_)}0..15],[(0)x16],'new phrase clears old marks');
my @values=(-32768,-32767,-1001,-1,0,1,1001,32767,0,-21001,17000,0);
my $pcm=pack('s<*',@values);
my $long=$pcm x 1400; # crosses Perl chunk boundaries
for my $input ('',$pcm,$long,pack('s<*',0,12345,0,-12345)) {
    for my $gain (0,0.125,0.5,0.9,1) {
        my $expected=pack('s<*',map{int($_*$gain)}unpack('s<*',$input));
        my $copy=$input;
        is(PlaybackGain::apply_perl($input,$gain),$expected,'Perl exact signed stereo rounding');
        for my $perl (0,1) {
            local $ENV{SYNTH_PERL_ONLY}=$perl;
            srand(37);my $next=rand();srand(37);
            my $out=PlaybackGain::apply($input,$gain);
            is($out,$expected,'dispatch PCM matches reference including channel isolation');
            is(length($out),length($input),'attenuation never changes duration');
            is(rand(),$next,'no random stream consumption');
        }
        is($input,$copy,'input PCM unchanged');
        SKIP: {
            skip 'new native symbol unavailable before build',1 unless $Synth::Native::AVAILABLE && Synth::Native->can('_attenuate_pcm');
            is(Synth::Native::_attenuate_pcm($input,$gain),$expected,'compiled XS byte-for-byte parity');
        }
    }
}
for my $gain (undef,'NaN','Inf','bad',-0.1,1.1,[],{}) {
    ok(!eval{PlaybackGain::apply($pcm,$gain);1},'invalid/nonfinite gain rejected');
}
for my $bad (undef,[],{},'x','ab','abc') {
    ok(!eval{PlaybackGain::apply($bad,0.5);1},'malformed/incomplete stereo rejected');
}
SKIP: {
    skip 'new native symbol unavailable before build',5 unless $Synth::Native::AVAILABLE && Synth::Native->can('_attenuate_pcm');
    for my $gain (-0.1,1.1,'NaN','Inf') {
        ok(!eval{Synth::Native::_attenuate_pcm($pcm,$gain);1},'direct XS rejects out-of-range/nonfinite gain');
    }
    ok(!eval{Synth::Native::_attenuate_pcm('ab',0.5);1},'direct XS rejects incomplete stereo');
}
my $patch=bless {rendered_wave=>$pcm,rendered_cache=>{fictional=>'unchanged'}},'AccentPatch';
my $before=dclone($patch);
for my $mode ('Together','Arpeggio') {
    for my $chord (0,1) {
        my $s=Synth->new(Patches=>{},chord_memory=>$chord,chord_mode=>$mode,arpeggio_ms=>120);
        my $full=$s->play_patch($patch,'full',440);
        my $quiet=$s->play_patch($patch,'quiet',440,undef,undef,0.5);
        is(scalar @$quiet,$chord?4:1,'all chord voices receive gain');
        for my $i (0..$#$quiet) {
            is($quiet->[$i]{rate},$full->[$i]{rate},'gain leaves pitch unchanged');
            is($quiet->[$i]{pcm},PlaybackGain::apply_perl($full->[$i]{pcm},0.5),'uniform gain across chord and delayed arpeggio buffers');
            is(length($quiet->[$i]{pcm}),length($full->[$i]{pcm}),'arpeggio silence and duration unchanged');
        }
        is_deeply($patch,$before,'playback gain never alters patch/export cache');
        $s->stop_patch('quiet');is_deeply([map{$_->{paused}}@$quiet],[(1)x@$quiet],'Stop releases entire attenuated chord');
        ok(!grep({$_->{paused}}@$full),'Stop does not alter another held note');
        $s->stop_all;is_deeply([map{$_->{paused}}@$full],[(1)x@$full],'Panic releases remaining voices');
        is_deeply($s->Keys,{},'Panic clears all held keys');
        my $slice=$s->play_patch($patch,'slice',440,1,1,0.5);
        my $expected=PlaybackGain::apply_perl(Synth::sample2wav($patch->rendered_sample,1,1),0.5);
        is($slice->[0]{pcm},$expected,'optional sliced playback scales only selected data');
        $s->stop_all;
        my $raw=$s->play_slice($pcm,'raw');is($raw->[0]{pcm},$pcm,'raw Slice is unaffected by prior accented playback');
        $s->stop_all;
    }
}
my $s=Synth->new(Patches=>{},chord_memory=>1,chord_mode=>'Arpeggio');
for my $gain (-1,2,'NaN') {
    ok(!eval{$s->play_patch($patch,'invalid',440,undef,undef,$gain);1},'invalid playback gain rejected before opening voices');
    is_deeply($s->Keys,{},'no failed held key');
}
$Win32::Sound::WaveOut::fail_write=1;
ok(!eval{$s->play_patch($patch,'failure',440,undef,undef,0.5);1},'accented write failure surfaced');
is_deeply($s->Keys,{},'failed accented playback leaves no held key');
is(scalar(grep{defined $_}@{$s->Channels}),0,'failed accented playback releases prepared channels');
done_testing;
