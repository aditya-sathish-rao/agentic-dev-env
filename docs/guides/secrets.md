# Secrets

Every secret lives in Automic Vault and is handed to one process for its life, plus the scan
that checks what actually leaks. The policy and the per-launch injection are below; the
findings from the last `av scan` are at the end.

Part of the [agentic-dev-env README](../../README.md), which indexes every guide.

**Policy:** every secret lives in Automic Vault. No secret in this repo, none in `~/.pi/agent/settings.json`, none exported from `.zshrc`.

Code that needs a secret gets it per launch, so it is never ambient in the environment:

```bash
av inject <name> -- command
```

```mermaid
flowchart LR
    subgraph Never["Never"]
        N1["Secret in the repo"]
        N2["Key in settings.json"]
        N3["export in .zshrc"]
    end

    subgraph Always["Always"]
        AV[("Automic Vault<br/>av save NAME")] --> INJ["av inject NAME -- command"]
        INJ --> PROC["One process<br/>holds the key for its lifetime"]
        PROC --> GONE(["Process exits, key is gone"])
    end
```

Pi reads its model key from the secret named for its role in `personal.nix` - `firstmateModel.keySecret` for the first mate, `crewModel.keySecret` for crewmates (`MODEL_API_KEY` and `CREW_MODEL_API_KEY` in the example) - and `av inject` supplies it for the life of one process. There is no pi hardener, so the launch is where the key enters. The reasoning is in [ADR-0005](../adr/0005-pi-only-harness.md). `mate` expands to:

```bash
av inject +<firstmateModel.keySecret> -- env FM_BACKEND=herdr pi
```

If a secret ever reaches git history, a stale file or a log, **rotate it at the provider** and `av save` the new value. Rewriting history is not a fix, because the old value stays readable wherever it was copied.

Need a new tool that uses a secret? Start it through `av inject`, not an exported variable. If a registry token is ever needed, `av save` it and inject it the same way instead of writing `~/.npmrc`.

## Security scan findings

<details>
<summary><code>av scan</code> on 2026-11-16, and what each finding became</summary>

| Finding                                                   | Severity     | Status                                                                                                                                              |
| --------------------------------------------------------- | ------------ | --------------------------------------------------------------------------------------------------------------------------------------------------- |
| `gh-cli-keychain-access`: gh token readable by `security` | HIGH         | Fixed: the isotope is declared and `av harden gh` gates the command (see [Step 4](setup.md#step-4-automic-vault-manual-steps-once-per-mac), item 5) |
| `git-credential-fill`: ambient helper for github.com      | HIGH         | Fixed: `~/.config/git/config` resets Apple's `osxkeychain` helper, the cached `github.com` item is gone, remotes use SSH                            |
| `emudhra`: CA bundled in `/usr/local/bin/node`            | HIGH         | Fixed: the stale standalone Node 22 was removed; `node` is now `nodejs_24` from this repo's profile                                                 |
| `openssh`: `~/.ssh/id_ed25519` has no passphrase          | HIGH         | Manual: see [Step 4](setup.md#step-4-automic-vault-manual-steps-once-per-mac), item 6                                                               |
| `sudo` without Touch ID                                   | medium       | Fixed: `security.pam.services.sudo_local.touchIdAuth` writes `/etc/pam.d/sudo_local`                                                                |
| OpenRouter key in `~/.claude/settings.json`               | not detected | Fixed: moved to Automic Vault and injected by `mate`; that file is no longer tracked                                                                |

Seven medium items remain. Six are `PATH` ordering (`/opt/homebrew/bin`, `/opt/homebrew/sbin`, `~/.nix-profile/bin`, each reported by the shell detector and again by the macOS process detector), which is the ordering nix-darwin and `brew shellenv` exist to produce. The seventh is the `homebrew` detector flagging `/opt/homebrew` as writable by the current user, an accepted risk explained in [ADR-0003](../adr/0003-accepted-homebrew-writable-risk.md).

The npm and pnpm token detectors are present but report nothing today.

</details>
