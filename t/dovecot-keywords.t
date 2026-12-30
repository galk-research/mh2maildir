use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MHTest;
use Test::More;
use Fcntl qw(:flock);
use Time::HiRes qw(sleep time);

use constant SPAM => 1 << 13;

subtest 'keyword update waits for exclusive access to the uidlist' => sub {
    my ($root, $src, $dst) = fixture();
    message("$src/1");
    write_file("$src/.claws_mark", pack('V3', 2, 1, SPAM));
    my $box = "$dst/.MH";
    mkdir $dst or die $!;
    mkdir $box or die $!;
    open my $lock, '+>', "$box/dovecot-uidlist" or die $!;
    flock($lock, LOCK_SH) or die $!;
    my $key = "$box/dovecot-keywords";
    my $while_locked = sub {
        # Wait for mailbox creation before checking for a premature update.
        my $deadline = time() + 5;
        sleep 0.01 while !-d "$box/cur" && time() < $deadline;
        ok(-d "$box/cur", 'converter reached the mailbox');
        sleep 0.1;
        ok(!-e $key, 'no mapping written while a reader holds the lock');
        write_file($key, "0 saved\n");
        flock($lock, LOCK_UN) or die $!;
    };
    my ($status, undef, $err) = run_cli($root, $while_locked, '--target=maildir', '--mode=claws', $src, $dst);
    is($status, 0, 'conversion resumed') or diag $err;
    is(read_file($key), "0 saved\n1 \$Junk\n", 'mapping read after acquiring the lock');
    check_box($box, ["$src/1", 'cur', 'Sb']);
};

subtest 'each nested mailbox has its own keyword mapping' => sub {
    my ($root, $src, $dst) = fixture();
    mkdir $dst or die $!;
    for my $dir ('', '/Fresh', '/Fresh/Reuse', '/Clean') {
        mkdir "$src$dir" or die $! if length $dir;
        message("$src$dir/1");
        # The clean folder has a spam record only for a nonexistent message.
        my $flags = $dir eq '/Clean' ? 0 : SPAM | 4 | 8 | 16 | 32;
        write_file("$src$dir/.claws_mark", pack('V5', 2, 1, $flags, 99, SPAM));
    }
    my $parent = "$dst/.MH";
    my $fresh = "$parent.Fresh";
    my $reuse = "$fresh.Reuse";
    my $clean = "$parent.Clean";
    mkdir $parent or die $!;
    mkdir $reuse or die $!;
    my $key = "$parent/dovecot-keywords";
    my $existing = "$reuse/dovecot-keywords";
    my $mapping = "25 \$jUnK\n8 other\n";
    write_file($existing, $mapping);
    write_file($key, "0 saved\n2 other");
    write_file("$parent/dovecot-uidlist", "unchanged\n");
    my $original = (stat $key)[1];
    my $reused = (stat $existing)[1];

    like(convert($root, $dst, '--mode=claws'), qr/using source mtime/, 'date fallback warns');
    check_box($parent, ["$src/1", 'cur', 'FPRSTb']);
    check_box($fresh, ["$src/Fresh/1", 'cur', 'FPRSTa']);
    check_box($reuse, ["$src/Fresh/Reuse/1", 'cur', 'FPRSTz']);
    check_box($clean, ["$src/Clean/1", 'cur', 'S']);
    is(read_file($key), "0 saved\n2 other\n1 \$Junk\n", 'lowest gap, existing keywords preserved');
    isnt((stat $key)[1], $original, 'mapping replaced instead of edited in place');
    is(read_file("$parent/dovecot-uidlist"), "unchanged\n", 'uidlist preserved');
    is(read_file("$fresh/dovecot-keywords"), "0 \$Junk\n", 'fresh mapping starts at zero');
    is(read_file($existing), $mapping, 'case-insensitive reuse');
    is((stat $existing)[1], $reused, 'existing mapping not rewritten');
    ok(!-e "$clean/dovecot-keywords", 'no mapping without an actual spam message');
    for my $box ($parent, $fresh) {
        is((stat "$box/dovecot-keywords")[2] & 0777, 0600, 'private keyword file');
        is_deeply([glob("$box/dovecot-keywords.tmp.*")], [], 'no leftover temporary files');
    }
};

for my $case (
    ['malformed', "bad line\n", qr/malformed keyword/],
    ['out of range', "26 other\n", qr/outside 0\.\.25/],
    ['conflicting index', "0 \$Junk\n0 other\n", qr/conflicting mappings/],
    ['duplicate keyword', "0 saved\n1 SAVED\n", qr/multiple indices/],
    ['full', join('', map { "$_ keyword$_\n" } 0..25), qr/no free Dovecot keyword/],
) {
    my ($name, $mapping, $reason) = @$case;
    subtest "reject $name mapping before copying" => sub {
        my ($root, $src, $dst) = fixture();
        message("$src/1");
        message("$src/2");
        write_file("$src/.claws_mark", pack('V5', 2, 1, 0, 2, SPAM));
        mkdir $dst or die $!;
        mkdir "$dst/.MH" or die $!;
        my $key = "$dst/.MH/dovecot-keywords";
        write_file($key, $mapping);
        my ($status, undef, $err) = run_cli($root, '--target=maildir', '--mode=claws', $src, $dst);
        ok($status != 0, 'conversion failed');
        like($err, $reason, 'specific diagnostic');
        is(read_file($key), $mapping, 'existing mapping intact');
        check_box("$dst/.MH");
    };
}
done_testing();
