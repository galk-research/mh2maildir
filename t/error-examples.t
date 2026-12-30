use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MHTest;
use JSON::PP qw(decode_json);
use Test::More;

my @examples = qw(head-contiuation-error.msg head-malformed.msg head-sep-error.msg);
for my $name (@examples) {
    plan skip_all => 'local test-data examples are not available'
        unless -f "$Bin/../test-data/$name";
}
# Never embed private example contents or print them in failure diagnostics.
for my $target (qw(maildir thunderbird)) {
    for my $mode (qw(plain-mh sylpheed claws)) {
        subtest "$target/$mode" => sub {
            my ($root, $src, $dst) = fixture();
            mkdir "$src/errors" or die $!;
            for my $index (0 .. $#examples) {
                my $path = "$src/errors/" . ($index + 1);
                write_file($path, read_file("$Bin/../test-data/$examples[$index]"));
                utime(1700000000, 1700000000, $path) == 1 or die $!;
            }
            my ($status, $out, $err) = run_cli($root, "--target=$target", "--mode=$mode", $src, $dst);
            is($status, 256, 'completed with one outstanding failure');
            like($err, qr/errors\/3.*zero-byte file skipped/, 'zero-byte example skipped with warning');
            like($out, qr/attempted=3 converted=1 skipped=1 failed=1/, 'shared outcome counts');
            my @failures = map { decode_json($_) } split /\n/, read_file("$dst/conversion-failures.log");
            is_deeply([map { $_->{path} } @failures], ['errors/1'], 'only malformed header is queued');
            is(read_file("$dst/empty-bodies.log"), '', 'no empty-body review entries');
            like(read_file("$dst/conversion.log"), qr/zero-byte file skipped/, 'warning recorded in general log');
            if ($target eq 'maildir') {
                my @files = glob("$dst/.MH.errors/{tmp,new,cur}/*");
                is(scalar @files, 1, 'only the structurally valid example was published');
                ok(read_file($files[0]) eq read_file("$src/errors/2"), 'accepted bytes unchanged') if @files;
            } else {
                my $mbox = read_file("$dst/mailboxes/errors");
                is(scalar(() = $mbox =~ /^From - /mg), 1, 'one mbox message');
            }
        };
    }
}
done_testing();
