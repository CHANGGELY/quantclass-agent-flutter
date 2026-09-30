import ast
import builtins
import contextlib
import io
import json
import os
import sys
import traceback
from pathlib import Path


_ALLOWED_MODULES = frozenset(
    {
        "akshare",
        "array",
        "bisect",
        "calendar",
        "cmath",
        "collections",
        "csv",
        "datetime",
        "decimal",
        "fractions",
        "functools",
        "heapq",
        "itertools",
        "json",
        "math",
        "numpy",
        "pandas",
        "random",
        "re",
        "requests",
        "statistics",
        "string",
        "textwrap",
        "time",
    }
)

_REAL_IMPORT = __import__
_REAL_OPEN = open

_SAFE_BUILTIN_NAMES = (
    "abs", "all", "any", "bool", "bytes", "callable", "chr", "classmethod",
    "complex", "dict", "divmod", "enumerate", "filter", "float", "format",
    "frozenset", "hash", "hasattr", "hex", "int", "isinstance", "issubclass",
    "iter", "len", "list", "map", "max", "min", "next", "object", "oct",
    "ord", "pow", "print", "property", "range", "repr", "reversed", "round",
    "set", "slice", "sorted", "staticmethod", "str", "sum", "super", "tuple",
    "type", "zip",
    "ArithmeticError", "AssertionError", "AttributeError", "BaseException",
    "EOFError", "Exception", "FloatingPointError", "GeneratorExit",
    "ImportError", "IndentationError", "IndexError", "KeyError",
    "KeyboardInterrupt", "LookupError", "MemoryError", "NameError",
    "NotImplementedError", "OSError", "OverflowError", "RecursionError",
    "RuntimeError", "StopAsyncIteration", "StopIteration", "SystemExit",
    "TypeError", "UnboundLocalError", "UnicodeDecodeError",
    "UnicodeEncodeError", "UnicodeError", "ValueError", "ZeroDivisionError",
)

_SAFE_BUILTINS = {name: getattr(builtins, name) for name in _SAFE_BUILTIN_NAMES}


def _safe_import(name, globals=None, locals=None, fromlist=(), level=0):
    if name.split(".")[0] not in _ALLOWED_MODULES:
        raise ImportError(f"Import not allowed: {name}")
    return _REAL_IMPORT(name, globals, locals, fromlist, level)


def _make_safe_open(workdir):
    root = Path(workdir).resolve()

    def safe_open(file, mode="r", *args, **kwargs):
        candidate = Path(file)
        if not candidate.is_absolute():
            candidate = root / candidate
        resolved = candidate.resolve()
        if resolved != root and root not in resolved.parents:
            raise PermissionError(f"Access outside the sandbox is forbidden: {file}")
        return _REAL_OPEN(resolved, mode, *args, **kwargs)

    return safe_open


def _build_safe_builtins(workdir):
    sandbox_builtins = dict(_SAFE_BUILTINS)
    sandbox_builtins["__import__"] = _safe_import
    sandbox_builtins["open"] = _make_safe_open(workdir)
    return sandbox_builtins


def _reject_dunder_attributes(tree):
    for node in ast.walk(tree):
        if isinstance(node, ast.Attribute) and node.attr.startswith("__"):
            raise ValueError(f"Access to dunder attributes is forbidden: {node.attr}")


def run_user_code(code, workdir):
    os.makedirs(workdir, exist_ok=True)
    stdout = io.StringIO()
    stderr = io.StringIO()
    namespace = {
        "__name__": "__main__",
        "__file__": os.path.join(workdir, "agent_strategy.py"),
        "__builtins__": _build_safe_builtins(workdir),
    }
    previous_cwd = os.getcwd()
    try:
        os.chdir(workdir)
        tree = ast.parse(code)
        _reject_dunder_attributes(tree)
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            exec(compile(tree, namespace["__file__"], "exec"), namespace, namespace)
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
