use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MHTest;
use Test::More;
use JSON::PP qw(decode_json);
use File::Find qw(find);

sub logs { return [map { decode_json($_) } grep { length } split /\n/, read_file($_[0])]; }

for my $target (qw(maildir thunderbird)) {
    subtest "$target validation and line endings" => sub {
        my ($root, $src, $dst) = fixture();
        mkdir "$src/nested" or die $!;
        my %data = (
            1 => '', 2 => "orphan text\n\nbody", 3 => " folded without a field\n",
            4 => "Bad Field: value\n\nbody", 5 => "\nbody",
            6 => "Subject: empty\n\n", 7 => "Subject: EOF without separator",
            8 => "Subject: CRLF\r\n\r\nbody\r\n", 9 => "Subject: classic Mac\r\rbody\r",
            10 => "Subject: whitespace\n\n \t\n", 11 => "Subject: valid\n\nlater message\n",
        );
        write_file("$src/$_", $data{$_}) for keys %data;
        write_file("$src/nested/1", "Subject: nested\n\nbody");
        symlink($src, "$src/cycle") or die $!;
        my ($status, $out, $err) = run_cli($root, "--target=$target", $src, $dst);
        is($status, 256, 'message failures have exit code 1');
        like($out, qr/TOTAL: attempted=12 converted=7 skipped=1 failed=4 empty=2/, 'outcome totals');
        like($err, qr/zero-byte file skipped/, 'empty file warning');
        like($err, qr/skipped symlink/, 'cycle symlink warning');
        is_deeply([sort map { $_->{path} } @{logs("$dst/conversion-failures.log")}], [qw(2 3 4 5)], 'exact failures');
        is_deeply([sort map { $_->{path} } @{logs("$dst/empty-bodies.log")}], [qw(6 7)], 'empty body review only');
        like(read_file("$dst/conversion.log"), qr/\ACommand: .*--target=$target/, 'command is first log line');
        find({no_chdir => 1, wanted => sub {
            is((stat($_))[2] & 0777, -d $_ ? 0700 : 0600, 'private output permissions');
        }}, $dst);
        if ($target eq 'maildir') {
            my @files = glob("$dst/.MH/cur/*");
            is(scalar @files, 6, 'six valid root messages');
            for my $n (6 .. 11) {
                my ($file) = grep { /_${n}\./ } @files;
                ok(defined($file) && read_file($file) eq $data{$n}, "message $n preserved exactly");
            }
        } else {
            my $mbox = read_file("$dst/mailboxes/MH Root");
            is(scalar(() = $mbox =~ /^From - /mg), 6, 'six root mbox records');
            unlike($mbox, qr/\r/, 'CRLF and classic Mac normalized for Thunderbird');
            ok(-f "$dst/mailboxes/nested", 'nested mailbox created');
        }
    };
}

subtest 'mbox framing, flags, huge lines and metadata replacement' => sub {
    my ($root, $src, $dst) = fixture();
    my $body = "From danger\n>From quoted\n>>From twice\nFrom: ordinary\n"
        . ('>' x 131073) . "From long prefix\n"
        . ('x' x 65532) . "\nFrom boundary\nlast without newline";
    write_file("$src/1", "Received: from host id abc; Tue, 14 Nov 2023 22:13:20 +0000\r\n"
        . "Subject: " . ('a' x 131073) . "\r\nX-Mozilla-Status: FFFF\r\n continued\r\n"
        . "X-Mozilla-Status2: FFFFFFFF\r\nX-Mozilla-Keys: custom\r\n another\r\n"
        . "Content-Length: 1\r\n\r\n" . $body);
    write_file("$src/,2", "Subject: deleted\n\nkeep me\n");
    write_file("$src/.claws_mark", pack('V5', 2, 1, 4|16|32|8192, 2, 8));
    my ($status, undef, $err) = run_cli($root, '--mode=claws', $src, $dst);
    is($status, 0, 'Thunderbird is default and conversion succeeds') or diag $err;
    my $mbox = read_file("$dst/mailboxes/MH Root");
    like($mbox, qr/\AFrom - Tue Nov 14 22:13:20 2023\n/, 'locale-independent envelope date');
    like($mbox, qr/^X-Mozilla-Status: 1007$/m, 'combined read, marked, replied, forwarded flags');
    like($mbox, qr/^X-Mozilla-Status2: 00000000$/m, 'status2 reset');
    is(scalar(() = $mbox =~ /^X-Mozilla-Status:/mg), 1, 'one status header');
    like($mbox, qr/^X-Mozilla-Keys:.*custom.*another.*\$Junk mh2mail-junk$/m, 'keywords preserved and junk tagged');
    unlike($mbox, qr/^Content-Length:/mi, 'stale content length removed');
    my (undef, $exported) = split /\n\n/, $mbox, 2;
    $exported =~ s/^>(>*From )/$1/mg;
    is($exported, $body . "\n\n", 'mboxrd escapes exactly once with bounded long-line state');
    my $deleted = read_file("$dst/mailboxes/Recovered Deleted.sbd/MH Root");
    like($deleted, qr/keep me/, 'deleted mail stays visible');
    like($deleted, qr/^X-Mozilla-Status: 0001$/m, 'expunged bit never set');
};

subtest 'folder mapping and empty leaves' => sub {
    my ($root, $src, $dst) = fixture();
    for my $name ('work', 'Foo', 'foo', 'x.sbd', 'x.msf', 'MH Root', 'Recovered Deleted', "caf\xc3\xa9", "invalid\xff", "line\nbreak") {
        mkdir "$src/$name" or die $!;
    }
    mkdir "$src/work/projects" or die $!;
    message("$src/work/projects/1");
    my ($status, undef, $err) = run_cli($root, $src, $dst);
    is($status, 0, 'names converted safely') or diag $err;
    ok(-f "$dst/mailboxes/work" && -z "$dst/mailboxes/work", 'empty parent mbox exists');
    ok(-f "$dst/mailboxes/work.sbd/projects", 'nested .sbd mapping');
    my @records = glob("$dst/.conversion/folders/*.json");
    my %used;
    for my $path (@records) {
        my $rec = decode_json(read_file($path));
        utf8::downgrade($rec->{box}) or die 'invalid byte path';
        ok(!$used{lc($rec->{box})}++, 'case-insensitive mapping is unique');
        ok(-f "$dst/$rec->{box}", 'mapped mailbox exists');
    }
    is(scalar @records, 12, 'every source folder has saved mapping');
};

done_testing();
