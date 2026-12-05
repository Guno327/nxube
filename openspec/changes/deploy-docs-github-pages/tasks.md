# Tasks

## 1. Site configuration

- [x] 1.1 Set `site_url: https://guno327.github.io/nxube/` and `repo_url: https://github.com/Guno327/nxube` in `mkdocs.yml` (D4). Verify that `nix build .#docs-site` passes and that `result/404.html` loads its stylesheets and scripts from `/nxube/assets/`

## 2. Publishing workflow

- [x] 2.1 Write `.github/workflows/docs.yml` with the `build` and `deploy` jobs, triggers, permissions and concurrency from D2, and actions pinned by SHA (D5). Verify that `nix run nixpkgs#actionlint -- .github/workflows/docs.yml` reports no errors
- [x] 2.2 Run the workflow's build commands in a clean clone of the branch. Verify that every docs check builds, and that `_site/` is writable and contains `index.html`, `404.html` and `search/search_index.json`
- [x] 2.3 Document publishing in a new section of `docs/contributing/development.md`: the URL, what gates a deploy, and how to re-run (`gh workflow run docs.yml --ref main`). Verify that `nix build .#docs-site` and `checks.docs-capabilities` pass
- [x] 2.4 Push the branch and open a pull request. Verify with `gh run watch` that `build` passes and `deploy` is skipped. Then push a commit with a broken internal link, verify that `build` fails and names it, and revert the commit

## 3. Repository settings

- [x] 3.1 Enable GitHub Pages with source "GitHub Actions" (`gh api -X POST repos/Guno327/nxube/pages -f build_type=workflow`, or Settings → Pages if the token lacks rights), and set the repository homepage with `gh repo edit --homepage https://guno327.github.io/nxube/`. Verify that `gh api repos/Guno327/nxube/pages` reports `build_type: workflow`, and that the `github-pages` environment allows deployments only from `main`
  - Note: the repository homepage is still unset; the token in use gets 403 on `gh repo edit`. Set it in Settings → General.

## 4. Remove Read the Docs support

- [x] 4.1 Once the `add-nix-k8s-framework` docs tasks are on `main`, delete `.readthedocs.yaml`, `docs/requirements.txt`, the `docs-versions` check (`tests/docs.nix` and its wiring) and the `requirements.txt` entry in `exclude_docs` (D6). Verify that `nix flake check` passes
- [x] 4.2 In the same group, rewrite the Read the Docs passages in `docs/contributing/development.md` ("Generated reference" and "Documentation builds") and the `documentation` entry in `docs/capabilities.md` (published on GitHub Pages, and no "not published yet" limitation). These edits wait for the other change because its task 6.5 rewrites that entry. Verify that `nix build .#docs-site` and `checks.docs-capabilities` pass, and that `grep -ri "read the docs\|readthedocs"` finds nothing outside `openspec/changes/`

## 5. Integration

- [ ] 5.1 After the pull request is merged, verify that the `deploy` run on `main` succeeds. Then, through the proxy, check that `https://guno327.github.io/nxube/` and a tutorial deep link return 200 with their CSS loading, and that an unknown path under `/nxube/` returns 404 with the site's styled not-found page
- [ ] 5.2 Run `gh workflow run docs.yml --ref main` and verify that the manual run rebuilds and redeploys successfully

## Workflow follow-up

- Archive this change only after `add-nix-k8s-framework` has been archived, because its `MODIFIED` requirements apply to the `documentation` spec that change creates.
