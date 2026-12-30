use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MHTest;
use Test::More;

# Nested synthetic folders exercise shared header parsing through both the
# plain-MH fallback and mark-record paths. All data stays under /tmp.
for my $mode ('plain-mh', 'claws') {
    subtest $mode => sub {
        my ($root, $src, $dst) = fixture();
        mkdir "$src/nested" or die $!;
        my $folder = "$src/nested";
        message("$folder/1", "Received: for test; Tue, 14 Nov 2023 22:13:20 +0000\n"
            . "Received: for test; Tue, 14 Nov 2023 23:13:20 +0000\nReplied: yes\n");
        write_file("$folder/2", "Subject: CRLF\r\n\r\nReplied: body text\r\n"
            . "Received: for test; Tue, 14 Nov 2023 23:13:20 +0000\r\n");
        utime(1700000000, 1700000000, "$folder/2") == 1 or die $!;
        message("$folder/,3", "Replied: yes\n");
        if ($mode eq 'claws') {
            # A zero-valued record is present and overrides Replied:, while
            # new and read remain independent states on message 2.
            write_file("$src/.claws_mark", pack('V', 2));
            write_file("$folder/.claws_mark", pack('V5', 2, 1, 0, 2, 1));
        }
        convert($root, $dst, "--mode=$mode");
        check_box("$dst/.MH.nested",
            ["$folder/1", 'cur', $mode eq 'claws' ? 'S' : 'RS', 1700003600],
            ["$folder/2", $mode eq 'claws' ? 'new' : 'cur', 'S'],
            ["$folder/,3", 'cur', 'RST']);
        check_box("$dst/.MH");
    };
}

done_testing();
