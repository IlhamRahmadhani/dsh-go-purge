#!/usr/bin/env python3
"""Bake a prepared DSH profile (the purge plugin) into a staged runtime rootfs.

Usage:
  python3 tooling/purge/inject_profile.py <profile-dir> <runtime-out-dir>

<runtime-out-dir> is what runtime/build-runtime.sh writes (for example
runtime/out/arm64-v8a): the script rewrites assets/runtime/rootfs-<abi>.tar.xz
with the profile copied to root/.dsh/profiles/web and updates the archive
digest, sizes and entry counts in assets/runtime/manifest.json.

The profile is the directory `dsh plugin --profile web add` leaves behind:
package.json, pnpm-lock.yaml, pnpm-workspace.yaml, cordis.patch.yml and
node_modules (installed by pnpm before this runs). Only schema-1 (single
archive) runtimes are handled; the runtime build produces that shape by
default.
"""

import hashlib
import json
import lzma
import os
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

# Same constants runtime/build-runtime.sh passes to rtbuild assemble by default.
SOURCE_DATE_EPOCH = 1767225600
XZ_PRESET = 6
XZ_THREADS = 4
PROFILE_DEST = "root/.dsh/profiles/web"


def normalize(name):
    while name.startswith("./"):
        name = name[2:]
    return name.lstrip("/")


def write_archive(tree_dir, out):
    raw = out.with_suffix(out.suffix + ".tar.tmp")
    counters = {"dir": 0, "file": 0, "symlink": 0}
    uncompressed = 0
    all_paths = []
    for dirpath, dirnames, filenames in os.walk(tree_dir):
        for name in dirnames + filenames:
            full = os.path.join(dirpath, name)
            all_paths.append(os.path.relpath(full, tree_dir).replace(os.sep, "/"))
    all_paths.sort(key=lambda p: p.split("/"))
    with open(raw, "wb") as fh:
        with tarfile.open(fileobj=fh, mode="w|", format=tarfile.GNU_FORMAT) as tf:
            for rel in all_paths:
                full = os.path.join(tree_dir, rel)
                st = os.lstat(full)
                ti = tarfile.TarInfo(rel)
                ti.uid = ti.gid = 0
                ti.uname = ti.gname = "root"
                ti.mtime = SOURCE_DATE_EPOCH
                if stat.S_ISLNK(st.st_mode):
                    ti.type = tarfile.SYMTYPE
                    ti.mode = 0o777
                    ti.linkname = os.readlink(full)
                    counters["symlink"] += 1
                    tf.addfile(ti)
                elif stat.S_ISDIR(st.st_mode):
                    ti.type = tarfile.DIRTYPE
                    ti.mode = (st.st_mode & 0o1777) | 0o700
                    counters["dir"] += 1
                    tf.addfile(ti)
                elif stat.S_ISREG(st.st_mode):
                    ti.mode = (st.st_mode & 0o777) | 0o600
                    ti.size = st.st_size
                    counters["file"] += 1
                    uncompressed += st.st_size
                    with open(full, "rb") as src:
                        tf.addfile(ti, src)
                else:
                    raise SystemExit("unsupported file in rootfs tree: %s" % rel)
    tar_bytes = raw.stat().st_size
    tar_sha = sha256(raw)
    tmp_out = out.with_suffix(out.suffix + ".tmp")
    with open(tmp_out, "wb") as dst:
        command = ["xz", "-T%d" % XZ_THREADS, "-%d" % XZ_PRESET, "-c"]
        with subprocess.Popen(command, stdin=open(raw, "rb"), stdout=dst) as proc:
            rc = proc.wait()
        if rc != 0:
            raise SystemExit("xz failed")
    raw.unlink()
    os.replace(tmp_out, out)
    return {
        "archiveBytes": out.stat().st_size,
        "archiveSha256": sha256(out),
        "tarBytes": tar_bytes,
        "tarSha256": tar_sha,
        "uncompressedBytes": uncompressed,
        "entries": counters,
    }


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    profile_dir = Path(sys.argv[1]).resolve()
    runtime_out = Path(sys.argv[2]).resolve()
    assets = runtime_out / "assets" / "runtime"
    manifest_path = assets / "manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if manifest.get("schema", 1) != 1:
        raise SystemExit("inject_profile: only schema-1 runtimes are supported")
    archive = assets / manifest["rootfs"]
    if not archive.name.endswith(".tar.xz"):
        raise SystemExit("inject_profile: expected a .tar.xz rootfs, got %s" % archive.name)
    for required in ("package.json", "node_modules"):
        if not (profile_dir / required).exists():
            raise SystemExit("inject_profile: %s has no %s" % (profile_dir, required))

    with tempfile.TemporaryDirectory(prefix="dsh-purge-rootfs-") as tmp:
        tree = Path(tmp) / "tree"
        tree.mkdir()
        with lzma.open(archive, "rb") as fh, tarfile.open(fileobj=fh, mode="r|") as tf:
            tf.extractall(tree, filter="tar")
        dest = tree / PROFILE_DEST
        dest.parent.mkdir(parents=True, exist_ok=True)

        def ignore(_dir, names):
            return [n for n in names if n == ".plugin-manager"]

        shutil.copytree(profile_dir, dest, symlinks=True, ignore=ignore, dirs_exist_ok=True)
        info = write_archive(tree, archive)

    manifest["rootfsSha256"] = info["archiveSha256"]
    manifest["rootfsBytes"] = info["archiveBytes"]
    manifest["tarSha256"] = info["tarSha256"]
    manifest["tarBytes"] = info["tarBytes"]
    manifest["uncompressedBytes"] = info["uncompressedBytes"]
    manifest["entries"] = info["entries"]
    manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print("inject_profile: %s -> %s (%d files, %.1f MiB archive)" % (
        profile_dir, archive.name, info["entries"]["file"], info["archiveBytes"] / 2 ** 20))


if __name__ == "__main__":
    main()
