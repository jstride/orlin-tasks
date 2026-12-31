"""Run a pinned, disposable Baïkal or Nextcloud release on IPv4 loopback."""

import hashlib
import os
from pathlib import Path
import re
import secrets
import sqlite3
import subprocess
import sys
import tarfile
import tempfile
import threading
import zipfile


RELEASES = {
    "baikal": ("0.13.1", "c24875733394dcf4f2f95bb18dac0e9eacc4392082e1960f08122c18304ccd56"),
    "nextcloud": ("33.0.12", "27e964f4d2b0e709cb377a65e0a9ee375e03fb96752215a5931aa6bc318b1e51"),
}


def baikal(root, password):
    app = root / "baikal"
    db = app / "Specific/db/db.sqlite"
    (app / "config/baikal.yaml").write_text(f"""system:
    configured_version: '{RELEASES["baikal"][0]}'
    timezone: UTC
    cal_enabled: true
    card_enabled: false
    dav_auth_type: Digest
    auth_realm: BaikalDAV
    admin_passwordhash: '{secrets.token_hex(32)}'
    base_uri: /
database:
    backend: sqlite
    sqlite_file: {db}
""")
    with sqlite3.connect(db) as conn:
        conn.executescript((app / "Core/Resources/Db/SQLite/db.sql").read_text())
        # Baïkal's Digest backend stores HA1 for its configured authentication realm.
        ha1 = hashlib.md5(f"orlin_test:BaikalDAV:{password}".encode()).hexdigest()
        conn.execute("INSERT INTO users(username,digesta1) VALUES ('orlin_test',?)", (ha1,))
        conn.executescript("""
            INSERT INTO principals(uri,displayname) VALUES
                ('principals/orlin_test','orlin_test'), ('principals/owner','owner');
            INSERT INTO calendars(id,components) VALUES (1,'VTODO'), (2,'VTODO');
            INSERT INTO calendarinstances(calendarid,principaluri,access,uri,displayname)
                VALUES (1,'principals/orlin_test',1,'first','first'),
                       (2,'principals/owner',1,'second','second'),
                       (2,'principals/orlin_test',3,'second','second');
        """)

    def set_access(read_only):
        with sqlite3.connect(db) as conn:
            conn.execute("""UPDATE calendarinstances SET access=?
                WHERE calendarid=2 AND principaluri='principals/orlin_test'""",
                         (2 if read_only else 3,))

    return app / "html", "dav.php", set_access


def nextcloud(root, password, php, env):
    app = root / "nextcloud"
    (app / "config/test.config.php").write_text("""<?php
$CONFIG = [
    'appstoreenabled' => false, 'updatechecker' => false,
    'has_internet_connection' => false, 'trusted_domains' => ['127.0.0.1'],
    'skeletondirectory' => '', 'templatedirectory' => '', 'overwriteprotocol' => 'https'
];
""")

    def occ(*args, secret=None):
        subprocess.run(
            [php, "occ", "--no-interaction", *args], cwd=app,
            env={**env, "OC_PASS": secret} if secret else env,
            check=True, timeout=90, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
        )

    occ("maintenance:install", "--database=sqlite", "--disable-admin-user")
    for user, name, secret in [
        ("orlin_test", "first", password), ("owner", "second", secrets.token_urlsafe())
    ]:
        occ("user:add", "--password-from-env", user, secret=secret)
        occ("dav:create-calendar", user, name)
    db = app / "data/owncloud.db"
    with sqlite3.connect(db) as conn:
        conn.execute("""INSERT INTO oc_dav_shares(principaluri,type,access,resourceid)
            SELECT 'principals/users/orlin_test','calendar',2,id FROM oc_calendars
            WHERE principaluri='principals/users/owner' AND uri='second'""")

    def set_access(read_only):
        with sqlite3.connect(db) as conn:
            conn.execute("""UPDATE oc_dav_shares SET access=?
                WHERE principaluri='principals/users/orlin_test' AND type='calendar'""",
                         (3 if read_only else 2,))

    return app, "remote.php", set_access


def run(root, server, archive, php):
    password = input().strip()
    if not password:
        raise ValueError("Expected a disposable password")
    # Keep the parent environment (including any dev account) out of PHP.
    env = {"PATH": os.environ["PATH"], "HOME": str(root), "TMPDIR": str(root)}
    version, checksum = RELEASES[server]
    with open(archive, "rb") as source:
        if hashlib.file_digest(source, "sha256").hexdigest() != checksum:
            raise ValueError(f"Expected the official {server} {version} archive")
        source.seek(0)
        if server == "baikal":
            with zipfile.ZipFile(source) as package:
                package.extractall(root)
            webroot, entry, set_access = baikal(root, password)
        else:
            with tarfile.open(fileobj=source, mode="r:bz2") as package:
                package.extractall(root, filter="data")
            webroot, entry, set_access = nextcloud(root, password, php, env)

    # Route only the DAV entry point, including paths ending in .ics.
    router = root / "router.php"
    router.write_text(f"""<?php
if (!str_starts_with($_SERVER['REQUEST_URI'], '/{entry}/')) {{
    http_response_code(404);
    exit;
}}
$_SERVER['HTTPS'] = 'on';
$_SERVER['SCRIPT_NAME'] = '/{entry}';
$_SERVER['SCRIPT_FILENAME'] = getcwd() . '/{entry}';
$_SERVER['PATH_INFO'] = substr($_SERVER['REQUEST_URI'], strlen('/{entry}'));
require '{entry}';
""")
    with subprocess.Popen(
        [php, "-d", f"session.save_path={root}", "-S", "127.0.0.1:0", str(router)],
        cwd=webroot, env=env,
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
    ) as process:
        try:
            started = re.search(rb"127\.0\.0\.1:(\d+)\) started", process.stderr.readline())
            if not started:
                raise RuntimeError("PHP loopback server failed to start")
            # Discard PHP request logs. Only the Flutter app log is under test.
            def drain():
                for _ in process.stderr:
                    pass

            threading.Thread(target=drain, daemon=True).start()
            print(version, int(started[1]), flush=True)
            for command in sys.stdin:
                set_access({"lock": True, "unlock": False}[command.strip()])
                print("ready", flush=True)
        finally:
            process.terminate()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="orlin-caldav-") as directory:
        run(Path(directory), *sys.argv[1:])
