"""Private loopback server for radicale_integration_test.dart. EOF stops it."""

import base64
import logging
import sys
import threading
from http.client import HTTPConnection
from pathlib import Path
from tempfile import TemporaryDirectory
from wsgiref.simple_server import WSGIRequestHandler, make_server

from passlib.hash import sha256_crypt
from radicale import VERSION, Application, config, log


class QuietHandler(WSGIRequestHandler):
    def log_message(self, *args):
        pass


def server_app(root, permission):
    rights = root / "rights"
    rights.write_text(f"""[root]
user = orlin_test
collection =
permissions = R
[home]
user = orlin_test
collection = orlin_test
permissions = RW
[first]
user = orlin_test
collection = orlin_test/first
permissions = rw
[second]
user = orlin_test
collection = orlin_test/second
permissions = {permission}
""")
    settings = config.load([])
    settings.update({
        "auth": {
            "type": "htpasswd",
            "htpasswd_filename": str(root / "users"),
            "htpasswd_encryption": "sha256",
        },
        "rights": {"type": "from_file", "file": str(rights)},
        "storage": {"filesystem_folder": str(root / "storage")},
    })
    return Application(settings)


def create_lists(port, password):
    auth = base64.b64encode(f"orlin_test:{password}".encode()).decode()
    for name in ("first", "second"):
        connection = HTTPConnection("127.0.0.1", port, timeout=5)
        try:
            connection.request(
                "MKCALENDAR", f"/orlin_test/{name}/",
                f"""<mkcalendar xmlns="urn:ietf:params:xml:ns:caldav" xmlns:d="DAV:">
                  <d:set><d:prop><d:displayname>{name}</d:displayname>
                    <supported-calendar-component-set><comp name="VTODO"/>
                    </supported-calendar-component-set>
                  </d:prop></d:set>
                </mkcalendar>""",
                {"Authorization": f"Basic {auth}", "Content-Type": "application/xml"},
            )
            status = connection.getresponse().status
            if status != 201:
                raise RuntimeError(f"MKCALENDAR returned {status}")
        finally:
            connection.close()


def run(root):
    # The test sends the disposable password through this process's stdin.
    password = input().strip()
    if not password:
        raise ValueError("Expected a disposable password")
    (root / "users").write_text(f"orlin_test:{sha256_crypt.hash(password)}\n")
    with make_server(
        "127.0.0.1", 0, server_app(root, "rw"), handler_class=QuietHandler
    ) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            create_lists(server.server_port, password)
            print(VERSION, server.server_port, flush=True)
            for command in sys.stdin:
                # Radicale loads its rights file when the application starts.
                permission = {"lock": "r", "unlock": "rw"}[command.strip()]
                server.set_app(server_app(root, permission))
                print("ready", flush=True)
        finally:
            server.shutdown()


if __name__ == "__main__":
    logging.disable(logging.CRITICAL)
    log.setup()
    with TemporaryDirectory(prefix="orlin-radicale-") as directory:
        run(Path(directory))
