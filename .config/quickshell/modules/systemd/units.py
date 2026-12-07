#!/usr/bin/env python3
"""Unit list for the picker, as JSON on stdout.

Services and timers that are active, failed, installed-but-stopped, or
enabled but not loaded. Active things sort first so the list opens on what
matters; the long tail of disabled unit files stays searchable and
startable. Sockets, paths, mounts, template names without instances,
aliases, session scopes and static system machinery are dropped because
they are not actionable.
"""
import json
import subprocess

TYPES = (".service", ".timer")
SKIP = ("dbus-:", "user@", "user-runtime-dir@")


def call(args):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=8).stdout
    except Exception:
        return ""


def base(scope):
    return ["systemctl", "--user"] if scope == "user" else ["systemctl"]


def unit_files(scope):
    out = {}
    for line in call(base(scope) + ["list-unit-files", "--no-legend", "--no-pager"]).splitlines():
        p = line.split()
        if len(p) >= 2:
            out[p[0].split("/")[-1]] = p[1]
    return out


def loaded_units(scope):
    for line in call(base(scope) + ["list-units", "--all", "--no-legend", "--no-pager", "--plain"]).splitlines():
        p = line.split(None, 4)
        if len(p) >= 4 and p[1] == "loaded":
            yield p[0], p[2], p[3], p[4] if len(p) > 4 else ""


def usable(name, scope, active, sub, file_state):
    if not name.endswith(TYPES) or "@." in name or name.startswith(SKIP):
        return False
    if active == "failed":
        return True
    if active == "active":
        return sub != "exited" or not name.startswith("systemd-")
    # Static system units are boot/initrd/power machinery pulled in by other
    # units; starting one by hand is at best pointless (emergency.service).
    if scope == "system" and file_state == "static":
        return False
    return file_state not in ("", "alias")


def entry(name, scope, active, sub, file_state, desc):
    return {
        "name": name,
        "scope": scope,
        "active": active,
        "sub": sub,
        "file": file_state,
        "desc": desc.strip(),
    }


def main():
    units = {}
    for scope in ("user", "system"):
        files = unit_files(scope)
        for name, active, sub, desc in loaded_units(scope):
            st = files.get(name, "")
            if usable(name, scope, active, sub, st):
                units[(name, scope)] = entry(name, scope, active, sub, st, desc)
        for name, st in files.items():
            if (name, scope) in units:
                continue
            if usable(name, scope, "inactive", "", st):
                units[(name, scope)] = entry(name, scope, "inactive", "", st, "")

    def rank(u):
        # Failed, then everything running, then the installed tail; user
        # scope before system within each group.
        return (0 if u["active"] == "failed" else 1,
                0 if u["active"] == "active" else 1,
                0 if u["scope"] == "user" else 1,
                u["name"].lower())

    print(json.dumps(sorted(units.values(), key=rank)))


if __name__ == "__main__":
    main()
