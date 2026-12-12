use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
BEGIN { $INC{'MIDI/Pitch.pm'}=__FILE__; package MIDI::Pitch; sub import {} }
use Patch;
use Synth;
use Synth::Native;
use PatchBank;
use PatchRenderCache;
use FMPatchExplorer;
use Storable qw(dclone);
use File::Temp qw(tempdir);
use JSON::PP;
use Audio::Wav;

my $dir=tempdir(CLEANUP=>1);
my $path="$dir/fictional.wav";
my $writer=Audio::Wav->new->write($path,{bits_sample=>16,sample_rate=>8000,channels=>2});
$writer->write(1000,-2000) for 1..120;
$writer->finish;
sub fixture {
    my ($kind)=@_;
    return Patch->new(length=>0.01,attack=>0.001,decay=>0.02,voices=>[
        Voice->new(wave=>$kind,file=>$kind eq 'file'?$path:'',
            volume_multiplier=>0.6,pan=>-0.3,delay=>0.5,
            modulators=>[Voice->new(volume_multiplier=>0.03)]),
        Voice->new(wave=>'noise',volume_multiplier=>0.4,pan=>0.5)
    ]);
}
for my $perl_only (1, ($Synth::Native::AVAILABLE ? (0) : ())) {
    local $ENV{SYNTH_PERL_ONLY}=$perl_only;
    for my $kind (qw(sine noise file)) {
        my $p=fixture($kind);
        srand(42);my $original=$p->render(220,8000,16);my $rng=rand();
        $p->voices->[0]->modulators->[0]->muted(1);
        srand(42);
        is_deeply($p->render(220,8000,16),$original,"$kind/$perl_only modulator mute cannot change FM");
        $p->voices->[0]->muted(1);
        srand(42);my $pcm;my $muted=$p->render(220,8000,16,\$pcm);
        is(rand(),$rng,"$kind/$perl_only muting retains random draws");
        is(scalar @{$muted->[0]},scalar @{$original->[0]},"$kind/$perl_only retains length");
        # Subtract the first root from the original rather than rerolling the noise.
        my $one=Patch->new(length=>$p->length,attack=>$p->attack,decay=>$p->decay,
            voices=>[dclone($p->voices->[0])]);
        $one->voices->[0]->muted(0);
        srand(42);my $first=$one->render(220,8000,16);
        my $error=0;
        for my $ch (0,1) {
            for my $i (0..$#{$muted->[$ch]}) {
                my $delta=abs($muted->[$ch][$i]-($original->[$ch][$i]-$first->[$ch][$i]/2));
                $error=$delta if $delta>$error;
            }
        }
        cmp_ok($error,'<',1e-9,"$kind/$perl_only remaining root is not boosted");
        is($pcm,Synth::sample2wav($muted),'native muted PCM matches wave') if defined $pcm;
        $p->voices->[1]->muted(1);
        srand(42);my $silent=$p->render(220,8000,16);
        is(rand(),$rng,'all-muted keeps RNG stream');
        is_deeply($silent,[( [(0)x scalar @{$original->[0]}] ) x 2],'all-muted retains stereo silence length');
        $p->voices->[0]->muted(0);$p->voices->[1]->muted(0);
        srand(42);is_deeply($p->render(220,8000,16),$original,'unmuting restores settings and sound');
        $one->voices->[0]->muted(1);
        my $single=$one->render(220,8000,16);
        ok(!grep({$_ != 0} map {@$_} @$single),'single muted root is silent');
    }
}
SKIP: {
    skip 'compiled XS unavailable before build',4 unless $Synth::Native::AVAILABLE;
    ok(Synth::Native->can('_finish_muted'),'new compiled XS mute mixer loaded');
    my $p=fixture('noise');$p->voices->[0]->muted(1);
    srand(88);my @waves;
    {local $ENV{SYNTH_PERL_ONLY}=1;@waves=map{$p->render($_,8000,16)}(220,330,440);}
    my $expected=Patch::mix_samples(\@waves);my $rng=rand();
    local $ENV{SYNTH_PERL_ONLY}=0;
    srand(88);my $pcm;my $actual=Synth::Native::render($p,[220,330,440],8000,16,\$pcm);
    is_deeply($actual,$expected,'native muted chord samples equal Perl');
    is($pcm,Synth::sample2wav($expected),'native muted chord PCM equals Perl');
    is(rand(),$rng,'native muted chord preserves random consumption');
}
my $p=fixture('sine');my $manager=FMPatchExplorer->new;
my $synth=Synth->new(Patches=>{fixture=>$p});
my $snapshot=$manager->snapshot($p);
$p->{rendered_wave}='fictional cached PCM';
$p->{rendered_cache}={fictional=>1};
my $before_sig=PatchRenderCache::signature($synth,$p,[220]);
ok($manager->set_mute($p,0,1),'mute edit recorded');
is($p->voices->[0]->muted,1,'root muted');
ok(!exists $p->{rendered_wave} && !exists $p->{rendered_cache},'mute edit clears playback/export cache');
isnt(PatchRenderCache::signature($synth,$p,[220]),$before_sig,'direct mute edits fingerprint cache');
ok(!$manager->set_mute($p,0,1),'unchanged mute is no-op');
is($manager->can_undo($p),1,'no-op does not add Undo entry');
$manager->undo($p);
is_deeply($manager->snapshot($p),$snapshot,'Undo restores all settings and subtree');
$manager->set_mute($p,0,1);
my $bank="$dir/fictional.synth.json";
PatchBank->save_file($bank,$synth);
my $loaded=PatchBank->read_file($bank)->{patches}{fixture};
is($loaded->voices->[0]->muted,1,'bank restores mute');
is_deeply($manager->snapshot($loaded),$manager->snapshot($p),'bank retains all settings');
my $duplicate=PatchBank->prepare_duplicate($synth,'fixture',render=>sub{})->{patch};
is($duplicate->voices->[0]->muted,1,'real duplication retains mute');
$duplicate->voices->[0]->muted(0);
is($p->voices->[0]->muted,1,'duplicate has independent mute state');
my $doc=PatchBank->capture($synth);
delete $doc->{patches}{fixture}{voices}[0]{muted};
open my $fh,'>',$bank or die $!;print {$fh} JSON::PP->new->encode($doc);close $fh;
is(PatchBank->read_file($bank)->{patches}{fixture}->voices->[0]->muted,0,'old banks default to unmuted');
my $before=$manager->snapshot($p);my $depth=$manager->can_undo($p);
$p->{rendered_wave}='prior cached PCM';
eval {$manager->set_mute($p,0,0,preview=>sub{die "Fictional failure\n"})};
like($@,qr/Fictional failure/,'failed preview reported');
is_deeply($manager->snapshot($p),$before,'failed preview restores complete patch');
is($p->{rendered_wave},'prior cached PCM','failed preview restores cache');
is($manager->can_undo($p),$depth,'failed preview leaves Undo unchanged');
for my $bad (undef,2,-1,'no',[]) {
    ok(!eval{$manager->set_mute($p,0,$bad);1},'invalid mute edit rejected');
}
$p->voices->[0]{muted}=2;
ok(!eval{PatchBank->capture($synth);1},'invalid stored mute rejected');
done_testing;
