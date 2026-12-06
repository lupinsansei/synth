package SynthSettings;
use strict;
use warnings;
use JSON::PP;
use File::Spec;
use File::Temp qw(tempfile);
use File::Basename qw(dirname);
sub path {
 my $dir=$ENV{APPDATA} || $ENV{HOME};
 die "No local settings folder available\n" unless defined($dir) && -d $dir;
 return File::Spec->catfile($dir,'perl-synth-settings.json');
}
sub load {
 my $path=eval{path()};return {} unless $path && -f $path;
 open my $f,'<:raw',$path or return {};local $/;my $s=eval{decode_json(<$f>)};close $f;
 return {} unless ref($s) eq 'HASH' && defined($s->{ffmpeg}) && !ref($s->{ffmpeg});
 return {ffmpeg=>$s->{ffmpeg}};
}
sub save {
 my($class,$value)=@_;$value='' unless defined $value;
 die "Choose the FFmpeg executable, not its folder\n" if length($value) && !(-f $value && -x $value);
 my $path=path();my($f,$tmp)=tempfile('synth-settings-XXXXXX',DIR=>dirname($path),UNLINK=>1);
 binmode $f;print {$f} JSON::PP->new->utf8->encode({ffmpeg=>$value}) or die "Cannot write settings\n";
 close $f or die "Cannot finish settings\n";
 rename $tmp,$path or die "Cannot replace settings; previous settings retained\n";
 return 1;
}
1;
