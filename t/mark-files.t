use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MHTest;
use Test::More;

use constant {
    NEW => 1, UNREAD => 2, MARKED => 4, DELETED => 8,
    REPLIED => 16, FORWARDED => 32, SPAM => 8192,
};

# Conflicting records make choosing the wrong file observable in every mode.
for my $order (qw(V N)) {
    my ($root, $src, $dst) = fixture();
    message("$src/1", "Received: from example.test id ABC; Fri, 01 Jan 2021 00:00:00 +0000\n");
    message("$src/,2", "Replied: yes\n");
    write_file("$src/.sylpheed_mark", pack("$order*", 2,
        1, MARKED | DELETED | REPLIED | FORWARDED | SPAM,
        2, NEW | UNREAD));
    write_file("$src/.claws_mark", pack("$order*", 2,
        1, NEW | UNREAD | FORWARDED,
        2, UNREAD));
    for my $mode (qw(default plain-mh sylpheed claws)) {
        subtest "$mode with pack order $order" => sub {
            my @opts = $mode eq 'default' ? () : ("--mode=$mode");
            my $out = "$dst-$mode";
            like(convert($root, $out, @opts), qr/using source mtime/, 'date fallback warns');
            my %expected = (
                sylpheed => [['cur', 'FPRST'], ['new', '']],
                claws    => [['new', 'P'],     ['cur', '']],
            );
            my ($one, $two) = @{$expected{$mode} // [['cur', 'S'], ['cur', 'RST']]};
            check_box("$out/.MH", ["$src/1", @$one, 1609459200], ["$src/,2", @$two]);
            ok(!-e "$out/.MH/dovecot-keywords", 'no keyword mapping');
        };
    }
}

for my $mode (qw(sylpheed claws)) {
    my $other = $mode eq 'claws' ? 'sylpheed' : 'claws';
    my $record = pack('V3', 2, 1, FORWARDED);
    for my $case (
        ['absent', undef],
        ['empty', ''],
        ['partial version', "\x02"],
        ['unsupported version', pack('V3', 3, 1, FORWARDED)],
        ['partial number', $record . "\x02"],
        ['partial flags', $record . pack('Vv', 2, 1)],
        ['missing record', $record],
    ) {
        my ($name, $data) = @$case;
        subtest "$mode $name" => sub {
            my ($root, $src, $dst) = fixture();
            message("$src/1");
            message("$src/2", "Replied: yes\n");
            write_file("$src/.${other}_mark", pack('V5', 2, 1, MARKED, 2, MARKED));
            write_file("$src/.${mode}_mark", $data) if defined $data;
            my $err = convert($root, $dst, "--mode=$mode");
            my $partial = $name eq 'missing record';
            my $scope = $partial ? 'message' : 'folder';
            like($err, qr/WARN: [^\n]+for this $scope\./, "one $scope warning");
            check_box("$dst/.MH", ["$src/1", 'cur', $partial ? 'PS' : 'S'],
                                  ["$src/2", 'cur', 'RS']);
        };
    }
}
done_testing();
