#!/usr/bin/env perl

use warnings;
use strict;
use Test::More;
use Cwd;
use FindBin;

plan skip_all => 'you need to specify TEST_AUDIT to run this test' unless defined $ENV{'TEST_AUDIT'};

use lib('t');
use TestUtils;

##################################################
# create our test site
my $omd_bin = TestUtils::get_omd_bin();
my $site    = TestUtils::create_test_site() or TestUtils::bail_out("no further testing without site");

# only binaries built from ConSol (and sni) sources are in scope; the rest
# (prometheus, grafana, influxdb, loki, victoria-metrics, ...) are upstream
# and only tracked as TODO
# check_dhcp and check_icmp are C plugins, migrate_pnp_to_nagflux is perl
my @in_scope = qw/
    check_influxdb
    check_prometheus
    check_snclient
    lmd
    lq
    mod_gearman_worker
    nagflux
/;

# ##################################################
# find src folder based on test script location
my $src_folder = Cwd::abs_path($FindBin::Bin.'/..') || Cwd::getcwd();
ok(1, "using src folder: ".$src_folder);

# ##################################################
# use latest golang version from source folder
my @goversions = sort glob("$src_folder/packages/go-*/go-*/VERSION");
my $go = shift @goversions;
BAIL_OUT("no built golang toolchain found (run 'make build' in packages/go-*/ first)") unless $go;
$go =~ s{/VERSION$}{};
ok($go, "using golang version: $go");

my $go_bin = "$go/bin/go";
my $govulncheck = "$go/../govulncheck";
BAIL_OUT("golang toolchain was not built in $go (run 'make build' there)") unless -x $go_bin;
BAIL_OUT("govulncheck was not built in $go/.. (run 'make build' there)") unless -x $govulncheck;

# optionally verify the built version matches the one declared in the Makefile
my $makefile = $go."/../Makefile";
if(-f $makefile) {
    my $make_version = `grep -m1 '^VERSION' $makefile`;
    if($make_version =~ /^VERSION\s*=\s*(\S+)/mx) {
        my $expected_version = $1;
        my $built_version = `head -n1 $go/VERSION`;
        chomp($built_version);
        $built_version =~ s/^go//mx;
        is($built_version, $expected_version, "built golang version matches Makefile VERSION");
    } else {
        diag("No VERSION entry found in $makefile; skipping built-version consistency check");
    }
} else {
    diag("Makefile not found at $makefile; skipping built-version consistency check");
}

`ln -s $go/bin/go /omd/sites/$site/local/bin/go`;
`echo GOROOT=$go >> /omd/sites/$site/etc/environment`;

TestUtils::test_command({
    cmd  => "/bin/su - $site -c 'go version'",
    like => ['/^go version/'],
});

TestUtils::test_command({
    cmd  => "/bin/su - $site -c '$govulncheck -version'",
    like => ['/Scanner: govulncheck/'],
});

##################################################
# scan sources
#my @makefiles = split(/\n/mx, `grep ^GOPKG $src_folder/packages/*/Makefile`);
#ok(scalar @makefiles, "found ".(scalar @makefiles)." Makefiles with GOPKG");
#for my $make (@makefiles) {
#    my($pkg) = split(/:/mx, $make);
#    $pkg =~ s/\/Makefile$//mx;
#    ok($pkg, "scanning: $pkg");
#    my @tarballs = glob("$pkg/*.tgz $pkg/*.tar.gz $pkg/*.tar.xz");
#    ok(scalar @tarballs, "scanning ".(scalar @tarballs)." tarballs in $pkg");
#    for my $tarball (@tarballs) {
#        my $tar_compress = $tarball =~ m/\.xz$/mx ? 'J' : 'z';
#        next if $tarball =~ m/deps\-/;
#        my $has_go_mods = `tar tvf$tar_compress $tarball | grep go.mod`;
#        next unless $has_go_mods;
#        ok(-f $tarball, "found tarball with go.mod: $tarball");
#        TestUtils::test_command({
#            cmd  => "/bin/su - $site -c 'mkdir -p var/tmp/govul && cd var/tmp/govul && tar xf$tar_compress $tarball'",
#        });
#        my($return, $rc, $stdout, $stderr) = TestUtils::test_command({
#            cmd  => "/bin/su - $site -c 'find var/tmp/govul -name go.mod'",
#        });
#        my @gomods = split(/\n/mx, $stdout);
#        ok(scalar @gomods, "found ".(scalar @gomods)." go.mod file(s) in $tarball");
#        for my $gomod (@gomods) {
#            my $folder = $gomod;
#            $folder =~ s/\/go.mod$//mx;
#            next if $folder =~ m/\/vendor\//;
#            next if $folder =~ m/\/.citools\//;
#            ok(-d "/omd/sites/$site/".$folder, "checking go.mod file in $folder");
#            my($return, $rc, $stdout, $stderr) = TestUtils::test_command({
#                cmd     => "/bin/su - $site -c '$govulncheck -mode source -C $folder ./...'",
#                like    => ['/No vulnerabilities found/'],
#                #unlike  => ['/Your code is affected/'],
#                exit    => undef,
#            });
#            #diag($stdout) if($rc != 0 && $stdout);
#            #diag($stderr) if($rc != 0 && $stderr);
#        }
#        `rm -rf var/tmp/govul`;
#    }
#}

##################################################
# check binaries and check plugins
for my $file (glob("/omd/sites/$site/bin/* /omd/sites/$site/lib/monitoring-plugins/*")) {
    next if -d $file;
    my $out = `strings $file | grep -E '^go[0-9]+\.[0-9]+(\.[0-9]+)?\$' | head -n1`;
    next unless $out;

    # compare by the target's name for symlinks (e.g. check_nsc_web -> check_snclient)
    my $basename = readlink($file) || $file;
    $basename =~ s/.*\///mx;

    my $in_scope = 0;
    for my $chk (@in_scope) {
        if($basename eq $chk) {
            $in_scope = 1;
            last;
        }
    }

    diag("TODO: $file") if !$in_scope;
    TODO: {
        local $TODO = "$file not in scope (upstream project)" if !$in_scope;

        ok(1, "checking binary: $file");
        my($return, $rc, $stdout, $stderr) = TestUtils::test_command({
            cmd     => "/bin/su - $site -c '$govulncheck -mode binary $file 2>&1'",
            #like    => ['/No vulnerabilities found|govulncheck: unrecognized binary format/'],
            #unlike  => ['/Your code is affected/'],
            exit    => undef,
        });

        my $scan_output = ($stdout // '') . ($stderr // '');
        if($scan_output !~ /govulncheck: unrecognized binary format/) {
            if($scan_output !~ /\QNo vulnerabilities found\E/m) {
                fail("govulncheck issues found in: $file");
                diag($scan_output) if $scan_output;
            }
            next;
        }

        `cp $file /var/tmp/ && upx -d /var/tmp/$basename 2>&1 && chmod 644 /var/tmp/$basename`;
        ok(-f "/var/tmp/".$basename, "unpacked with upx $file");

        ($return, $rc, $stdout, $stderr) = TestUtils::test_command({
            cmd     => "/bin/su - $site -c '$govulncheck -mode binary /var/tmp/$basename 2>&1'",
            #like    => ['/No vulnerabilities found/'],
            #unlike  => ['/Your code is affected/'],
            exit    => undef,
        });
        my $unpacked_output = ($stdout // '') . ($stderr // '');
        if($unpacked_output !~ /No vulnerabilities found/m) {
            fail("govulncheck issues found in: $file");
            diag($unpacked_output) if $unpacked_output;
        }

        unlink("/var/tmp/".$basename);
    }
}

##################################################
# cleanup test site
TestUtils::remove_test_site($site);

done_testing();
