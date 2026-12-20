#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;

# Build component ZIPs and run the real packager with local URLs.
my $root = abs_path("$FindBin::Bin/..");
my $tmp = tempdir(CLEANUP => 1);
my $tree = "$tmp/Output with spaces/english/ENSEMBLE";
my $dist = 'FREEGEOS/600';
my $box = 'BASEBOX/202';
my $dos = "$tmp/Dos/ENSEMBLE";
my $host = "$tmp/Box/ENSEMBLE";
local $ENV{GEOS_ZIP_URL} = "file://$tmp/Dos.zip";
local $ENV{BASEBOX_ZIP_URL} = "file://$tmp/Box.zip";
local $ENV{BUILD_OPTIONAL_VARIANTS} = 'no';
local $ENV{DELETE_STAGED_ENSEMBLE_DIRS} = 'no';
local $ENV{OUTPUT_DIR} = "$tmp/Output with spaces";
local $ENV{TEMPLATE_DIR} = "$root/templ";

sub put {
    my ($path, $data) = @_;
    make_path(dirname($path));
    open my $f, '>:raw', $path or die "$path: $!";
    print $f $data;
    close $f or die $!;
}

sub read_file {
    open my $f, '<:raw', $_[0] or die "$_[0]: $!";
    return do { local $/; <$f> };
}

sub build_zip {
    my ($success, $name) = @_;
    for my $part ('Dos', 'Box') {
        chdir "$tmp/$part" or die $!;
        unlink "$tmp/$part.zip";
        system('zip', '-qr', "$tmp/$part.zip", 'ENSEMBLE') == 0 or die $!;
    }
    chdir $root or die $!;
    open my $pipe, '-|', "$root/pack-ensemble.sh" or die $!;
    my $log = do { local $/; <$pipe> };
    my $ok = close $pipe;
    ($ok ? 1 : 0) == $success or die "$name: $log";
    print "PASS: $name\n";
}

put("$dos/ENSEMBLE.BAT", "root\r\n");
for (qw(GSETUP.EXE GSETUP.BAT GINST.BAT GACT.BAT BOOT/GFS.IMG
        BOOT/SYSTEM/GEOS.GEO SETUP/ACTIVATE/LOADER.EXE SETUP/ACTIVATE/VERSION.TXT)) {
    put("$dos/$dist/$_", "$_\r\n");
}
put("$dos/$dist/BOOT/NET.INI", "[system]\r\nversionTag = 600\r\n");
for (qw(binl64/basebox binmac/basebox binrpi64/basebox binnt64/basebox.exe
        ensemble-run.cmd ensemble-linux-deps.sh basebox.launch.templ.conf)) {
    put("$host/$box/$_", "$_\n");
}
my $run = 'echo "$BASEBOX_VERSION $0" >selected' . "\n";
put("$host/$box/ensemble-run.sh", $run);
build_zip(1, 'combined ZIP');

for my $file ("$dist/SETUP/ACTIVATE/VERSION.TXT", 'ENSEMBLE.BAT') {
    read_file("$tree/$file") eq read_file("$dos/$file") or die "Modified $file";
}
read_file("$tree/$box/ensemble-run.sh") eq $run or die 'Modified launcher';
for (qw(UPDATE.BAT update.txt SETUP.BAT BASEBOX/ensemble-run.sh.update BASEBOX/basebox.launch.conf)) {
    !-e "$tree/$_" or die "Unexpected $_";
}
my $conf = read_file("$tree/basebox.conf");
delete $ENV{BASEBOX_BUILD};
sub launch {
    my ($expected) = @_;
    unlink "$tree/selected";
    my $ok = system("sh", "$tree/ensemble.sh") == 0;
    if ($expected) {
        $ok && read_file("$tree/selected") eq "$expected/ensemble-run.sh\n" or die "Expected $expected";
    } else {
        !$ok && !-e "$tree/selected" or die 'Invalid selection accepted';
    }
}
launch('202 BASEBOX/202');
put("$tree/BASEBOX/BLD573/ensemble-run.sh", $run);
launch('');
put("$tree/BASEBOX/basebox.launch.conf", "# BASEBOX_VERSION=202\n");
$ENV{BASEBOX_BUILD} = 'BLD573';
launch('202 BASEBOX/BLD573');
put("$tree/UPDATE.BAT", "rem BASEBOX=202\r\n");
launch('');
delete $ENV{BASEBOX_BUILD};
for my $bad ('../202', 'MISSING', 'CON', '202&exit', "202\r\nrem BASEBOX=202") {
    put("$tree/UPDATE.BAT", "rem BASEBOX=$bad\r\n");
    launch('');
}
put("$tree/UPDATE.BAT", "rem BASEBOX=BLD573\r\n");
launch('BLD573 BASEBOX/BLD573');
-e "$tree/UPDATE.BAT" && read_file("$tree/basebox.conf") eq $conf or die 'Host changed user files';
print "PASS: launch selection, overrides and pending requests\n";

put("$dos/UPDATE.BAT", "unexpected");
build_zip(0, 'foreign root file');
unlink "$dos/UPDATE.BAT";
put("$dos/FREEGEOS/BLD1765/BOOT/GFS.IMG", "collision");
build_zip(0, 'multiple PC/GEOS tags');
unlink "$dos/FREEGEOS/BLD1765/BOOT/GFS.IMG";
rmdir "$dos/FREEGEOS/BLD1765/BOOT";
rmdir "$dos/FREEGEOS/BLD1765";
put("$host/BASEBOX/BLD573/ensemble-run.sh", $run);
build_zip(0, 'multiple Basebox tags');
unlink "$host/$box/binmac/basebox";
unlink "$host/BASEBOX/BLD573/ensemble-run.sh";
rmdir "$host/BASEBOX/BLD573";
build_zip(0, 'missing macOS binary');
