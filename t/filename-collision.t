use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

my $root = tempdir('mh2mail-XXXXXXXX', DIR => '/tmp', CLEANUP => 1);
my $src = "$root/MH";
my $time = 1700000000;
mkdir $src or die "$src: $!";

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

my @messages = ("Subject: first\n\none\n", "Subject: second\n\ntwo\n");
write_file("$src/1", $messages[0]);
write_file("$src/,1", $messages[1]);
utime($time, $time, "$src/1", "$src/,1") == 2 or die "utime: $!";

# Both names select record 1. Exercise cur/ and new/ with different flags.
for my $case (
    ['sylpheed', 1 << 5, 'cur', 'PS'],
    ['claws', (1 << 13) | (1 << 5) | 3, 'new', 'Pa'],
) {
    my ($mode, $bits, $subdir, $flags) = @$case;
    write_file("$src/.${mode}_mark", pack('V3', 2, 1, $bits));
    my $dst = "$root/$mode";
    is(system($^X, "$Bin/../mh2mail", "--target=maildir", "--mode=$mode", $src, $dst), 0,
       "$mode conversion succeeds");

    my @files = glob("$dst/.MH/$subdir/*");
    is(scalar @files, 2, "$mode keeps both messages");
    is_deeply([sort map { read_file($_) } @files], [sort @messages],
              "$mode preserves both bodies regardless of copy order");
    for my $file (@files) {
        like($file, qr/:2,$flags\z/, "$mode preserves the Maildir flags");
        is((stat $file)[9], $time, "$mode preserves the timestamp");
        is((stat $file)[2] & 0777, 0600, "$mode sets private permissions");
    }
}

is(read_file("$src/1"), $messages[0], 'original numbered message is intact');
is(read_file("$src/,1"), $messages[1], 'original comma-prefixed message is intact');
done_testing();
