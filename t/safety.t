use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MHTest;
use Test::More;
use Fcntl qw(:flock);
use JSON::PP qw(decode_json encode_json);

subtest 'overlap, existing output and concurrent writer refusal' => sub {
    my ($root, $src, $dst) = fixture();
    message("$src/1");
    for my $dest ($src, "$src/inside", $root, "/") {
        my ($status, undef, $err) = run_cli($root, $src, $dest);
        is($status, 512, 'overlap rejected');
        like($err, qr/overlap/, 'overlap diagnostic');
    }
    mkdir $dst or die $!;
    write_file("$dst/unrelated", 'untouched');
    my ($status) = run_cli($root, $src, $dst);
    is($status, 512, 'unrelated destination refused');
    is(read_file("$dst/unrelated"), 'untouched', 'existing contents preserved');
    open my $lock, '+<', "$dst/.conversion.lock" or die $!;
    flock($lock, LOCK_EX) or die $!;
    my $err;
    ($status, undef, $err) = run_cli($root, $src, $dst);
    is($status, 512, 'concurrent writer refused');
    like($err, qr/another writer/, 'lock diagnostic');
};

for my $target (qw(maildir thunderbird)) {
    subtest "$target source failure and missing retry" => sub {
        my ($root, $src, $dst) = fixture();
        message("$src/1"); message("$src/2");
        my ($status, $out, $err);
        { local $ENV{MH2MAIL_TEST_READ_ERROR} = '1';
          ($status, $out, $err) = run_cli($root, "--target=$target", $src, $dst); }
        is($status, 256, 'source read failure is recoverable');
        like($out, qr/converted=1 skipped=0 failed=1/, 'other message converted');
        like(read_file("$dst/conversion-failures.log"), qr/source read failure/, 'failure reason logged');
        unlink "$src/1" or die $!;
        ($status, undef, $err) = run_cli($root, '--retry', $src, $dst);
        is($status, 256, 'missing retry source stays pending');
        like($err, qr/missing or unsafe source/, 'missing source warning');
        symlink("$src/2", "$src/1") or die $!;
        ($status, undef, $err) = run_cli($root, '--retry', $src, $dst);
        is($status, 512, 'symlink in retry queue rejected before processing');
    };
    subtest "$target disk write failure is fatal" => sub {
        my ($root, $src, $dst) = fixture();
        message("$src/1");
        write_file("$src/1", "Subject: large\n\n" . ('x' x 8192));
        # A file-size limit produces a real destination write/flush failure.
        # Ignore SIGXFSZ in the child so Perl reports EFBIG instead of a signal.
        my $pid = fork(); die $! unless defined $pid;
        if (!$pid) {
            $ENV{HOME} = $root;
            open STDOUT, '>', "$root/stdout" or die $!;
            open STDERR, '>', "$root/stderr" or die $!;
            exec 'bash', '-c', 'trap "" XFSZ; ulimit -f 1; exec perl "$@"',
                'disk-test', "$Bin/../mh2mail", "--target=$target", $src, $dst;
            die $!;
        }
        waitpid($pid, 0);
        # The fixture must exceed the limit without making setup fail.
        # Large state or data writes may fail first; either is a storage error.
        my $status = $?;
        if ($status == 0) {
            fail('file limit caused a fatal storage error');
        } else {
            is($status, 512, 'file limit caused a fatal storage error');
        }
        like(read_file("$root/stderr"), qr/Fatal:/, 'fatal diagnostic');
    };
}

done_testing();
