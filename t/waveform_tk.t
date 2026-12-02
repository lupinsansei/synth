use strict;
use warnings;
use Test::More;
use FindBin;
use Tk;

# Exercise the production drawing routines on a real Canvas, without starting
# the synth or loading any audio device. Keep the extraction bounded by names.
open my $file,'<',"$FindBin::Bin/../GUI.pl" or die $!;
my $source=do { local $/; <$file> };
my ($drawing)=$source =~ /^(sub draw_waveform \{.*?)(?=^sub build_super_number_picker)/ms;
die 'Waveform routines not found' unless $drawing;
eval $drawing; die $@ if $@;
my $mw=MainWindow->new;
my $canvas=$mw->Canvas(-width=>100,-height=>100,-borderwidth=>0,-highlightthickness=>0)->pack;
$mw->update;
sub item_count { my @ids=$canvas->find(@_); return scalar @ids }
sub trace {
    my ($side)=@_;
    my @ids=$canvas->find('withtag',"trace_$side");
    return [] unless @ids;
    return [$canvas->coords($ids[0])];
}
sub y_values {
    my ($points)=@_;
    return [map { $points->[$_] } grep { $_%2 } 0..$#$points];
}
sub extent {
    my ($points)=@_;
    my $center=$canvas->height/2;
    my $max=0;
    for (@{y_values($points)}) { my $d=abs($_-$center);$max=$d if $d>$max }
    return $max;
}
my $mono=[1000,-1000,500,-500];
my $input=[[@$mono],[0,0,0,0]];
draw_waveform($canvas,$input);
my $left=trace('left');
ok(@$left,'left-only signal has a trace');
is_deeply(trace('right'),[],'silent right has no trace');
draw_waveform($canvas,[[0,0,0,0],[@$mono]]);
is_deeply(trace('right'),$left,'identical right-only signal has identical scale and duration');
is_deeply(trace('left'),[],'old left trace removed');
is_deeply($input,[[@$mono],[0,0,0,0]],'drawing never changes audio samples');

# Both extremes must survive even if a spike lies between sampled pixels.
my @spike=(0)x1000;$spike[501]=1000;$spike[502]=-1000;
draw_waveform($canvas,[\@spike,[]]);
my $ys=y_values(trace('left'));
ok((grep {$_ < 15} @$ys),'narrow positive peak retained');
ok((grep {$_ > 85} @$ys),'narrow negative peak retained');

draw_waveform($canvas,[[1000,-1000],[500,-500]]);
cmp_ok(abs(extent(trace('left'))-2*extent(trace('right'))),'<',0.0001,'shared amplitude scale retains stereo balance');
my ($l)=$canvas->find('withtag','trace_left');
my ($r)=$canvas->find('withtag','trace_right');
isnt($canvas->itemcget($l,'-fill'),$canvas->itemcget($r,'-fill'),'channel colours differ');
ok($canvas->itemcget($r,'-dash'),'right channel dashed for coincident traces');
my $items=item_count('all');
draw_waveform($canvas,[[500,-500],[1000,-1000]]);
is(item_count('all'),$items,'redraw reuses traces and grid');

draw_waveform($canvas,[[1000,0,0,0],[0,0,0,-1000]]);
my $right=trace('right');
cmp_ok($right->[-1],'>',85,'right-channel tail occupies end of shared timeline');
draw_waveform($canvas,[[1000,0,0,0,0,0],[0,0,0,-1000,0,0]]);
is_deeply(trace('right'),$right,'trailing silence trims against both channels');
my $left_tail=trace('left');
is($left_tail->[-1],50,'left tail remains silent while right tail sounds');
# Reverse channel lengths and omit the left buffer altogether.
draw_waveform($canvas,[[1000],[0,0,0,-1000]]);
is_deeply(trace('right'),$right,'unequal channel lengths retain right tail');
draw_waveform($canvas,[[],[1000,-1000]]);
ok(@{trace('right')},'empty left channel does not hide right signal');
draw_waveform($canvas,[[1000,-1000],[-1000,1000]]);
cmp_ok(extent(trace('left')),'>',0,'opposite-phase left remains visible');
cmp_ok(extent(trace('right')),'>',0,'opposite-phase right remains visible');

draw_waveform($canvas,[[0],[1000]]);
draw_waveform($canvas,[[1000],[1000]]);
my @order=$canvas->find('withtag','trace');
is($canvas->gettags($order[-1])->[1],'trace_right','right dashes stay above reappearing left trace');

draw_waveform($canvas,[[1,-1],[0,0]]);
ok(@{trace('left')},'quiet nonzero signal still visible');
draw_waveform($canvas,[[0,0],[0,0]]);
is(item_count('withtag','trace'),0,'silence clears both stale traces');
ok(item_count('all'),'silence retains labelled grid');
draw_waveform($canvas,[[1000],[-1000]]);
ok(@{trace('left')} && @{trace('right')},'single stereo sample draws safely');
$canvas->configure(-width=>160,-height=>120);$mw->update;
draw_waveform($canvas,[[1000,-1000],[-1000,1000]]);
my $resized=trace('right');
is($resized->[-2],159,'resize uses new shared time scale');
cmp_ok(extent($resized),'>',45,'resize uses new amplitude scale');
my @texts=grep {$canvas->type($_) eq 'text'} $canvas->find('all');
is(scalar @texts,2,'resize rebuilds just one channel legend');
draw_waveform($canvas,undef);
is(item_count('all'),0,'missing sample clears canvas');
draw_waveform($canvas,[[],[]]);
is(item_count('all'),0,'empty sample clears canvas');
draw_waveform($canvas,[[1000],[]]);
ok(@{trace('left')},'drawing recovers after clear');
$mw->destroy;
done_testing;
