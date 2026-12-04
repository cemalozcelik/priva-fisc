"""The verifier's ledger of nullifiers (`pf.py verify --ledger FILE`).

A nullifier counts only when the receipt behind it is the authority's. Anyone can sign a receipt
under a key of their own, and receipt codes are printed on invoices, so a proof under such a key
could otherwise put the nullifier of a genuine invoice into the ledger and have that invoice
refused later as presented before (issue #4). The ledger therefore keeps two kinds of list:

  shared   for each context, the nullifiers of proofs under a PRODUCTION authority key. All
           production keys share it: after a change of key the authority can sign a new answer
           that lists the same invoices again, under another key.
  by key   for each authority key that is not a production key (listed for a test environment,
           or not listed at all) and each context, the nullifiers of proofs under that key. Such
           proofs are compared with and recorded in their key's own list only, so they cannot
           touch the shared one, and a repeat under the same key is still refused.

A key that becomes a production key later keeps what was recorded under it. The ledger learns
that a key was listed only at a later verification, so that is where it is folded in: before
anything is compared, the own lists of every key that the list of authority keys now names as a
production key are added to the shared lists and dropped (`promote`). An invoice accepted while
its key was not yet listed is then not accepted a second time, under that key or another
production key.

The file, version 2:

  {"version": 2, "shared": {CONTEXT: [NULLIFIER, ...]},
   "by_key": {KEY_HASH: {CONTEXT: [NULLIFIER, ...]}}}

A file written before version 2 maps each context straight to its nullifiers, whatever the key.
It is read as it is, all of it as shared lists (that is what it was), and written back in
version 2 the next time something is recorded. Anything else is refused with the reason, never
taken for an empty ledger.

Contexts, key hashes and nullifiers are written as `pf.py` prints them: lowercase hexadecimal
with 0x and no leading zeros.
"""
import json
import re

VERSION = 2
HEX = re.compile(r"0x[0-9a-f]+")


class LedgerError(ValueError):
    """The file is not a ledger this tool can read."""


def empty():
    return {"version": VERSION, "shared": {}, "by_key": {}}


def _lists(mapping, where):
    """{context: [nullifier, ...]} checked and copied."""
    if not isinstance(mapping, dict):
        raise LedgerError(f"{where} is not a mapping of contexts to nullifiers")
    out = {}
    for context, values in mapping.items():
        if not HEX.fullmatch(context) or not isinstance(values, list) \
                or not all(isinstance(v, str) and HEX.fullmatch(v) for v in values):
            raise LedgerError(f"{where}: {context!r} is not a context with a list of nullifiers")
        out[context] = list(values)
    return out


def loads(text):
    """A ledger from the text of its file."""
    try:
        data = json.loads(text)
    except ValueError:
        raise LedgerError("the file is not JSON")
    if not isinstance(data, dict):
        raise LedgerError("the file is not a ledger")
    if "version" not in data:
        # Before version 2: contexts straight to nullifiers, all of them shared.
        return {"version": VERSION, "shared": _lists(data, "the ledger"), "by_key": {}}
    if data.get("version") != VERSION or set(data) != {"version", "shared", "by_key"}:
        raise LedgerError(f"a ledger of version {data.get('version')!r}; this tool reads version {VERSION}")
    by_key = data["by_key"]
    if not isinstance(by_key, dict) or not all(HEX.fullmatch(k) for k in by_key):
        raise LedgerError("by_key is not a mapping of key hashes")
    return {"version": VERSION, "shared": _lists(data["shared"], "shared"),
            "by_key": {k: _lists(v, f"by_key {k}") for k, v in by_key.items()}}


def load(path):
    """The ledger in `path`; an empty one if there is no such file."""
    try:
        with open(path) as f:
            text = f.read()
    except FileNotFoundError:
        return empty()
    return loads(text)


def promote(ledger, production_keys):
    """Folds the own lists of keys that are production keys now into the shared lists. Returns
    the key hashes folded in."""
    folded = sorted(k for k in ledger["by_key"] if k in production_keys)
    for key in folded:
        for context, values in ledger["by_key"].pop(key).items():
            ledger["shared"][context] = sorted(set(ledger["shared"].get(context, [])) | set(values))
    return folded


def seen(ledger, context, key_hash, production):
    """The nullifiers a proof in this context under this authority key is compared with. Call
    `promote` first."""
    lists = ledger["shared"] if production else ledger["by_key"].get(key_hash, {})
    return set(lists.get(context, []))


def record(ledger, context, key_hash, production, nullifiers):
    """The ledger with these nullifiers recorded where a proof under this key belongs."""
    if production:
        lists = ledger["shared"]
    else:
        lists = ledger["by_key"].setdefault(key_hash, {})
    lists[context] = sorted(set(lists.get(context, [])) | set(nullifiers))
    return ledger


def dumps(ledger):
    return json.dumps(ledger, indent=1)
