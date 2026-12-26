use strict;use warnings;use Test::More;use FindBin;use lib "$FindBin::Bin/../lib";use MiniSequencer;use Storable qw(dclone);
sub snap {my$m=shift;return dclone({map{$_=>$m->{$_}}grep{$_ ne 'rng'}keys%$m});}
my$m=MiniSequencer->new(rng=>sub{.9});$m->lock(1,1);$m->accent(1,1);$m->toggle(3);
my$melody=dclone({map{$_=>$m->{$_}}qw(steps accents muted_notes locks scale)});
$m->{rng}=sub{.99};is_deeply($m->randomise_drums,[1,(0)x15],'sparse generation retains a downbeat');
$m->{rng}=sub{0};is_deeply($m->randomise_drums,[map{$_%2==0?1:0}0..15],'at most one offbeat per beat with dense RNG');
is_deeply({map{$_=>$m->{$_}}qw(steps accents muted_notes locks scale)},$melody,'drums alone preserve entire melody and locks');
my$seed=271; $m->{rng}=sub{$seed=($seed*48271)%2147483647;return $seed/2147483647;};my($strong,$off)=(0,0);
for(1..100){my$hits=$m->randomise_drums;is(@$hits,16,'sixteen editable drum steps');ok(!grep($_!=0&&$_!=1,@$hits),'binary hits only');ok($hits->[0],'short four-step loop always has downbeat');
 for my$i(0..15){if($i%4==0){$strong+=$hits->[$i];}else{$off+=$hits->[$i];}}
 for my$beat(0..3){my$n=0;$n+=$hits->[$beat*4+$_]for 1..3;ok($n<=1,'offbeats are occasional, not a continuous roll');}}
cmp_ok($strong/400,'>',.7,'quarter-note hits strongly biased');cmp_ok($off/1200,'>',.03,'offbeats do occur');cmp_ok($off/1200,'<',.3,'offbeats remain less frequent');
my$before=snap($m);my$n=0;$m->{rng}=sub{die 'Synthetic RNG failure' if++$n==3;return .2;};ok(!eval{$m->randomise_drums;1},'bad drum generation surfaced');is_deeply(snap($m),$before,'failed generation leaves both tracks intact');
$m->{rng}=sub{0};my$kick=[map{$m->kick_step($_)}0..15];$m->randomise;is_deeply([map{$m->kick_step($_)}0..15],$kick,'old melody randomise still preserves drums');
$m->set_pitch(1,17);$m->lock(1,1);$m->accent(1,1);$m->randomise_both;is($m->steps->[1],17,'combined action retains locked pitch');is($m->accent(1),1,'combined action retains locked accent');
$before=snap($m);{no warnings 'redefine';local*MiniSequencer::randomise_drums=sub{die 'Synthetic second-track failure'};ok(!eval{$m->randomise_both;1},'combined second-track failure surfaced');}is_deeply(snap($m),$before,'combined failure restores both tracks atomically');
$m->lock($_,1)for 0..15;my$all=$m->steps;$m->{rng}=sub{.99};$m->randomise_both;is_deeply($m->steps,$all,'all melody locks honoured while drums change');
my$old=$m->kick_step(2);$m->kick_step(2,!$old);is($m->kick_step(2),1-$old,'generated hits remain manually editable');$m->reset_kick;is_deeply([map{$m->kick_step($_)}0..15],[map{$_%4==0?1:0}0..15],'existing reset remains available');done_testing;
