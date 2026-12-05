# Proposal

## Why

The documentation site builds locally (`nix build .#docs-site`) but is not published anywhere. The `documentation` spec in `add-nix-k8s-framework` assumes Read the Docs, but no Read the Docs project was ever created, and its pip-based build is a second build path that needs its own pinned versions and a drift check to stay in line with Nix. Publishing the Nix-built site on GitHub Pages, from the repository that already hosts the code, gives one published site that is exactly what contributors build locally.

## What Changes

- Publish the MkDocs site to GitHub Pages at `https://guno327.github.io/nxube/` from the default branch, using a GitHub Actions workflow that runs `nix build .#docs-site`.
- Deploy only when the site builds and the docs checks pass (capabilities, generated reference, checked examples). A failed build leaves the live site as it was.
- Pull requests build the site and run the docs checks, but never deploy.
- Configure the site for its project-path URL (`/nxube/`), so links, assets and the 404 page work there.
- **BREAKING (docs tooling only):** drop Read the Docs support: `.readthedocs.yaml`, `docs/requirements.txt` and the `docs-versions` drift check. Nothing was ever published there, so no users are affected.

Out of scope: a custom domain, versioned docs (one site, built from the default branch), and preview deployments for pull requests.

## Capabilities

### New Capabilities
<!-- none -->

### Modified Capabilities
- `documentation`: the site is published on GitHub Pages from the Nix build instead of building on Read the Docs. Adds requirements for publishing from the default branch, pull-request builds and serving under the project path. Generated reference pages stay committed, but no longer because Read the Docs builds without Nix.

## Impact

- New: `.github/workflows/docs.yml`.
- Changed: `mkdocs.yml` (`site_url`, `repo_url`), `docs/contributing/development.md` (how the site is published), `docs/capabilities.md` (the documentation entry).
- Removed: `.readthedocs.yaml`, `docs/requirements.txt`, `checks.docs-versions` in `tests/docs.nix`.
- Repository settings: GitHub Pages enabled with source "GitHub Actions", plus a `github-pages` environment restricted to `main`. These are one-time admin steps outside the code.
- Ordering: `documentation` is still a delta in the unarchived `add-nix-k8s-framework` change. This change must be archived after that one, and the removal tasks must wait until that change's docs tasks have landed on `main`.
