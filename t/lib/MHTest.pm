package MHTest;
use strict;
use warnings;
use Exporter 'import';
use Digest::SHA qw(sha256_hex);
use File::Find qw(find);
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

our @EXPORT = qw(fixture write_file read_file message run_cli convert check_box);

sub fixture {
    my $root = tempdir('mh2mail-XXXXXXXX', DIR => '/tmp', CLEANUP => 1);
    mkdir "$root/MH" or die $!;
    return ($root, "$root/MH", "$root/out");
}

sub write_file {
    my ($path, $data) = @_;
    open my $fh, '>:raw', $path or die "$path: $!";
    print {$fh} $data or die "$path: $!";
    close $fh or die "$path: $!";
}

sub read_file {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "$path: $!";
    local $/;
    return scalar <$fh>;
}

sub message {
    my ($path, $headers) = @_;
    write_file($path, ($headers // '') . "Subject: test\n\nBody of $path\n");
    utime(1700000000, 1700000000, $path) == 1 or die "$path: $!";
}

sub snapshot {
    my ($src) = @_;
    my %files;
    find({no_chdir => 1, wanted => sub {
        $files{$_} = [sha256_hex(read_file($_)), (stat $_)[9]] if -f $_;
    }}, $src);
    return \%files;
}

# Capture diagnostics separately, with even the default destination under /tmp.
sub run_cli {
    my ($root, @args) = @_;
    my $while_running = ref($args[0]) eq 'CODE' ? shift @args : undef;
    my $before = snapshot("$root/MH");
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        $ENV{HOME} = $root;
        chdir $root or die $!;
        open STDOUT, '>', "$root/stdout" or die $!;
        open STDERR, '>', "$root/stderr" or die $!;
        exec $^X, "$Bin/../mh2mail", @args or die $!;
    }
    $while_running->() if $while_running;
    waitpid($pid, 0) == $pid or die "waitpid: $!";
    my $status = $?;
    is_deeply(snapshot("$root/MH"), $before, 'source checksums and mtimes unchanged');
    return ($status, read_file("$root/stdout"), read_file("$root/stderr"));
}

sub convert {
    my ($root, $dst, @options) = @_;
    my ($status, undef, $err) = run_cli($root, "--target=maildir", @options, "$root/MH", $dst);
    is($status, 0, 'conversion succeeded') or diag $err;
    return $err;
}

# Each expected message gives its source, subdirectory, flags and optional time.
sub check_box {
    my ($box, @expected) = @_;
    for my $dir (qw(tmp new cur)) {
        ok(-d "$box/$dir", "$dir exists");
    }
    my @files = glob("$box/{tmp,new,cur}/*");
    is(scalar @files, scalar @expected, 'exact message count');
    for my $entry (@expected) {
        my ($src, $dir, $flags, $time) = @$entry;
        $time //= 1700000000;
        my ($number) = $src =~ m{(\d+)$};
        my @matches = grep { m{/\Q$dir/$time\E\.\d+_${number}\.[^/]+:2,\Q$flags\E\z} } @files;
        is(scalar @matches, 1, "$dir message $number with flags '$flags'") or next;
        my $path = $matches[0];
        is((stat $path)[2] & 0777, 0600, 'private permissions');
        is((stat $path)[9], $time, 'message timestamp');
        is(read_file($path), read_file($src), 'byte-identical message');
    }
}

1;
