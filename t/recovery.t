use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MHTest;
use Test::More;
use JSON::PP qw(decode_json encode_json);
use Digest::SHA qw(sha256_hex);

sub pending { return [map { decode_json($_)->{path} } grep { length } split /\n/, read_file("$_[0]/conversion-failures.log")]; }
sub messages {
    my ($dst, $target) = @_;
    return scalar glob_count("$dst/.MH/cur/*") if $target eq 'maildir';
    return scalar(() = read_file("$dst/mailboxes/MH Root") =~ /^From - /mg);
}
sub glob_count { my @files = glob($_[0]); return scalar @files; }

for my $target (qw(maildir thunderbird)) {
    subtest "$target repair cycle" => sub {
        my ($root, $src, $dst) = fixture();
        message("$src/1"); write_file("$src/2", "bad\n"); write_file("$src/3", " bad\n");
        my ($status) = run_cli($root, "--target=$target", $src, $dst);
        is($status, 256, 'initial pass completes with failures');
        is(messages($dst, $target), 1, 'one success');
        my $prefix = $target eq 'thunderbird' ? read_file("$dst/mailboxes/MH Root") : '';
        write_file("$src/2", "Subject: repaired\n\nbody\n");
        ($status) = run_cli($root, '--retry', $src, $dst);
        is($status, 256, 'one failure remains');
        is_deeply(pending($dst), ['3'], 'success removed from queue');
        is(messages($dst, $target), 2, 'one repaired message added');
        if (length $prefix) { is(substr(read_file("$dst/mailboxes/MH Root"), 0, length($prefix)), $prefix, 'original mbox prefix byte-identical'); }
        ($status) = run_cli($root, '--retry', $src, $dst);
        is($status, 256, 'unchanged failure remains');
        is(messages($dst, $target), 2, 'repeat retry does not duplicate');
        write_file("$src/3", '');
        ($status) = run_cli($root, '--retry', $src, $dst);
        is($status, 256, 'zero-byte repair remains pending');
        is_deeply(pending($dst), ['3'], 'zero-byte entry retained');
        write_file("$src/3", 'Subject: empty repair');
        ($status) = run_cli($root, '--retry', $src, $dst);
        is($status, 0, 'all repaired');
        is(messages($dst, $target), 3, 'all successes exactly once');
        is_deeply(pending($dst), [], 'failure queue empty');
        is(decode_json(read_file("$dst/empty-bodies.log"))->{path}, '3', 'empty repair moved to review');
        ($status) = run_cli($root, '--retry', $src, $dst);
        is($status, 0, 'empty queue is no-op');
        is(messages($dst, $target), 3, 'no-op preserves count');
        ($status) = run_cli($root, "--target=$target", $src, $dst);
        is($status, 512, 'fresh run refuses completed export');
    };
    for my $point (qw(before_append before_commit after_commit during_publish after_publish after_retire)) {
        subtest "$target resume at $point" => sub {
            my ($root, $src, $dst) = fixture();
            message("$src/1");
            my $status;
            { local $ENV{MH2MAIL_TEST_FAULT} = $point;
              ($status) = run_cli($root, "--target=$target", $src, $dst); }
            is($status, 86 << 8, 'process interrupted at requested point');
            my $err;
            ($status, undef, $err) = run_cli($root, "--target=$target", $src, $dst);
            is($status, 0, 'full run resumed') or diag $err;
            is(messages($dst, $target), 1, 'exactly one message after recovery');
            ok(!-e "$dst/.conversion/tx", 'journal retired');
        };
    }
    for my $point (qw(before_commit after_commit during_publish after_publish after_retire), ($target eq 'thunderbird' ? ('partial_append', 'after_append') : ())) {
        subtest "$target retry interruption at $point" => sub {
            my ($root, $src, $dst) = fixture();
            message("$src/1"); write_file("$src/2", "bad\n");
            run_cli($root, "--target=$target", $src, $dst);
            message("$src/2");
            my $status;
            { local $ENV{MH2MAIL_TEST_FAULT} = $point;
              ($status) = run_cli($root, '--retry', $src, $dst); }
            is($status, 86 << 8, 'retry interrupted');
            my $err;
            ($status, undef, $err) = run_cli($root, '--retry', $src, $dst);
            is($status, 0, 'retry recovered') or diag $err;
            is(messages($dst, $target), 2, 'no duplicate after retry recovery');
        };
    }
}

subtest 'unsafe queues and external changes are fatal' => sub {
    my ($root, $src, $dst) = fixture();
    message("$src/1"); write_file("$src/2", "bad\n");
    run_cli($root, $src, $dst);
    my $original = read_file("$dst/conversion-failures.log");
    for my $path ('../2', '/tmp/2', '1', 'unknown/2', '2/../2', 'junk') {
        write_file("$dst/conversion-failures.log", encode_json({path=>$path, reason=>'test'}) . "\n");
        my ($status) = run_cli($root, '--retry', $src, $dst);
        is($status, 512, "reject unsafe/uncommitted queue path $path");
        is(messages($dst, 'thunderbird'), 1, 'no output appended');
    }
    write_file("$dst/conversion-failures.log", $original);
    my $mbox = "$dst/mailboxes/MH Root";
    write_file($mbox, read_file($mbox) . 'external change');
    my ($status, undef, $err) = run_cli($root, '--retry', $src, $dst);
    is($status, 512, 'external edit is fatal');
    like($err, qr/external change/, 'explains external change');
};

done_testing();
