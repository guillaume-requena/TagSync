#!/bin/bash
# Prepares the Python that TagSync.app carries for its bridge, so the Mac it runs on needs
# no Python, pip or Terminal. Run once (and again after changing a version below); the Xcode
# build copies the result into TagSync.app/Contents/Resources/python.
#
#   scripts/build_embedded_python.sh          → build/embedded-python/python
#
# Python: python-build-standalone (a relocatable CPython). Packages: the versions the bridge
# was tested with. Apple Silicon only for now.
set -euo pipefail

RELEASE=20261110
PYVER=3.11.18
ARCH=aarch64-apple-darwin
PACKAGES=(
    pyrekordbox==0.4.4 SQLAlchemy==2.0.49 sqlcipher3-wheels==0.5.7 numpy==2.4.4
    mutagen==1.47.0 construct==2.10.70 psutil==7.2.2 bidict==0.23.1
    python-dateutil==2.9.0.post0 packaging==26.0
)

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/embedded-python"
CACHE="$OUT/download"
NAME="cpython-$PYVER+$RELEASE-$ARCH-install_only_stripped.tar.gz"
URL="https://github.com/astral-sh/python-build-standalone/releases/download/$RELEASE/${NAME//+/%2B}"

mkdir -p "$CACHE"
if [[ ! -f "$CACHE/$NAME" ]]; then
    echo "Downloading $NAME…"
    curl -fL --retry 3 -o "$CACHE/$NAME.part" "$URL"
    curl -fsL --retry 3 -o "$CACHE/SHA256SUMS" \
        "https://github.com/astral-sh/python-build-standalone/releases/download/$RELEASE/SHA256SUMS"
    want="$(grep " $NAME\$" "$CACHE/SHA256SUMS" | cut -d' ' -f1)"
    got="$(shasum -a 256 "$CACHE/$NAME.part" | cut -d' ' -f1)"
    [[ -n "$want" && "$want" == "$got" ]] || { echo "[Error] checksum mismatch for $NAME"; exit 1; }
    mv "$CACHE/$NAME.part" "$CACHE/$NAME"
fi

rm -rf "$OUT/python" "$OUT/extract"
mkdir -p "$OUT/extract"
tar -xzf "$CACHE/$NAME" -C "$OUT/extract"
mv "$OUT/extract/python" "$OUT/python"
rmdir "$OUT/extract"
PY="$OUT/python/bin/python3"

echo "Installing ${#PACKAGES[@]} packages…"
"$PY" -I -m pip install --quiet --no-cache-dir --only-binary=:all: --disable-pip-version-check "${PACKAGES[@]}"
"$PY" -I -B -c "import pyrekordbox, sqlcipher3, sqlalchemy, numpy, mutagen; print('imports ok')"

# Trim what the bridge never uses.
LIB="$OUT/python/lib/python3.11"
rm -rf "$LIB"/{test,idlelib,tkinter,turtledemo,ensurepip,lib2to3,pydoc_data} \
       "$LIB"/lib-dynload/_tkinter* "$OUT/python/lib"/{libtcl*,libtk*,tcl*,tk*,itcl*,thread*} \
       "$OUT/python/share" "$OUT/python/include" "$OUT/python/lib/pkgconfig" \
       "$OUT/python/lib/libpython3.11.dylib"   # bin/python3.11 is static: the dylib is only for embedding
"$PY" -I -m pip uninstall --quiet -y setuptools pip
find "$OUT/python/bin" -type f ! -name "python3.11" -delete; find "$OUT/python/bin" -type l ! -name python3 -delete
find "$OUT/python" -name __pycache__ -type d -prune -exec rm -rf {} +
find "$LIB/site-packages" -type d \( -name tests -o -name testing \) -prune -exec rm -rf {} +
"$PY" -I -B -c "import pyrekordbox, sqlcipher3, sqlalchemy, numpy, mutagen; print('still ok after trimming')"
echo "Done: $(du -sh "$OUT/python" | cut -f1) in $OUT/python"
