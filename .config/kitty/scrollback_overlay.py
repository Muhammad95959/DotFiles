#!/usr/bin/env python3
import json
import os
import subprocess
import sys
import tempfile
import time

HOME = os.path.expanduser("~")
ANSI_LUA = os.path.join(HOME, ".config/kitty/scrollback_ansi.lua")


def runtime_dir():
    base = os.environ.get("XDG_RUNTIME_DIR")
    if base:
        path = os.path.join(base, "kitty-scrollback")
    else:
        path = os.path.join(tempfile.gettempdir(), f"kitty-scrollback-{os.getuid()}")
    try:
        os.makedirs(path, mode=0o700, exist_ok=True)
    except OSError:
        path = os.path.join(tempfile.gettempdir(), f"kitty-scrollback-{os.getuid()}")
        try:
            os.makedirs(path, mode=0o700, exist_ok=True)
        except OSError:
            return tempfile.gettempdir()
    return path


def log(message):
    try:
        with open(os.path.join(runtime_dir(), "scrollback_overlay.log"), "a") as fh:
            fh.write(message.rstrip() + "\n")
    except OSError:
        pass


def parse_listen_on(path, seen=None):
    if seen is None:
        seen = set()
    if path in seen:
        return None
    seen.add(path)
    try:
        with open(path, "r") as fh:
            lines = fh.readlines()
    except OSError:
        return None
    base = os.path.dirname(path)
    for line in lines:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        parts = stripped.split(None, 1)
        if len(parts) != 2:
            continue
        key, rest = parts
        if key == "listen_on":
            return rest.strip().strip("\"'")
        if key == "include":
            inc = rest.strip().strip("\"'")
            if inc.startswith("~"):
                inc = HOME + inc[1:]
            elif not os.path.isabs(inc):
                inc = os.path.join(base, inc)
            found = parse_listen_on(inc, seen)
            if found:
                return found
    return None


def kitty_pid():
    pid = os.getppid()
    while pid > 1:
        try:
            with open(f"/proc/{pid}/comm", "r") as fh:
                comm = fh.read().strip()
            if comm == "kitty":
                return pid
            with open(f"/proc/{pid}/stat", "r") as fh:
                stat = fh.read()
            pid = int(stat.rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            break
    return os.getppid()


def expand_listen_on(spec, pid):
    spec = os.path.expandvars(spec)
    if "{kitty_pid}" not in spec and spec.startswith("unix:"):
        spec += "-{kitty_pid}"
    spec = spec.replace("{kitty_pid}", str(pid))
    if spec.startswith("unix:"):
        path = spec[len("unix:"):]
        if not path.startswith("@"):
            if path.startswith("~"):
                path = os.path.expanduser(path)
            elif not os.path.isabs(path):
                path = os.path.join(tempfile.gettempdir(), path)
            spec = "unix:" + path
    return spec


def kitty_targets():
    targets = []
    env_target = os.environ.get("KITTY_LISTEN_ON")
    if env_target:
        targets.append(env_target)
    pid = kitty_pid()
    configured = parse_listen_on(os.path.join(HOME, ".config/kitty/kitty.conf"))
    if configured:
        expanded = expand_listen_on(configured, pid)
        if expanded not in targets:
            targets.append(expanded)
    fallback = f"unix:@mykitty-{pid}"
    if fallback not in targets:
        targets.append(fallback)
    if None not in targets:
        targets.append(None)
    return targets


def run(cmd, **kwargs):
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=5, **kwargs)


def find_kitty_window(target):
    cmd = ["kitten", "@"]
    if target:
        cmd += ["--to", target]
    cmd += ["ls"]
    proc = run(cmd)
    if proc.returncode != 0:
        return None, None
    try:
        data = json.loads(proc.stdout)
    except (ValueError, TypeError):
        return None, None
    fallback = None
    for osw in data:
        focused_os = bool(osw.get("is_focused"))
        for tab in osw.get("tabs", []):
            active_tab = bool(tab.get("is_active"))
            for win in tab.get("windows", []):
                if not win.get("is_active"):
                    continue
                candidate = (win.get("id"), win.get("pid"))
                if focused_os and active_tab:
                    return candidate
                if fallback is None:
                    fallback = candidate
    return fallback if fallback else (None, None)


def pid_tty(pid):
    try:
        tty = os.readlink(f"/proc/{pid}/fd/0")
        if tty.startswith("/dev/"):
            return tty
    except OSError:
        pass
    try:
        proc = run(["ps", "-o", "tty=", "-p", str(pid)])
        if proc.returncode == 0:
            name = proc.stdout.decode(errors="replace").strip()
            if name and name != "?":
                if not name.startswith("/dev/"):
                    name = "/dev/" + name
                return name
    except (OSError, subprocess.SubprocessError):
        pass
    return None


def tmux_prefix(socket):
    return ["tmux"] + (["-S", socket] if socket else [])


def tmux_candidates(tty):
    sockets = [None]
    if tty:
        short_tty = tty[len("/dev/"):] if tty.startswith("/dev/") else tty
        try:
            proc = run(["pgrep", "-t", short_tty, "-x", "tmux"])
            if proc.returncode == 0:
                for line in proc.stdout.decode().split():
                    try:
                        with open(f"/proc/{line}/environ", "rb") as fh:
                            env = fh.read().split(b"\0")
                    except OSError:
                        continue
                    for item in env:
                        if item.startswith(b"TMUX="):
                            sock = item[5:].decode(errors="replace").split(",")[0]
                            if sock and sock not in sockets:
                                sockets.append(sock)
        except (OSError, subprocess.SubprocessError):
            pass
    return sockets


def find_tmux_pane(tty):
    if not tty:
        return None, None
    for socket in tmux_candidates(tty):
        prefix = tmux_prefix(socket)
        try:
            proc = run(prefix + ["list-clients", "-F", "#{client_tty}|#{pane_id}"])
        except (OSError, subprocess.SubprocessError):
            continue
        if proc.returncode != 0:
            continue
        for line in proc.stdout.decode(errors="replace").splitlines():
            parts = line.split("|")
            if len(parts) == 2 and parts[0] == tty:
                return socket, parts[1]
    return None, None


def capture_tmux(socket, pane_id):
    try:
        proc = run(tmux_prefix(socket) + ["capture-pane", "-p", "-e", "-S", "-", "-t", pane_id])
    except (OSError, subprocess.SubprocessError):
        return None
    if proc.returncode != 0:
        return None
    return proc.stdout


def cleanup_stale_temps():
    try:
        entries = os.scandir(runtime_dir())
    except OSError:
        return
    cutoff = 86400
    now = time.time()
    with entries:
        for entry in entries:
            if not entry.name.startswith("scrollback-") or not entry.name.endswith(".ansi"):
                continue
            try:
                if now - entry.stat().st_mtime > cutoff:
                    os.unlink(entry.path)
            except OSError:
                pass


def main():
    cleanup_stale_temps()
    stdin_data = sys.stdin.buffer.read()
    target = None
    window_id = None
    window_pid = None
    for candidate in kitty_targets():
        wid, wpid = find_kitty_window(candidate)
        if wid is not None and wpid is not None:
            target = candidate
            window_id = wid
            window_pid = wpid
            break

    data = stdin_data
    if window_pid is not None:
        tty = pid_tty(window_pid)
        socket, pane_id = find_tmux_pane(tty)
        if pane_id:
            captured = capture_tmux(socket, pane_id)
            if captured is not None:
                data = captured

    tmp_dir = runtime_dir()
    fd, tmp_path = tempfile.mkstemp(prefix="scrollback-", suffix=".ansi", dir=tmp_dir)
    try:
        os.write(fd, data)
    finally:
        os.close(fd)

    nvim_cmd = (
        'trap \'rm -f "$1"\' EXIT HUP TERM INT; '
        f'KITTY_SCROLLBACK_FILE="$1" nvim'
        f" -c \"lua dofile('{ANSI_LUA}')\""
    )
    cmd = ["kitten", "@"]
    if target:
        cmd += ["--to", target]
    cmd += ["launch", "--type=overlay"]
    if window_id is not None:
        cmd += [f"--source-window=id:{window_id}", f"--next-to=id:{window_id}"]
    cmd += ["sh", "-c", nvim_cmd, "sh", tmp_path]

    try:
        proc = run(cmd)
    except (OSError, subprocess.SubprocessError) as exc:
        log(f"launch failed: {exc}")
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        return
    if proc.returncode != 0:
        log(f"launch failed ({proc.returncode}): {proc.stderr.decode(errors='replace')}")
        try:
            os.unlink(tmp_path)
        except OSError:
            pass


if __name__ == "__main__":
    main()
