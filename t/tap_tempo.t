use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use TapTempo;
for my $bpm (40,60,90,120,137,180,240) {
    my $tap=TapTempo->new;
    ok(!defined $tap->tap(0),'first tap is only an anchor');
    for my $i (1..8) { is($tap->tap($i*60/$bpm),$bpm,"quarter taps estimate $bpm BPM"); }
    is(scalar @{$tap->{intervals}},4,'recent interval window is bounded');
}
my $tap=TapTempo->new;
$tap->tap(0);
is($tap->tap(0.48),125,'first interval gives estimate');
is($tap->tap(1.0),120,'jitter is smoothed across intervals');
is($tap->tap(1.49),121,'rounded average, not latest interval alone');
is($tap->tap(2),120,'four jittered intervals average to target');
is($tap->tap(2.5),119,'oldest interval falls out of bounded window');
my $double=TapTempo->new;$double->tap(0);
ok(!defined $double->tap(0.05),'accidental double tap ignored');
ok(!defined $double->tap(0),'duplicate timestamp ignored');
is($double->tap(0.5),120,'ignored tap does not move anchor');
ok(!defined $double->tap(0.55),'double after established beat ignored');
is($double->tap(1),120,'established tempo survives double tap');
ok(!defined $double->tap(4),'pause resets without changing tempo');
is($double->tap(5),60,'new gesture does not average old tempo');
ok(!defined $double->tap(3),'backwards clock safely resets history');
is($double->tap(3.5),120,'fresh taps after clock reset');
for my $case ([0.13,240],[0.24,240],[1.6,40],[2,40]) {
    my $t=TapTempo->new;$t->tap(0);
    is($t->tap($case->[0]),$case->[1],'out-of-range estimate is clamped');
}
for my $bad (undef,'NaN','Inf',[],{},'bad') {
    ok(!eval{$tap->tap($bad);1},'invalid/nonfinite clock rejected');
}
srand(37);my $next=rand();srand(37);$tap->tap(2.75);
is(rand(),$next,'tapping consumes no random draws');
done_testing;
