#!/usr/bin/env python3
"""Extract a crafted backup into a temporary staging directory and report
the permissions of its test files.  Used by t/60-security-vulnerabilities.t
to check that restore strips setuid/setgid bits before the later chown."""

import os
import stat
import sys
import tarfile
import tempfile


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: restore-mode-check.py ARCHIVE SITE")
    archive, site = sys.argv[1:3]

    sys.path.insert(0, "/omd/versions/default/lib/python")
    import omd.omd as omd

    staging = tempfile.mkdtemp(prefix=".restore-mode-", dir="/tmp")
    try:
        with tarfile.open(archive, "r:gz") as tar:
            for member in tar:
                if not omd.prepare_backup_member(member, site):
                    continue
                omd.extract_backup_file(tar, member, staging,
                                           "/omd/sites/" + site, "/omd/sites/" + site)
        for name in ("evil-suid", "evil-sgid"):
            path = os.path.join(staging, name)
            print("%s=0o%o" % (name, stat.S_IMODE(os.stat(path).st_mode)))
    finally:
        import shutil
        shutil.rmtree(staging, ignore_errors=True)


if __name__ == "__main__":
    main()
