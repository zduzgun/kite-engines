# KITE Studio Modular Engines Release Pipeline (`zduzgun/kite-engines`)

This directory contains the self-contained GitHub Actions release pipeline and manifest generator for publishing verified, SHA-256-pinned docking engine packages consumed by **KITE Studio's** one-click **Modular Docking Engine Installer**.

## Zero-GPL Boundary

KITE Studio desktop installers bundle **only** Apache-2.0 **AutoDock Vina `v1.2.7`**. Optional external engines (`QuickVina 2`, `QuickVina-W`, `smina`, `GNINA v1.3`, `KITE Apex`, `Boltz-2 GPU Affinity`, `AutoDock-GPU`) are published independently via `zduzgun/kite-engines` (or pinned directly to official upstream releases) and downloaded on demand by users into their per-user data directory with exact byte-size and FIPS 180-4 SHA-256 verification.

## Included Pipeline Assets

- `.github/workflows/release-engines.yml`: Cross-platform GitHub Actions workflow building:
  - **QuickVina 2 (`qvina2`)** — Windows x64 (`.zip`), macOS Universal (`arm64` + `x86_64` via `lipo`, `.tar.gz`), Linux x64 (`.tar.gz`)
  - **QuickVina-W (`qvina-w`)** — Windows x64 (`.zip`), macOS Universal (`arm64` + `x86_64` via `lipo`, `.tar.gz`), Linux x64 (`.tar.gz`)
  - **smina (`smina`)** — Linux x64 (also powers Windows WSL2 bridge) & macOS Universal (`.tar.gz`)
  - **GNINA v1.3 (`gnina_standalone`)** — Automatically hashes and pins the official upstream `https://github.com/gnina/gnina/releases/download/v1.3/gnina` release without redistributing the binary
  - **KITE Apex+ & Boltz-2 GPU Affinity (Apple Silicon Metal `macos-aarch64`)** — Optional `build-kite-metal-macos` workflow job & local script (`scripts/build_kite_metal_macos.sh`) compiling `kite-affinity` (Apache-2.0) and `kite-apex-plus-aff` (Apache-2.0 / LGPL-2.1 external) natively with Metal 3.1 / M5 Metal 4 MPP, ad-hoc Mach-O `arm64` signing, zero non-system dylib verification, and sidecar `.kaff` packaging.
  - **Manifest & Checksums** — Automatically generates `engine-registry.v1.json` and `SHA256SUMS.txt`, validates `sha256sum -c` and Zip-Slip path hygiene, and uploads all assets to the GitHub Release.
- `scripts/build_qvina.sh`, `scripts/build_qvina_win.sh`, `scripts/build_smina.sh`, `scripts/build_kite_metal_macos.sh`: Clean build scripts for CI runners and local Apple Silicon packaging.
- Root generator: [`../scripts/generate_engine_registry.mjs`](../scripts/generate_engine_registry.mjs)

## Publishing to `zduzgun/kite-engines`

1. Create the standalone release repository (once):
   ```bash
   gh repo create zduzgun/kite-engines --public --description "Verified SHA-256-pinned docking engine binaries and registry manifest for KITE Studio"
   ```
2. Copy `engines-release/.github`, `engines-release/scripts`, `scripts/generate_engine_registry.mjs` (into `scripts/`), and `crates/kite-studio-core/resources/engine-registry.v1.json` (into `base/engine-registry.v1.json`) into the `zduzgun/kite-engines` repo.
3. Push a release tag (e.g. `git tag v2026.12.25 && git push origin v2026.12.25`) or trigger **Actions → Build & Release Docking Engines → Run workflow**.
4. In KITE Studio, click **Tab 1 → Docking Engine → Advanced → Managed Engines → Check Registry Updates** to pull the latest signed-digest `engine-registry.v1.json` immediately without updating KITE Studio itself.
