"""Run with pp_kit_tests.

Every test starts a temporary MariaDB server with an empty database, and deletes it at the end.
It never connects to another database.
"""

import contextlib
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import time


def program(name):
    path = shutil.which(name, path=os.pathsep.join([os.environ.get("PATH", ""), "/usr/sbin", "/usr/local/sbin"]))
    if not path:
        raise RuntimeError(f"{name} was not found. The tests need MariaDB to be installed")
    return path


@contextlib.contextmanager
def database():
    with tempfile.TemporaryDirectory(prefix="pp_mysql-db-", ignore_cleanup_errors=True) as temporary:
        data = Path(temporary) / "data"
        subprocess.run(
            [program("mariadb-install-db"), "--no-defaults", f"--datadir={data}", "--auth-root-authentication-method=normal", "--skip-test-db"],
            check=True, capture_output=True, timeout=120,
        )
        setup = Path(temporary) / "setup.sql"
        setup.write_text(
            "CREATE DATABASE pp_mysql CHARACTER SET utf8mb4;\n"
            "CREATE USER 'pp_mysql'@'127.0.0.1' IDENTIFIED BY 'isolated-test-only';\n"
            "GRANT ALL ON pp_mysql.* TO 'pp_mysql'@'127.0.0.1';\n"
        )
        with socket.socket() as port_probe:
            port_probe.bind(("127.0.0.1", 0))
            port = port_probe.getsockname()[1]
        log = Path(temporary) / "log.txt"
        with log.open("wb") as output:
            server = subprocess.Popen(
                [
                    program("mariadbd"), "--no-defaults", f"--datadir={data}", f"--socket={temporary}/socket", f"--port={port}",
                    "--bind-address=127.0.0.1", "--skip-name-resolve", f"--init-file={setup}", f"--pid-file={temporary}/pid",
                ],
                stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT,
            )
        try:
            deadline = time.monotonic() + 60
            while b"ready for connections" not in log.read_bytes():
                if server.poll() is not None or time.monotonic() > deadline:
                    raise RuntimeError(log.read_text(errors="replace") + "\nMariaDB did not start")
                time.sleep(0.1)
            yield {"TEST_PORT": port}
        finally:
            server.terminate()
            try:
                server.wait(20)
            except subprocess.TimeoutExpired:
                server.kill()
                server.wait()


def tests(run):
    needs = {"plugins": ("crashdetect", "PawnPlus", "mysql"), "around": database}
    run("queries", "queries", defines={"TEST_OWN_ERROR": 1}, **needs)
    run("queries without an own OnQueryError", "queries", **needs)
