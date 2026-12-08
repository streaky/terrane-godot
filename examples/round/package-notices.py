"""Collect notices for the generated release crate and its toolchain."""

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tomllib


def main(artifact, output):
    crate = artifact.resolve().parents[2]
    # Use the pin Terrane wrote for this crate, not rustup's ambient selection.
    with (crate / "rust-toolchain.toml").open("rb") as manifest:
        toolchain = tomllib.load(manifest)["toolchain"]["channel"]
    metadata = json.loads(subprocess.check_output([
        "rustup", "run", toolchain, "cargo", "metadata", "--offline", "--locked", "--format-version", "1",
        "--filter-platform", "x86_64-unknown-linux-gnu",
    ], cwd=crate))
    sysroot = Path(subprocess.check_output(
        ["rustup", "run", toolchain, "rustc", "--print", "sysroot"], cwd=crate, text=True
    ).strip())
    docs = sysroot / "share/doc/rust"
    shutil.copyfile(docs / "COPYRIGHT-library.html", output / "Rust-standard-library.html")
    shutil.copytree(docs / "licenses", output / "licenses")

    mit_terms = (output / "Signal-Run-MIT.txt").read_text(encoding="utf-8").split("Permission", 1)[1]
    (output / "Terrane-runtime-MIT.txt").write_text(
        "MIT License\n\nCopyright (c) The Terrane Project Contributors\n\nPermission" + mit_terms,
        encoding="utf-8",
    )
    mpl = json.loads((output / "Godot-third-party.json").read_text(encoding="utf-8"))["licenses"]["MPL-2.0"]
    packages = sorted((p for p in metadata["packages"] if p["source"]), key=lambda p: (p["name"], p["version"]))
    # Some published crates omit the license file from their archives.
    with (output / "Rust-dependencies.txt").open("w", encoding="utf-8") as notices:
        for package in packages:
            name, version = package["name"], package["version"]
            root = Path(package["manifest_path"]).parent
            files = {
                path for path in root.iterdir() if path.is_file()
                and path.name.upper().startswith(("LICENSE", "COPYRIGHT", "UNLICENSE", "NOTICE", "COPYING"))
            }
            if package["license_file"]:
                files.add(root / package["license_file"])
            print(f"\n=== {name} {version} ({package['license'] or 'see license files'}) ===", file=notices)
            if package["source"] == "registry+https://github.com/rust-lang/crates.io-index":
                print(f"Source: https://static.crates.io/crates/{name}/{name}-{version}.crate", file=notices)
            else:
                print(f"Source: {package['source']}", file=notices)
            if not files and package["license"] == "MPL-2.0" and package["repository"] == "https://github.com/godot-rust/gdext":
                print(f"\nCopyright (c) godot-rust; Bromeon and contributors.\n\n{mpl}", file=notices)
            elif not files and name == "yaml-rust2":
                print("\nCopyright 2015, Yuheng Chen.\nCopyright 2023, Ethiraric.\n\nPermission" + mit_terms, file=notices)
            elif not files and name == "nanoserde-derive":
                files.update(Path(p["manifest_path"]).with_name("LICENSE-MIT") for p in packages if p["name"] == "nanoserde")
                if not files:
                    raise ValueError(f"No redistribution notice found for {name} {version}")
            elif not files:
                raise ValueError(f"No redistribution notice found for {name} {version}")
            for path in sorted(files):
                print(f"\n--- {path.name} ---\n{path.read_text(encoding='utf-8')}", file=notices)


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
