use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use KickDrum;
my $kick=KickDrum->new;
my $native=$Synth::Native::AVAILABLE && Synth::Native->can('_kick');
for my $rate (8000,44100,48000,192000) {
 for my $settings ([0,0,80],[35,60,180],[100,100,500]) {
    local $ENV{SYNTH_PERL_ONLY}=1;
    my $perl=$kick->pcm($rate,@$settings);
    is(length($perl),int($rate*$settings->[2]*3/1000+0.5)*4,'full stereo duration');
    is(substr($perl,0,4),"\0"x4,'silent attack endpoint');
    is(substr($perl,-4),"\0"x4,'silent release endpoint');
    my @samples=unpack('s<*',$perl);
    my ($peak,$difference)=(0,0);
    for(my $i=0;$i<@samples;$i+=2) {
        $peak=abs($samples[$i]) if abs($samples[$i])>$peak;
        $difference++ if $samples[$i]!=$samples[$i+1];
    }
    is($difference,0,'centred kick has identical L/R, no channel shift');
    cmp_ok($peak,'<=',26000,'headroom without PCM wrapping');
    if($settings->[0]) {cmp_ok($peak,'>',100,'audible nonzero signal');}
    else {is($peak,0,'zero volume is silent');}
    SKIP: {
      skip 'XS kick unavailable before native build',1 unless $native;
      local $ENV{SYNTH_PERL_ONLY}=0;
      my $xs=$kick->pcm($rate,@$settings);
      my @xs=unpack('s<*',$xs);my $error=0;
      if(@xs!=@samples) {$error=99999;}
      else {for my $i(0..$#samples) {my $e=abs($xs[$i]-$samples[$i]);$error=$e if $e>$error;}}
      cmp_ok($error,'<=',1,'compiled XS matches reference PCM within one quantisation unit');
    }
 }
}
my $old=$kick->pcm(44100,35,60,180);
{
 no warnings 'redefine';
 local *KickDrum::render_perl=sub {die 'Should reuse cache'};
 local *Synth::Native::_kick=sub {die 'Should reuse native cache'};
 is($kick->pcm(44100,35,60,180),$old,'repeated beat reuses prepared PCM');
}
for my $change ([48000,35,60,180],[44100,36,60,180],[44100,35,61,180],[44100,35,60,181]) {
 isnt($kick->pcm(@$change),$old,'rate, volume, punch and decay each invalidate cache');
}
for my $bad ([7999,35,60,180],[192001,35,60,180],[44100,-1,60,180],[44100,101,60,180],
 [44100,35,101,180],[44100,35,60,79],[44100,35,60,501],[44100,'NaN',60,180],[44100,35,[],180]) {
 ok(!eval{$kick->pcm(@$bad);1},'invalid typed settings rejected');
}
my $cache=$kick->{pcm};my $key=$kick->{key};
ok(!eval{$kick->pcm(0,35,60,180);1},'bad render fails');
is($kick->{pcm},$cache,'failure retains cached sound');is($kick->{key},$key,'failure retains cache key');
srand(71);my $expected=rand();srand(71);$kick->pcm(44100,34,59,179);is(rand(),$expected,'drums never alter random melody stream');
# Check decaying pitch and energy using the actual generated signal.
my @pcm=unpack('s<*',$old);my @mono=map{$pcm[$_*2]}0..@pcm/2-1;
my @crossings=grep{$mono[$_-1]<=0 && $mono[$_]>0}1..$#mono;
cmp_ok($crossings[-1]-$crossings[-2],'>',$crossings[1]-$crossings[0],'pitch falls towards bass fundamental');
my ($early,$late)=(0,0);$early+=$mono[$_]**2 for 500..2499;$late+=$mono[$_]**2 for $#mono-1999..$#mono;
cmp_ok($early,'>',$late*10,'energy decays towards silent tail');
SKIP: {
 skip 'XS unavailable',2 unless $native;
 ok(!eval{Synth::Native::_kick(999999,44100,1,40,.9,.9,2,2);1},'native direct call bounds allocation');
 ok(!eval{Synth::Native::_kick(100,44100,1,40,.9,.9,0,2);1},'native rejects zero fade division');
}
done_testing;
