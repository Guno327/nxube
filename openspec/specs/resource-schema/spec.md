# resource-schema Specification

## Purpose
Gives authors typed, documented Nix options for every Kubernetes resource kind, built-in or CRD-defined, so mistakes are caught at evaluation time instead of by the API server.

## Requirements

### Requirement: Typed options for built-in resource kinds
The framework SHALL provide typed options for every resource kind in the Kubernetes OpenAPI spec for the pinned Kubernetes minor version. Field names, types, enums, and descriptions SHALL come from that spec.

#### Scenario: Defining a Deployment with typed fields
- **WHEN** a user sets `resources.deployments.web.spec.replicas = 3`
- **THEN** evaluation succeeds and the rendered Deployment has `spec.replicas: 3`

#### Scenario: Wrong field type
- **WHEN** a user sets `resources.deployments.web.spec.replicas = "three"`
- **THEN** evaluation fails with an error naming the option path and the expected integer type

#### Scenario: Unknown field
- **WHEN** a user sets a field that does not exist in the schema, such as `resources.deployments.web.spec.replica = 3`
- **THEN** evaluation fails with an error naming the unknown option path

### Requirement: Selectable Kubernetes API version
The framework SHALL ship schemas for at least the Kubernetes minor version used by the current Canonical k8s stable track. A release SHALL select its schema version from its cluster profile.

#### Scenario: Default version follows Canonical k8s
- **WHEN** a release does not override the Kubernetes version
- **THEN** its resources are validated against the schema version of the default Canonical k8s cluster profile

#### Scenario: Resource kind removed in the selected version
- **WHEN** a release targets a Kubernetes version where a resource's `apiVersion` is not served
- **THEN** evaluation fails with an error naming the resource and the unsupported `apiVersion`

### Requirement: Typed options for custom resources
The framework SHALL accept CRD definitions (YAML or JSON, from a file or a fetched source) and generate typed options for their kinds, using the CRD's `openAPIV3Schema` for every version it serves.

#### Scenario: Using a CRD-defined kind
- **WHEN** a package registers a CRD and defines a resource of that kind with valid fields
- **THEN** evaluation succeeds and the custom resource is rendered with the CRD's group, version, and kind

#### Scenario: Invalid custom resource field
- **WHEN** a custom resource sets a field that violates its CRD schema
- **THEN** evaluation fails with an error naming the option path

#### Scenario: Schema-less escape hatch
- **WHEN** a user marks a CRD as untyped or uses a field with `x-kubernetes-preserve-unknown-fields`
- **THEN** arbitrary values are accepted for that kind or field without validation

### Requirement: Required identity fields
Every resource SHALL have a `kind`, `apiVersion`, and `metadata.name`. Namespaced kinds SHALL have a namespace, either set explicitly or inherited from the release. Cluster-scoped kinds SHALL NOT be rendered with a namespace.

#### Scenario: Namespace inherited from release
- **WHEN** a namespaced resource does not set `metadata.namespace` and the release namespace is `apps`
- **THEN** the rendered resource has `metadata.namespace: apps`

#### Scenario: Cluster-scoped resource
- **WHEN** a ClusterRole is defined in a release with namespace `apps`
- **THEN** the rendered ClusterRole has no `metadata.namespace`

### Requirement: Unique resource identity
Within one release, each combination of group, kind, namespace, and name SHALL be unique.

#### Scenario: Duplicate resource
- **WHEN** two modules each define a ConfigMap named `settings` in the same namespace with conflicting contents
- **THEN** evaluation fails with an error naming the duplicated resource and both definition locations

### Requirement: Raw manifest input
The framework SHALL accept raw Kubernetes manifests as Nix attrsets or YAML files and validate them against the same schemas as typed definitions.

#### Scenario: Importing a YAML file
- **WHEN** a user includes a YAML file holding several documents in a release
- **THEN** each document becomes a resource of the release and is validated like a typed definition

### Requirement: Evaluation performance
Evaluating a release SHALL cost time in proportion to the resource kinds it uses, not to the size of the Kubernetes API. Evaluating and rendering a release that uses about 30 resource kinds SHALL take under 2 seconds on the reference development machine (`kube`, documented in the contributor guide). The repository SHALL include a benchmark that measures this.

#### Scenario: Benchmark within budget
- **WHEN** the benchmark release, which uses about 30 kinds, is evaluated with a warm Nix store
- **THEN** evaluation and rendering finish in under 2 seconds

#### Scenario: Unused kinds are not evaluated
- **WHEN** a release defines only a ConfigMap
- **THEN** no other kind's schema module is forced during evaluation
