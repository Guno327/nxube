# Resources

A release describes Kubernetes objects as typed Nix options. Types are generated from the
Kubernetes OpenAPI spec, so a wrong field name or type fails at evaluation time, before
anything reaches a cluster.

## Typed resources

Resources live at `resources.<plural>.<name>`:

```nix
--8<-- "examples/resources/typed.nix"
```

For every resource, nxube fills in:

| Field | Value | Overridable |
|---|---|---|
| `apiVersion` | the kind's preferred version (newest GA, then beta, then alpha) | yes: set `apiVersion` |
| `kind` | from the option | no: a different `kind` that would win (plain, or under `lib.mkForce`) is an error; one under `lib.mkDefault` loses and is ignored |
| `metadata.name` | the attribute name (`hello` above) | yes: set `metadata.name` (not to `null`) |
| `metadata.namespace` | the release `namespace`, for namespaced kinds | yes: set `metadata.namespace` (not to `null`, for namespaced kinds) |

The name and namespace defaults also apply when `metadata` is set with a priority
wrapper: `metadata = lib.mkDefault { labels.tier = "web"; }` keeps its labels, and
`metadata = lib.mkForce { labels.tier = "web"; }` still gets the attribute name and the
release namespace. The wrapper decides only between your own `metadata` definitions, as
usual: `mkForce` discards the others, and a plain definition beats a `mkDefault` one.
A `metadata = lib.mkIf false { ... }` adds nothing, and the defaults stay. Setting
`metadata.name`, or a namespaced kind's `metadata.namespace`, to `null` is an error that
names the resource.

Cluster-scoped kinds (ClusterRole, Namespace, CustomResourceDefinition, ...) are never
rendered with a namespace, even if one is set.

Optional fields you leave unset are omitted from the output. Fields the Kubernetes schema
marks as required must be set, including objects and lists: a Deployment without
`spec.template` fails with
`` The option `resources.deployments.hello.spec.template' was accessed but has no value defined ``
(it is not rendered as `{}`). A required field that is also nullable must still be set
in Nix. Setting it to `null` passes nxube's check, but nulls are stripped from the
output, so the field is omitted and the API server still reports it as missing. A
required field that has a `default` in the schema is optional: leave it unset and the
API server applies the default.

### Option names

The option name is the resource's plural. When two API groups use the same plural, the
core group keeps the bare name and the other is qualified with its group: `events` is the
core `v1` Event, `"events.events.k8s.io"` is `events.k8s.io/v1`. Custom resources always
use `<plural>.<group>`, for example `resources."certificates.cert-manager.io"`.

### API versions

Setting `apiVersion` selects that version's schema. In the example, the
HorizontalPodAutoscaler uses `autoscaling/v1`, so `spec.targetCPUUtilizationPercentage`
is valid; with the default `autoscaling/v2` the same field is rejected. Priority wrappers
are honoured: `apiVersion = lib.mkForce "autoscaling/v1"` (or `mkDefault`, or `mkIf`)
selects the version that wins the merge, and that version must be served.

### Errors

Errors name the full option path:

```
error: The option `resources.deployments.hello.spec.replica' does not exist.
error: A definition for option `resources.deployments.hello.spec.replicas' is not of type `null or signed integer'.
error: nxube: `resources.deployments.hello': apiVersion `apps/v1beta2' is not served for Deployment (served: apps/v1)
```

## Kubernetes versions

nxube ships schemas for Kubernetes **1.36** and **1.35**. A release picks one from the
Kubernetes version in its cluster profile, which defaults to Canonical Kubernetes 1.36:

```nix
{
  profile.kubernetesVersion = "1.35.11"; # validate against the 1.35 schemas
}
```

A version without shipped schemas fails with the list of supported versions.

## Raw manifests

Existing objects can be added as plain attrsets with `manifests`. Each one is validated
exactly like a typed resource:

```nix
--8<-- "examples/resources/manifests.nix"
```

`manifests` accepts attrsets, `List` objects, nested lists and `null` (ignored). A
manifest without `metadata.namespace` gets the release namespace.

### YAML manifests

`nxube.lib.manifestsFromYAML { inherit pkgs; } ./manifests.yaml` reads a multi-document
YAML file. Nix cannot parse YAML, so this converts the file to JSON in a derivation and
reads the result back: **import-from-derivation (IFD)**. It needs `pkgs`, it builds
something during evaluation, and it fails under
`nix flake check --no-allow-import-from-derivation`. Prefer converting YAML to Nix or JSON
once and committing the result.

#### How YAML is read

Every YAML input (`manifestsFromYAML`, `importYAML`, YAML values files, `crd.fromYAML` and
`crd2nix`) is read the way `kubectl` reads YAML (go-yaml v2, close to YAML 1.1), not with
YAML 1.2 rules. A manifest therefore means the same to nxube as to `kubectl apply -f`,
with the two exceptions listed after the table:

| Plain (unquoted) value | Read as |
|---|---|
| `0644`, `0o644` | octal: `420`. `defaultMode: 0400` is `256` |
| `0x1F`, `0b11`, `1_000` | hexadecimal, binary, underscores dropped: `31`, `3`, `1000` |
| `y`, `yes`, `on`, `true` and `n`, `no`, `off`, `false` (lower case, capitalised or upper case) | booleans |
| `~`, `null`, empty | `null` |
| `1.0`, `1e3` | numbers: `1`, `1000` |
| `12:30`, `2001-12-14`, `=` | strings (no base-60 numbers, timestamps stay text) |

Quoted values (`"0644"`, `'yes'`) are always strings. Map keys become strings the same way
(`yes:` is the key `"true"`, `0644:` is `"420"`), so `1:` and `true:` are two keys.

Where nxube differs from kubectl:

- Merge keys (`<<: *anchor`) follow the YAML merge spec: keys written in the mapping win
  over the anchor's, wherever `<<` stands. kubectl lets a `<<` written *after* a key
  override that key (`{replicas: 2, <<: *defaults}` takes `replicas` from `defaults`).
- An integer outside the signed 64-bit range fails the conversion with the file and line,
  where kubectl reads it as an imprecise float. Quote it to keep it as a string.

## Duplicates

Within a release, each (group, kind, namespace, name) must be unique:

- Two modules setting the same typed option path merge as usual, and conflicting values fail
  with both files named by the module system.
- Two different option paths that describe the same object (for example a typed resource
  and a raw manifest) collapse into one if they are identical, and otherwise fail.
- Raw manifests never merge. Each is placed at `resources.<plural>."<namespace>/<name>"`
  (`"/<name>"` for cluster-scoped kinds), with the release namespace when it sets none (the
  instance namespace inside a package). Typed resources are keyed by name, so the two do
  not share an option path unless a typed key is itself written `"<namespace>/<name>"`.
  Raw manifests that land on the same path, such as two copies of one manifest, collapse
  into one if they render the same (null fields are ignored) and otherwise fail, with one
  line per differing variant naming its files and the fields that differ. To change a raw manifest, edit it before listing it (for example with
  `lib.recursiveUpdate`) rather than adding a typed resource of the same name.

```
error: nxube: release `demo': duplicate resource ConfigMap `apps/settings' with conflicting contents, defined at:
  - resources.configmaps."apps/settings" (manifests in raw.nix)
  - resources.configmaps.settings (values/prod.nix)
```

## Custom resources

See [Custom resources](tutorials/crds.md).
