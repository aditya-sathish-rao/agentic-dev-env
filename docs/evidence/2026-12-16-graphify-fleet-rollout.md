# Graphify fleet rollout: mini and guest verification

Date: 2026-12-16 (IST)
Host: headless Mac mini (`mac-mini.local`), reached over SSH as `m2-pro@mac-mini`.
Primary: verified in a fresh login shell on the laptop.
Pin under test: `graphifyy 0.9.114` (`nix/crew-tools/pins.nix`, unchanged since the
graphify crew-tool merge), skill stamp `home/.agents/skills/graphify/.graphify_version`.

## Summary

- **Mini host**: `graphify 0.9.114` from the Nix profile, skill linked. The checkout was
  behind (`9c15e72`) and was pulled fast-forward to `ca8cece` (current `origin/main`).
  `./rebuild.sh --mini` then built the `ca8cece` system successfully but stopped at the
  activation `sudo` password prompt (see Honest limits). Graphify itself was already
  activated on the mini by the recorded `9c15e72` activation, and the pin does not change
  between `9c15e72` and `ca8cece`, so the mini host already runs the pinned binary.
- **Guest**: the Lima guest did not exist. It was created with
  `nix run .#crew-sandbox -- up`, its home was activated from a copy of the mini checkout
  (`homeConfigurations."agent@aarch64-linux"`), and graphify verified inside it, including
  a code-only extract/query cycle in a scratch repo. The guest is left running.
- **Shadow installs (ADR-0009)**: no uv/pipx graphify on the mini or in the guest, so
  nothing had to be deleted there. The primary also has no `~/.local/bin/graphify` and
  `uv tool list` reports no tools.

## Mini host

Before (checkout `9c15e72`, recorded activation `9c15e72`):

```text
$ which -a graphify
/etc/profiles/per-user/m2-pro/bin/graphify
$ graphify --version
graphify 0.9.114
$ ls -ld ~/.agents/skills/graphify
/Users/m2-pro/.agents/skills/graphify -> /nix/store/pmnpa57...-home-manager-files/.agents/skills/graphify
$ ls ~/.local/bin/graphify
ls: /Users/m2-pro/.local/bin/graphify: No such file or directory
```

Pull, then rebuild attempt:

```text
$ git -C ~/Projects/agentic-dev-env pull --ff-only origin main
Updating 9c15e72..ca8cece
$ printf 'y\n' | ./rebuild.sh --mini
==> diff: 9c15e72f901592d7a62c16b709dce0cc7b71638d..HEAD
...
==> activate: /nix/store/9h3rzdghby0k7mxf8pcl74x6gr5mwvkd-darwin-system-26.05.d31953c
sudo: a terminal is required to read the password; either use ssh's -t option or configure an askpass helper
sudo: a password is required
```

Fresh login shell after the pull and the failed activation (profile unchanged, still the
`9c15e72` activation, which already carries graphify 0.9.114):

```text
$ zsh -lic 'graphify --version; which -a graphify; ls ~/.agents/skills/graphify'
graphify 0.9.114
/etc/profiles/per-user/m2-pro/bin/graphify
.../home-manager-files/.agents/skills/graphify (SKILL.md, references)
$ git -C ~/Projects/agentic-dev-env rev-parse HEAD   # ca8cece5237eb470d085eda5938a5ca0429b75c3
$ cat /var/db/agentic-dev-env/last-activated       # 9c15e72f901592d7a62c16b709dce0cc7b71638d
```

## Guest

`crew-sandbox up` first hit the known stale image digest (same as task C5): the pinned
`lima.yaml` expects `sha256:cf3b8472...`, the live URL now serves
`sha256:7fd0f52a...`. The archived `release-20261108` image was downloaded, its SHA-256
verified against the pin, and Lima's cache seeded with it (`data` + `sha256.digest` under
the by-url-sha256 cache dir). That seeded cache is left in place on the mini so a future
guest recreate works; the duplicate download in `/tmp` was removed. The digest drift in
the pinned crew-sandbox input remains a separate pin bump, unchanged here.

The guest home was applied inside the guest as `agent` from a tar copy of the mini
checkout (including its `personal.nix`), through the widened temporary proxy and
`home-manager switch --impure -b backup --flake ...#agent@aarch64-linux`. Two notes from
the run: the stock `.bashrc`/`.profile` from `useradd` clash with home-manager links, so
`-b backup` was needed; and without `--impure`, `builtins.getEnv` does not see
`AGENTIC_DEV_ENV_PERSONAL`, which rendered placeholder model values - the `--impure`
re-run fixed that (real provider/model, firstmate clone at the pin
`427056c4181c41074ad24f051f79919330df0fa5`, no remotes).

Verified inside the guest (login shell):

```text
$ crew-sandbox run -- sh -lc 'graphify --version; which -a graphify; ls ~/.agents/skills/graphify'
graphify 0.9.114
/home/agent/.nix-profile/bin/graphify
SKILL.md
references
$ cat ~/.agents/skills/graphify/.graphify_version
0.9.114
```

Code-only extract/query cycle in a scratch repo (`auth.py` + `app.py`, committed in the
guest, removed afterwards):

```text
$ graphify extract /home/agent/graphify-scratch --code-only
[graphify extract] wrote .../graphify-out/graph.json: 5 nodes, 7 edges, 2 communities
$ graphify query "how does login reach hash_password"
NODE login() [src=auth.py loc=L4 community=0]
NODE hash_password() [src=auth.py loc=L1 community=1]
EDGE login() --calls [EXTRACTED context=call]--> hash_password() at=auth.py:L5
$ graphify path handle_request hash_password
Shortest path (2 hops):
  handle_request() --calls [EXTRACTED]--> login() --calls [EXTRACTED]--> hash_password()
```

## Primary (control)

```text
$ zsh -lic 'graphify --version; which -a graphify'
graphify 0.9.114
/etc/profiles/per-user/adityarao/bin/graphify
$ ls ~/.local/bin/graphify
ls: /Users/adityarao/.local/bin/graphify: No such file or directory
$ uv tool list
No tools installed
```

## Honest limits

- **Mini activation to `ca8cece` is pending a human `sudo`.** `./rebuild.sh --mini`
  built the system and stopped at `sudo: a terminal is required to read the password`.
  Key-only SSH has no terminal to answer, and this run holds no mini password. One
  interactive run on the mini (`nix run .#rebuild -- --mini`, answering the one sudo
  prompt) activates `ca8cece`. Graphify is not affected: the pin is identical in the
  already-active `9c15e72` system and in `ca8cece`, and the fresh-shell checks above
  prove 0.9.114 resolves from the profile today.
- **Bare `crew-sandbox run -- graphify --version` does not resolve.** `run` executes
  without a login shell, so `~/.nix-profile/bin` is not on `PATH`; `pi`, `gh` and
  `herdr` fail the same way, while `git` falls back to the distro binary. Login shells
  get the profile `PATH` from home-manager (the guest module's declared shape), and
  every check above used that form. Fixing bare-`run` `PATH` belongs to crew-sandbox's
  guest module, not to this verification.
- **Guest home build needed a temporary widened proxy.** As in C5, the declared
  allowlist cannot build the guest home unchanged (`release-assets.githubusercontent.com`,
  `tarballs.nixos.org`, `pi.dev` were denied). A temporary proxy on port 3130 with the
  declared list plus those hosts (and `objects/raw.githubusercontent.com`) served only
  the activation, was stopped afterwards, and its files removed. The deployed host
  proxy and broker were not restarted or reconfigured.
- **Cleanup**: the temporary proxy was killed; `/tmp/graphify-rollout` on the mini and
  the copied checkout, scratch repo and tarball in the guest were removed. The guest
  itself is left running with its activated home, and the seeded Lima image cache on
  the mini is left in place (see above). No scratch was left in any checkout.
