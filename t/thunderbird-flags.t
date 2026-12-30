use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MHTest;
use Test::More;

for my $order (qw(V N)) {
    for my $mode (qw(plain-mh sylpheed claws)) {
        subtest "$mode/$order metadata" => sub {
            my ($root, $src, $dst) = fixture();
            mkdir "$src/nested" or die $!;
            message("$src/nested/1", "Replied: yes\n");
            message("$src/nested/,1");
            message("$src/nested/2");
            message("$src/nested/3");
            for my $mark (qw(sylpheed claws)) {
                write_file("$src/.${mark}_mark", pack($order, 2));
                write_file("$src/nested/.${mark}_mark", pack("$order*", 2,
                    1, 1|2|4|32|8192, 2, 8|16, 3, 1));
            }
            my ($status, undef, $err) = run_cli($root, "--mode=$mode", $src, $dst);
            is($status, 0, 'conversion succeeds') or diag $err;
            my $normal = read_file("$dst/mailboxes/nested");
            my $recovered = read_file("$dst/mailboxes/Recovered Deleted.sbd/nested");
            if ($mode eq 'plain-mh') {
                is(scalar(() = $normal =~ /^From - /mg), 3, 'plain MH ignores marks');
                like($normal, qr/^X-Mozilla-Status: 0003$/m, 'plain MH replied/read');
                is(scalar(() = $recovered =~ /^From - /mg), 1, 'comma filename recovered');
            } else {
                is(scalar(() = $normal =~ /^X-Mozilla-Status: 1004$/mg), 2, '1 and ,1 both retained as unread/starred/forwarded');
                like($normal, qr/^X-Mozilla-Status: 0001$/m, 'new and read states independent');
                like($recovered, qr/^X-Mozilla-Status: 0003$/m, 'marked-deleted message recovered with reply state');
                if ($mode eq 'claws') { like($normal, qr/mh2mail-junk/, 'Claws spam preserved'); }
                else { unlike($normal, qr/mh2mail-junk/, 'Sylpheed ignores Claws spam bit'); }
            }
        };
    }
}
done_testing();
