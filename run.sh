#!/usr/bin/env bash
set -euo pipefail

# Contrato de execução:
#   ./run.sh --data-dir CAMINHO --input CAMINHO --output CAMINHO

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_PATH="$SCRIPT_DIR/target/release/engine"

if ! command -v cargo >/dev/null 2>&1 && [ -x "${HOME:-}/.cargo/bin/cargo" ]; then
    export PATH="$HOME/.cargo/bin:$PATH"
fi

NEEDS_BUILD=0
if [ ! -x "$BIN_PATH" ]; then
    NEEDS_BUILD=1
elif [ "$SCRIPT_DIR/Cargo.toml" -nt "$BIN_PATH" ] || [ -n "$(find "$SCRIPT_DIR/src" -type f -newer "$BIN_PATH" -print -quit 2>/dev/null)" ]; then
    NEEDS_BUILD=1
fi

if [ "$NEEDS_BUILD" -eq 1 ]; then
    if ! command -v cargo >/dev/null 2>&1; then
        echo "Erro: 'cargo' não encontrado no PATH e o binário '$BIN_PATH' precisa ser compilado." >&2
        echo "Instale o toolchain Rust (rustup/cargo) conforme documentado no README.md." >&2
        exit 1
    fi
    cargo build --release --manifest-path "$SCRIPT_DIR/Cargo.toml" --quiet
fi

exec "$BIN_PATH" run "$@"
