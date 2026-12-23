# DSH Go Purge

DSH Go Purge is this repository's fork: a separate Android app
(`io.github.ilhamrahmadhani.dshgo.purge`, launcher name "DSH Go Purge") that
never overwrites the released DSH Go (`io.github.ccch1mneyyy.dsh_app`). Its
difference is that the [dsh-purge](https://github.com/kingcharleslzy-ai/dsh-purge)
plugin (v1.8.22) is preinstalled in the bundled runtime, so a fresh install
already has the Purge panel/prompt layer.

- `profile/` — the `web` DSH profile `dsh plugin --profile web add` creates for
  the pinned plugin release: `package.json` (bundle list), `pnpm-lock.yaml`,
  `pnpm-workspace.yaml` and an empty `cordis.patch.yml`.
- `inject_profile.py` — copies an installed profile (node_modules included)
  into a staged runtime rootfs at `root/.dsh/profiles/web`, rewrites the
  `rootfs-<abi>.tar.xz` archive and updates the digest, sizes and entry counts
  in `assets/runtime/manifest.json`.

`.github/workflows/android-side-apk.yml` does the rest: it stages the runtime
from the v1.4.1 release APK, installs `profile/` with pnpm, injects it, and
runs `tooling/build-apk.sh --no-companion --no-star`.

The plugin is installed but its host patches are not applied at build time:
open the Purge panel and press 应用 (apply) once, then restart the engine.
