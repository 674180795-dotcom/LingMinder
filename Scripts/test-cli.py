#!/usr/bin/env python3
"""Exercise the packaged CLI against a separate, disposable GUI instance."""

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import plistlib
import signal
import sqlite3
import subprocess
import tempfile
import time
import uuid


def check(condition, message):
    if not condition:
        raise AssertionError(message)
    print("PASS", message, flush=True)


def run_test(root):
    project = Path(__file__).resolve().parents[1]
    app = root / "LingMinder CLI QA.app"
    subprocess.run(["ditto", str(project / "build/灵提醒.app"), str(app)], check=True)
    plist = app / "Contents/Info.plist"
    settings = plistlib.loads(plist.read_bytes())
    suite = "local.ling99.LingMinder.cli-qa-" + uuid.uuid4().hex
    settings["CFBundleIdentifier"] = suite
    settings["LingMinderTestProfile"] = "ui024"
    plist.write_bytes(plistlib.dumps(settings))
    subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(app)], check=True)
    exe = app / "Contents/MacOS/LingMinder"
    cli = root / "lingminder"
    cli.symlink_to(app / "Contents/MacOS/lingminder-cli")
    env = dict(os.environ, LINGMINDER_DATA=str(root / "data"), LINGMINDER_PREFERENCES_SUITE=suite)

    def stop():
        lines = subprocess.check_output(["ps", "-axo", "pid=,command="], text=True).splitlines()
        for line in lines:
            pid, command = line.strip().split(maxsplit=1)
            if command == str(exe) or command.startswith(str(exe) + " "):
                try:
                    os.kill(int(pid), signal.SIGTERM)
                except ProcessLookupError:
                    continue
                for _ in range(100):
                    try:
                        os.kill(int(pid), 0)
                    except ProcessLookupError:
                        break
                    time.sleep(0.05)

    def call(*args, expected=None):
        result = subprocess.run([str(cli), *args], env=env, capture_output=True, text=True, timeout=20)
        if expected:
            assert not result.stdout and result.returncode != 0, result
            response = json.loads(result.stderr)
            assert response["apiVersion"] == 1 and response["error"]["code"] == expected, result
            return
        assert result.returncode == 0 and not result.stderr, result
        response = json.loads(result.stdout)
        assert response["apiVersion"] == 1
        return response

    try:
        version = subprocess.check_output([str(cli), "--version"], text=True, env=env).strip()
        check(version == settings["CFBundleShortVersionString"] and not (root / "data").exists(), "symlink entry point and version without startup")
        call("create", "--in", "nan", expected="invalid_arguments")
        call("create", "--in", "5", "--at", "10:30", expected="invalid_arguments")
        call("create", "--at", "24:00", expected="invalid_arguments")
        utc_before = datetime.now(timezone.utc)
        reminder = call("create", "--title", "茶歇 ☕", "--in", "1")["item"]
        due_id = reminder["id"]
        check(reminder["title"] == "茶歇 ☕" and reminder["kind"] == "reminder", "cold start and Unicode reminder")
        deadline = datetime.fromisoformat(reminder["deadline"].replace("Z", "+00:00"))
        check(58 <= (deadline - utc_before).total_seconds() <= 70, "relative time and current clock")
        task = call("create", "--kind", "task", "--title", "Review", "--in", "10")["item"]
        task_id = task["id"]
        call("snooze", task_id, "--in", "2", expected="invalid_state")
        check(call("get", task_id)["item"] == task, "get task by UUID")
        updated = call("extend", task_id, "--by", "5")["item"]
        new_deadline = datetime.fromisoformat(updated["deadline"].replace("Z", "+00:00"))
        old_deadline = datetime.fromisoformat(task["deadline"].replace("Z", "+00:00"))
        check(new_deadline - old_deadline == timedelta(minutes=5), "extend original deadline")
        check(call("complete", task_id)["item"]["state"] == "completed", "complete active task")
        call("cancel", task_id, expected="invalid_state")
        call("get", "00000000-0000-0000-0000-000000000000", expected="not_found")
        local = datetime.now().astimezone()
        past_clock = (local - timedelta(minutes=2)).strftime("%H:%M")
        next_day = call("create", "--at", past_clock)["item"]
        next_deadline = datetime.fromisoformat(next_day["deadline"].replace("Z", "+00:00"))
        check(next_deadline.astimezone().date() == local.date() + timedelta(days=1)
              and next_deadline.astimezone().strftime("%H:%M") == past_clock, "clock time crosses midnight")
        check(call("cancel", next_day["id"])["item"]["state"] == "cancelled", "cancel active reminder")
        with ThreadPoolExecutor(max_workers=8) as pool:
            ids = list(pool.map(lambda i: call("create", "--kind", "task", "--title", f"Parallel {i}", "--in", "12")["item"]["id"], range(8)))
        check(len(set(ids)) == 8, "eight concurrent writes have unique IDs")
        first = call("list", "--kind", "task", "--limit", "4")
        second = call("list", "--kind", "task", "--limit", "4", "--offset", str(first["nextOffset"]))
        check({item["id"] for item in first["items"] + second["items"]} == set(ids), "active filtering and pagination")
        check(len(call("list", "--scope", "history")["items"]) == 2, "history scope")
        stop()
        check(call("get", task_id)["item"]["state"] == "completed", "restart preserves data")
        verify_until = time.monotonic() + 75
        while time.monotonic() < verify_until:
            with sqlite3.connect(f"file:{root / 'data/items.sqlite'}?mode=ro", uri=True) as database:
                row = database.execute("SELECT payload FROM items WHERE id=?", (due_id,)).fetchone()
            if row and (payload := json.loads(row[0]))["deliveredRevision"] == 0:
                break
            time.sleep(0.4)
        else:
            raise AssertionError("No visible presentation receipt for the CLI reminder")
        check(payload["state"] == "due" and payload.get("presentedAt") is not None, "real deadline and visible in-app presentation receipt")
        check(call("snooze", due_id, "--in", "7")["item"]["state"] == "running", "snooze a due reminder")
        check(call("cancel", due_id)["item"]["state"] == "cancelled", "cancel snoozed reminder")
    finally:
        stop()
        subprocess.run(["defaults", "delete", suite], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="lm-cli-qa-", dir="/private/tmp") as tmp:
        run_test(Path(tmp))
