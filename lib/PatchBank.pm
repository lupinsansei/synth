package PatchBank;
use strict;
use warnings;
use JSON::PP;
use File::Spec;
use File::Basename qw(dirname);
use File::Temp qw(tempfile);
use Scalar::Util qw(looks_like_number);
use POSIX qw(isfinite);
use ChordMemory qw(chord_intervals);
use FMPatchExplorer;
my $FORMAT='perl-synth-patch-bank';
my $MAX_BYTES=8*1024*1024;
use constant MAX_VOICES => 256;

sub voice_count {
 my ($class,$patches)=@_;
 my @pending=map { @{$_->voices} } values %$patches;
 my $count=0;
 while (my $voice=pop @pending) {
  ++$count;
  push @pending,@{$voice->modulators || []};
 }
 return $count;
}

sub _number {
 my($v,$min,$max,$label)=@_;
 die "Invalid $label" unless defined $v && !ref($v) && looks_like_number($v) && isfinite($v) && $v>=$min && $v<=$max;
 return 0+$v;
}
sub _boolean {
 my($v,$label)=@_;
 die "Invalid $label" if !defined $v || (ref($v) && !JSON::PP::is_bool($v)) || ($v ne '0' && $v ne '1');
 return $v?1:0;
}
sub _keys {
 my($data,$allowed,$label)=@_;die "Expected $label object" unless ref($data) eq 'HASH';
 my %ok=map{$_=>1}@$allowed;die "Unknown $label field" if grep{!$ok{$_}}keys %$data;
}
sub _text {
 my($v,$label)=@_;die "Invalid $label" unless defined $v && !ref($v) && length($v) && length($v)<=1024 && $v !~ /[\x00-\x1f]/;
 return $v;
}
sub _voice {
 my($v,$depth,$count)=@_;die 'Patch has too many/deeply nested voices' if $depth>8 || ++$$count>MAX_VOICES;
 _keys($v,[qw(wave file tuned reverse skip_ms sample_tuning sample_root_note muted freq_multiplier volume_multiplier freq_decay volume_decay delay pan modulators)],'voice');
 my %out;my $wave=$v->{wave}//'sine';die 'Unsupported waveform' unless $wave =~ /\A(?:sine|triangle|noise|file)\z/;$out{wave}=$wave;
 for my $key(qw(freq_multiplier volume_multiplier freq_decay volume_decay delay)) {
  $out{$key}=_number($v->{$key},$key eq 'delay' ? 0 : -1000,1000,$key) if exists $v->{$key};
 }
 $out{pan}=_number($v->{pan},-1,1,'pan') if exists $v->{pan};
 if (exists $v->{skip_ms}) {require Voice; $out{skip_ms}=Voice::validate_sample_skip_ms($v->{skip_ms});}
 if (exists $v->{sample_root_note}) {require Voice; $out{sample_root_note}=Voice::validate_sample_root_note($v->{sample_root_note});}
 $out{sample_tuning}=_boolean($v->{sample_tuning},'sample tuning') if exists $v->{sample_tuning};
 $out{tuned}=_boolean($v->{tuned},'tuned') if exists $v->{tuned};
 $out{muted}=_boolean($v->{muted},'muted') if exists $v->{muted};
 $out{reverse}=_boolean($v->{reverse},'reverse') if exists $v->{reverse};
 if(defined $v->{file} && $v->{file} ne '') {$out{file}=_text($v->{file},'sample path');}
 die 'File voice needs a sample path' if $wave eq 'file' && !length($out{file}//'');
 if(exists $v->{modulators}) {
  die 'Modulators must be an array' unless ref($v->{modulators}) eq 'ARRAY';
  $out{modulators}=[map{_voice($_,$depth+1,$count)}@{$v->{modulators}}];
 }
 return \%out;
}
sub _saved_chord_type {
 my ($name)=@_;
 return 'Major 7th' if defined $name && $name eq 'Fmaj7/C';
 chord_intervals($name);
 return $name;
}
sub _validate {
 my($data)=@_;
 _keys($data,[qw(format version selected_patch synth patches)],'bank');
 die 'Not a synth patch bank' unless ($data->{format}//'') eq $FORMAT;
 die 'Unsupported patch bank version' unless defined $data->{version} && !ref($data->{version}) && $data->{version} eq '1';
 my $patches=$data->{patches};die 'Expected 1..128 patches' unless ref($patches) eq 'HASH' && keys(%$patches)>=1 && keys(%$patches)<=128;
 my %out;my $count=0;
 for my $name(sort keys %$patches) {
  _text($name,'patch name');my $p=$patches->{$name};_keys($p,[qw(name length attack decay chord baked_chord_type tone_cutoff echo_enabled echo_ms echo_level echo_repeats voices)],'patch');
  my %p=(name=>_text($p->{name}//$name,'patch name'));
  for my $key(qw(length attack decay)) {$p{$key}=_number($p->{$key},0,60,$key) if exists $p->{$key};}
  if (exists $p->{baked_chord_type}) {
   $p{baked_chord_type}=_saved_chord_type($p->{baked_chord_type});
  }
  require Echo;
  my %echo=map { exists($p->{$_}) ? ($_=>$p->{$_}) : () } @Echo::KEYS;
  $echo{echo_enabled}=_boolean($echo{echo_enabled},'echo enabled') if exists $echo{echo_enabled};
  my $echo=Echo::validate_settings(%echo);
  @p{@Echo::KEYS}=@{$echo}{@Echo::KEYS};
  if (exists $p->{tone_cutoff}) { require ToneFilter; $p{tone_cutoff}=ToneFilter::validate_cutoff($p->{tone_cutoff}); }
  $p{chord}=_boolean($p->{chord},'baked chord') if exists $p->{chord};
  die 'Patch needs 1..32 voices' unless ref($p->{voices}) eq 'ARRAY' && @{$p->{voices}} && @{$p->{voices}}<=32;
  $p{voices}=[map{_voice($_,0,\$count)}@{$p->{voices}}];$out{$name}=\%p;
 }
 my $settings=$data->{synth}//{};_keys($settings,[qw(samplerate bits channels chord_memory chord_type chord_inversion chord_mode arpeggio_ms)],'synth settings');
 my %settings=(samplerate=>44100,bits=>16,channels=>2,chord_memory=>0,chord_type=>'Major 7th',chord_inversion=>'Root',chord_mode=>'Together',arpeggio_ms=>120);
 $settings{samplerate}=_number($settings->{samplerate},8000,192000,'sample rate') if exists $settings->{samplerate};
 die 'Sample rate must be an integer' unless int($settings{samplerate})==$settings{samplerate};
 # Existing sample2wav packs stereo 16-bit PCM. Reject unsupported formats rather than silently misplaying them.
 die 'Only stereo 16-bit banks are supported' if (exists $settings->{bits} && $settings->{bits}!=16) || (exists $settings->{channels} && $settings->{channels}!=2);
 $settings{chord_memory}=_boolean($settings->{chord_memory},'chord memory') if exists $settings->{chord_memory};
 if(exists $settings->{chord_type}) {$settings{chord_type}=_saved_chord_type($settings->{chord_type});}
 if(exists $settings->{chord_inversion}) {
  die 'Invalid chord inversion' if !defined $settings->{chord_inversion} || ref($settings->{chord_inversion});
  $settings{chord_inversion}=$settings->{chord_inversion};
 }
 chord_intervals($settings{chord_type},$settings{chord_inversion});
 if(exists $settings->{chord_mode}) {die 'Invalid chord playback mode' unless !ref($settings->{chord_mode}) && ($settings->{chord_mode} eq 'Together' || $settings->{chord_mode} eq 'Arpeggio');$settings{chord_mode}=$settings->{chord_mode};}
 if(exists $settings->{arpeggio_ms}) {$settings{arpeggio_ms}=_number($settings->{arpeggio_ms},40,1000,'arpeggio step');die 'Arpeggio step must be an integer' unless int($settings{arpeggio_ms})==$settings{arpeggio_ms};}
 my $selected=$data->{selected_patch}//(sort keys %out)[0];
 die 'Selected patch is missing' unless !ref($selected) && exists $out{$selected};
 return {format=>$FORMAT,version=>1,selected_patch=>$selected,synth=>\%settings,patches=>\%out};
}
sub capture {
 my($class,$synth,%args)=@_;my %patches;my $snapshot=FMPatchExplorer->new;
 for my $name(keys %{$synth->Patches}) {
  my $patch=$synth->Patches->{$name};$patches{$name}={%{$snapshot->snapshot($patch)},name=>$patch->name//$name};
 }
 return _validate({format=>$FORMAT,version=>1,selected_patch=>$args{selected_patch}//(sort keys %patches)[0],patches=>\%patches,
   synth=>{map{$_=>$synth->$_}qw(samplerate bits channels chord_memory chord_type chord_inversion chord_mode arpeggio_ms)}});
}
# Stage a settings-only copy. The caller inserts it only after rendering succeeds.
sub duplicate_name {
 my($class,$synth,$source)=@_;
 die 'Choose an existing patch' unless defined $source && !ref($source) && exists $synth->Patches->{$source};
 my $suffix=' copy';my $number=1;
 while (1) {
  my $tail=$suffix.($number==1?'':" $number");
  my $name=substr($source,0,1024-length($tail)).$tail;
  return $name unless exists $synth->Patches->{$name};
  ++$number;
 }
}
sub prepare_duplicate {
 my($class,$synth,$source,%args)=@_;
 die 'Choose an existing patch' unless defined $source && !ref($source) && exists $synth->Patches->{$source};
 my $name=exists $args{name}?$args{name}:$class->duplicate_name($synth,$source);
 _text($name,'patch name');die 'Give the duplicate a visible name' unless $name =~ /\S/;
 die 'A patch with that name already exists' if exists $synth->Patches->{$name};
 my $doc=$class->capture($synth,selected_patch=>$source);
 $doc->{patches}{$name}={%{$doc->{patches}{$source}},name=>$name};
 $doc=_validate($doc); # Checks the combined patch count, nested depth and 256-voice total.
 die 'Patch bank is too large' if length(JSON::PP->new->utf8->canonical->pretty->encode($doc))>$MAX_BYTES;
 require Patch;
 my %settings=%{$doc->{patches}{$name}};
 $settings{voices}=[map{FMPatchExplorer::_voice($_)}@{$settings{voices}}];
 my $patch=Patch->new(%settings);
 if($args{render}) {$args{render}->($patch);}
 else {$synth->render_patch_as_middle_c($patch);}
 return {name=>$name,patch=>$patch,source=>$source};
}
sub _paths {
 my($doc,$callback)=@_;my $walk;$walk=sub{my $v=shift;$v->{file}=$callback->($v->{file}) if defined $v->{file} && length $v->{file};$walk->($_) for @{$v->{modulators}||[]};};
 for my $p(values %{$doc->{patches}}) {$walk->($_) for @{$p->{voices}};}
}
sub save_file {
 my($class,$path,$synth,%args)=@_;die 'Choose a bank filename' unless defined $path && length $path;
 my $doc=$class->capture($synth,%args);my $dir=File::Spec->rel2abs(dirname($path));
 _paths($doc,sub {
  my $file=shift;
  # File::Spec on Windows handles drive paths; foreign absolute references are preserved for a clear missing-file error.
  return $file if $^O ne 'MSWin32' && $file =~ /^[A-Za-z]:[\\\/]/;
  my $abs=File::Spec->rel2abs($file);my $relative=File::Spec->abs2rel($abs,$dir);$relative =~ s{\\}{/}g;return $relative;
 });
 my $encoded=JSON::PP->new->utf8->canonical->pretty->encode($doc);
 die 'Patch bank is too large' if length($encoded)>$MAX_BYTES;
 my($handle,$temp)=tempfile('.synth-bank-XXXXXX',DIR=>$dir,UNLINK=>0);
 my $ok=eval {
  binmode($handle,':raw') or die "Cannot prepare patch bank: $!";
  print {$handle} $encoded or die "Cannot write patch bank: $!";
  close($handle) or die "Cannot finish patch bank: $!";
  rename($temp,$path) or die "Cannot replace patch bank (original retained): $!";
  1;
 };
 unless($ok) {my $error=$@;close($handle);unlink($temp);die $error;}
 return 1;
}
sub _legacy {
 my($old)=@_;die 'Not an old synth object dump' unless ref($old) eq 'HASH' && ref($old->{Patches}) eq 'HASH';
 die 'Expected 1..128 legacy patches' unless keys(%{$old->{Patches}}) && keys(%{$old->{Patches}})<=128;
 my %patches; my $count=0;
 for my $name(keys %{$old->{Patches}}) {
  my $p=$old->{Patches}{$name};die 'Invalid legacy patch' unless ref($p) eq 'HASH';
  my $copy={map{exists $p->{$_}?($_=>$p->{$_}):()}qw(name length attack decay chord baked_chord_type tone_cutoff echo_enabled echo_ms echo_level echo_repeats voices)};
  my $walk;$walk=sub{
   my($v,$depth)=@_;die 'Legacy voices too deeply nested or numerous' if $depth>8 || ++$count>MAX_VOICES;die 'Invalid legacy voice' unless ref($v) eq 'HASH';
   my $out={map{defined $v->{$_}?($_=>$v->{$_}):()}qw(wave file tuned reverse skip_ms sample_tuning sample_root_note muted freq_multiplier volume_multiplier freq_decay volume_decay delay pan)};
   if ($v->{modulators}) {die 'Invalid legacy modulators' unless ref($v->{modulators}) eq 'ARRAY';$out->{modulators}=[map{$walk->($_,$depth+1)}@{$v->{modulators}}];}return $out;
  };
  die 'Invalid legacy voices' unless ref($copy->{voices}) eq 'ARRAY';$copy->{voices}=[map{$walk->($_,0)}@{$copy->{voices}}];$patches{$name}=$copy;
 }
 return {format=>$FORMAT,version=>1,patches=>\%patches,synth=>{map{exists $old->{$_}?($_=>$old->{$_}):()}qw(samplerate bits channels chord_memory chord_type chord_inversion chord_mode arpeggio_ms)}};
}
sub read_file {
 my($class,$path,%args)=@_;
 open my $fh,'<:raw',$path or die "Cannot open patch bank: $!";
 my $bytes='';my $size=read($fh,$bytes,$MAX_BYTES+1);close $fh;
 die 'Cannot read patch bank' unless defined $size;die 'Patch bank is too large' if $size>$MAX_BYTES;
 my $data;my $imported_legacy=0;
 if($args{legacy}) {
  # Explicit opt-in only. This is the old JSON parser, NOT YAML/eval/Storable thaw.
  require JSON::Syck;$data=JSON::Syck::Load($bytes);$data=_legacy($data);$imported_legacy=1;
 } else {
  $data=eval{JSON::PP->new->utf8->max_depth(64)->decode($bytes)};
  die 'Not valid UTF-8 JSON. Old whole-object dumps may need Import legacy JSON; the current bank was not changed.' if $@;
  if(ref($data) eq 'HASH' && exists $data->{Patches} && !exists $data->{format}) {$data=_legacy($data);$imported_legacy=1;}
 }
 my $doc=_validate($data);my $dir=File::Spec->rel2abs(dirname($path));
 _paths($doc,sub{my $file=shift;return $file if $file =~ /^[A-Za-z]:[\\\/]/;return File::Spec->rel2abs($file,$dir)});
 require Patch;
 my %objects;
 for my $name(keys %{$doc->{patches}}) {
  my %p=%{$doc->{patches}{$name}};$p{voices}=[map{FMPatchExplorer::_voice($_)}@{$p{voices}}];
  $objects{$name}=Patch->new(%p);
 }
 return {patches=>\%objects,settings=>$doc->{synth},selected_patch=>$doc->{selected_patch},imported_legacy=>$imported_legacy};
}
1;
