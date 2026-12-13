#!/usr/bin/env python3
"""Run the pp_mysql tests in a temporary localhost-only open.mp server.

This also starts a temporary MariaDB server with an empty database, and deletes it at the end.
It never connects to another database.
"""

import argparse
import contextlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import time

LIBRARY = Path(__file__).resolve().parents[1]
WINDOWS = sys.platform == "win32"
EXECUTABLE = ".exe" if WINDOWS else ""
MODULE = ".dll" if WINDOWS else ".so"


def run_until_result(command, cwd, timeout=60):
    """Run the server and return (exit code, output).

    open.mp sometimes hangs while shutting down, so stop it if it is still running
    5 seconds after the tests printed their result. The exit code is 0 in that case.
    """
    log = Path(cwd) / "server-output.txt"
    with log.open("wb") as output:
        server = subprocess.Popen(command, cwd=cwd, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + timeout
            finished = False
            while server.poll() is None and time.monotonic() < deadline:
                if not finished and b"_RESULT failures=" in log.read_bytes():
                    finished = True
                    deadline = time.monotonic() + 5
                time.sleep(0.1)
            stopped = server.poll() is None
        finally:
            if server.poll() is None:
                server.kill()
            server.wait()
    text = log.read_text(encoding="utf-8", errors="replace")
    if stopped and not finished:
        print(text)
        raise SystemExit(f"Test server did not finish within {timeout} seconds")
    return 0 if stopped else server.returncode, text


def program(name):
    path = shutil.which(name, path=os.pathsep.join([os.environ.get("PATH", ""), "/usr/sbin", "/usr/local/sbin"]))
    if not path:
        raise SystemExit(f"{name} was not found. The tests need MariaDB to be installed")
    return path


@contextlib.contextmanager
def database():
    """Start an empty MariaDB server, and return its port."""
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
                    raise SystemExit(log.read_text(errors="replace") + "\nMariaDB did not start")
                time.sleep(0.1)
            yield port
        finally:
            server.terminate()
            try:
                server.wait(20)
            except subprocess.TimeoutExpired:
                server.kill()
                server.wait()


def compile_script(args, server_root, source, output, defines=None):
    environment = os.environ.copy()
    environment["LD_LIBRARY_PATH"] = str(server_root / "qawno")
    build = subprocess.run(
        [
            str(server_root / f"qawno/pawncc{EXECUTABLE}"), str(source), f"-i{LIBRARY}", f"-i{LIBRARY / 'tests'}",
            *(f"-i{directory.resolve()}" for directory in args.include_dir),
            *(f"{name}={value or 1}" for name, value in (defines or {}).items()),
            "-;+", "-(+", "-d3", "-Z+", f"-o{output}",
        ],
        cwd=server_root, env=environment, capture_output=True, text=True, timeout=120,
    )
    if build.returncode or "warning " in build.stdout + build.stderr:
        print(build.stdout + build.stderr)
        raise SystemExit(f"{source.name} failed to compile or produced warnings")


def run_test(args, server_root, name, script, defines=None, plugins=("crashdetect", "PawnPlus", "mysql"), filterscripts=()):
    # Windows only allows symbolic links with special rights.
    link = shutil.copy if WINDOWS else os.symlink
    with tempfile.TemporaryDirectory(prefix="pp_mysql-", ignore_cleanup_errors=True) as temporary:
        runtime = Path(temporary)
        for directory in ("components", "plugins", "gamemodes", "filterscripts", "scriptfiles"):
            (runtime / directory).mkdir()
        components = server_root / "components"
        if (components / "LINUX/default").is_dir():
            components = components / "LINUX/default"
        for component in components.glob(f"*{MODULE}"):
            link(component, runtime / "components" / component.name)
        for plugin in plugins:
            link(server_root / "plugins" / f"{plugin}{MODULE}", runtime / "plugins" / f"{plugin}{MODULE}")
        # The MySQL plugin loads this from the folder of the server.
        link(server_root / f"log-core{MODULE}", runtime / f"log-core{MODULE}")
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as port_probe:
            port_probe.bind(("127.0.0.1", 0))
            port = port_probe.getsockname()[1]
        (runtime / "config.json").write_text(json.dumps({
            "name": "pp_mysql isolated tests",
            "announce": False,
            "max_players": 20,
            "max_bots": 10,
            "network": {"bind": "127.0.0.1", "port": port},
            "pawn": {"legacy_plugins": list(plugins), "main_scripts": [script], "side_scripts": []},
            "rcon": {"enable": False, "password": "isolated-test-only"},
        }, indent=2))
        compile_script(args, server_root, LIBRARY / f"tests/{script}.pwn", runtime / f"gamemodes/{script}.amx", defines)
        for filterscript in filterscripts:
            compile_script(args, server_root, LIBRARY / f"tests/{filterscript}.pwn", runtime / f"filterscripts/{filterscript}.amx")
        returncode, output = run_until_result([str(server_root / f"omp-server{EXECUTABLE}")], runtime)
        if (
            returncode
            or "PP_MYSQL_TEST_RESULT failures=0" not in output
            or "FAIL:" in output
            or "Run time error" in output
            or "[Error]" in output
        ):
            print(output)
            raise SystemExit(f"FAILED: {name}")
        print(f"PASS: {name}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--server-root", type=Path, required=True, help="open.mp installation containing omp-server, qawno, components and plugins")
    parser.add_argument("--include-dir", type=Path, action="append", default=[], help="additional compiler include directory (repeatable)")
    args = parser.parse_args()
    server_root = args.server_root.resolve()

    with database() as port:
        run_test(args, server_root, "queries", "queries", defines={"TEST_PORT": port, "TEST_OWN_ERROR": 1})
    with database() as port:
        run_test(args, server_root, "queries without an own OnQueryError", "queries", defines={"TEST_PORT": port})


if __name__ == "__main__":
    main()
