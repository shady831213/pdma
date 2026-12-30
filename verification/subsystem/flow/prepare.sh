#!/usr/bin/env bash
# Build both software images locally and capture the native RTL snapshot.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
source "$root/tools/rtl-flow/environment.sh"
out=$(realpath -m "${1:?Usage: prepare.sh NEW_OUTPUT}")
pdma_new_run "$out"
cp "${PDMA_BOARD:-$root/firmware/reference/platform.toml}" "$out/platform.toml"
export PDMA_BOARD="$out/platform.toml"
cd "$root"
contract=model/modeling/crates/contract/Cargo.toml
cargo run --locked --manifest-path "$contract" --features export-rtl-layout \
    --bin pdma-rtl-layout -- --subsystem --check subsystem/src/generated/contract.veryl
cargo run --locked --manifest-path "$contract" --features export-rtl-layout \
    --bin pdma-rtl-layout -- --check rtl/src/dma/generated/contract.veryl
for view in maps registers records; do
    cargo run --locked --manifest-path "$contract" --bin pdma-fw-layout -- \
        "--$view" --check "firmware/src/layout/$view.rs"
done
toolchain="+${PDMA_FW_TOOLCHAIN:-nightly}"
rustc "$toolchain" -Vv > "$out/rustc.txt"
target=riscv32imac-unknown-none-elf
fw_target=${CARGO_TARGET_DIR:-firmware/target}
build_firmware() {
    local image=$1
    shift
    cargo "$toolchain" build --manifest-path firmware/Cargo.toml --target-dir "$fw_target" \
        -p pdma-reference --locked --release --target "$target" -Z build-std=core,alloc "$@"
    cp "$fw_target/$target/release/pdma-reference" "$out/$image.elf"
}
build_firmware firmware
build_firmware mailbox --features mailbox-test
# The ISS and runner are separate executables. The simulator links the
# native DPI archive on its own host, against its local system libraries.
manifest=verification/subsystem/Cargo.toml
target_dir=${CARGO_TARGET_DIR:-verification/subsystem/target}
host=$(awk '/^host:/ { print $2 }' "$out/rustc.txt")
RUSTFLAGS="-C target-feature=+crt-static" cargo "$toolchain" build --manifest-path "$manifest" \
    --locked --target "$host" --target-dir "$target_dir" -p pdma-iss -p pdma-cosim
cargo "$toolchain" build --manifest-path "$manifest" --locked --target-dir "$target_dir" --release -p pdma-dpi
cp "$target_dir/$host/debug/pdma-iss" "$out/iss"
cp "$target_dir/$host/debug/pdma-cosim" "$out/cosim"
cp "$target_dir/release/libpdma_dpi.a" "$out/"
cargo run --locked --manifest-path "$contract" --features export-sv --bin pdma-sv-records \
    -- --subsystem --write "$out/control.sv"
(cd "$out" && sha256sum platform.toml firmware.elf mailbox.elf iss cosim rustc.txt libpdma_dpi.a control.sv > software.sha256)
bash tools/rtl-flow/snapshot.sh "$out/rtl" subsystem
python3 -m rtl.flow.dut_binding --subsystem "$out/rtl" > "$out/subsystem_binding.svh"
(cd "$out" && sha256sum subsystem_binding.svh >> software.sha256)
echo PDMA_SUBSYSTEM_PREPARED
