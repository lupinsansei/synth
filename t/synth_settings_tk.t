use strict;use warnings;use FindBin;use lib "$FindBin::Bin/..","$FindBin::Bin/../lib";
use Test::More;use File::Temp qw(tempdir);use Tk;use SynthSettings::Tk;
my $dir=tempdir(CLEANUP=>1);local $ENV{APPDATA}=$dir;local $ENV{SYNTH_FFMPEG};delete $ENV{SYNTH_FFMPEG};
is_deeply(SynthSettings->load,{},'fresh settings empty');
my $decoder=eval{SampleImport->ffmpeg};
my $window=MainWindow->new;my $choice;
my $settings=SynthSettings::Tk->new(parent=>$window,choose=>sub{$choice});
my $dialog=$settings->open;$window->update;is($settings->open,$dialog,'reopening raises existing settings dialog');
$settings->{path}='unsaved';$choice=undef;$settings->{browse}->invoke;is($settings->{path},'unsaved','cancel browse preserves entry');
$settings->{save}->invoke;like($settings->{status},qr/Choose/,'invalid executable explained');is_deeply(SynthSettings->load,{},'invalid path not saved');
SKIP: {
 skip 'Optional decoder unavailable',6 unless $decoder;
 $choice=$decoder;$settings->{browse}->invoke;is($settings->{path},$decoder,'Browse fills executable path');
 $settings->{save}->invoke;like($settings->{status},qr/Saved/,'GUI Save succeeds');is(SynthSettings->load->{ffmpeg},$decoder,'path persists outside bank');
 is(SampleImport->ffmpeg,$decoder,'next import uses saved path immediately');
 $dialog->destroy;$settings->open;is($settings->{path},$decoder,'reopened dialog restores saved path');
 $settings->{path}='';$settings->{save}->invoke;is(SynthSettings->load->{ffmpeg},'','blank resets to automatic discovery');
}
$window->destroy;done_testing;
