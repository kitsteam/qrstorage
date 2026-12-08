# pnpm security policy (frontend packages)

The frontend packages in `assets/` (Bootstrap, Quill, ...) are installed with a pinned pnpm 12
release. The safeguards below are modeled on the policy of the
[teammapper](https://github.com/b310-digital/teammapper/blob/main/docs/pnpm-security.md) project and
are configured in `assets/pnpm-workspace.yaml`.

## Safeguards

| Safeguard | Setting / check |
| --- | --- |
| Exact versions | `saveExact: true`: `pnpm add` writes exact versions |
| 7-day quarantine | `minimumReleaseAge: 10080`: versions published less than 7 days ago are refused |
| Install scripts | `allowBuilds:` lists the only packages allowed to run install scripts; `strictDepBuilds: true` fails the install for any other |
| Frozen installs | `pnpm install --frozen-lockfile` in `mix setup`, both Dockerfiles and CI fails if lockfile and manifest differ |
| Pinned pnpm | `packageManager` in `assets/package.json`, `PNPM_VERSION` in the Dockerfile and the CI workflow: keep all three identical |
| Advisories | CI job `check_frontend_audit` runs `pnpm audit --audit-level=high --prod` |
| Licenses | CI job `dependency_review` (pull requests only) fails on new dependencies with a license outside the allow-list or with a high/critical advisory |

Allowed licenses: MIT, Apache-2.0, BSD-2-Clause, BSD-3-Clause, ISC, 0BSD, CC0-1.0, Unlicense,
BlueOak-1.0.0, Zlib, CC-BY-4.0.

## Updating packages

Dependabot opens no version-update PRs for `/assets` (`open-pull-requests-limit: 0`). Update by hand:

```bash
corepack enable
pnpm --dir assets add <package>   # saved with an exact version
pnpm --dir assets install --frozen-lockfile
pnpm --dir assets audit --audit-level=high --prod
```

Commit `assets/package.json` and `assets/pnpm-lock.yaml` together.

Dependabot **alerts** stay enabled. Dependabot **security updates** should be disabled in the repository
settings (Code security), because their PRs bypass the 7-day quarantine. There is no
`dependabot.yml` setting for this.

## Overriding a vulnerable transitive package

1. Confirm the advisory with `pnpm --dir assets audit` or the advisory link.
2. Identify the affected version range.
3. Add an entry to `overrides:` in `assets/pnpm-workspace.yaml` with the patched version, for example
   `'lodash@<4.18.0': '>=4.18.0'`.
4. Run `pnpm --dir assets install` and commit the workspace file and the lockfile.
5. Once `pnpm --dir assets why <package>` shows that the tree resolves above the vulnerable range,
   remove the override.

Patch high and critical alerts by hand once the fix is at least 7 days old.

## Exceptions

- Package version needed sooner than 7 days (for example a critical fix): add the exact version to
  `minimumReleaseAgeExclude:`, e.g. `- some-package@1.2.3`.
- Dependency that needs an install script: review the script, then add the package to `allowBuilds:`.
