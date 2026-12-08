#!/usr/bin/env python3
"""Offline test runner for Bag Lady.

Loads the files listed in BagLady.toc (expanding embeds.xml, skipping files
that don't exist yet) into LuaJIT with a stubbed WoW API (tests/wowstub.lua)
and the real Ace3 libraries, then runs every tests/test_*.lua. Each test file
gets a fresh Lua state and a freshly loaded addon.

    pip install lupa
    python tests/harness.py            # all tests
    python tests/harness.py data core  # only test files whose name contains a word
    python tests/harness.py -v         # also list passing tests

A test file starts with `local ADDON, ns, T = ...` and calls
T.test("name", function() ... end) with T.eq / T.ok / T.no / T.near / T.raises.
The stub's steering wheel is the global table WoW (see wowstub.lua).
"""
import re
import sys
from pathlib import Path

try:
    try:
        from lupa import luajit21 as lupa
    except ImportError:
        try:
            from lupa import lua51 as lupa
        except ImportError:
            import lupa
except ImportError:
    sys.exit("lupa is not installed: pip install lupa")

TESTS = Path(__file__).resolve().parent
ROOT = TESTS.parent
ADDON = "BagLady"


def read_toc(path):
    """Returns (metadata, [file paths in load order], [missing entries])."""
    meta, files, missing = {}, [], []
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        line = line.strip()
        if line.startswith("##"):
            key, _, value = line[2:].partition(":")
            meta[key.strip()] = value.strip()
        elif line and not line.startswith("#"):
            entry = path.parent / line.replace("\\", "/")
            if not entry.exists():
                missing.append(line)
            elif entry.suffix.lower() == ".xml":
                files.extend(read_xml(entry))
            else:
                files.append(entry)
    return meta, files, missing


def read_xml(path):
    """Lua files an XML manifest loads, in order (Script and Include tags)."""
    out = []
    text = re.sub(r"<!--.*?-->", "", path.read_text(encoding="utf-8-sig"), flags=re.S)
    for tag, target in re.findall(r"<(Script|Include)\s+file\s*=\s*\"([^\"]+)\"", text, flags=re.I):
        entry = path.parent / target.replace("\\", "/")
        if not entry.exists():
            raise FileNotFoundError(f"{path.name} refers to a missing file: {target}")
        if tag.lower() == "include":
            out.extend(read_xml(entry))
        else:
            out.append(entry)
    return out


def new_state(meta, files):
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(f"local f = assert(loadfile([[{TESTS / 'wowstub.lua'}]])); f()")
    wow = lua.globals().WoW
    ns = wow.LoadAddon(ADDON, lua.table_from([str(f) for f in files]), lua.table_from(meta))
    return lua, wow, ns


def main(argv):
    verbose = "-v" in argv
    words = [a.lower() for a in argv if not a.startswith("-")]
    meta, files, missing = read_toc(ROOT / f"{ADDON}.toc")
    print(f"{ADDON} {meta.get('Version', '?')}: {len(files)} files to load"
          + (f", not written yet: {', '.join(missing)}" if missing else ""))

    # The addon must load cleanly on its own before any test runs.
    try:
        lua, wow, ns = new_state(meta, files)
    except Exception as e:  # noqa: BLE001 - report any Lua error
        print(f"LOAD FAILED: {e}")
        return 1
    load_errors = list(wow.errors.values())
    if load_errors:
        print("LOAD FAILED (error handler called):")
        for err in load_errors:
            print("  " + str(err))
        return 1

    test_files = sorted(TESTS.glob("test_*.lua"))
    if words:
        test_files = [t for t in test_files if any(w in t.stem.lower() for w in words)]
    passed = failed = 0
    for test in test_files:
        try:
            lua, wow, ns = new_state(meta, files)
            wow.RunTest(str(test), ADDON, ns)
        except Exception as e:  # noqa: BLE001
            failed += 1
            print(f"FAIL {test.name}: could not run: {e}")
            continue
        results = list(wow.T.results.values())
        bad = [r for r in results if not r.ok]
        passed += len(results) - len(bad)
        failed += len(bad)
        print(f"{'ok  ' if not bad else 'FAIL'} {test.name}: {len(results) - len(bad)}/{len(results)}")
        for r in results:
            if not r.ok:
                print(f"  FAIL {r.name}")
                for line in str(r.err).splitlines():
                    print("       " + line)
            elif verbose:
                print(f"  ok   {r.name}")
    print(f"\n{passed} passed, {failed} failed in {len(test_files)} file(s)")
    return 1 if failed or not test_files else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
