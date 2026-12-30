use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MHTest;
use Test::More;

my ($root, $src, $dst) = fixture();
my ($status, $help, $err) = run_cli($root, '--help');
is($status, 0, 'help succeeds');
is($err, '', 'no help errors');
for my $text ('plain-mh', 'sylpheed', 'claws', 'thunderbird', 'maildir', '--retry', 'Dovecot', '$Junk', 'Examples') {
    like($help, qr/\Q$text\E/, "help includes $text");
}
ok(!-e "$root/Maildir", 'help creates no default destination');

for my $case (
    ['missing source', qr/Usage/i],
    ['missing destination', qr/Usage/i, $src],
    ['unknown target', qr/Unknown target/i, '--target=bogus', $src, $dst],
    ['missing directory', qr/doesn.t exist/i, "$root/absent", $dst],
    ['unknown option', qr/Unknown option/i, '--bogus', $src, $dst],
    ['unknown mode', qr/Unknown mode/i, '--mode=bogus', $src, $dst],
    ['missing mode value', qr/requires an argument/i, '--mode'],
    ['extra argument', qr/Usage/i, $src, $dst, 'extra'],
) {
    my ($name, $pattern, @args) = @$case;
    my ($exit, undef, $diagnostic) = run_cli($root, @args);
    ok($exit != 0 && !($exit & 127), "$name exits with an error");
    like($diagnostic, $pattern, "$name diagnostic");
    ok(!-e $dst && !-e "$root/Maildir", "$name creates no destination");
}
done_testing();
