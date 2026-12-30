use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

my $root = tempdir('mh2mail-XXXXXXXX', DIR => '/tmp', CLEANUP => 1);
my $src = "$root/MH";
mkdir $src or die "$src: $!";
my $message = "Subject: fallback\nReplied: yes\n\nOriginal body\n";
my $time = 1700000000;
open my $input, '>:raw', "$src/1" or die $!;
print {$input} $message or die $!;
close $input or die $!;
utime($time, $time, "$src/1") == 1 or die $!;

sub check_conversion {
    my ($name, @options) = @_;
    my $dst = "$root/$name";
    subtest $name => sub {
        is(system($^X, "$Bin/../mh2mail", "--target=maildir", @options, $src, $dst), 0,
           'conversion succeeds') or return;
        my @files = glob("$dst/.MH/cur/*");
        is(scalar @files, 1, 'one message in cur') or return;
        my $file = $files[0];
        like($file, qr/:2,RS\z/, 'infers replied and seen flags');
        is((stat $file)[9], $time, 'uses the source modification time');
        is((stat $file)[2] & 0777, 0600, 'sets private permissions');
        open my $copy, '<:raw', $file or die "$file: $!";
        local $/;
        is(scalar <$copy>, $message, 'copies the entire message');
    };
}

check_conversion('default-without-marks');

# A valid mark file for another message must still allow fallback for 1.
open my $mark, '>:raw', "$src/.claws_mark" or die $!;
print {$mark} pack('V3', 2, 2, 1) or die $!;
close $mark or die $!;
check_conversion('missing-record', '--mode=claws');

done_testing();
