#!/usr/bin/perl

use warnings;
use strict;
use Test::More;

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
    use FindBin;
    use lib "$FindBin::Bin/lib/lib/perl5";
}

my $omd_bin       = TestUtils::get_omd_bin();
my $is_docker     = TestUtils::is_docker();
my $createoptions = $is_docker ? " --no-tmpfs " : "";
my $site          = "restoreharden";
my $target        = "restoreharden2";

for my $s ($site, $target) {
    system("$omd_bin rm --force $s >/dev/null 2>&1");
}

TestUtils::test_command({ cmd => "$omd_bin create $createoptions $site", errlike => '/^.*$/' })
    or TestUtils::bail_out("Cannot create test site $site");
my $sitedir = "/omd/sites/$site";

sub make_backup {
    my ($path) = @_;
    unlink($path);
    system("$omd_bin stop $site >/dev/null 2>&1");
    return system("$omd_bin backup $site $path >/dev/null 2>&1") == 0;
}

sub inject {
    my ($src, $dst, $kind, $extra) = @_;
    my $helper = "$FindBin::Bin/data/omd/craft-restore-backup.py";
    my @args = ("/usr/bin/python3", $helper, $src, $dst, $site, $kind);
    push(@args, $extra) if defined $extra;
    unlink($dst);
    return system(@args) == 0;
}

sub create_target {
    system("$omd_bin rm --force $target >/dev/null 2>&1");
    return 0 if system("$omd_bin create $createoptions $target >/dev/null 2>&1") != 0;
    my $marker = "/omd/sites/$target/keep-marker.txt";
    open(my $fh, ">", $marker) or return 0;
    print $fh "keep-me\n";
    close($fh);
    system("chown $target:$target $marker");
    return 1;
}

sub restore_target {
    my ($archive) = @_;
    my $out = `$omd_bin -f restore --reuse $target $archive 2>&1`;
    return ($? >> 8, $out);
}

my $base = "/tmp/restore61_base_$$.tar.gz";
ok(make_backup($base), "created base backup");

# Special files must be rejected before the existing site is replaced.
{
    ok(create_target(), "created restore target");
    for my $kind (qw(char fifo)) {
        my $bad = "/tmp/restore61_${kind}_$$.tar.gz";
        ok(inject($base, $bad, $kind), "crafted $kind archive");
        my ($rc, $out) = restore_target($bad);
        ok($rc != 0, "$kind archive is rejected");
        like($out, qr/Unsupported special file in backup/, "$kind error is reported");
        ok(-f "/omd/sites/$target/keep-marker.txt", "existing site survives rejected $kind restore");
        unlink($bad);
    }
}

# A path traversal member must be rejected during preflight.
{
    my $bad = "/tmp/restore61_traversal_$$.tar.gz";
    ok(inject($base, $bad, "traversal"), "crafted traversal archive");
    my ($rc, $out) = restore_target($bad);
    ok($rc != 0, "traversal archive is rejected");
    like($out, qr/Invalid path in backup/, "traversal error is reported");
    ok(-f "/omd/sites/$target/keep-marker.txt", "existing site survives rejected traversal restore");
    ok(!-e "/tmp/evil-traversal", "no file was written outside the site");
    unlink($bad);
}

# Custom external symlinks are allowed with a warning, but the target is not
# written through.
{
    my $victim = "/tmp/restore61_victim_$$";
    system("mkdir -p $victim");
    open(my $fh, ">", "$victim/sentinel.txt") or die "cannot create victim sentinel: $!";
    print $fh "do-not-touch\n";
    close($fh);
    system("chown root:root $victim/sentinel.txt");

    my $bad = "/tmp/restore61_symlink_$$.tar.gz";
    ok(inject($base, $bad, "symlink", $victim), "crafted external symlink archive");
    my ($rc, $out) = restore_target($bad);
    ok($rc == 0, "custom external symlink does not abort restore");
    like($out, qr/WARNING: Backup symlink target outside OMD roots/, "external symlink warning is reported");
    ok(-f "$victim/sentinel.txt", "external symlink target remains untouched");
    ok(-l "/omd/sites/$target/local/evil-link", "custom symlink is restored");
    unlink($bad);
    system("rm -rf $victim");
}

# A file below an external symlink must be rejected during preflight, before
# the existing site is removed.
{
    my $victim = "/tmp/restore61_write_victim_$$";
    system("mkdir -p $victim");
    my $bad = "/tmp/restore61_symlink_write_$$.tar.gz";
    ok(create_target(), "created restore target for write-through test");
    ok(inject($base, $bad, "symlink-write", $victim), "crafted symlink plus file below it");
    my ($rc, $out) = restore_target($bad);
    ok($rc != 0, "file below external symlink is rejected");
    like($out, qr/Backup path escapes site directory/, "write-through error is reported");
    ok(-f "/omd/sites/$target/keep-marker.txt", "existing site survives rejected write-through restore");
    ok(!-e "$victim/pwn", "no file was written below the external symlink");
    unlink($bad);
    system("rm -rf $victim");
}

system("$omd_bin rm --force $target >/dev/null 2>&1");
system("$omd_bin rm --force $site >/dev/null 2>&1");
unlink($base);
done_testing();
