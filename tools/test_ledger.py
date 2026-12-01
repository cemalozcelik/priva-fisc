#!/usr/bin/env python3
"""The rule of the verifier's ledger (tools/ledger.py), checked without a proof.

Two authority keys publish the same nullifier in the same context: a production key and a key
that is not one. Each case says whether the second presentation is refused.
"""
import json
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ledger  # noqa: E402
from ledger import LedgerError  # noqa: E402

CONTEXT, OTHER_CONTEXT = "0x33", "0x34"
PRODUCTION, FORGER, TEST = "0xa1", "0xb2", "0xc3"   # key hashes
N = "0x5eed"                                       # one nullifier, of one genuine invoice


def presented(steps):
    """Replays (key, production) presentations of N in CONTEXT through a file; returns, for each,
    whether it was refused as presented before. A key counts as a production key from the first
    step that presents it as one, as when the list of authority keys gains it."""
    out, listed = [], set()
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "ledger.json")
        for key, production in steps:
            if production:
                listed.add(key)
            book = ledger.load(path)
            ledger.promote(book, listed)
            refused = N in ledger.seen(book, CONTEXT, key, production)
            out.append(refused)
            if not refused:
                ledger.record(book, CONTEXT, key, production, [N])
                with open(path, "w") as f:
                    f.write(ledger.dumps(book))
    return out


def main():
    failed = 0

    def case(label, got, want):
        nonlocal failed
        ok = got == want
        failed += not ok
        print(f"{'PASS' if ok else 'FAIL'}  {label}")

    case("production, then production again: refused", presented([(PRODUCTION, True), (PRODUCTION, True)]), [False, True])
    case("another production key, same invoice: refused", presented([(PRODUCTION, True), ("0xa2", True)]), [False, True])
    case("forged key first, then production: accepted", presented([(FORGER, False), (PRODUCTION, True)]), [False, False])
    case("forged key twice: refused under that key", presented([(FORGER, False), (FORGER, False)]), [False, True])
    case("two keys that are not production: apart", presented([(FORGER, False), (TEST, False)]), [False, False])
    case("production first, then a test key: apart", presented([(PRODUCTION, True), (TEST, False)]), [False, False])
    # A key accepted while not a production key, then listed as one: its own list still counts.
    case("key listed as production later: refused", presented([("0xd4", False), ("0xd4", True)]), [False, True])
    # The same when the next proof after the listing comes under another production key: the key
    # listed later is folded into the shared list at that verification.
    book = ledger.record(ledger.empty(), CONTEXT, "0xd4", False, [N])
    case("listed later, then another production key: refused", (ledger.promote(book, {"0xd4", PRODUCTION}),
         book["by_key"], N in ledger.seen(book, CONTEXT, PRODUCTION, True)), (["0xd4"], {}, True))
    book = ledger.record(ledger.empty(), CONTEXT, FORGER, False, [N])
    case("a key not listed is not folded in", (ledger.promote(book, {PRODUCTION}),
         N in ledger.seen(book, CONTEXT, PRODUCTION, True)), ([], False))

    book = ledger.record(ledger.empty(), CONTEXT, PRODUCTION, True, [N])
    case("another context: apart", N in ledger.seen(book, OTHER_CONTEXT, PRODUCTION, True), False)

    old = json.dumps({CONTEXT: [N]})   # a file written before version 2
    book = ledger.loads(old)
    case("old file read as shared lists", N in ledger.seen(book, CONTEXT, PRODUCTION, True), True)
    case("old file written back as version 2", json.loads(ledger.dumps(book))["version"], 2)

    for label, text in (("empty file", ""), ("not JSON", "{"), ("a list", "[]"),
                        ("a newer version", json.dumps({"version": 3, "shared": {}, "by_key": {}})),
                        ("a context that is not hex", json.dumps({"ctx": [N]})),
                        ("nullifiers not a list", json.dumps({CONTEXT: N}))):
        try:
            ledger.loads(text)
            got = "read"
        except LedgerError:
            got = "refused"
        case(f"{label}: refused", got, "refused")
    case("no file: an empty ledger", ledger.load("/nonexistent/ledger.json"), ledger.empty())

    print("all cases behave as required" if not failed else f"{failed} case(s) WRONG")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
