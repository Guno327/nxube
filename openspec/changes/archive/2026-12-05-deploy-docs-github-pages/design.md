# Design

## Context

- `packages.<system>.docs-site` (`tests/docs.nix`) runs `mkdocs build --strict` in a `runCommand` and outputs the static site. The docs checks are flake checks: `docs-capabilities`, `docs-reference`, `docs-examples` (task 6.4 of `add-nix-k8s-framework`) and `docs-versions` (the Read the Docs drift check that this change removes).
- The repository is public on GitHub (`Guno327/nxube`, default branch `main`), with no `.github/` directory and no Pages site yet. A project site is served from a path prefix: `https://guno327.github.io/nxube/`.
- Development happens on an air-gapped VM. GitHub (including `api.github.com`) is reachable through the Squid proxy, so `gh` works, but GitHub Actions cannot run locally. CI behaviour can only be verified on GitHub itself.
- `mkdocs.yml` sets no `site_url`. MkDocs uses it for the 404 page's asset links, the sitemap and canonical URLs.

## Goals / Non-Goals

**Goals:**
- One build path: CI publishes the same derivation contributors build locally.
- A broken build or failing docs check never replaces the live site.
- Least privilege: only the deploy job, on `main`, can write to Pages.

**Non-Goals:**
- Pull request preview sites, versioned docs (`mike`), a custom domain.
- Running the full `nix flake check` in this workflow. That belongs to a general CI workflow, if one is added later.
- Darwin or aarch64 builds of the site. The HTML is the same everywhere, so it is built on `x86_64-linux` only.

## Decisions

### D1. Build with Nix in GitHub Actions, deploy with the official Pages actions
The workflow installs Nix, builds `.#docs-site`, uploads the result with `actions/upload-pages-artifact` and deploys it with `actions/deploy-pages` (Pages source "GitHub Actions").
- Nix is installed with `DeterminateSystems/nix-installer-action`, which matches the Determinate Nix used in development and enables flakes by default. No binary-cache action: the mkdocs closure comes from `cache.nixos.org`, and the site derivation itself takes seconds.
- *Alternatives:* deploying from a `gh-pages` branch (`mkdocs gh-deploy` or `peaceiris/actions-gh-pages`) puts build output in git history, needs `contents: write` and adds Jekyll handling (`.nojekyll`). A pip build is a second build path, which is what this change removes.

### D2. Two jobs: `build` always, `deploy` only on `main`
- Triggers: `push` to `main`, `pull_request`, `workflow_dispatch`.
- `build` (`permissions: contents: read`): checkout, install Nix, then `nix build -L --no-link` of the docs checks (D3) and `nix build -L .#docs-site --out-link site-result`. The store output is read-only, so it is copied out with `cp -rL site-result _site && chmod -R u+w _site` before upload. The upload step runs only when the event is not `pull_request`.
- `deploy` (`needs: build`, `if: github.ref == 'refs/heads/main' && github.event_name != 'pull_request'`, `environment: github-pages`, `permissions: pages: write, id-token: write`).
- Concurrency: group `pages-${{ github.ref }}`. Runs are cancelled for pull requests, but not on `main`, so a deploy in progress is never cut off.
- Because `deploy` needs `build`, a failure leaves the live site as it was. Pull requests, forks included, get only `contents: read`, and never reach `deploy`.
- *Alternative:* one job with conditional steps. That mixes the read-only and write permission sets in one job, so it is rejected.

### D3. Gate on every `docs-*` check, discovered at run time
The workflow evaluates the names of `checks.x86_64-linux`, keeps those starting with `docs-` and builds them, instead of running `nix flake check`, because only the docs checks gate a deploy. A list hard-coded in the workflow would break whenever a check is added or removed: `docs-examples` arrives with the other change, and `docs-versions` is removed by this one. The workflow fails if no `docs-*` check is found, so it can never pass without running anything.

### D4. Configure the project path in `mkdocs.yml`
Set `site_url: https://guno327.github.io/nxube/` and `repo_url: https://github.com/Guno327/nxube`. With `site_url` set, MkDocs builds `404.html` with links under `/nxube/`, so the not-found page is styled at any depth. Pages serves `404.html` for unknown paths automatically. Other pages already use relative links.

### D5. Pin third-party actions by commit SHA
Every `uses:` names a full commit SHA, with the release tag in a comment. Updates are done by hand: there is no Dependabot here (open question).

### D6. Remove Read the Docs support last
Delete `.readthedocs.yaml`, `docs/requirements.txt`, the `docs-versions` check and the `exclude_docs: requirements.txt` entry in `mkdocs.yml`. This waits until the `add-nix-k8s-framework` docs tasks are on `main`, because that change created these files and another agent is still working on it.

## Risks / Trade-offs

- [CI cannot be run in the air-gapped VM] → Verify on GitHub. A pull request exercises `build`, and the first push to `main` exercises `deploy`, watched with `gh run watch`. Run the build commands locally first, in a clean clone.
- [The token in use may lack Pages admin rights (Actions settings returned 403)] → The one-time Pages enablement may need the repository owner in Settings → Pages → Source: GitHub Actions.
- [Third-party installer action] → SHA pinning (D5). It runs only on GitHub runners with read-only permissions in `build`.
- [A docs check without the `docs-` prefix does not gate deploys] → The naming rule is documented in `development.md`, and such a check still runs under `nix flake check`.
- [Nix install adds about 30–60 s per run] → Acceptable for a docs workflow.

## Migration Plan

1. Land `site_url`, the workflow and the docs changes on a branch, and check the `build` job on a pull request.
2. Enable Pages with source "GitHub Actions".
3. Merge. The push to `main` deploys, then check the live URL.
4. After the `add-nix-k8s-framework` docs work is on `main`, remove the Read the Docs files.

Rollback: revert the commit that caused a bad deploy and push, or start the workflow by hand on an earlier good state. To unpublish completely, disable Pages in the repository settings.

## Open Questions

- Add Dependabot for `github-actions` to keep the pinned SHAs current? This can be decided later without changing the workflow.
