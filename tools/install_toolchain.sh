#!/bin/sh
# Install the toolchain of tools/toolchain.env under ${PF_TOOLCHAIN:-$HOME/.pf-toolchain}, from the
# official release of each tool for this host (Linux x86_64 or macOS arm64), without sudo:
#
#   sh tools/install_toolchain.sh
#   . tools/toolchain.env
#
# Every file this script downloads is checked against the SHA-256 written below before it is
# used; the sums of the release archives are the ones GitHub and static.rust-lang.org publish for
# them. Two things come by git and are checked by commit id instead: Garaga, and the one git
# dependency of its Rust extension (lambdaworks-math, pinned in Garaga's Cargo files). Python
# packages are installed with pip --require-hashes: those of tools/pf.py from
# tools/toolchain-requirements.txt, Garaga's from the hashes in its own uv.lock at that commit, and
# the build backends of its one dependency published only as source from
# tools/garaga-build-requirements.txt. Python 3.12 is the standalone build of
# astral-sh/python-build-standalone on both hosts, not a python.org release.
#
# Running it again does nothing for a tool that is in place: each directory keeps the sum of what
# it was installed from in a file named .installed. Archives are kept in downloads/.
#
# Needs: curl, tar, git, and a C compiler and linker for Garaga's Rust extension (on macOS the
# command line tools); on Linux, glibc 2.34 or later (bb and starknet-devnet are built against it).
# Disk: about 2.4 GB under the toolchain directory.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PF="${PF_TOOLCHAIN:-$HOME/.pf-toolchain}"
mkdir -p "$PF"
PF="$(cd "$PF" && pwd)"
# Nothing from the user's own site-packages may stand in for a package installed here.
export PYTHONNOUSERSITE=1
GARAGA_REV=d97b4d3269fe83ac1a4587d23469e78e9ebe20e9
RUST_VERSION=1.100.1
GH=https://github.com

case "$(uname -s)-$(uname -m)" in
Linux-x86_64)
    glibc="$(getconf GNU_LIBC_VERSION 2>/dev/null | sed 's/^glibc //')"
    case "$glibc" in
    2.[0-9]|2.[0-2][0-9]|2.3[0-3]|"")
        echo "install_toolchain.sh: bb and starknet-devnet need glibc 2.34 or later, this host has ${glibc:-none}" >&2
        exit 1 ;;
    esac
    TRIPLE=x86_64-unknown-linux-gnu
    NOIR_SUM=a62f5b44a6db8ca8f0c20f841aa788ea56776e5aaf2ebd672c02dcf397901264
    BB_FILE=barretenberg-amd64-linux.tar.gz
    BB_SUM=6a310ede6457cf47e6dcf11f8d6b59dd709328c272a70c03afb1417c5a798b67
    SCARB_SUM=f843978ef990c7a5cdee52a7914846d002c303fc910a0deaf6f99fba07cdc9c9
    SNF_SUM=e412c222c989616f71c7c60db1cb51a936880185cd272705cd04ca7b10d56376
    USC_SUM=6a3a0bd3819bf92536c627c74122b211a48fe11432350d75a235572c61e111a2
    DEVNET_SUM=4d48daa0b48054d74ed48e69f4983d36f9df11ce9e3735158c35d3ffed8d99fd
    PY_SUM=6774c7f49ee21c1723f7ac91961a5bf9f3ee3ae6e4d82ff58bd358958b546461
    RUSTUP_SUM=b1c8cb14e30889e7e2999e6b69e62d9e9b9ffc0f4df8180564d306d9680e6c55
    ;;
Darwin-arm64)
    TRIPLE=aarch64-apple-darwin
    NOIR_SUM=ac2166fc06fe289fd2524f9eb9da228550159c976e88c1013bfc6d0e0b4a2309
    BB_FILE=barretenberg-arm64-darwin.tar.gz
    BB_SUM=48bd18a7d53781a2820e7538dfd89584ca5b4d76c7908e8be4910ce994e7c35e
    SCARB_SUM=366759fc8e3180a03c6704038cfae16643eb46280f62cd211ef4a13bf047e624
    SNF_SUM=3aa02a19e07d04570acc34006de93b0e3fe72df87d1ee3fadd576a5e78f21b0b
    USC_SUM=3067d723cfd5b81a67e76318f4365ce3debebfccd3c3b2ee39f17a7fe032124f
    DEVNET_SUM=997414804ea5d480ca73074f5b2217ac200200b14be4cb8fb88c4d3bd95ad640
    PY_SUM=431b99a9c2cdd37ad9b06e425be0e520d2dbce0552abe454257abef592fe3634
    RUSTUP_SUM=63752a1919a3a4793173ec70f8f212621a7ce38ba6a246095984482f4de20f9f
    ;;
*)
    echo "install_toolchain.sh: no release is pinned for $(uname -s) $(uname -m)" >&2
    exit 1
    ;;
esac

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# fetch URL SUM: put the file in $PF/downloads (once) and stop unless its SHA-256 is SUM
fetch() {
    f="$PF/downloads/$(basename "$1" | sed 's/%2B/+/g')"
    if [ ! -f "$f" ] || [ "$(sha256 "$f")" != "$2" ]; then
        echo "fetch $1"
        curl -sSfL --retry 3 -m 900 -o "$f.part" "$1"
        mv "$f.part" "$f"
    fi
    got="$(sha256 "$f")"
    if [ "$got" != "$2" ]; then
        echo "install_toolchain.sh: $f has SHA-256 $got, expected $2" >&2
        exit 1
    fi
    FETCHED="$f"
}

# done_already DIR SUM [FILE]: true if DIR was installed from the archive with SUM and FILE in it
# (if named) is still there
done_already() {
    [ -f "$1/.installed" ] && [ "$(cat "$1/.installed")" = "$2" ] && { [ -z "${3:-}" ] || [ -x "$1/$3" ]; }
}

# unpack NAME URL SUM STRIP EXE: unpack the checked archive into $PF/NAME, dropping STRIP leading
# path components, and check that the executable EXE is there
unpack() {
    name="$1"; url="$2"; sum="$3"; strip="$4"; exe="$5"
    if done_already "$PF/$name" "$sum" "$exe"; then echo "$name: in place"; return; fi
    fetch "$url" "$sum"
    rm -rf "$PF/$name.new"; mkdir -p "$PF/$name.new"
    tar -xzf "$FETCHED" -C "$PF/$name.new" --strip-components "$strip"
    [ -x "$PF/$name.new/$exe" ] || { echo "install_toolchain.sh: no $exe in $FETCHED" >&2; exit 1; }
    printf '%s\n' "$sum" >"$PF/$name.new/.installed"
    rm -rf "$PF/$name"; mv "$PF/$name.new" "$PF/$name"
    echo "$name: installed"
}

mkdir -p "$PF/downloads"

# Noir: the archive holds nargo and its companions at the top; nargo is expected in nargo/bin.
if done_already "$PF/nargo" "$NOIR_SUM" bin/nargo; then echo "nargo: in place"; else
    fetch "$GH/noir-lang/noir/releases/download/v1.0.0/noir-$TRIPLE.tar.gz" "$NOIR_SUM"
    rm -rf "$PF/nargo.new"; mkdir -p "$PF/nargo.new/bin"
    tar -xzf "$FETCHED" -C "$PF/nargo.new/bin"
    [ -x "$PF/nargo.new/bin/nargo" ] || { echo "install_toolchain.sh: no nargo in $FETCHED" >&2; exit 1; }
    printf '%s\n' "$NOIR_SUM" >"$PF/nargo.new/.installed"
    rm -rf "$PF/nargo"; mv "$PF/nargo.new" "$PF/nargo"
    echo "nargo: installed"
fi
unpack bb "$GH/AztecProtocol/aztec-packages/releases/download/v6.0.0/$BB_FILE" "$BB_SUM" 0 bb
unpack scarb "$GH/software-mansion/scarb/releases/download/v2.22.0/scarb-v2.22.0-$TRIPLE.tar.gz" "$SCARB_SUM" 1 bin/scarb
unpack snfoundry "$GH/foundry-rs/starknet-foundry/releases/download/v0.64.1/starknet-foundry-v0.64.1-$TRIPLE.tar.gz" "$SNF_SUM" 1 bin/sncast
unpack usc "$GH/software-mansion/universal-sierra-compiler/releases/download/v2.11.0/universal-sierra-compiler-v2.11.0-$TRIPLE.tar.gz" "$USC_SUM" 1 bin/universal-sierra-compiler
unpack devnet "$GH/0xSpaceShard/starknet-devnet/releases/download/v0.12.0/starknet-devnet-$TRIPLE.tar.gz" "$DEVNET_SUM" 0 starknet-devnet
# Python 3.12: python.org publishes no build for Linux and an installer package for macOS, so the
# standalone build that uv and others use, on both hosts.
unpack python "$GH/astral-sh/python-build-standalone/releases/download/20261124/cpython-3.12.16%2B20261124-$TRIPLE-install_only.tar.gz" "$PY_SUM" 1 bin/python3

REQ="$ROOT/tools/toolchain-requirements.txt"
REQ_SUM="$(sha256 "$REQ")"
if done_already "$PF/python/lib" "$REQ_SUM"; then echo "python packages: in place"; else
    "$PF/python/bin/python3" -m pip install -q --disable-pip-version-check --require-hashes --only-binary :all: -r "$REQ"
    printf '%s\n' "$REQ_SUM" >"$PF/python/lib/.installed"
    echo "python packages: installed"
fi

# Rust, through rustup, both kept under the toolchain directory.
export RUSTUP_HOME="$PF/rustup" CARGO_HOME="$PF/cargo"
if done_already "$PF/cargo" "$RUSTUP_SUM $RUST_VERSION" bin/rustc; then echo "rust: in place"; else
    fetch "https://static.rust-lang.org/rustup/archive/1.29.3/$TRIPLE/rustup-init" "$RUSTUP_SUM"
    chmod +x "$FETCHED"
    "$FETCHED" -y -q --no-modify-path --profile minimal --default-toolchain "$RUST_VERSION"
    printf '%s\n' "$RUSTUP_SUM $RUST_VERSION" >"$PF/cargo/.installed"
    echo "rust: installed"
fi
export PATH="$PF/cargo/bin:$PATH"

# Garaga from source at the pinned commit, into its own Python environment.
BUILD_REQ="$ROOT/tools/garaga-build-requirements.txt"
GARAGA_STAMP="$GARAGA_REV $(sha256 "$BUILD_REQ")"
if done_already "$PF/garaga-venv" "$GARAGA_STAMP" bin/garaga; then echo "garaga: in place"; else
    [ -d "$PF/garaga/.git" ] || { rm -rf "$PF/garaga"; git init -q "$PF/garaga"; }
    git -C "$PF/garaga" fetch -q --depth 1 "$GH/keep-starknet-strange/garaga.git" "$GARAGA_REV"
    git -C "$PF/garaga" checkout -q --force FETCH_HEAD
    if [ "$(git -C "$PF/garaga" rev-parse HEAD)" != "$GARAGA_REV" ]; then
        echo "install_toolchain.sh: Garaga is not at $GARAGA_REV" >&2; exit 1
    fi
    rm -rf "$PF/garaga-venv"
    "$PF/python/bin/python3" -m venv "$PF/garaga-venv"
    # Garaga's dependencies and its build backend, with the hashes of its uv.lock.
    "$PF/python/bin/python3" -I - "$PF/garaga/uv.lock" >"$PF/garaga-venv/requirements.txt" <<'EOF'
import sys, tomllib
lock = {p["name"]: p for p in tomllib.load(open(sys.argv[1], "rb"))["package"]}
markers, todo = {}, [("garaga", None), ("maturin", None)]
while todo:
    name, marker = todo.pop()
    if name in markers and (markers[name] is None or markers[name] == marker):
        continue
    markers[name] = None if name in markers else marker
    for dep in lock[name].get("dependencies", []):
        todo.append((dep["name"], dep.get("marker", markers[name])))
for name in sorted(markers):
    p = lock[name]
    if "editable" in p.get("source", {}):
        continue
    hashes = [w["hash"] for w in p.get("wheels", [])] + ([p["sdist"]["hash"]] if "sdist" in p else [])
    m = f" ; {markers[name]}" if markers[name] else ""
    print(f'{name}=={p["version"]}{m} ' + " ".join("--hash=" + h for h in hashes))
EOF
    # starknet-py is published as source only; its build backends are installed first, with hashes,
    # and it is built without an isolated environment, which pip would fill without checking.
    "$PF/garaga-venv/bin/pip" install -q --disable-pip-version-check --require-hashes --no-deps -r "$BUILD_REQ"
    "$PF/garaga-venv/bin/pip" install -q --disable-pip-version-check --require-hashes --no-build-isolation \
        -r "$PF/garaga-venv/requirements.txt"
    # The build backend runs `maturin` by name, so the environment goes first on the path.
    PATH="$PF/garaga-venv/bin:$PATH" "$PF/garaga-venv/bin/pip" install -q --disable-pip-version-check \
        --no-deps --no-build-isolation "$PF/garaga"
    printf '%s\n' "$GARAGA_STAMP" >"$PF/garaga-venv/.installed"
    echo "garaga: installed"
fi

echo
echo "Installed under $PF:"
"$PF/nargo/bin/nargo" --version
"$PF/bb/bb" --version
"$PF/scarb/bin/scarb" --version
"$PF/snfoundry/bin/snforge" --version
"$PF/snfoundry/bin/sncast" --version
"$PF/usc/bin/universal-sierra-compiler" --version
"$PF/devnet/starknet-devnet" --version
"$PF/python/bin/python3" -c 'import sys, lxml, cryptography; print("python", sys.version.split()[0], "lxml", lxml.__version__, "cryptography", cryptography.__version__)'
"$PF/cargo/bin/rustc" --version
"$PF/garaga-venv/bin/garaga" --version
