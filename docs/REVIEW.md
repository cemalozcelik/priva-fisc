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

## 2 Dec 2026: tools/efi/

Read: all of the modules in `tools/efi/` (`efi_common.py`, `formats.py`, `buyer.py`, `keyhash.py`,
`poseidon2.py`, `leaf_request_inputs.py`, `leaf_response_inputs.py`, `batch_inputs.py`,
`debtor_inputs.py`, `synth_files.py`, `einvoice.py`, `opening.py`, `agg.py`; 3,077 lines), and the
parts of `noir/pf_efi/src/request.nr` and `einvoice.nr` they mirror. Run: `tools/efi/test_opening.py`
(25 cases, passed, 47 s). The tests of this part that compile the large circuits were not run again
here; they passed in the full runs of 1 Dec.

Found:

- `opening.py compare --taxpayer-cert` took the seller's tax number from the first `VATME-<number>`
  anywhere in the certificate's subject, so the same text in the common name was read when that
  name came first in the subject. Changed: only the organizationIdentifier attribute (2.5.4.97) is
  read, and a subject with none or more than one is a difference (commit 64abbc4, with two cases in
  `tools/efi/test_opening.py`).
- `pf.py verify` and `opening.py check` find the circuit of a proof about one buyer by trying the
  key of every circuit with its number of slots, deriving each key, and so compiling each circuit,
  when it is not compiled yet. A proof with 9 public values that fails under `debtor_k1` and
  `debtor_al_k1` (any invalid one does) makes the verifier compile `debtor_k1_m32768`; one with 11
  values compiles `debtor_k2_m16384`, which took 26 to 28 GB here (#3). The guard in `agg.compiled`
  watches free disk, not memory, and only for `debtor_k1_m32768`. Seen by reading and by a run with
  the key check stubbed out, which listed the circuits tried; not changed here, see #3.
- `keyhash.py --from-xml` and `opening.py compare --taxpayer-cert FILE.xml` take the first
  `X509Certificate` anywhere in the file, not the one in the signature of the request. In the
  messages seen so far there is only one. Not changed.
- `opening.py compare --taxpayer-cert` reads the Montenegrin form `VATME-<number>` only; for an
  Albanian taxpayer the seller always comes out different. Not changed; the Albanian format has no
  spot-check data yet.
- `formats.read_time` and the circuits accept a day up to 31 in every month (31 February). The
  schema's type would refuse it, and an authority would not sign it. Not changed.
- `keyhash.py`, `opening.py` and `agg.py` name their temporary input files with
  `tempfile._get_candidate_names`, a private function of Python's library. Not changed.
