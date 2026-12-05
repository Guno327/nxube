# manifest-rendering Specification

## Purpose
Turns evaluated releases into deterministic Kubernetes manifests and exposes them, with validation checks, through standard flake outputs and Nix commands.

## Requirements

### Requirement: Flake entry point
The framework SHALL provide a flake library function that takes a set of release definitions and returns flake outputs for every supported system. No commands beyond the standard `nix` CLI SHALL be needed to render or check releases.

#### Scenario: Minimal flake
- **WHEN** a user's `flake.nix` declares one release named `web` with the library function
- **THEN** `nix flake show` lists a package for `web` and a check for `web`

### Requirement: Rendering with nix build
`nix build .#<release>` SHALL produce a store path holding the release's manifests: one multi-document YAML stream per phase, plus a combined file.

#### Scenario: Building a release
- **WHEN** a user runs `nix build .#web`
- **THEN** `result/` holds the YAML manifests for every phase of `web`, and each file parses as valid Kubernetes YAML

#### Scenario: JSON output
- **WHEN** a user builds the release's JSON output variant
- **THEN** the same resources are produced as a Kubernetes `List` in JSON

### Requirement: Deterministic output
Rendering SHALL be deterministic: the same inputs SHALL produce byte-identical output. Keys SHALL be sorted, and resources SHALL be emitted in a stable order.

#### Scenario: Repeat builds
- **WHEN** the same flake revision is built twice on different machines
- **THEN** the output store paths are identical

### Requirement: Apply-safe resource ordering
Within each phase, resources SHALL be ordered so that dependencies come first: CustomResourceDefinitions, then Namespaces, then cluster-scoped RBAC and config, then namespaced config, then workloads. Custom resources SHALL come after their CRDs. Phase weights SHALL override the default order.

#### Scenario: CRD before its custom resource
- **WHEN** a release defines a CRD and a custom resource of that kind
- **THEN** the CRD appears before the custom resource in the output

### Requirement: Evaluation without building
Rendered resources SHALL also be available as plain Nix values. Users SHALL be able to inspect them with `nix eval` without building.

#### Scenario: Inspecting one resource
- **WHEN** a user runs `nix eval --json .#<release attr path to a deployment>`
- **THEN** the JSON of that resource is printed

### Requirement: Flake checks
`nix flake check` SHALL evaluate and render every release, run all package assertions, and fail if any release is invalid.

#### Scenario: Invalid release fails the check
- **WHEN** one release has a type error
- **THEN** `nix flake check` exits non-zero and reports the release and option path

### Requirement: Readable error locations
Evaluation errors from schemas, values or assertions SHALL name the release, the package, and the option path. Where the module system tracks it, they SHALL also name the file that defined the offending value.

#### Scenario: Error points to the definition file
- **WHEN** `values/prod.nix` sets an invalid value
- **THEN** the error message includes `values/prod.nix`

### Requirement: Pure evaluation
Rendering and checking a release SHALL NOT need import-from-derivation (IFD), network access or a live cluster, unless the release uses one of the documented YAML inputs (YAML CRDs, YAML manifests or YAML values files).

#### Scenario: Checks without IFD
- **WHEN** `nix flake check --no-allow-import-from-derivation` runs on a flake whose releases use only Nix and JSON inputs
- **THEN** every release evaluates, renders and passes its checks

#### Scenario: YAML input is reported
- **WHEN** a release that uses a YAML input is evaluated with import-from-derivation disallowed
- **THEN** evaluation fails with an error naming the YAML file and pointing to the IFD-free alternative (`crd2nix` or a Nix/JSON file)

### Requirement: Image inventory
For each release the framework SHALL produce a list of every container image the rendered resources reference, after release-level image overrides. The list SHALL include images from containers, init containers and ephemeral containers in all pod templates, plus any extra images a package declares, such as images an operator starts at run time. It SHALL also list the distinct registry hosts.

#### Scenario: Listing images
- **WHEN** a user builds the image inventory output of a release with a Deployment and a CronJob
- **THEN** the output lists every image from both pod templates once, sorted, along with their registry hosts

#### Scenario: Registry allowlisting
- **WHEN** the cluster's proxy only allows listed registries
- **THEN** the registry list of the inventory is the set of hosts that must be allowed for the release to pull its images

### Requirement: Flake template
The framework flake SHALL provide a flake template that creates a working release flake, with one example package and one release, through `nix flake init -t`.

#### Scenario: Initialising a project
- **WHEN** a user runs `nix flake init -t <nxube flake>` in an empty directory and then `nix flake check`
- **THEN** the check passes, and `nix build .#<example release>` produces manifests
