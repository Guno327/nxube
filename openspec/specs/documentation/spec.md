# documentation Specification

## Purpose
Keeps a published documentation site in the repository that says what the framework can do today and teaches it through tutorials, with examples that are checked so they can't drift from the code.

## Requirements

### Requirement: Capabilities page
The site SHALL have a capabilities page that lists every capability of the framework with its status (planned, experimental or stable), a short summary of what works today and its known limitations. A change that adds, removes or alters a capability SHALL update this page in the pull request to `main` that implements the change; a change with no code (such as a spec-only change) SHALL update it in a normal pull request of its own, since a sync pull request changes only `openspec/`. A new capability's entry SHALL be on `main`, with status planned until it is implemented, before its spec (or a change's spec delta that adds it) is synced to `main`; the entry can therefore come from an earlier pull request than the implementation, which then updates its status. A removed capability's entry SHALL stay, its summary saying that it is being removed, until its spec is removed from `main`, and SHALL then be deleted in a normal pull request opened once that removal is on `main`. A check SHALL fail when a capability in the repository's specs (including the spec deltas of open changes) is missing from the page.

#### Scenario: Capability missing from the page
- **WHEN** a capability exists under `openspec/specs/`, or in the spec delta of an open change, but has no entry on the capabilities page
- **THEN** `nix flake check` fails and names the missing capability

#### Scenario: Status shown
- **WHEN** a user opens the capabilities page
- **THEN** each capability shows its status and current limitations

### Requirement: Tutorials
The site SHALL include step-by-step tutorials covering at least: getting started from the flake template, writing a package with typed values, package dependencies and shared values, using CRDs, secrets with deploy-time references, deploying to Canonical Kubernetes (including kubeconfig and proxy setup), working in an air-gapped environment (image inventory, offline closures), and using the apps in CI.

#### Scenario: Following the getting-started tutorial
- **WHEN** a user follows the getting-started tutorial on a machine with Nix and a Canonical k8s kubeconfig
- **THEN** each command works as written and ends with the example release deployed

### Requirement: Checked examples
Code in tutorials and reference pages SHALL come from files in the repository that the flake checks evaluate, not from code copied into the pages. Changing the framework in a way that breaks a documented example SHALL fail `nix flake check`.

#### Scenario: Example breaks
- **WHEN** a framework change makes a tutorial's example fail to evaluate
- **THEN** `nix flake check` fails and names the example file

### Requirement: Generated reference
The site SHALL include reference pages generated from the code: release and package options, `nxube.lib` functions, each app's arguments and exit codes, and the values of every example package. Generated pages SHALL be committed, so they can be read and reviewed in the repository, and a check SHALL fail when they are out of date.

#### Scenario: Stale reference page
- **WHEN** a release option's description changes and the generated reference is not regenerated
- **THEN** `nix flake check` fails and names the out-of-date page

### Requirement: Published documentation site
The repository SHALL contain a documentation site that builds locally through a flake output and is published on GitHub Pages from that same build. Builds SHALL run in strict mode, so broken internal links and missing pages fail the build.

#### Scenario: Local build
- **WHEN** a contributor runs `nix build .#docs-site`
- **THEN** the result holds the rendered HTML site, and the build fails if any internal link is broken

#### Scenario: Published site matches the local build
- **WHEN** the site is published from a commit on the default branch
- **THEN** the published files are the output of `nix build .#docs-site` at that commit, with no other build path involved

### Requirement: Publishing from the default branch
Every push to the default branch SHALL publish the site to `https://guno327.github.io/nxube/`, but only when the site builds and the docs checks pass (capabilities page, generated reference, checked examples). A maintainer SHALL be able to republish the current default branch by hand.

#### Scenario: Merge publishes the site
- **WHEN** a commit that changes a docs page is pushed to the default branch and the build and docs checks pass
- **THEN** the change is live at the published URL once the publishing run finishes

#### Scenario: Failed build keeps the live site
- **WHEN** a push to the default branch fails the build or any docs check
- **THEN** nothing is published, the previously published site stays live, and the run is marked failed with the failing check named

#### Scenario: Manual republish
- **WHEN** a maintainer starts the publishing workflow by hand on the default branch
- **THEN** the site is rebuilt and published under the same conditions as a push

### Requirement: Pull request builds
A pull request SHALL build the site and run the docs checks, and SHALL NOT publish anything or have permission to publish.

#### Scenario: Pull request with a broken link
- **WHEN** a pull request introduces a broken internal link
- **THEN** its docs build fails and the published site is unchanged

#### Scenario: Pull request from a fork
- **WHEN** a pull request comes from a fork
- **THEN** the build and checks run without access to publishing credentials, and nothing is published

### Requirement: Served under the project path
The published site SHALL work in full under the `/nxube/` path prefix: navigation, search, assets, code-copy buttons and the not-found page.

#### Scenario: Opening a deep link
- **WHEN** a user opens the URL of a tutorial page directly, or reloads it
- **THEN** the page loads with its styles and navigation

#### Scenario: Unknown page
- **WHEN** a user opens a URL under `/nxube/` that does not exist
- **THEN** the site's own not-found page is shown, with working styles and a link back to the home page
