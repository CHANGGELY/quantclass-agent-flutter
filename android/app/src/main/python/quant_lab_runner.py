import contextlib
import io
import json
import os
import sys
import traceback
from pathlib import Path


def run_user_code(code, workdir):
    os.makedirs(workdir, exist_ok=True)
    stdout = io.StringIO()
    stderr = io.StringIO()
    namespace = {
        "__name__": "__main__",
        "__file__": os.path.join(workdir, "agent_strategy.py"),
    }
    previous_cwd = os.getcwd()
    try:
        os.chdir(workdir)
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            exec(compile(code, namespace["__file__"], "exec"), namespace, namespace)
        return json.dumps(
            {
                "ok": True,
                "stdout": stdout.getvalue(),
                "stderr": stderr.getvalue(),
                "workdir": workdir,
                "artifacts": _list_artifacts(workdir),
            },
            ensure_ascii=False,
        )
    except BaseException:
        return json.dumps(
            {
                "ok": False,
                "stdout": stdout.getvalue(),
                "stderr": stderr.getvalue() + traceback.format_exc(),
                "workdir": workdir,
                "artifacts": _list_artifacts(workdir),
            },
            ensure_ascii=False,
        )
    finally:
        os.chdir(previous_cwd)


def _list_artifacts(workdir):
    root = Path(workdir)
    if not root.exists():
        return []
    allowed_suffixes = {".json", ".csv", ".txt", ".md", ".png", ".jpg", ".jpeg", ".svg"}
    artifacts = []
    for path in root.rglob("*"):
        if not path.is_file() or path.suffix.lower() not in allowed_suffixes:
            continue
        stat = path.stat()
        artifacts.append(
            {
                "name": path.name,
                "path": str(path),
                "length": stat.st_size,
                "modifiedAt": int(stat.st_mtime * 1000),
            }
        )
    artifacts.sort(key=lambda item: item["modifiedAt"], reverse=True)
    return artifacts[:80]
