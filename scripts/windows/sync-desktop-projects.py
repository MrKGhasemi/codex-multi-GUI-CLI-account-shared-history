"""Refresh numbered desktop profiles with the main app's local projects."""

import argparse
import json
import os
from pathlib import Path
import sqlite3
import tempfile
from contextlib import closing


PROJECTS = "local-projects"
ORDER = "project-order"
ASSIGNMENTS = "thread-project-assignments"
HOSTS = "thread-project-membership-host-ids"
ALIASES = "app-server-project-id-by-legacy-project-id-by-host"
KEYS = (PROJECTS, ORDER, ASSIGNMENTS, HOSTS, ALIASES)
TRACKER = "codex-switcher-shared-local-projects"
SQLITE = ".codex-global-state.sqlite"
LEGACY = ".codex-global-state.json"


def legacy_state(home):
    for name in (LEGACY, LEGACY + ".bak"):
        path = home / name
        if path.exists():
            return json.loads(path.read_text(encoding="utf-8-sig"))
    return {}


def read_settings(database):
    placeholders = ",".join("?" for _ in KEYS)
    return {
        key: json.loads(value)
        for key, value in database.execute(
            f"SELECT key, value FROM settings WHERE scope = 'global' AND key IN ({placeholders})", KEYS
        )
    }


def read_primary(home):
    path = home / SQLITE
    if not path.exists():
        return legacy_state(home)
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as database:
        return read_settings(database)


def is_local(project_id, project):
    return (
        isinstance(project, dict)
        and project.get("id") == project_id
        and not project_id.startswith("g-p-")
        and not any("chatgptbacking" in key.lower() and value is not None for key, value in project.items())
        and isinstance(project.get("name"), str)
        and isinstance(project.get("rootPaths"), list)
        and all(isinstance(path, str) for path in project["rootPaths"])
    )


def host_key(home, aliases):
    path = os.path.normcase(str(home))
    for key in aliases:
        if key.startswith("local:") and os.path.normcase(key[6:].replace("\\\\", "\\")) == path:
            return key
    return "local:" + str(home).replace("\\", "\\\\")


def project_settings(primary, target, previous, primary_home, target_home):
    if PROJECTS not in primary:
        return {}, previous
    old_projects = set(previous.get("projects", []))
    old_assignments = previous.get("assignments", {})
    projects = dict(target.get(PROJECTS) or {})
    shared = {
        key: {field: value for field, value in project.items()
              if field in ("id", "name", "rootPaths", "createdAt", "updatedAt")}
        for key, project in (primary.get(PROJECTS) or {}).items()
        if is_local(key, project) and (key not in projects or is_local(key, projects[key]))
    }
    if not shared and not old_projects:
        return {}, previous

    removed = {key for key in old_projects - shared.keys() if is_local(key, projects.get(key))}
    for key in removed:
        del projects[key]
    projects.update(shared)

    order = list(dict.fromkeys(
        [key for key in (primary.get(ORDER) or []) if key in shared]
        + list(shared)
        + [key for key in (target.get(ORDER) or []) if key not in shared and key not in removed]
    ))

    assignments = dict(target.get(ASSIGNMENTS) or {})
    hosts = dict(target.get(HOSTS) or {})
    imported = {}
    for thread, membership in (primary.get(ASSIGNMENTS) or {}).items():
        if (membership.get("projectKind") != "local" or membership.get("projectOrigin") == "chatgpt"
                or membership.get("projectId") not in shared):
            continue
        if (primary.get(HOSTS) or {}).get(thread, "local") != "local" or hosts.get(thread, "local") != "local":
            continue
        if thread in assignments and (assignments[thread].get("projectKind") != "local"
                                      or assignments[thread].get("projectOrigin") == "chatgpt"):
            continue
        imported[thread] = membership["projectId"]
    for thread, membership in list(assignments.items()):
        key = membership.get("projectId")
        if (membership.get("projectKind") == "local" and membership.get("projectOrigin") != "chatgpt"
                and hosts.get(thread, "local") == "local"):
            if key in removed or (thread not in imported and old_assignments.get(thread) == key):
                assignments.pop(thread)
                hosts.pop(thread, None)
    for thread, key in imported.items():
        assignments[thread] = {"projectKind": "local", "projectId": key}
        hosts[thread] = "local"

    source_aliases = primary.get(ALIASES) or {}
    mapping = source_aliases.get(host_key(primary_home, source_aliases), {})
    aliases = dict(target.get(ALIASES) or {})
    local_host = host_key(target_home, aliases)
    local_aliases = {key: value for key, value in aliases.get(local_host, {}).items() if key not in removed}
    local_aliases.update({key: mapping[key] for key in shared if key in mapping})
    if local_aliases or local_host in aliases:
        aliases[local_host] = local_aliases

    values = {PROJECTS: projects, ORDER: order, ASSIGNMENTS: assignments, HOSTS: hosts, ALIASES: aliases}
    return values, {"projects": sorted(shared), "assignments": imported}


def write_json(path, values):
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False) as output:
        pending = Path(output.name)
        json.dump(values, output, ensure_ascii=False, separators=(",", ":"))
    try:
        os.replace(pending, path)
    finally:
        pending.unlink(missing_ok=True)


def sync(primary_home, target_home):
    if primary_home.resolve() == target_home.resolve():
        raise ValueError("The primary app must be a separate, read-only project source.")
    primary = read_primary(primary_home)
    tracker_path = target_home / (TRACKER + ".json")
    previous = json.loads(tracker_path.read_text(encoding="utf-8")) if tracker_path.exists() else {}
    database_path = target_home / SQLITE
    if database_path.exists():
        with closing(sqlite3.connect(database_path.as_uri() + "?mode=rw", uri=True)) as database, database:
            database.execute("BEGIN IMMEDIATE")
            target = read_settings(database)
            values, managed = project_settings(primary, target, previous, primary_home, target_home)
            database.executemany(
                "INSERT INTO settings(scope,key,value) VALUES('global',?,?) "
                "ON CONFLICT(scope,key) DO UPDATE SET value=excluded.value",
                [(key, json.dumps(value, ensure_ascii=False)) for key, value in values.items() if target.get(key) != value],
            )
    else:
        target = legacy_state(target_home)
        values, managed = project_settings(primary, target, previous, primary_home, target_home)
        if any(target.get(key) != value for key, value in values.items()):
            write_json(target_home / LEGACY, {**target, **values})
    if managed != previous:
        write_json(tracker_path, managed)
    return len(managed.get("projects", []))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("primary_home", type=Path)
    parser.add_argument("target_home", type=Path)
    options = parser.parse_args()
    print(f"Shared local projects available: {sync(options.primary_home, options.target_home)}")
