use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import {}}
use Patch;
use Synth;
use Audio::Wav;
use File::Temp qw(tempdir);
use Storable qw(dclone);
my $sample=[[1000],[0,2000,-3000]];
my $before=dclone($sample);
for my $swap (0,1) {
    my $input=$swap ? [reverse @$sample] : $sample;
    my $env=Patch::envelope($input,0,1,8000);
    is(scalar @{$env->[0]},3,'envelope retains longest channel');
    is(scalar @{$env->[1]},3,'envelope pads shorter channel');
    cmp_ok(abs($env->[$swap ? 0:1][2]),'>',2900,'longer tail survives envelope');
    my @pcm=unpack('s<*',Synth::sample2wav($input));
    is_deeply(\@pcm,$swap ? [0,1000,2000,0,-3000,0] : [1000,0,0,2000,0,-3000],'PCM zero-pads either channel, preserving tail');
    is(length(Synth::sample2wav($input,1,2)),8,'slice retains requested frames');
    my $mixed=Patch::mix_samples([$input,[[0,0],[0,0]]]);
    is($mixed->[$swap ? 0:1][2],-1500,'mix retains long tail at correct averaged level');
}
is_deeply($sample,$before,'stereo boundaries never alter source');
is(Synth::sample2wav([[],[42]]),pack('s<*',0,42),'empty left still packs right');
is(Synth::sample2wav([[42],[]]),pack('s<*',42,0),'empty right still packs left');
my @warnings;
{local $SIG{__WARN__}=sub {push @warnings,@_};
 Patch::envelope([[],[0,1]],0,1,8000);
 Patch::mix_samples([[[0],[0]],[[0,1],[0,1]]]);
 Synth::sample2wav([[],[0,1]]);
}
is_deeply(\@warnings,[],'zero padding has no undefined-sample warnings');
for my $decay (0,0.15) {
    my $left=Voice::make_sine(8000,16,0.01,220,1,0,0,undef,$decay);
    my $right=Voice::make_sine(8000,16,0.01,220,0,1,0,undef,$decay);
    is_deeply($left->[0],$right->[1],'right-only sine matches left-only amplitude/decay');
    ok((grep {$_!=0} @{$right->[1]}),'right-only sine remains audible');
    ok(!(grep {$_!=0} @{$right->[0]}),'zero-gain channel never develops signal');
    my $unequal=Voice::make_sine(8000,16,0.01,220,0.1,1,0,undef,$decay);
    if ($decay) {
        ok(!(grep {$_!=0} @{$unequal->[0]}[1..79]),'exhausted channel stays silent');
        ok((grep {$_!=0} @{$unequal->[1]}[1..5]),'other channel outlasts exhausted channel');
    }
}
my $dir=tempdir(CLEANUP=>1);
sub wav {
    my ($name,$l,$r)=@_;
    my $path="$dir/$name.wav";
    my $writer=Audio::Wav->new->write($path,{bits_sample=>16,sample_rate=>8000,channels=>2});
    $writer->write($l,$r) for 1..80;$writer->finish;return $path;
}
sub modulated {
    my (@files)=@_;
    my $v=Voice->new(volume_decay=>0,modulators=>[map {Voice->new(wave=>'file',file=>$_,volume_decay=>0)} @files]);
    return $v->render(8000,16,0.01,220,1,1);
}
my $l=wav('left',5000,0);my $r=wav('right',0,5000);
my $half=wav('mono-half',2500,2500);my $anti=wav('opposite',5000,-5000);
my $base=modulated();
my $right=modulated($r);
is_deeply($right,modulated($l),'WAV modulation is channel-symmetric');
isnt(join(',',@{$right->[0]}),join(',',@{$base->[0]}),'right-only WAV changes carrier');
is_deeply($right,modulated($half),'stereo FM uses arithmetic mean, not sum or left-only');
is_deeply(modulated($anti),$base,'opposite-phase stereo cancels only in explicit mono FM downmix');
is_deeply(modulated($l,$r),modulated($half),'multiple WAV modulators use same stereo downmix policy');
my $mono=[[100,200,300],[100,200,300]];
is_deeply(Voice::make_sine(8000,16,0.01,220,1,1,0,$mono,0),
    Voice::make_sine(8000,16,0.01,220,1,1,0,[$mono->[0]],0),'legacy mono control buffer matches identical stereo');
done_testing;
