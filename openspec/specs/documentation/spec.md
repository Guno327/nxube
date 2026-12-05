# documentation Specification

## Purpose
Keeps a published documentation site in the repository that says what the framework can do today and teaches it through tutorials, with examples that are checked so they can't drift from the code.

## Requirements

### Requirement: Documentation site
The repository SHALL contain a documentation site that builds on Read the Docs from a configuration file at the repository root, and locally through a flake output. Builds SHALL run in strict mode, so broken internal links and missing pages fail the build.

#### Scenario: Local build
- **WHEN** a contributor runs `nix build .#docs-site`
- **THEN** the result holds the rendered HTML site, and the build fails if any internal link is broken

#### Scenario: Read the Docs build
- **WHEN** Read the Docs builds the repository using its configuration file
- **THEN** it produces the same pages as the local build, without needing Nix

### Requirement: Capabilities page
The site SHALL have a capabilities page that lists every capability of the framework with its status (planned, experimental or stable), a short summary of what works today and its known limitations. A change that adds, removes or alters a capability SHALL update this page in the same change. A check SHALL fail when a capability in the repository's specs is missing from the page.

#### Scenario: Capability missing from the page
- **WHEN** a capability exists under `openspec/specs/` but has no entry on the capabilities page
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
The site SHALL include reference pages generated from the code: release and package options, `nxube.lib` functions, each app's arguments and exit codes, and the values of every example package. Generated pages SHALL be committed so Read the Docs can build without Nix, and a check SHALL fail when they are out of date.

#### Scenario: Stale reference page
- **WHEN** a release option's description changes and the generated reference is not regenerated
- **THEN** `nix flake check` fails and names the out-of-date page
