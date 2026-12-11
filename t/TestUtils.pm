#!/usr/bin/env perl

package TestUtils;

##################################################
# Test Utils
##################################################

use warnings;
use strict;
use utf8;
use Carp;
use Cwd;
use Test::More;
use Data::Dumper;
use LWP::UserAgent;
use HTTP::Cookies::Netscape;
use File::Temp qw/ tempfile /;
use File::Copy qw/ cp /;
use File::Basename;
use Test::Cmd;
use Encode qw/encode_utf8/;

use constant SSL_verify_mode_NONE => 0; # Net::SSLeay::VERIFY_NONE(),

if($> != 0) {
    plan( skip_all => "creating testsites requires root permission" );
}
our $omd_symlink_created = 0;

##################################################
sub has_util {
    my($util) = @_;
    our $utils_cache;
    $utils_cache ||= {};
    return $utils_cache->{$util} if exists $utils_cache->{$util};
    for my $path (split/:/mx, $ENV{'PATH'}) {
        if(-x $path.'/'.$util) {
            $utils_cache->{$util} = 1;
            return(1);
        }
    }
    $utils_cache->{$util} = 0;
    return(0);
}

##################################################
# dont test over a proxy
delete $ENV{'HTTP_PROXY'};
delete $ENV{'HTTPS_PROXY'};
delete $ENV{'FTP_PROXY'};
delete $ENV{'http_proxy'};
delete $ENV{'https_proxy'};
delete $ENV{'ftp_proxy'};


##################################################

=head2 get_omd_bin

  returns path to omd binary

=cut

sub get_omd_bin {
    our $omd_bin;
    return $omd_bin if defined $omd_bin;

    $omd_bin = $ENV{'OMD_BIN'} || '/usr/bin/omd';

    # first check /omd
    if( ! -e '/omd' ) {
        if($omd_bin eq '/usr/bin/omd') {
            BAIL_OUT('Broken installation, got /usr/bin/omd but no /omd')
        } elsif($omd_bin eq 'destdir/opt/omd/versions/default/bin/omd') {
            symlink(getcwd()."/destdir/omd", '/omd');
            $omd_symlink_created = 1;
        } else {
            BAIL_OUT('did not find a valid /omd, please make sure it exists')
        }
    }
    else {
        if(-l '/omd') {
            my $target = readlink('/omd');
            if($omd_bin eq '/usr/bin/omd') {
                if($target ne "/opt/omd" && $target ne "opt/omd") {
                    BAIL_OUT('symlink for /omd already exists but is wrong: should be: /opt/omd but got: '.$target);
                }
            }
            elsif($omd_bin eq 'destdir/opt/omd/versions/default/bin/omd') {
                if($target ne getcwd()."/destdir/omd") {
                    BAIL_OUT('symlink for /omd already exists but is wrong: should be: '.getcwd().'/destdir/omd but got: '.$target);
                }
            }
        } else {
            BAIL_OUT('cannot run tests, /omd has to be a symlink to '.getcwd().'/destdir/omd (or /opt/omd for testing packages) in order to run tests for the source version');
        }
    }

    -x $omd_bin or BAIL_OUT($omd_bin." is required for further tests: $!");

    return $omd_bin;
}

##################################################

=head2 test_command

  execute a test command

  needs test hash
  {
    cmd     => command line to execute
    exit    => expected exit code (set to undef to ignore exit code verification)
    like    => (list of) regular expressions which have to match stdout
    errlike => (list of) regular expressions which have to match stderr, default: empty
    unlike  => (list of) regular expressions which must not match stdout
    sleep   => time to wait after executing the command
    waitfor => wait till regex occurs (max. maxwait seconds)
    maxwait => how long should be waited (default 60sec)
  }

=cut
sub test_command {
    my $test = shift;
    my($rc, $stderr, $err) = ( -1, '', '') ;
    my $return = 1;

    # run the command
    isnt($test->{'cmd'}, undef, "running cmd: ".encode_utf8($test->{'cmd'})) or $return = 0;

    my($prg,$arg) = split(/\s+/, $test->{'cmd'}, 2);
    my $t = Test::Cmd->new(prog => $prg, workdir => '') or die($!);
    $test->{'test_cmd'} = $t;

    # wait for something?
    if(defined $test->{'waitfor'}) {
        my $start   = time();
        my $now     = time();
        my $waitfor = $test->{'waitfor'};
        my $maxwait = defined $test->{'maxwait'} ? $test->{'maxwait'} : 60;
        my $found   = 0;
        local $test->{'exit'}    = undef;
        local $test->{'like'}    = '/.*/';
        local $test->{'errlike'} = '/.*/';
        my $expr = '';
        while($now < $start + $maxwait) {
            alarm(120);
            $expr = $waitfor;
            eval {
                local $SIG{ALRM} = sub { die "timeout on cmd (120s): ".$test->{'cmd'}."\n" };
                $t->run(args => $arg, stdin => $test->{'stdin'});
                $rc = $?>>8;
            };
            if($@) {
                $err = $@;
            }
            alarm(0);

            if($waitfor =~ m/^\!/) {
                $expr =~ s/^\!//mx;
                if($t->stdout !~ m/$expr/mx) {
                    ok(1, "content ".$expr." disappeared after ".($now - $start)."seconds");
                    $found = 1;
                    last;
                }
            }
            elsif(defined $t->stdout &&  $t->stdout =~ m/$waitfor/mx) {
                ok(1, "content ".$expr." found after ".($now - $start)."seconds");
                $found = 1;
                last;
            }
            sleep(1);
            $now = time();
        }
        if(!$found) {
            my $msg = "content ".$expr." did not occur within ".$maxwait." seconds";
            fail($msg);
            _diag_cmd($test);
            bail_out($msg);
        }
    } else {
        alarm(300);
        eval {
            local $SIG{ALRM} = sub { die "timeout on cmd (300s): ".$test->{'cmd'}."\n" };
            $t->run(args => $arg, stdin => $test->{'stdin'});
            $rc = $?>>8;
        };
        if($@) {
            $err = $@;
        }
        alarm(0);
    }
    if($err) {
        $stderr = $err;
    } else {
        $stderr = $t->stderr;
        $stderr = TestUtils::_clean_stderr($stderr);
    }

    # exit code?
    $test->{'exit'} = 0 unless exists $test->{'exit'};
    if(defined $test->{'exit'} and $test->{'exit'} != -1) {
        ok($rc == $test->{'exit'}, "exit code: ".$rc." == ".$test->{'exit'}) or do { _diag_cmd($test); $return = 0 };
    }

    # matches on stdout?
    my $out = $t->stdout;
    if(defined $test->{'like'}) {
        for my $expr (ref $test->{'like'} eq 'ARRAY' ? @{$test->{'like'}} : $test->{'like'} ) {
            _match($out, $expr, "stdout like ".$expr) or do { _diag_cmd($test); $return = 0 };
        }
    }

    # unlike matches on stdout?
    if(defined $test->{'unlike'}) {
        for my $expr (ref $test->{'unlike'} eq 'ARRAY' ? @{$test->{'unlike'}} : $test->{'unlike'} ) {
            _notmatch($out, $expr, "stdout unlike ".$expr) or do { _diag_cmd($test); $return = 0 };
        }
    }

    # matches on stderr?
    $test->{'errlike'} = '/^\s*$/' unless exists $test->{'errlike'};
    if(defined $test->{'errlike'}) {
        for my $expr (ref $test->{'errlike'} eq 'ARRAY' ? @{$test->{'errlike'}} : $test->{'errlike'} ) {
            _match($stderr, $expr, "stderr like ".$expr) or do { _diag_cmd($test); $return = 0 };
        }
    }

    # sleep after the command?
    if(defined $test->{'sleep'}) {
        ok(sleep($test->{'sleep'}), "slept $test->{'sleep'} seconds") or do { $return = 0 };
    }

    # set some values
    $test->{'stdout'} = $t->stdout;
    $test->{'stderr'} = $t->stderr;
    $test->{'exit'}   = $rc;

    $t->cleanup();

    return($return, $rc, $test->{'stdout'}, $test->{'stderr'}) if wantarray;
    return $return;
}

##################################################

=head2 test_plugin_output

  test plugin output for pattern

  needs test hash
  {
    site    => site name
    host    => host name
    service => service description
    like    => (list of) regular expressions which have to match plugin_output or long_plugin_output
    unlike  => (list of) regular expressions which must not match plugin_output or long_plugin_output
    state   => expected state
  }

=cut
sub test_plugin_output {
    my $test = shift;

    ok(1, sprintf("testing plugin output for %s - %s", $test->{'host'}, $test->{'service'}));

    # requires latest Livestatus module
    use lib '/omd/versions/default/share/thruk/lib';
    require Monitoring::Livestatus;
    my $ml = Monitoring::Livestatus->new(
        socket => "/omd/sites/".$test->{'site'}."/tmp/run/live",
    );
    my $res = $ml->selectall_arrayref(sprintf(
        "GET services\nFilter: host_name = %s\nFilter: description = %s\nColumns: state plugin_output long_plugin_output perf_data\n",
        $test->{'host'},
        $test->{'service'},
    ), { Slice => 1 });
    if(ref $res ne 'ARRAY' || scalar @{$res} != 1) {
        fail("no livestatus result");
        diag("test:");
        diag(Dumper($test));
        diag("result:");
        diag(Dumper($res));
        return;
    }
    my $row = $res->[0];

    # status code?
    $test->{'state'} = 0 unless exists $test->{'state'};
    if(defined $test->{'state'}) {
        is($row->{'state'}, $test->{'state'}, "state for ".$test->{'host'}." - ".$test->{'service'}." is: ".$test->{'state'});
    }


    # matches output?
    my $content = $row->{'plugin_output'};
    $content   .= "\n".$row->{'long_plugin_output'} if $row->{'long_plugin_output'};
    require Thruk::Utils::Encode;
    $content = Thruk::Utils::Encode::ensure_utf8($content);
    if(defined $test->{'like'}) {
        for my $expr (ref $test->{'like'} eq 'ARRAY' ? @{$test->{'like'}} : $test->{'like'} ) {
            _match($content, $expr, "plugin_output for ".$test->{'host'}." - ".$test->{'service'}." like ".Thruk::Utils::Encode::encode_utf8($expr));
        }
    }

    # not matching output
    if(defined $test->{'unlike'}) {
        for my $expr (ref $test->{'unlike'} eq 'ARRAY' ? @{$test->{'unlike'}} : $test->{'unlike'} ) {
            _notmatch($content, $expr, "plugin_output for ".$test->{'host'}." - ".$test->{'service'}." unlike ".Thruk::Utils::Encode::encode_utf8($expr));
        }
    }

    # matches perfdata output?
    my $perfdata = $row->{'perf_data'};
    if(defined $test->{'perflike'}) {
        for my $expr (ref $test->{'perflike'} eq 'ARRAY' ? @{$test->{'perflike'}} : $test->{'perflike'} ) {
            _match($perfdata, $expr, "perf_data for ".$test->{'host'}." - ".$test->{'service'}." like ".Thruk::Utils::Encode::encode_utf8($expr));
        }
    }
}

##################################################

=head2 file_contains

  verify contents of a file

  needs test hash
  {
    file    => file to check
    like    => (list of) regular expressions which have to match
    unlike  => (list of) regular expressions which must not match stderr
  }

=cut
sub file_contains {
    my $test    = shift;
    my $failed  = 0;
    my $content = "";

    my @like = ();
    if(defined $test->{'like'}) {
        @like   = ref $test->{'like'}   eq 'ARRAY' ? @{$test->{'like'}}   : $test->{'like'};
    }
    my @unlike = ();
    if(defined $test->{'unlike'}) {
        @unlike = ref $test->{'unlike'} eq 'ARRAY' ? @{$test->{'unlike'}} : $test->{'unlike'};
    }

    ok(-r $test->{'file'}, $test->{'file'}." does exist");

    SKIP: {
        skip 'file missing', (scalar @like + scalar @unlike) unless -r $test->{'file'};

        local $/ = undef;
        open my $fh, $test->{'file'} or die "Couldn't open file ".$test->{'file'}.": $!";
        binmode $fh;
        $content = <$fh>;

        # matches?
        if(defined $test->{'like'}) {
            for my $expr (@like) {
                _match($content, $expr, "content like ".$expr) or $failed++;
            }
        }

        # don't matches
        if(defined $test->{'unlike'}) {
            for my $expr (@unlike) {
                _notmatch($content, $expr, "output unlike ".$expr) or $failed++;
            }
        }
    };

    return 1 unless $failed;
    return 0;
}


##################################################

=head2 create_test_site

  creates a test site and returns the name

=cut
sub create_test_site {
    my($site, $version) = @_;
    $site = "testsite" unless defined $site;
    my $errlike = '/^\s*$/';
    if(scalar @{[glob('/omd/sites/*/.')]} >= 1) {
        $errlike = '/is in use/';
    }
    my $createoptions = "";
    if(is_docker()) {
        $createoptions .= " --no-tmpfs ";
    }
    if($version) {
        $createoptions .= " -f -V ".$version;
    }
    if(test_command({ cmd => TestUtils::get_omd_bin()." create $createoptions $site", errlike => $errlike })) {
        # disable cookie auth for tests
        my $omd_bin = TestUtils::get_omd_bin();
        print `$omd_bin config $site set THRUK_COOKIE_AUTH off`;
        print `$omd_bin config $site set APACHE_MODE own`;
        print `/bin/su - $site -c 'omd reset etc/htpasswd'`;
        restart_system_apache();
        return $site;
    }
    return;
}


##################################################

=head2 create_fake_cookie_login

  creates a fake cookie login

=cut
sub create_fake_cookie_login {
    my $site = $_[0] || "testsite";
    my $sessionid   = 'f9249901f1962ed010c9f29b3bbe3f0cf1097b6fbb75d9638bedf1f5763ecc98_1';
    my $sessiondir  = '/omd/sites/'.$site.'/var/thruk/sessions/';
    my $sessionfile = $sessiondir.'/8c8b7ae4f3d1d10f4dd8e91ea3d891f193f90f16660983408d5d16ce9e39a1ee.SHA-256';
    `mkdir -p $sessiondir`;
    open(my $fh, '>', $sessionfile) or die("cannot write $sessionfile: $!");
    print $fh '{"address":"127.0.0.1","hash":"CBC,2LFXnRyqQy3I7Ie816osSyCK4xDEd2ia5HnqyXrlqvI=\n","username":"omdadmin"}';
    close($fh);
    `chown -R $site: $sessiondir`;
    return($sessionid);
}

##################################################

=head2 set_cookie

    set_cookie($name, $value, $expire)

  Sets cookie. Expire date is in seconds. A value <= 0 will remove the cookie.

=cut
sub set_cookie {
    my($var, $val, $expire) = @_;
    our($cookie_jar, $cookie_file);
    if(!defined $cookie_jar) {
        my $fh;
        ($fh, $cookie_file) = tempfile(TEMPLATE => 'tempXXXXX', UNLINK => 1, TMPDIR => 1);
        unlink($cookie_file);
        $cookie_jar = HTTP::Cookies::Netscape->new(file => $cookie_file);
    }
    $cookie_jar->set_cookie( 0, $var, $val, '/', 'localhost.local', undef, 1, 0, $expire, 1, {});
    $cookie_jar->save();
    return;
}

##################################################

=head2 delete_cookie_store

    delete_cookie_store()

  Removes cookie store from disk.

=cut
sub delete_cookie_store {
    our($cookie_file, $cookie_jar);
    unlink($cookie_file) if $cookie_file;
    undef $cookie_file;
    undef $cookie_jar;
}

##################################################

=head2 remove_test_site

  removes a test site

=cut
sub remove_test_site {
    my($site) = @_;

    # check if there had been errors in the apache log
    my $apache_log = "/omd/sites/".$site."/var/log/apache/error_log";
    if(-e $apache_log) {
        my $errors = `grep "mod_fcgid: stderr:" $apache_log | grep -v dokuwiki/`;
        if($errors) {
            fail("apache log contains errors");
            diag($errors);
        }
    }

    `PATH=/bin:/usr/bin crontab -u $site -r >/dev/null 2>&1`; # remove crontab first, so no new processes get started
    # kill all processes, sometimes checks are still running and prevent us from removing the site
    # sometimes systemd is still running:
    # ps: UID        PID  PPID  C STIME TTY          TIME CMD
    # testsite 28609     1 16 07:49 ?        00:00:00 /usr/lib/systemd/systemd --user
    # testsite 28651 28609  0 07:49 ?        00:00:00 (sd-pam)
    # testsite 28669 28609  0 07:49 ?        00:00:00 [systemctl]
    `if [ \$(ps -fu $site | wc -l) -gt 0 ]; then /usr/bin/pkill -2 -U $site >/dev/null 2>&1; sleep 1; fi`;
    `if [ \$(ps -fu $site | wc -l) -gt 0 ]; then /usr/bin/pkill -9 -U $site >/dev/null 2>&1; sleep 1; fi`;
    `rm -f /omd/sites/$site/tmp/run/*.pid /omd/sites/$site/tmp/run/*/*.pid`; # remove pid files to avoid "removing stale pid file" warning
    my $errlike = is_docker() ? '/(^\s*$|^AH00558: apache2: Could not reliably determine the server\'s fully qualified domain name, using.*$)/' : '/^\s*$/';
    test_command({ cmd => TestUtils::get_omd_bin()." rm $site", stdin => "yes\n", errlike => $errlike  })
        or bail_out("failed to remove test site $site, further tests would see a broken state");;
    return;
}


##################################################

=head2 test_url

  test a url

  needs test hash
  {
    url              => url to request
    auth             => authentication (realm:user:pass)
    code             => expected response code
    like             => (list of) regular expressions which have to match content
    unlike           => (list of) regular expressions which must not match content
    skip_html_lint   => flag to disable the html lint checking
    skip_doctype     => flag to skip the doctype requirements in the html lint
    skip_link_check  => (list of) regular expressions to skip the link checks for
    waitfor          => wait till regex occurs (max maxwait seconds)
    maxwait          => how long should be waited (default 120sec)
    redirect         => request should redirect
    location         => redirect location
  }

=cut
sub test_url {
    my $test = shift;

    my $start = time();
    my $page  = _request($test);

    # wait for something?
    if(defined $test->{'waitfor'}) {
        my $now = time();
        my $waitfor = $test->{'waitfor'};
        my $found   = 0;
        my $maxwait = defined $test->{'maxwait'} ? $test->{'maxwait'} : 30;
        ok(1, "waiting for '$waitfor' on ".$test->{'url'});
        while($now < $start + $maxwait) {
            if($page->{'content'} =~ m/$waitfor/mx) {
                ok(1, "content ".$waitfor." found after ".($now - $start)."seconds");
                $found = 1;
                last;
            }
            sleep(1);
            $now = time();
            $page = _request($test);
        }
        if(!$found) {
            my $msg = "content (".$waitfor.") did not occur within ".$maxwait." seconds";
            carp($msg);
            fail($msg);
            bail_out($msg);
        }
        return $page;
    }

    if(defined $test->{'redirect'}) {
        ok( $page->{'response'}->is_redirect, 'Request '.$test->{'url'}.' should redirect' ) or diag(Dumper($test, $page->{'response'}));
        if(defined $test->{'location'}) {
            if(defined $page->{'response'}->{'_headers'}->{'location'}) {
                _match($page->{'response'}->{'_headers'}->{'location'}, qr/$test->{'location'}/, "Content should redirect: ".$page->{'response'}->{'_headers'}->{'location'}." must match ".$test->{'location'}) or _diag_request($test, $page);;
            } else {
                fail('no redirect header found');
            }
        }
        return $page;
    }

    # response code?
    $test->{'code'} = 200 unless exists $test->{'code'};
    if(defined $test->{'code'}) {
        is($page->{'code'}, $test->{'code'}, "response code for ".$test->{'url'}." is: ".$test->{'code'}) or _diag_request($test, $page);
    }

    # content type?
    if(defined $test->{'content_type'}) {
        is($page->{'content_type'}, $test->{'content_type'}, 'Content-Type is: '.$test->{'content_type'}) or _diag_request($test, $page);
    }

    # matches output?
    if(defined $test->{'like'}) {
        defined $page->{'content'} or _diag_request($test, $page);
        for my $expr (ref $test->{'like'} eq 'ARRAY' ? @{$test->{'like'}} : $test->{'like'} ) {
            _match($page->{'content'}, $expr, "content like ".$expr) or _diag_request($test, $page);
        }
    }

    # not matching output
    if(defined $test->{'unlike'}) {
        for my $expr (ref $test->{'unlike'} eq 'ARRAY' ? @{$test->{'unlike'}} : $test->{'unlike'} ) {
            _notmatch($page->{'content'}, $expr, "content unlike ".$expr) or _diag_request($test, $page);
        }
    }

    # html validity
    SKIP: {
        if($page->{'content_type'} =~ 'text\/html') {
            unless(defined $test->{'skip_html_lint'} && $test->{'skip_html_lint'} == 1) {
                if($page->{'content'} =~ /^\[.*\]$/mx || $page->{'content'} =~ /^\{.*\}$/mx) {
                    skip "no lint check for json data", 2;
                }
                if($ENV{LINTSKIPPATTERN} && $test->{'url'} =~ m|/$ENV{LINTSKIPPATTERN}/|mx) {
                    skip "lint check skipped by LINTSKIPPATTERN: ".$ENV{LINTSKIPPATTERN}, 2;
                }
                if($test->{'url'} =~ m%check_multi|pnp4nagios%mx) {
                    skip "lint check skipped for legacy pages", 2;
                }
                if(!has_util('tidy')) {
                    skip "no tidy installed", 2;
                }
                # HTML::Lint is HTML4-only, so the HTML5 pages always produced
                # "unknown attribute" noise. tidy knows HTML5.
                my $content = $page->{'content'};
                utf8::decode($content) if defined $content;
                if($content && $content =~ m%multi_table%mx) {
                    skip "lint check skipped for check_multi embedded pages", 2;
                }
                my ($errors, $warnings) = tidy_lint($content, $test->{'url'}, $test->{'skip_doctype'});
                is(scalar @{$errors}, 0, "No errors found in HTML (".$test->{'url'}.")");
                is(scalar @{$warnings}, 0, "No warnings found in HTML (".$test->{'url'}.")");
            }
        }
    }

    # check for missing images / css or js
    if($page->{'content_type'} =~ 'text\/html'
       and (!defined $test->{'skip_html_links'} or $test->{'skip_html_links'} == 0)
      ) {
        my $content = $page->{'content'};
        $content =~ s/<\!\-\-.*?\-\->//gsmx;
        my @matches1 = $content =~ m/<(?:[^>]+)\s+(src|href)='(.*?)'/gio;
        my @matches2 = $content =~ m/<(?:[^>]+)\s+(src|href)="(.*?)"/gio;
        my $links_to_check;
        my $x=0;
        for my $match (@matches1, @matches2) {
            $x++;
            next if $x%2==1;
            next if $match =~ m/^http/;
            next if $match =~ m/^\/\//;
            next if $match =~ m/^mailto:/;
            next if $match =~ m/^data:/;
            next if $match =~ m/^#/;
            next if $match =~ m/^javascript:/;
            next if $match =~ m/internal&srv=runtime/;
            next if $match =~ m/this\./;
            next if $match =~ m/onclick/;
            next if $match =~ m/logout/;
            next if $match =~ m/\+url/;
            next if $match eq '';
            if(defined $test->{'skip_link_check'}) {
                my $skip = 0;
                for my $expr (ref $test->{'skip_link_check'} eq 'ARRAY' ? @{$test->{'skip_link_check'}} : $test->{'skip_link_check'} ) {
                    if($skip == 0 and $match =~ m/$expr/) {
                        $skip = 1;
                    }
                }
                next if $skip == 1;
            }
            $links_to_check->{$match} = 1;
        }
        my $errors = 0;
        for my $test_url (keys %{$links_to_check}) {
            $test_url = _get_url($test->{'url'}, $test_url);
            our $already_checked;
            $already_checked = {} unless defined $already_checked;
            next if defined $already_checked->{$test_url};
            #diag("checking link: ".$test_url);
            my $req = _request({url => $test_url, auth => $test->{'auth'}});
            if($req->{'response'}->is_redirect) {
                my $redirects = 0;
                while(my $location = $req->{'response'}->{'_headers'}->{'location'}) {
                    if($location !~ m/^(http|\/)/gmx) { $location = _relative_url($location, $req->{'response'}->base()->as_string()); }
                    $req= _request($location);
                    $redirects++;
                    last if $redirects > 10;
                }
            }
            if($req->{'code'} == 200) {
                $already_checked->{$test_url} = 1;
            } else {
                $errors++;
                diag("got status ".$req->{'code'}." for url: '$test_url'");
                diag(Dumper($req));
                my $tmp_test = { 'url' => $test_url };
                _diag_request($tmp_test, $req);
                bail_out("error in url '$test_url' linked from '".$test->{'url'}."'");
            }
        }
        is( $errors, 0, 'All stylesheets, images and javascript exist' );
    }
    return $page;
}

##################################################

=head2 config

  return config value

=cut
sub config {
    my $key = shift;
    our $config;
    return $config->{$key} if defined $config;

    my $conf_file = "/omd/versions/default/share/omd/distro.info";
    $config = read_config($conf_file);

    return $config->{$key};
}


##################################################

=head2 read_config

  return config from file

=cut
sub read_config {
    my $conf_file = shift;

    my $config = {};
    open(my $fh, '<', $conf_file) or carp("cannot open $conf_file: $!");
    while(<$fh>) {
        my $line = $_;
        chomp($line);
        next if $line =~ m/^\s*(#|$)/;
        next if $line =~ m/^ifeq/;
        next if $line =~ m/^endif/;
        $line =~ s/\s*#.*$//;
        my $append = 0;
        my($key,$value) = split/\s+\+=\s*/,$line,2;
        if(defined $value) {
            $append = 1;
        } else {
            ($key,$value) = split/\s+=\s*/,$line,2;
        }
        $key   =~ s/^\s+//;
        $value =~ s/\s+$// if defined $value;
        if($append) {
            $config->{$key} .= " ".$value;
        } else {
            $config->{$key} = $value;
        }
    }
    close($fh);
    return $config;
}



##################################################

=head2 wait_for_file

  wait for file to appear

=cut
sub wait_for_file {
    my $file    = shift;
    my $timeout = shift || 120;

    my $testfile = glob($file);
    $file = $testfile if defined $testfile;

    my $x = 0;
    if(-e $file) {
        pass("file: $file does already exist");
        return 1;
    }
    while($x < $timeout) {
        if(-e $file) {
            pass("file: $file appeared after $x seconds");
            return 1;
        }
        $x++;
        sleep(1);
    }
    fail("file: ".$file." did not appear within ".$timeout." seconds");
    return 0;
}


##################################################

=head2 wait_for_content

  waits for web page content until timeout

  needs test hash
  {
    url            => url to request
    auth           => authentication (realm:user:pass)
    code           => expected response code
    like           => (list of) regular expressions which have to match content
  }

=cut
sub wait_for_content {
    my $test    = shift;
    my $timeout = shift || 120;

    my $req;
    my $x = 0;
    while ($x < $timeout) {
        $req = _request($test);
        if($req->{'code'} == 200) {
            #diag("code:$req->{code} url:$test->{url} auth:$test->{auth}");
            my $errors=0;
            for my $pattern (@{$test->{'like'}}) {
                if ($req->{'content'}!~/$pattern/) {
                    #diag("errors:$errors pattern:$pattern");
                    $errors++;
                }
            }
            if ($errors == 0) {
                pass(sprintf "content: [ %s ] appeared after $x seconds", join(',',@{$test->{'like'}}));
                return 1;
            }
        } else {
            diag("Error searching for web content:\ncode:$req->{code}\nurl:$test->{url}\nauth:$test->{auth}\ncontent:$req->{content}");
        }
        $x++;
        sleep(1);
    }
    fail(sprintf "content: [ %s ] did not appear within $x seconds", join(',',@{$test->{'like'}}));
    return 0;
}


##################################################

=head2 prepare_obj_config

  prepare test object config

=cut
sub prepare_obj_config {
    my $src  = shift;
    my $dst  = shift;
    my $site = shift;

    my $files = join(" ", (ref $src eq 'ARRAY' ? @{$src} : $src));
    for my $file (`find $files -type f`) {
        chomp($file);
        my $dstfile = $dst;
        if(-d $dst) { $dstfile = $dst.'/'.basename($file); }
        cp($file, $dstfile) or die("copy $file $dstfile failed: $!");
        test_command({ cmd => "/usr/bin/env sed -i $dstfile -e 's/###SITE###/".$site."/' -e 's|###ROOT###|/omd/sites/".$site."|'" }) if defined $site;
    }

    return;
}


##################################################

=head2 bail_out

  bail out from testing with some diag information printed

=cut
sub bail_out {
    my($msg, $test) = @_;

    _diag_cmd($test) if $test;

    my $omd_bin = get_omd_bin();
    for my $site (qw/testsite testsite2 testsite3/) {
        next unless -d "/omd/sites/$site/.";
        diag("%> ps -fu $site");
        diag(`ps -fu $site 2>&1`);
    }

    diag(Carp::longmess("started here"));

    BAIL_OUT($msg);
    return;
}

##################################################

=head2 tidy_lint

  lint html with the tidy tool

=cut
sub tidy_lint {
    my($content, $url, $skip_doc_type) = @_;
    my ($fh, $name) = tempfile(UNLINK => 1);
    print $fh encode_utf8($content);
    close $fh;
    # tidy auto-detects the doctype from the page content. it is HTML5-aware:
    # rc 0 = clean, rc 1 = warnings or errors, rc >= 2 = fatal. it reports
    # nearly everything as "Warning:" severity and reserves "- Error:" for
    # genuinely broken/malformed markup.
    my $out = `tidy -q -utf8 \Q$name\E 2>&1`;
    my @lines = split /\n/, $out;
    # note: /m only, not /mx -- /x strips the space from "- Warning"/"- Error"
    my @tolerated = (
        '<a> attribute "target" lacks value',
        '<button> attribute "name" lacks value',
        '<form> attribute "target" lacks value',
        '<img> attribute "border" not allowed for HTML5',
        '<img> proprietary attribute "fetchpriority"',
        '<td> attribute "abbr" not allowed for HTML5',
        '<td> attribute "align" not allowed for HTML5',
        '<td> attribute "valign" not allowed for HTML5',
        '<td> attribute "width" not allowed for HTML5',
        '<th> attribute "abbr" not allowed for HTML5',
        '<th> attribute "nowrap" not allowed for HTML5',
        'moved <style> tag to <head>',
        'trimming empty <button>',
        'trimming empty <div>',
        'trimming empty <i>',
        'trimming empty <span>',
        'trimming empty <tbody>',
        'trimming empty <label>',
        "blank 'title' element",
    );
    if($skip_doc_type) {
        push @tolerated,
            'inserting implicit <body>',
            "inserting missing 'title' element",
            'missing <!DOCTYPE> declaration';
    }
    my @warnings = grep {
        my $w = $_;
        !grep { $w =~ m/\Q$_\E/ } @tolerated
    } grep /^line .* - Warning/m, @lines;
    my @errors = grep /^line .* - Error/m, @lines;
    if(scalar @errors or scalar @warnings) {
        chomp(my $tidy_version = `tidy -V 2>&1`);
        diag(sprintf("tidy: %s: %d errors, %d warnings (%s)\n", $url, scalar @errors, scalar @warnings, $tidy_version));
        # group by line number
        my $grouped = {};
        for my $issue (sort (@errors, @warnings)) {
            my $line_nr = 0;
            if($issue =~ m/^\s*line\s+(\d+)\s+column/gmx) {
                $line_nr = $1;
            }
            $grouped->{$line_nr} = [] unless defined $grouped->{$line_nr};
            push @{$grouped->{$line_nr}}, $issue;
        }
        for my $line_nr (sort { $a <=> $b } keys %{$grouped}) {
            my $cols = [];
            for my $issue (@{$grouped->{$line_nr}}) {
                if($issue =~ m/^\s*line\s+\d+\s+column\s+(\d+)\s+/gmx) {
                    push @{$cols}, $1;
                }
                diag($issue.":\n");
            }
            _diag_context($content, $line_nr, $cols) if $line_nr > 0;
        }
    }
    return \@errors, \@warnings;
}

##################################################

=head2 _diag_context

  print context around a lint error line

=cut
sub _diag_context {
    my($content, $nr, $cols) = @_;
    my $linenr = 0;
    for my $line (split(/\n/, $content)) {
        $linenr++;
        if($linenr >= $nr-2 && $linenr <= $nr+2) {
            diag(sprintf("% 5d: %s", $linenr, substr($line, 0, 250)));
            if($linenr == $nr && $cols && scalar @{$cols} > 0) {
                @{$cols} = sort @{$cols};
                my $marker = "";
                for my $col (@{$cols}) {
                    next if length($marker) >= $col;
                    $marker .= ($col > (length($marker)+1) ? (" " x ($col - 1 - length($marker))) : "") . "^";
                }
                diag((" "x7).$marker);
            }
        }
    }
    return;
}

##################################################

=head2 _request

  returns a page

  expects a hash
  {
    url     => url to request
    auth    => authentication (realm:user:pass)
  }

=cut
sub _request {
    my $data = shift;

    my $return = {};
    our($fh, $cookie_jar, $cookie_file);

    if(!defined $cookie_jar) {
        ($fh, $cookie_file) = tempfile(TEMPLATE => 'tempXXXXX', UNLINK => 1, TMPDIR => 1);
        unlink($cookie_file);
        $cookie_jar = HTTP::Cookies::Netscape->new(
                                       file     => $cookie_file,
                                       autosave => 1,
                                       );
    }

    $ENV{'PERL_LWP_SSL_VERIFY_HOSTNAME'} = 0;
    my $ua = LWP::UserAgent->new(
        keep_alive   => 1,
        max_redirect => 10,
        timeout      => 60,
        ssl_opts     => {
            verify_hostname => 0,
            SSL_verify_mode => SSL_verify_mode_NONE,
        },
        requests_redirectable => ['GET', 'POST'],
    );
    $ua->timeout(60);
    $ua->env_proxy;
    $ua->cookie_jar($cookie_jar);

    $ua->requests_redirectable([]) if $data->{'redirect'};

    if(defined $data->{'auth'}) {
        $data->{'url'} =~ m/(http|https):\/\/(.*?)(\/|:\d+)/;
        my $netloc = $2;
        my $port   = $3;
        if(defined $port and $port =~ m/^:(\d+)/) { $port = $1; } else { $port = 80; }
        my($realm,$user,$pass) = split(/:/, $data->{'auth'}, 3);
        $ua->credentials($netloc.":".$port, $realm, $user, $pass);
    }

    my $response;
    if(defined $data->{'request'}) {
        $response = $ua->request($data->{'request'});
        $data->{'url'} = $data->{'request'}->uri() unless $data->{'url'};
    } elsif(defined $data->{'post'}) {
        $response = $ua->post($data->{'url'}, $data->{'post'});
    } else {
        $response = $ua->get($data->{'url'});
    }

    $return->{'response'}     = $response;
    $return->{'code'}         = $response->code;
    $return->{'content'}      = $response->decoded_content || $response->content;
    $return->{'content_type'} = $response->header('Content-Type');

    $cookie_jar->extract_cookies($response);
    $cookie_jar->save();

    return($return);
}


##################################################

=head2 _get_url

  returns a absolute url

  expects
  $VAR1 = origin url
  $VAR2 = target link

=cut
sub _get_url {
    my $url  = shift;
    my $link = shift;
    my $newurl;

    # split original url in host, path and file
    if($url =~ m/^(http|https):\/\/([^\/]*)(|\/|:\d+)(.*?)$/) {
        my $host     = $1."://".$2.$3;
        $host        =~ s/\/$//;      # remove last /
        my $fullpath = $4 || '';
        $fullpath    =~ s/\?.*$//;
        $fullpath    =~ s/^\///;
        my($path,$file) = ('', '');
        if($fullpath =~ m/^(.+)\/(.*)$/) {
            $path = $1;
            $file = $2;
        }
        else {
            $file = $fullpath;
        }
        $path =~ s/^\///; # remove first /

        if($link =~ m/^(http|https):\/\//) {
            return $link;
        }
        elsif($link =~ m/^\//) { # absolute link
            return $host.$link;
        }
        elsif($path eq '') {
            return $host."/".$link;
        } else {
            return $host."/".$path."/".$link;
        }
    }
    else {
        bail_out("unknown url scheme in _get_url: '".$url."'");
    }

    return $newurl;
}


##################################################

=head2 _clean_stderr

  remove some know errors from stderr

=cut
sub _clean_stderr {
    my $text = shift || '';
    $text =~ s/[\w\-]+: Could not reliably determine the server's fully qualified domain name, using .*? for ServerName//g;
    $text =~ s/\[[^]]+\] \[warn\] _default_ VirtualHost overlap on port 443, the first has precedence//g;
    $text =~ s/\[warn\] module \w+ is already loaded, skipping//g;
    $text =~ s/Syntax OK//g;
    $text =~ s/no crontab for \w+//g;
    $text =~ s/mysql\w*: Deprecated program name\. It will be removed in a future release.*//g;
    return $text;
}

##################################################

=head2 _diag_cmd

  print diagnostic output for failed commands

=cut
sub _diag_cmd {
    my($test) = @_;
    my $cmd = $test->{'test_cmd'};
    my $stdout = $cmd->stdout // ''; chomp($stdout);
    my $stderr = $cmd->stderr // ''; chomp($stderr);
    diag("\ncmd: '".$test->{'cmd'}."' failed\n");
    diag(sprintf("stdout: %s%s\n", $stdout =~ m/\n.*\n/ ? "\n" : "", $stdout));
    diag(sprintf("stderr: %s%s\n", $stderr =~ m/\n.*\n/ ? "\n" : "", $stderr));

    # check logfiles on apache errors
    if(   $stdout =~ m/Starting dedicated Apache for site (\w+)[\.\ ]*ERROR/
       or $stdout =~ m/500 Internal Server Error/) {
        my $site = $1;
        _tail("apache logs:", "/omd/sites/$site/var/log/apache/error_log") if defined $site;
        _tail_apache_logs();
        _tail("naemon livestatus logs:", "/omd/sites/$site/var/naemon/livestatus.log") if defined $site;
    }
    if($stdout =~ m/startup logfile: (.*)/) {
        _tail($1, $1);
    }
    if($stdout =~ m/HTTP CRITICAL/ && $test->{'cmd'} =~ m/su \- (\w+)\s+/) {
        my $site = $1;
        _tail("apache logs:", "/omd/sites/$site/var/log/apache/error_log") if defined $site;
        _tail_apache_logs();
    }
    if( $stderr =~ m/User '(\w+)' still logged in or running processes/ ) {
        my $site = $1;
        diag("ps: ".`ps -fu $site`) if $site;
    }
    if( $stderr =~ m/while there are processes owned by ([^.]+)./ ) {
        my $site = $1;
        diag("ps: ".`ps -fu $site`) if $site;
    }
    diag(Carp::longmess("started here"));
    diag("\n#################################\n");
    return;
}

##################################################

=head2 _diag_request

  print diagnostic output for failed requests

=cut
sub _diag_request {
    my($test, $page) = @_;

    diag("\n######################################################\n");
    diag("origin:\n");
    diag(Carp::longmess());

    diag("request:\n");
    diag(($page->{'response'} && $page->{'response'}->request) ? $page->{'response'}->request->as_string() : "no request");

    diag("response:\n");
    diag($page->{'response'} ? $page->{'response'}->as_string() : "no response");

    if($page->{'content'} =~ m/\Qsubject=Thruk%20Error%20Report&amp;body=\E(.*?)">/smx) {
        require URI::Escape;
        diag($1);
        my $error = URI::Escape::uri_unescape($1);
        diag($error);
    }

    $test->{'url'} =~ m/localhost\/(\w+)\//;
    my $site = $1;
    return unless defined $site;

    # check logfiles on apache errors
    _tail("apache logs:", "/omd/sites/$site/var/log/apache/error_log");
    _tail_apache_logs();
    _tail("thruk logs:", "/omd/sites/$site/var/log/thruk.log") if $test->{'url'} =~ m/\/thruk\//;

    diag("\n######################################################\n");

    return;
}

##################################################

=head2 _tail

  print tail of fail

=cut
sub _tail {
    my $name = shift;
    my $file = shift;
    return unless defined $file;
    diag($name);
    if(-f $file) {
        diag(`tail -n100 $file`);
    } else {
        diag("cannot read $file: $!");
    }
    return;
}


##################################################

=head2 _tail_apache_logs

  print tail of all apache logs

=cut
sub _tail_apache_logs {
    _tail("global apache logs:", glob('/var/log/apache*/error*log'));
    _tail("global apache logs:", glob('/var/log/httpd*/error*log'));
    return;
}

##################################################

=head2 restart_system_apache

  restart system apache

=cut
sub restart_system_apache {
    my($action) = @_;
    $action = "restart" unless $action;
    my $name = TestUtils::config('APACHE_INIT_NAME');
    my $init = TestUtils::config('INIT_CMD');
    my $cmd  = $init;
    $cmd     =~ s/\Q%(name)s\E/$name/mx;
    $cmd     =~ s/\Q%(action)s\E/$action/mx;
    my $errlike = is_docker() ? '/(^\s*$|^AH00558: apache2: Could not reliably determine the server\'s fully qualified domain name, using.*$)/' : '/^\s*$/';
    TestUtils::test_command({ cmd => $cmd, errlike => $errlike });
}

##################################################

=head2 get_external_ip

  returns the external ip

=cut
sub get_external_ip {
    my $ip      = `ip a | grep inet | grep -v inet6 | grep -v 127.0.0 | grep global | head -n1 | awk '{print \$2}' | awk -F/ '{print \$1}'`;
    chomp($ip);
    ok($ip, "got external ip");
    return($ip);
}

##################################################

=head2 is_docker

  returns true if test runs in a docker container

=cut
sub is_docker {
    `/usr/bin/systemd-detect-virt --container >/dev/null 2>&1`;
    if($? eq 0) {
        return 1;
    }
    if(`grep containers /proc/1/mountinfo 2>/dev/null | grep -c etc/hosts` > 0) {
        return 1;
    }
    return;
}

##################################################

=head2 install_test_checks

  setup test plugins with config

=cut
sub install_test_checks {
    my($site) = @_;

    `install -m 755 t/lib/check_locale.py /omd/sites/$site/local/lib/monitoring-plugins/`;
    `install -m 755 t/lib/test.pl /omd/sites/$site/local/lib/monitoring-plugins/`;
    `install -m 755 t/lib/test_epn.pl /omd/sites/$site/local/lib/monitoring-plugins/`;
    `install -m 755 t/lib/test.sh /omd/sites/$site/local/lib/monitoring-plugins/`;
    `install -m 755 t/lib/test_kill.pl /omd/sites/$site/local/lib/monitoring-plugins/`;
    `install -m 755 t/lib/utf8.pl /omd/sites/$site/local/lib/monitoring-plugins/`;
    `install -m 755 t/lib/utf8.pl /omd/sites/$site/local/lib/monitoring-plugins/`;
    `install -m 755 t/lib/utf8_broken.pl /omd/sites/$site/local/lib/monitoring-plugins/`;
    TestUtils::test_command({ cmd => "/bin/cp t/data/mod-gearman/testcheck.cfg /omd/sites/$site/etc/naemon/conf.d/testcheck.cfg" });

    return
}


##################################################
sub _match {
    my($content, $expr, $msg) = @_;

    if(ref $expr eq 'Regexp' || $expr =~ m/^\//mx) {
        return(like($content, $expr, $msg));
    }

    my $idx = index($content, $expr);
    if($idx == -1) {
        fail($msg);
        diag("content should contain: ".$expr);
        #diag($content);
        #diag("expression:");
        #hexdump($expr);
        #diag("content:");
        #hexdump($content);
        return;
    }

    ok(1, $msg);
    return 1;
}

##################################################
sub _notmatch {
    my($content, $expr, $msg) = @_;

    if(ref $expr eq 'Regexp' || $expr =~ m/^\//mx) {
        return(unlike($content, $expr, $msg));
    }

    my $idx = index($content, $expr);
    if($idx != -1) {
        fail($msg);
        diag("content must not contain: ".$expr);
        diag($content);
        #diag("expression:");
        #hexdump($expr);
        #diag("content:");
        #hexdump($content);
        return;
    }

    ok(1, $msg);
    return(1);
}

##################################################
sub hexdump {
    my($str) = @_;

    my @chunks = split//, $str;
    for my $buffer (@{array_chunk(\@chunks, 16)}) {
        diag(join('', @{$buffer}));
        my $hex = unpack('H*', join('', @{$buffer}));
        diag(sprintf("%-48s  %s\n", $hex =~ s/(..)/$1 /gr, join("", @{$buffer})));
    }
}

##################################################

=head2 array_chunk

  array_chunk($list, $number)

return list of <number> evenly chunked parts

=cut

sub array_chunk {
    my($list, $size) = @_;
    if(scalar @{$list} < $size) {
        return([$list]);
    }
    my $chunks = [];
    while(my @chunk = splice( @{$list}, 0, $size ) ) {
        push @{$chunks}, \@chunk;
    }
    return($chunks);
}

##################################################

END {
    our($cookie_file);
    unlink($cookie_file) if $cookie_file;
    if(defined $omd_symlink_created and $omd_symlink_created == 1) {
        unlink('/omd');
    }
};

1;

__END__
