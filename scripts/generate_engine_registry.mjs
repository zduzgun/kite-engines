#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
/**
 * Deterministic generator for `engine-registry.v1.json` and `SHA256SUMS.txt`
 * used by the `zduzgun/kite-engines` GitHub Releases pipeline (Phase 2).
 *
 * Scans a staged release artifacts directory, computes exact byte lengths and
 * SHA-256 digests, binds release download URLs strictly within the manifest's
 * HTTPS allowlist, optionally merges upstream pinned metadata (e.g. official
 * GNINA v1.3 Linux x86_64 release), and validates the resulting manifest.
 */

import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const SCRIPT_DIR = path.dirname(fileURLToPath(import.meta.url));
const DEFAULT_BASE_MANIFEST = path.resolve(
  SCRIPT_DIR,
  '..',
  'crates',
  'kite-studio-core',
  'resources',
  'engine-registry.v1.json'
);

/**
 * Canonical mapping from release asset filename to `(engineId, platformKeys, archiveFormat, binaryRelPath)`.
 * macOS Universal (`arm64` + `x86_64`) archives map cleanly to both `macos-aarch64` and `macos-x86_64`.
 */
export const RELEASE_ASSET_RULES = Object.freeze([
  // QuickVina 2
  {
    filename: 'qvina2-macos-universal.tar.gz',
    engineId: 'qvina2',
    platforms: ['macos-aarch64', 'macos-x86_64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'qvina2',
  },
  {
    filename: 'qvina2-linux-x86_64.tar.gz',
    engineId: 'qvina2',
    platforms: ['linux-x86_64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'qvina2',
  },
  {
    filename: 'qvina2-windows-x86_64.zip',
    engineId: 'qvina2',
    platforms: ['windows-x86_64'],
    archiveFormat: 'zip',
    binaryRelPath: 'qvina2.exe',
  },

  // QuickVina-W
  {
    filename: 'qvina-w-macos-universal.tar.gz',
    engineId: 'qvina_w',
    platforms: ['macos-aarch64', 'macos-x86_64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'qvina-w',
  },
  {
    filename: 'qvina-w-linux-x86_64.tar.gz',
    engineId: 'qvina_w',
    platforms: ['linux-x86_64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'qvina-w',
  },
  {
    filename: 'qvina-w-windows-x86_64.zip',
    engineId: 'qvina_w',
    platforms: ['windows-x86_64'],
    archiveFormat: 'zip',
    binaryRelPath: 'qvina-w.exe',
  },

  // smina (macOS Universal + Linux x86_64, which also powers Windows WSL2)
  {
    filename: 'smina-macos-universal.tar.gz',
    engineId: 'smina',
    platforms: ['macos-aarch64', 'macos-x86_64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'smina',
  },
  {
    filename: 'smina-linux-x86_64.tar.gz',
    engineId: 'smina',
    platforms: ['linux-x86_64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'smina',
  },

  // Optional KITE Apex release bundles (when published to zduzgun/kite-engines)
  {
    filename: 'kite-apex-macos-universal.tar.gz',
    engineId: 'kite_apex',
    platforms: ['macos-aarch64', 'macos-x86_64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'kite',
  },
  // Apple Silicon Metal 3.1 / M5 Metal 4 MPP Apex+ bundle supersedes universal on macos-aarch64
  {
    filename: 'kite-apex-plus-aff-macos-aarch64.tar.gz',
    engineId: 'kite_apex',
    platforms: ['macos-aarch64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'kite-apex-plus-aff',
  },
  {
    filename: 'kite-apex-linux-x86_64.tar.gz',
    engineId: 'kite_apex',
    platforms: ['linux-x86_64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'kite',
  },
  {
    filename: 'kite-apex-windows-x86_64.zip',
    engineId: 'kite_apex',
    platforms: ['windows-x86_64'],
    archiveFormat: 'zip',
    binaryRelPath: 'kite.exe',
  },

  // Optional Boltz-2 GPU Affinity bundles (CUDA on Linux/Windows; Apple Silicon Metal on macOS arm64)
  {
    filename: 'kite-affinity-macos-aarch64.tar.gz',
    engineId: 'boltz2_affinity',
    platforms: ['macos-aarch64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'kite-affinity',
  },
  {
    filename: 'kite-affinity-linux-x86_64.tar.gz',
    engineId: 'boltz2_affinity',
    platforms: ['linux-x86_64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'kite-affinity',
  },
  {
    filename: 'kite-affinity-windows-x86_64.zip',
    engineId: 'boltz2_affinity',
    platforms: ['windows-x86_64'],
    archiveFormat: 'zip',
    binaryRelPath: 'kite-affinity.exe',
  },

  // Optional AutoDock-GPU bundles (Phase 3)
  {
    filename: 'autodock-gpu-linux-x86_64.tar.gz',
    engineId: 'autodock_gpu',
    platforms: ['linux-x86_64'],
    archiveFormat: 'tar_gz',
    binaryRelPath: 'autodock_gpu_128wi',
  },
  {
    filename: 'autodock-gpu-windows-x86_64.zip',
    engineId: 'autodock_gpu',
    platforms: ['windows-x86_64'],
    archiveFormat: 'zip',
    binaryRelPath: 'autodock_gpu_128wi.exe',
  },
]);

export function sha256File(filePath) {
  const hash = crypto.createHash('sha256');
  const data = fs.readFileSync(filePath);
  hash.update(data);
  return {
    sha256: hash.digest('hex'),
    sizeBytes: data.byteLength,
  };
}

export function isValidSha256Hex(hex) {
  return typeof hex === 'string' && /^[0-9a-f]{64}$/.test(hex);
}

/**
 * Validates every artifact URL & digest in a generated `engine-registry.v1.json` manifest.
 */
export function validateGeneratedManifest(manifest) {
  if (!manifest || manifest.schema_version !== 1) {
    throw new Error(`Invalid manifest schema_version: ${manifest?.schema_version}`);
  }
  const prefixes = Array.isArray(manifest.allowed_https_prefixes)
    ? manifest.allowed_https_prefixes
    : [];
  if (prefixes.length === 0) {
    throw new Error('Manifest allowed_https_prefixes must be non-empty');
  }
  if (!Array.isArray(manifest.engines) || manifest.engines.length === 0) {
    throw new Error('Manifest engines array must be non-empty');
  }
  const seenIds = new Set();
  for (const engine of manifest.engines) {
    if (!engine?.id || seenIds.has(engine.id)) {
      throw new Error(`Duplicate or missing engine id: ${engine?.id}`);
    }
    seenIds.add(engine.id);
    for (const [plat, art] of Object.entries(engine.artifacts || {})) {
      if (!art?.url || !art.url.startsWith('https://')) {
        throw new Error(`Artifact ${engine.id}/${plat} URL must use HTTPS: ${art?.url}`);
      }
      if (!prefixes.some((p) => art.url.startsWith(p))) {
        throw new Error(
          `Artifact ${engine.id}/${plat} URL is outside allowed_https_prefixes: ${art.url}`
        );
      }
      if (!isValidSha256Hex(art.sha256)) {
        throw new Error(`Artifact ${engine.id}/${plat} has invalid sha256: ${art.sha256}`);
      }
      if (!Number.isInteger(art.size_bytes) || art.size_bytes <= 0) {
        throw new Error(`Artifact ${engine.id}/${plat} has invalid size_bytes: ${art.size_bytes}`);
      }
      if (
        !art.binary_rel_path ||
        art.binary_rel_path.includes('..') ||
        art.binary_rel_path.startsWith('/') ||
        art.binary_rel_path.includes('\\')
      ) {
        throw new Error(
          `Artifact ${engine.id}/${plat} has unsafe binary_rel_path: ${art.binary_rel_path}`
        );
      }
    }
  }
  return true;
}

/**
 * Generates an updated `engine-registry.v1.json` object and `SHA256SUMS.txt` content
 * from a base manifest and a directory of built release archives.
 */
export function generateEngineRegistry({
  baseManifest,
  artifactsDir,
  tag,
  repo = 'zduzgun/kite-engines',
  upstreamPins = [],
}) {
  if (!tag || !/^[A-Za-z0-9._-]+$/.test(tag)) {
    throw new Error(`Invalid release tag: ${tag}`);
  }
  const manifest = structuredClone(baseManifest);
  const downloadBase = `https://github.com/${repo}/releases/download/${tag}/`;
  const checksumRows = [];
  const matchedAssets = [];

  if (artifactsDir && fs.existsSync(artifactsDir)) {
    const entries = fs
      .readdirSync(artifactsDir, { withFileTypes: true })
      .filter((d) => d.isFile())
      .map((d) => d.name)
      .sort((a, b) => a.localeCompare(b));

    const ruleByName = new Map(RELEASE_ASSET_RULES.map((r) => [r.filename, r]));

    for (const filename of entries) {
      if (filename === 'SHA256SUMS.txt' || filename === 'engine-registry.v1.json') {
        continue;
      }
      const fullPath = path.join(artifactsDir, filename);
      const { sha256, sizeBytes } = sha256File(fullPath);
      checksumRows.push({ filename, sha256, sizeBytes });

      const rule = ruleByName.get(filename);
      if (!rule) continue;

      const engine = manifest.engines.find((e) => e.id === rule.engineId);
      if (!engine) {
        throw new Error(`Rule references unknown engineId "${rule.engineId}" in base manifest`);
      }
      if (!engine.artifacts || typeof engine.artifacts !== 'object') {
        engine.artifacts = {};
      }
      const spec = {
        url: `${downloadBase}${filename}`,
        sha256,
        size_bytes: sizeBytes,
        archive_format: rule.archiveFormat,
        binary_rel_path: rule.binaryRelPath,
      };
      for (const plat of rule.platforms) {
        engine.artifacts[plat] = { ...spec };
        if (Array.isArray(engine.unsupported_os)) {
          const osPrefix = plat.split('-')[0];
          engine.unsupported_os = engine.unsupported_os.filter(
            (u) =>
              String(u).toLowerCase() !== plat.toLowerCase() &&
              String(u).toLowerCase() !== osPrefix.toLowerCase()
          );
        }
      }
      matchedAssets.push({ filename, engineId: rule.engineId, platforms: rule.platforms, sha256, sizeBytes });
    }
  }

  // Merge optional upstream-pinned artifacts (e.g. official GNINA v1.3 Linux x86_64 release)
  for (const pin of upstreamPins) {
    if (!pin?.engine_id || !pin?.platform || !pin?.url || !pin?.sha256) continue;
    const engine = manifest.engines.find((e) => e.id === pin.engine_id);
    if (!engine) continue;
    if (!engine.artifacts || typeof engine.artifacts !== 'object') {
      engine.artifacts = {};
    }
    engine.artifacts[pin.platform] = {
      url: pin.url,
      sha256: String(pin.sha256).trim().toLowerCase(),
      size_bytes: Number(pin.size_bytes),
      archive_format: pin.archive_format || 'raw_binary',
      binary_rel_path: pin.binary_rel_path,
    };
  }

  manifest.registry_url = `https://github.com/${repo}/releases/latest/download/engine-registry.v1.json`;
  validateGeneratedManifest(manifest);

  const manifestJson = `${JSON.stringify(manifest, null, 2)}\n`;
  const manifestSha = crypto.createHash('sha256').update(manifestJson, 'utf8').digest('hex');
  const allSums = [
    ...checksumRows,
    { filename: 'engine-registry.v1.json', sha256: manifestSha, sizeBytes: Buffer.byteLength(manifestJson, 'utf8') },
  ].sort((a, b) => a.filename.localeCompare(b.filename));

  const sha256SumsText = `${allSums.map((r) => `${r.sha256}  ${r.filename}`).join('\n')}\n`;

  return {
    manifest,
    manifestJson,
    manifestSha,
    sha256SumsText,
    matchedAssets,
    checksumRows: allSums,
  };
}

function parseCliArgs(argv) {
  const opts = {
    baseManifest: DEFAULT_BASE_MANIFEST,
    artifactsDir: '',
    tag: '',
    repo: 'zduzgun/kite-engines',
    outManifest: '',
    outSums: '',
    upstreamPinsFile: '',
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    const next = argv[i + 1];
    switch (arg) {
      case '--base-manifest':
        opts.baseManifest = path.resolve(next);
        i += 1;
        break;
      case '--artifacts-dir':
        opts.artifactsDir = path.resolve(next);
        i += 1;
        break;
      case '--tag':
        opts.tag = String(next || '').trim();
        i += 1;
        break;
      case '--repo':
        opts.repo = String(next || '').trim();
        i += 1;
        break;
      case '--out-manifest':
        opts.outManifest = path.resolve(next);
        i += 1;
        break;
      case '--out-sums':
        opts.outSums = path.resolve(next);
        i += 1;
        break;
      case '--upstream-pins':
        opts.upstreamPinsFile = path.resolve(next);
        i += 1;
        break;
      default:
        break;
    }
  }
  return opts;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const opts = parseCliArgs(process.argv.slice(2));
  if (!opts.tag) {
    console.error(
      'Usage: node scripts/generate_engine_registry.mjs --tag <v1.0.0> --artifacts-dir <dir> --out-manifest <path> --out-sums <path> [--base-manifest <path>] [--repo zduzgun/kite-engines] [--upstream-pins <json>]'
    );
    process.exit(2);
  }
  const baseManifest = JSON.parse(fs.readFileSync(opts.baseManifest, 'utf8'));
  let upstreamPins = [];
  if (opts.upstreamPinsFile && fs.existsSync(opts.upstreamPinsFile)) {
    const parsed = JSON.parse(fs.readFileSync(opts.upstreamPinsFile, 'utf8'));
    upstreamPins = Array.isArray(parsed) ? parsed : [parsed];
  }
  const result = generateEngineRegistry({
    baseManifest,
    artifactsDir: opts.artifactsDir,
    tag: opts.tag,
    repo: opts.repo,
    upstreamPins,
  });

  if (opts.outManifest) {
    fs.mkdirSync(path.dirname(opts.outManifest), { recursive: true });
    fs.writeFileSync(opts.outManifest, result.manifestJson, 'utf8');
  }
  if (opts.outSums) {
    fs.mkdirSync(path.dirname(opts.outSums), { recursive: true });
    fs.writeFileSync(opts.outSums, result.sha256SumsText, 'utf8');
  }

  console.log(
    `[kite-engines] Generated engine-registry.v1.json (sha256=${result.manifestSha.slice(0, 12)}...) with ${result.matchedAssets.length} release asset(s) and ${result.checksumRows.length} checksum entries.`
  );
}
