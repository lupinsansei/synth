use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use Test::More;
use File::Temp qw(tempdir);
use Audio::Wav;
BEGIN {$INC{'MIDI/Pitch.pm'}=__FILE__;package MIDI::Pitch;sub import {no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}}
use SampleImport;
use Synth;
use Patch;
use Voice;
use PatchBank;
my $decoder=eval{SampleImport->ffmpeg};
plan skip_all=>'Optional FFmpeg absent; CI installs it' unless $decoder;
my $dir=tempdir(CLEANUP=>1);
sub contents {open my $f,'<:raw',$_[0] or die $!;local $/;return <$f>}
sub tone {
    my ($file,$rate,$channels)=@_;
    my $w=Audio::Wav->new->write($file,{bits_sample=>16,sample_rate=>$rate,channels=>$channels});
    for my $n (0..$rate/5-1) {
        my @v=(int(6000*sin(2*3.14159265358979*440*$n/$rate)),int(6000*sin(2*3.14159265358979*1760*$n/$rate)));
        $v[0]+=int(6000*sin(2*3.14159265358979*23000*$n/$rate)) if $rate==48000;
        $w->write(@v[0..$channels-1]);
    }
    $w->finish;
}
sub amplitude {
    my ($values,$rate,$freq)=@_;my ($s,$c)=(0,0);
    for my $i (200..$#$values-200) {my $phase=2*3.14159265358979*$freq*$i/$rate;$s+=$values->[$i]*sin($phase);$c+=$values->[$i]*cos($phase)}
    return 2*sqrt($s*$s+$c*$c)/(@$values-400);
}
for my $case ([48000,44100,2],[44100,48000,1]) {
    my ($from,$to,$channels)=@$case;
    my $input="$dir/fictional $from Hz & $channels channels.wav";tone($input,$from,$channels);
    my $original=contents($input);my $s=Synth->new(Patches=>{},samplerate=>$to);
    my $output="$dir/converted $to-$channels.wav";
    is(SampleImport->wav_to_wav(source=>$input,destination=>$output,synth=>$s),$output,'durable converted copy returned');
    is(contents($input),$original,'source bytes untouched');
    is(VoiceSample->validate($output,$s),$output,'converted copy passes normal strict validation');
    my $r=Audio::Wav->new->read($output);
    is($r->details->{channels},$channels,'channel count preserved');
    is($r->details->{sample_rate},$to,'target rate used');
    cmp_ok(abs($r->length_samples-$to/5),'<=',1,'duration preserved to one output frame');
    my @samples=([],[]);while(my @frame=$r->read){push @{$samples[0]},$frame[0];push @{$samples[1]},$frame[1] if $channels==2}
    cmp_ok(abs(amplitude($samples[0],$to,440)-6000),'<',100,'440 Hz pitch and amplitude retained');
    if ($channels==2) {
        cmp_ok(abs(amplitude($samples[1],$to,1760)-6000),'<',100,'right-channel pitch retained');
        cmp_ok(amplitude($samples[1],$to,440),'<',100,'left tone does not leak into right');
        cmp_ok(amplitude($samples[0],$to,1760),'<',100,'right tone does not leak into left');
        cmp_ok(amplitude($samples[0],$to,21100),'<',100,'above-target-Nyquist input is suppressed, not aliased');
    }
    my $v=Voice->new(wave=>'file',file=>$output,volume_multiplier=>0.2);
    my $p=Patch->new(length=>0.02,voices=>[$v]);$s->Patches->{fixture}=$p;$s->render_patch_as_middle_c($p);
    my $pcm=$p->rendered_wave;my $bank="$dir/$to-$channels.synth.json";
    PatchBank->save_file($bank,$s,selected_patch=>'fixture');
    {local $ENV{SYNTH_FFMPEG}="$dir/missing.exe";
     my $loaded=PatchBank->read_file($bank);my $new=Synth->new(Patches=>$loaded->{patches},%{$loaded->{settings}});
     $new->render_patch_as_middle_c($loaded->{patches}{fixture});
     is($loaded->{patches}{fixture}->rendered_wave,$pcm,'saved converted reference renders without FFmpeg');}
    ok(!eval{SampleImport->wav_to_wav(source=>$input,destination=>$output,synth=>$s);1},'existing destination refused');
    ok(!eval{SampleImport->wav_to_wav(source=>$input,destination=>$input,synth=>$s);1},'source cannot be destination');
    is(contents($input),$original,'overwrite refusals leave original untouched');
    is_deeply($s->Channels,[],'no audio device allocated');
}
my $bad="$dir/broken.wav";open my $fh,'>',$bad or die $!;print {$fh} 'not audio';close $fh;
my $s=Synth->new(samplerate=>44100,Patches=>{});
ok(!eval{SampleImport->wav_to_wav(source=>$bad,destination=>"$dir/failed.wav",synth=>$s);1},'malformed WAV rejected');
ok(!-e "$dir/failed.wav",'malformed source publishes nothing');
is_deeply([glob("$dir/synth-import-*")],[],'temporary files cleaned');
done_testing;
