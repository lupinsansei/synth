use strict;use warnings;use Test::More;use FindBin;use lib "$FindBin::Bin/../lib";
use MiniSequencer;use Storable qw(dclone);
sub snapshot {my $m=shift;return dclone({map{$_=>$m->{$_}}grep{$_ ne 'rng'}keys%$m});}
my $m=MiniSequencer->new(rng=>sub{.9});is_deeply([map{$m->lock($_)}0..15],[(0)x16],'all locks default off');
$m->kick_step($_,$_ % 3==0?1:0) for 0..15;
my $kicks=[map{$m->kick_step($_)}0..15];
for my $i (0,4,8,12) {$m->set_pitch($i,7);$m->toggle($i);$m->accent($i,1);$m->lock($i,1);}
$m->set_pitch(1,23);$m->toggle(1);$m->accent(1,1);
$m->{rng}=sub{0};$m->randomise;
for my $i (0,4,8,12) {ok(!defined $m->steps->[$i],'locked anchor rest is not filled');is($m->{muted_notes}{$i},7,'locked remembered note retained');is($m->accent($i),1,'locked accent retained');}
is($m->accent(1),0,'unlocked accent reset');ok(!exists$m->{muted_notes}{1},'unlocked muted memory reset');
is_deeply([map{$m->kick_step($_)}0..15],$kicks,'all kick hits unchanged regardless of melody lock');
$m->toggle(4);is($m->steps->[4],7,'locked rest still restores remembered pitch manually');
$m->set_pitch(4,11);is($m->steps->[4],11,'lock does not prevent manual pitch editing');
$m->randomise;is($m->steps->[4],11,'locked manual pitch retained on next randomise');
$m->set_pitch(2,0);$m->lock(2,1);$m->randomise;is($m->steps->[2],0,'locked zero-semitone pitch is not mistaken for a rest');
$m->lock($_,1)for 0..15;my $all=snapshot($m);$m->{rng}=sub{die 'Unexpected random draw'};
ok(eval{$m->randomise;1},'all-locked pattern draws no random numbers');is_deeply(snapshot($m),$all,'all-locked pattern preserves every property');
$m->lock(1,0);$m->{rng}=sub{.9};$m->randomise;is($m->steps->[1],22,'unlocking allows new melody generation');
for my $bad(-1,16,1.5,'bad',undef,[]) {ok(!eval{$m->lock($bad,1);1},'invalid lock index rejected');}
for my $bad(-1,2,'false',undef,[]) {ok(!eval{$m->lock(0,$bad);1},'invalid lock state rejected');}
my $fresh=MiniSequencer->new(rng=>sub{.9});is_deeply([map{$fresh->lock($_)}0..15],[(0)x16],'locks are not inherited by a fresh session');
# Unlocked generation retains the exact old RNG/anchor policy.
my @values=(.1,.9,.3,.6,.8,.2,.4,.7);my $a=0;my $b=0;
my $new=MiniSequencer->new(rng=>sub{$values[$a++%@values]});
my $old_note=sub{my @scale=(0,3,5,7,10);return $scale[int($values[$b++%@values]*5)]+12*int($values[$b++%@values]*2);};
my @expected;for my $i(0..15){push@expected,$i==0 || int($values[$b++%@values]*5)>0 ? $old_note->() : undef;}
for my $i(4,8,12){$expected[$i]=$old_note->()unless defined$expected[$i];}
is_deeply($new->steps,\@expected,'all-unlocked notes match previous algorithm');is($a,$b,'all-unlocked RNG consumption unchanged');
my $before=snapshot($new);my $draws=0;$new->{rng}=sub{++$draws<5?.9:2};
ok(!eval{$new->randomise;1},'invalid generation surfaced');is_deeply(snapshot($new),$before,'failed generation leaves notes and metadata intact');
my $silent=MiniSequencer->new(rng=>sub{.9});for my $i(0..15){$silent->toggle($i);$silent->lock($i,1);}
$silent->{rng}=sub{die 'Unexpected draw for locked rests'};$silent->randomise;is_deeply($silent->steps,[(undef)x16],'all locked rests remain silent, including anchor beats');
done_testing;
