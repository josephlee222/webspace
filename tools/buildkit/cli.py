"""The command line: every module's commands under one parser."""

from __future__ import annotations

import argparse

from . import app, ci, compat, export, native, looks, pictures, proto, release, server, spaces, tests, version, web

# In the order --help lists them.
MODULES = (spaces, native, tests, export, server, proto, app, looks, pictures, compat, release, version, ci, web)


def main(doc: str) -> None:
    ap = argparse.ArgumentParser(description=doc, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for m in MODULES:
        m.add_commands(sub)
    args = ap.parse_args()
    args.run(args)
