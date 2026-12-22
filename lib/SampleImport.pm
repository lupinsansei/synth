package SampleImport;
use strict;
use warnings;
use Config;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempfile);
use File::Copy qw(copy);
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use VoiceSample;
use SynthSettings;

my $app_dir = abs_path(File::Spec->catdir(dirname(__FILE__), '..'));

# Optional external decoder, never downloaded or bundled by the program.
sub ffmpeg {
    my $class = shift;
    my $name = $^O eq 'MSWin32' ? 'ffmpeg.exe' : 'ffmpeg';
    my @paths;
    if (defined($ENV{SYNTH_FFMPEG}) && length($ENV{SYNTH_FFMPEG})) {
        @paths = ($ENV{SYNTH_FFMPEG});
    } elsif (length(SynthSettings->load->{ffmpeg} // '')) {
        @paths = (SynthSettings->load->{ffmpeg});
    } else {
        push @paths, File::Spec->catfile($app_dir, $name);
        push @paths, map {File::Spec->catfile($_, $name)} grep {length} split /\Q$Config{path_sep}\E/, ($ENV{PATH} // '');
    }
    for my $path (@paths) {
        return File::Spec->rel2abs($path) if -f $path && -x $path;
    }
    die "MP3 import and WAV conversion need FFmpeg. Use Settings to select FFmpeg, set SYNTH_FFMPEG to the full path to ffmpeg.exe, add it to PATH, or place it beside GUI.pl. Matching-rate WAV loading still works without it.\n";
}

sub mp3_to_wav {
    my ($class, %args) = @_;
    return $class->_to_wav('mp3', %args);
}

sub wav_to_wav {
    my ($class, %args) = @_;
    return $class->_to_wav('wav', %args);
}

sub _to_wav {
    my ($class, $format, %args) = @_;
    my ($source, $destination, $synth) = @args{qw(source destination synth)};
    die "Choose a readable $format file\n" unless defined($source) && $source =~ /\.\Q$format\E\z/i && -f $source && -r $source;
    my $channels = $format eq 'wav' ? VoiceSample->details($source)->{channels} : 2;
    die "Choose a new .wav destination\n" unless defined($destination) && $destination =~ /\.wav\z/i;
    die "Choose a new filename; existing files are never overwritten\n" if -e $destination || -l $destination;
    my $decoder = $class->ffmpeg;
    my ($fh, $temporary) = tempfile('synth-import-XXXXXX', SUFFIX=>'.wav', DIR=>dirname($destination), UNLINK=>1);
    close $fh or die "Cannot prepare converted WAV\n";
    my $created = 0;
    my $ok = eval {
        # Explicit executable/list form bypasses the shell, including on Windows.
        # Quiet/no stdin also avoids a hidden console prompt or terminal audio.
        my @command = ($decoder, '-nostdin', '-hide_banner', '-loglevel', 'quiet', '-y',
            '-protocol_whitelist', 'file,pipe', '-f', $format, '-i', File::Spec->rel2abs($source), '-map', '0:a:0', '-vn',
            '-c:a', 'pcm_s16le', '-ar', int($synth->samplerate), '-ac', $channels,
            ($format eq 'wav' ? ('-af', 'aresample=filter_size=64:cutoff=0.95') : ()), '-f', 'wav', $temporary);
        system {$decoder} @command;
        die "FFmpeg could not convert this $format. Check that the file is valid and FFmpeg can run.\n" if $? != 0;
        VoiceSample->validate($temporary, $synth);
        # Atomic exclusive creation protects existing files even if they appeared
        # while conversion ran. Only a file created here can be removed on error.
        sysopen my $output, $destination, O_WRONLY|O_CREAT|O_EXCL, 0600
            or die "Cannot create WAV; choose a writable folder and an unused filename\n";
        $created = 1;
        binmode $output;
        copy($temporary, $output) or die "Cannot write converted WAV\n";
        close $output or die "Cannot finish converted WAV\n";
        1;
    };
    my $error = $@;
    unlink $temporary;
    unless ($ok) { unlink $destination if $created; die $error; }
    return File::Spec->rel2abs($destination);
}
1;
