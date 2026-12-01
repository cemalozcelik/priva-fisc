# Review log

A review of the whole repository, part by part, by Cemal Özçelik, who maintains it from December
2026. Each entry says what was read and run, what was found, what was changed (the commit) and what
is left open (the issue). Only what happened is written here.

Machine for every run below unless said otherwise: AMD Ryzen 7 8845HS, 30 GiB, Ubuntu 22.04.5,
toolchain of `tools/toolchain.env` installed with `tools/install_toolchain.sh`.

## 1 Dec 2026: before the review

- `sh tools/test.sh full` from a fresh clone at `d36b61a`: all passed in 2 h 9 min; the build in
  `starknet/pf_registry` gives the four class hashes declared on mainnet (pull request #2).
- A second full run with the largest process sampled once a second: compiling
  `noir/debtor_k2_m16384` grew to 25.9 GB in 28 seconds and was stopped by the sampler's guard;
  other compiles and `bb` steps reached 6 to 10.5 GB, where `tools/test.sh` says 6 GB. Open: #3.

## 1 Dec 2026: tools/pf.py

Read: all of `tools/pf.py` (667 lines). Run: `tools/test_cli.py` (68 cases, passed).

Found:

- The threshold was read through a float: `--threshold 1.005` was proved as 1.00 without a word,
  amounts over about 10^15 lost cents, a negative amount was passed on to the circuit, and `nan` or
  `inf` ended in a Python traceback. Changed: `parse_cents` reads it exactly and refuses anything
  but an amount with at most two decimals that fits a u64 of cents (commit 4284894, with six cases
  in `tools/test_cli.py`). The e-invoice test that builds a threshold above the total did so with
  a float; it now uses Decimal and checks that the refusal is not the parser's.
- `verify --ledger` records the nullifiers of a proof whose authority key is not listed (exit 2).
  Since anyone can sign a receipt with any receipt code under an unlisted key, and receipt codes are
  printed on invoices, a forged proof can make a genuine one be refused as presented before. This
  was found by reading, not run. Changing it changes what README and `tools/test_cli.py` show for
  invented invoices, so it is left open: #4.
- The kind of a proof is told from the number of its public values (17 for e-invoices, 7 + 2k for
  one buyer, 6 + 2k for a batch, a fixed number for an aggregate). These do not collide today; a
  circuit about one buyer with five slots would collide with the e-invoice statement. Not changed.
- The help of `prove --context` says "random if omitted"; with real files it is required (the code
  refuses without it). Changed: the help says so (commit e853f5b).
