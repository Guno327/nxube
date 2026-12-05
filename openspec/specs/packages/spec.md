# packages Specification

## Purpose
Defines the reusable, parameterised unit of Kubernetes configuration. It replaces Helm charts and covers what charts offer (values, templating, dependencies, release identity, hooks, tests and notes) using only Nix.

## Requirements

### Requirement: Package definition
A package SHALL be a Nix module with metadata (name, version, description). It SHALL declare typed values and define resources from those values. Packages SHALL be distributable as flake outputs.

#### Scenario: Consuming a package from another flake
- **WHEN** a flake adds a flake that exposes a package as an input and references that package in a release
- **THEN** the release evaluates using the package's values and resources

### Requirement: Typed values with defaults and documentation
Package values SHALL be declared as typed options with optional defaults and descriptions. A value assigned with the wrong type, or a required value left unset, SHALL fail evaluation.

#### Scenario: Default value applied
- **WHEN** a release uses a package without setting `replicas`, which defaults to 1
- **THEN** the rendered resources use 1 replica

#### Scenario: Missing required value
- **WHEN** a release omits a value that has no default
- **THEN** evaluation fails with an error naming the package and the missing value

#### Scenario: Generated values documentation
- **WHEN** a user builds the documentation output for a package
- **THEN** a document listing every value with its type, default, and description is produced

### Requirement: Layered value overrides
A release SHALL be able to override package values from several sources (inline attrsets, Nix files, YAML/JSON files). Values SHALL merge with module-system priorities, and an explicit force SHALL override all other definitions.

#### Scenario: Environment override file
- **WHEN** a release applies `values/prod.nix`, which sets `replicas = 5`, on top of the package defaults
- **THEN** the rendered resources use 5 replicas

#### Scenario: Values from YAML
- **WHEN** a release supplies values from a YAML file
- **THEN** they are type-checked and merged like Nix-defined values

### Requirement: Templating as Nix functions
Packages SHALL be able to compute resources from values using ordinary Nix expressions, including conditionals, iteration, and shared helper functions. A package SHALL be able to export helpers for other packages to use, which replaces library charts.

#### Scenario: Conditional resource
- **WHEN** a package defines an Ingress only when `ingress.enable` is true and a release leaves it false
- **THEN** no Ingress is rendered

#### Scenario: Iterating over a list value
- **WHEN** a package creates one Service per entry in `ports` and the release sets three entries
- **THEN** three Services are rendered

### Requirement: Package dependencies
A package SHALL be able to depend on other packages. It SHALL set their values, enable or disable each one conditionally, and pass shared values to all dependencies.

#### Scenario: Disabled dependency
- **WHEN** a package depends on `redis` with `redis.enable = false`
- **THEN** no resources from `redis` are rendered

#### Scenario: Parent sets dependency values
- **WHEN** a parent package sets `redis.values.persistence.size = "8Gi"`
- **THEN** the rendered redis resources use 8Gi

#### Scenario: Shared values
- **WHEN** a release sets a shared value such as `global.imageRegistry`
- **THEN** every package that declares that shared value receives it

### Requirement: Multiple instances of a package
The same package SHALL be instantiable more than once, in one release or across releases, with independent values. Instance resource names SHALL NOT collide.

#### Scenario: Two instances in one namespace
- **WHEN** a release instantiates the same package twice as `cache-a` and `cache-b`
- **THEN** both render successfully with names derived from their instance names

### Requirement: Release identity
A release SHALL have a name, a namespace, and the target cluster profile. Packages SHALL be able to read the release name, release namespace, package name and version, and cluster profile when computing resources.

#### Scenario: Standard labels
- **WHEN** any release is rendered
- **THEN** each resource from a package instance carries `app.kubernetes.io/instance` (the instance name), `app.kubernetes.io/name` (the package name), `app.kubernetes.io/version` (the package version), and `app.kubernetes.io/managed-by: nxube` labels unless the package overrides them

#### Scenario: Labels on release-level resources
- **WHEN** a resource is defined directly in a release rather than by a package
- **THEN** it carries `app.kubernetes.io/instance` and `app.kubernetes.io/name` set to the release name and `app.kubernetes.io/managed-by: nxube`, plus `app.kubernetes.io/version` when the release declares a version

### Requirement: Cluster profile instead of live lookups
Packages SHALL adapt to the target cluster only through a declared cluster profile (Kubernetes version and available API groups/kinds). Evaluation SHALL NOT query a live cluster.

#### Scenario: Conditional on API availability
- **WHEN** a package renders a `monitoring.coreos.com/v1` ServiceMonitor only if the profile lists that API, and the profile does not
- **THEN** no ServiceMonitor is rendered

#### Scenario: Offline evaluation
- **WHEN** a release is evaluated on a machine with no cluster access
- **THEN** evaluation and rendering succeed

### Requirement: Deployment phases
Resources SHALL be assignable to ordered phases. The built-in phases SHALL be `pre-deploy`, `main`, `post-deploy`, `test` and `pre-destroy`/`post-destroy`. Each resource SHALL also have an optional weight within its phase. This replaces Helm hooks.

#### Scenario: Migration job before main resources
- **WHEN** a Job is assigned to `pre-deploy`
- **THEN** it is applied and awaited before any `main` resources are applied

### Requirement: Package tests
A package SHALL be able to declare test resources, assigned to the `test` phase, that run only when tests are requested. It SHALL also be able to declare evaluation-time assertions.

#### Scenario: Assertion failure
- **WHEN** a package asserts that `replicas >= 2` whenever `highAvailability` is true, and a release violates this
- **THEN** evaluation fails with the assertion message

#### Scenario: Running in-cluster tests
- **WHEN** a user runs the release's test app
- **THEN** the test resources are applied, awaited to completion, reported as passed or failed, and cleaned up

### Requirement: Release notes
A package SHALL be able to define notes text computed from values and release identity, shown after a successful deploy.

#### Scenario: Notes shown after deploy
- **WHEN** a deploy of a release whose package defines notes succeeds
- **THEN** the rendered notes text is printed

### Requirement: Secrets kept out of the Nix store
The framework SHALL provide a way to reference secret material that is resolved at deploy time from outside the Nix store, and SHALL warn when Secret data is defined as a literal.

#### Scenario: Secret from a deploy-time file
- **WHEN** a Secret's data references a deploy-time file path
- **THEN** the rendered manifest in the store holds only a placeholder, and the deploy app fills in the real value when applying

#### Scenario: Literal secret warning
- **WHEN** a Secret has literal `data` or `stringData` in Nix
- **THEN** evaluation emits a warning that the value will be world-readable in the Nix store

### Requirement: Supported Kubernetes versions
A package SHALL be able to declare the range of Kubernetes versions it supports. Evaluating a release whose cluster profile is outside a package's declared range SHALL fail.

#### Scenario: Profile outside the supported range
- **WHEN** a package supports Kubernetes 1.30 to 1.34 and the release's profile is Kubernetes 1.36
- **THEN** evaluation fails with an error naming the package, its supported range and the profile's version

### Requirement: Namespace management
A release SHALL be able to declare that it creates and owns its namespace, including the namespace's labels and annotations. An owned namespace SHALL exist before any phase is applied and SHALL be removed only by destroying the release that owns it. When a release does not own its namespace and the namespace does not exist, deploy SHALL fail before changing anything.

#### Scenario: Release creates its namespace
- **WHEN** a release with an owned namespace `apps` is deployed and `apps` does not exist
- **THEN** `apps` is created with the declared labels and annotations before the `pre-deploy` phase runs

#### Scenario: Namespace missing and not owned
- **WHEN** a release that does not own its namespace is deployed and the namespace does not exist
- **THEN** deploy exits non-zero without changing anything and names the missing namespace

### Requirement: Release-wide labels, annotations and images
A release SHALL be able to add labels and annotations to every resource it renders, and to rewrite container images in every pod template: replace the registry of all images, and replace specific images with another name, tag or digest. These SHALL work even for packages that expose no value for them. Release-wide labels SHALL NOT be added to label selectors.

#### Scenario: Common label
- **WHEN** a release sets the common label `team: payments`
- **THEN** every rendered resource and pod template carries `team: payments`, and no selector changes

#### Scenario: Registry mirror
- **WHEN** a release rewrites the registry `docker.io` to `registry.airgap`
- **THEN** every rendered image from `docker.io` refers to `registry.airgap` instead, and the image inventory shows the rewritten references

### Requirement: Configuration checksums
The framework SHALL provide a helper that adds an annotation to a pod template holding a hash of the ConfigMaps and Secrets it names, so that changing their content triggers a rollout. For Secrets that use deploy-time references, the hash SHALL cover the reference, not the secret value.

#### Scenario: Config change triggers a rollout
- **WHEN** a Deployment uses the checksum helper for ConfigMap `settings` and the content of `settings` changes
- **THEN** the rendered Deployment's pod template annotation changes, and nothing else in the Deployment does
