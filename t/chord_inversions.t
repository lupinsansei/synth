use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use ChordMemory qw(chord_names inversion_names chord_intervals chord_frequencies);
is_deeply(chord_intervals('Major','First'),[4,7,12],'major first inversion');
is_deeply(chord_intervals('Major','Second'),[7,12,16],'major second inversion');
is_deeply(chord_intervals('Minor 7th','Third'),[10,12,15,19],'minor seventh third inversion');
is_deeply(chord_intervals('Octave','First'),[12,24],'octave stays strictly ascending');
for my $name (@{chord_names()}) {
 my $root=chord_intervals($name);
 my $names=inversion_names($name);
 is(@$names,scalar @$root,"$name choice count");
 for my $inversion (@$names) {
  my $notes=chord_intervals($name,$inversion);
  is(scalar @$notes,scalar @$root,"$name $inversion tone count");
  is_deeply([sort {$a<=>$b} map{$_%12}@$notes],[sort {$a<=>$b} map{$_%12}@$root],"$name $inversion pitch classes preserved");
  ok(!(grep {$notes->[$_] <= $notes->[$_-1]} 1..$#$notes),"$name $inversion ascending");
  my $freqs=chord_frequencies(440,1,$name,$inversion);
  cmp_ok(abs($freqs->[0]-440*2**($notes->[0]/12)),'<',1e-9,"$name $inversion frequency");
 }
}
for my $bad ('Third','Fourth',-1,[],{}) {
 ok(!eval{chord_intervals('Major',$bad);1},'invalid triad inversion rejected');
}
is_deeply(chord_frequencies(440,0,'Major','Second'),[440],'disabled ignores inversion');
is_deeply(chord_intervals('Major'),[0,4,7],'default preserves old sound');
my $copy=chord_intervals('Major','First');$copy->[0]=999;
is_deeply(chord_intervals('Major','First'),[4,7,12],'inversion result independent');
done_testing;
