use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/..", "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Audio::Wav;
use Storable qw(dclone);
BEGIN {
 $INC{'MIDI/Pitch.pm'}=__FILE__;
 package MIDI::Pitch;sub import {no strict 'refs';*{caller().'::name2freq'}=sub{130.81278265};}
}
use Synth;use Patch;use Voice;use WavExport;use PatchBank;use FMPatchExplorer;use VoiceSample;
my $dir=tempdir(CLEANUP=>1);
my $path="$dir/fictional-export.wav";
sub bytes {open my $f,'<:raw',$_[0] or die $!;local $/;return <$f>;}
sub cache {my $p=shift;return {map{exists $p->{$_}?($_=>$p->{$_}):()}@PatchRenderCache::KEYS};}
sub fixture {
 my $p=Patch->new(name=>'Fictional noise',length=>0.01,decay=>1,voices=>[Voice->new(wave=>'noise',volume_multiplier=>0.1)]);
 return (Synth->new(Patches=>{fixture=>$p}),$p);
}
my $renderer=Synth->can('render_patch_as_middle_c');my $renders=0;
{
 no warnings 'redefine';
 local *Synth::render_patch_as_middle_c=sub{$renders++;$renderer->(@_)};
 for my $perl (1,0) {
  local $ENV{SYNTH_PERL_ONLY}=$perl;
  for my $chord (0,1) {
   my ($s,$p)=fixture();$p->chord($chord);$p->tone_cutoff(900);
   push @{$p->voices},Voice->new(modulators=>[Voice->new(wave=>'noise',volume_multiplier=>0.003)]);
   $s->render_patch_as_middle_c($p);
   ok($s->has_reference_render($p),'completed noise/chord/tone render is certified');
   my $before=cache($p);my $count=$renders;
   srand(778);my $expected=rand();srand(778);
   $s->has_reference_render($p);
   is(rand(),$expected,'cache validation consumes no noise random numbers');
   ok(WavExport->export_patch($path,$s,$p),'noise export succeeds');
   is($renders,$count,'auditioned noise is not rerendered');
   is(substr(bytes($path),44),$before->{rendered_wave},'exact auditioned noise bytes exported');
   is_deeply(cache($p),$before,'cache samples, PCM, root and certificate unchanged');
   WavExport->export_patch($path,$s,$p);is($renders,$count,'repeated exports keep the same noise');
   $s->chord_memory(1);$s->chord_type('Minor');$s->chord_mode('Arpeggio');$s->arpeggio_ms(300);
   $p->name('Renamed');WavExport->export_patch($path,$s,$p);
   is($renders,$count,'playback-only settings and patch name do not stale reference PCM');
  }
 }
 my ($s,$p)=fixture();
 for my $change (
  ['missing cache',sub{}],
  ['voice gain',sub{$p->voices->[0]->volume_multiplier(0.2)}],
  ['voice pan',sub{$p->voices->[0]->pan(0.7)}],
  ['voice waveform',sub{$p->voices->[0]->wave('sine')}],
  ['nested modulator',sub{$p->voices->[0]->modulators([Voice->new(wave=>'noise')])}],
  ['nested modulator parameter',sub{$p->voices->[0]->modulators->[0]->freq_multiplier(2)}],
  ['length',sub{$p->length(0.02)}],
  ['attack',sub{$p->attack(0.001)}],
  ['decay',sub{$p->decay(0.5)}],
  ['tone',sub{$p->tone_cutoff(500)}],
  ['baked chord',sub{$p->chord(1)}],
  ['baked chord type',sub{$p->baked_chord_type('Minor')}],
  ['sample rate',sub{$s->samplerate(22050)}],
  ['missing certificate',sub{delete $p->{rendered_cache}}],
  ['missing PCM',sub{delete $p->{rendered_wave}}],
  ['misaligned PCM',sub{$p->rendered_wave('abc')}],
  ['modified PCM',sub{substr($p->{rendered_wave},0,4,pack('v*',1234,4321))}],
  ['other root frequency',sub{$s->render_patch($p,[440])}],
  ['other baked chord frequency list',sub{$s->render_patch($p,[130.81278265,500])}],
 ) {
  $change->[1]->();ok(!$s->has_reference_render($p),"$change->[0] invalidates cache");
  my $count=$renders;WavExport->export_patch($path,$s,$p);
  is($renders,$count+1,"$change->[0] renders exactly once on export");
  ok($s->has_reference_render($p),"$change->[0] now has a current reference cache");
  is(substr(bytes($path),44),$p->rendered_wave,'newly rendered PCM written exactly');
 }
}

# Values entered by the real GUI are often numeric strings, not numeric SVs.
{
 my ($s,$p)=fixture();
 $p->length('0.01');$p->attack('0.001');$p->tone_cutoff('500');
 $p->voices->[0]->volume_multiplier('0.12');$p->voices->[0]->pan('0.2');
 $s->render_patch_as_middle_c($p);
 ok($s->has_reference_render($p),'numeric entry strings certify on their first render');
 my $pcm=$p->rendered_wave;
 {no warnings 'redefine';local *Synth::render_patch_as_middle_c=sub {die "Must reuse GUI-entered sound\n"};
  ok(WavExport->export_patch($path,$s,$p),'numeric-string settings export without rerender');}
 is(substr(bytes($path),44),$pcm,'GUI numeric entry cache preserves exact noise');
}

# File dependencies include content, not just timestamps and size, including FM WAVs.
my $wav="$dir/fictional-source-café.wav";
sub write_wav {
 my $value=shift;my $w=Audio::Wav->new->write($wav,{bits_sample=>16,sample_rate=>44100,channels=>2});
 $w->write($value,-$value/2) for 1..1000;$w->finish;
}
for my $nested (0,1) {
 write_wav(1000);
 my $file=Voice->new(wave=>'file',file=>$wav);
 my $p=Patch->new(name=>'File dependency',length=>0.01,decay=>1,voices=>[$nested?Voice->new(modulators=>[$file]):$file]);
 my $s=Synth->new(Patches=>{file=>$p});$s->render_patch_as_middle_c($p);
 ok($s->has_reference_render($p),'file-backed render certified');my $previous=$p->rendered_wave;
 my @stat=stat($wav);write_wav(8000);utime($stat[8],$stat[9],$wav);
 is(-s $wav,$stat[7],'replacement source has same size');
 ok(!$s->has_reference_render($p),'same-path/size/time WAV content replacement detected');
 WavExport->export_patch($path,$s,$p);isnt($p->rendered_wave,$previous,'export refreshes changed file dependency');
 my $before=cache($p);unlink($wav) or die $!;
 ok(!$s->has_reference_render($p),'missing dependency invalidates cache');
 ok(!eval{WavExport->export_patch($path,$s,$p);1},'missing sample reports failure');
 is_deeply(cache($p),$before,'missing-sample failure preserves previous cached sound');
}

# Any export failure rolls back the complete cache, including a successful
# provisional refresh followed by a destination/write error.
for my $stale (0,1) {
 for my $failure (qw(create write replace render)) {
  my ($s,$p)=fixture();$s->render_patch_as_middle_c($p);my $before=cache($p);
  $p->tone_cutoff(500) if $stale;
  my $target=$path;
  if ($failure eq 'create') {$target="$dir/no-such-folder/out.wav";}
  if ($failure eq 'replace') {$target="$dir/target-directory";mkdir $target unless -d $target;}
  my $ok;
  {no warnings 'redefine';
   if ($failure eq 'write') {
    local *WavExport::tempfile=sub{
     my ($h,$temp)=File::Temp::tempfile(@_);close $h;open my $read,'<:raw',$temp or die $!;return($read,$temp);
    };
    local $SIG{__WARN__}=sub{};
    $ok=eval{WavExport->export_patch($target,$s,$p);1};
   } elsif ($failure eq 'render') {
    delete $p->{rendered_cache};$before=cache($p);
    local *Synth::render_patch_as_middle_c=sub{$renderer->(@_);$_[1]->rendered_wave('partial');die "Fixture render failed\n"};
    $ok=eval{WavExport->export_patch($target,$s,$p);1};
   } else {$ok=eval{WavExport->export_patch($target,$s,$p);1};}
  }
  ok(!$ok,"$failure failure reported (stale=$stale)");
  is_deeply(cache($p),$before,"$failure failure restores all cache fields (stale=$stale)");
  is_deeply([glob("$dir/.synth-wav-*")],[],'no unfinished temporary export remains');
 }
}
my ($s,$p)=fixture();my $before=cache($p);
ok(!eval{WavExport->export_patch("$dir/no-folder/new.wav",$s,$p);1},'failure with initially uncached patch reported');
is_deeply(cache($p),$before,'initially absent cache fields remain absent');
$s->render_patch_as_middle_c($p);my $manager=FMPatchExplorer->new;
ok(!eval{$manager->set_tone_cutoff($p,700,preview=>sub{$s->render_patch_as_middle_c($p);die "Preview failed\n"});1},'preview rollback path exercised');
ok($s->has_reference_render($p),'Undo transaction failure restores cache certificate with sound');
ok(!eval{VoiceSample->apply(voice=>$p->voices->[0],patch=>$p,synth=>$s,wave=>'sine',render=>sub{$s->render_patch_as_middle_c($p);die "Voice failed\n"});1},'sample-control rollback path exercised');
ok($s->has_reference_render($p),'sample-control failure restores certificate too');
PatchBank->save_file("$dir/bank.json",$s);
unlike(bytes("$dir/bank.json"),qr/rendered_cache|pcm_digest|signature/,'runtime fingerprints are never saved to bank');
done_testing;
