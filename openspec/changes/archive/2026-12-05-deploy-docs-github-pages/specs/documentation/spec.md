# Spec Delta

## REMOVED Requirements

### Requirement: Documentation site
**Reason**: The site is no longer built on Read the Docs; its "Read the Docs build" scenario no longer applies. The requirement is replaced by "Published documentation site" below, published on GitHub Pages from the Nix build.
**Migration**: None. Nothing was ever published on Read the Docs.

## ADDED Requirements

### Requirement: Published documentation site
The repository SHALL contain a documentation site that builds locally through a flake output and is published on GitHub Pages from that same build. Builds SHALL run in strict mode, so broken internal links and missing pages fail the build.

#### Scenario: Local build
- **WHEN** a contributor runs `nix build .#docs-site`
- **THEN** the result holds the rendered HTML site, and the build fails if any internal link is broken

#### Scenario: Published site matches the local build
- **WHEN** the site is published from a commit on the default branch
- **THEN** the published files are the output of `nix build .#docs-site` at that commit, with no other build path involved

## MODIFIED Requirements

### Requirement: Generated reference
The site SHALL include reference pages generated from the code: release and package options, `nxube.lib` functions, each app's arguments and exit codes, and the values of every example package. Generated pages SHALL be committed, so they can be read and reviewed in the repository, and a check SHALL fail when they are out of date.

#### Scenario: Stale reference page
- **WHEN** a release option's description changes and the generated reference is not regenerated
- **THEN** `nix flake check` fails and names the out-of-date page

## ADDED Requirements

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

