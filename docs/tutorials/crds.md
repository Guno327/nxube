# Custom resources

This tutorial adds a cert-manager `Certificate` to a release with full type checking,
without import-from-derivation.

## 1. Vendor the CRD as Nix

Nix cannot read YAML during pure evaluation, so convert the CRD once and commit the result:

```console
$ nix run github:Guno327/nxube#crd2nix -- cert-manager.crds.yaml cert-manager-certificate.nix
wrote cert-manager-certificate.nix
```

`crd2nix` keeps only `CustomResourceDefinition` documents, sorts keys and escapes strings,
so rerunning it on the same input gives the same file. It reads YAML as `kubectl` does (see
[How YAML is read](../resources.md#how-yaml-is-read)).

## 2. Register the kind and use it

```nix
--8<-- "examples/resources/crds.nix"
```

- `crds` makes the kind available as `resources."certificates.cert-manager.io".<name>`.
  It only adds types; it does not install anything.
- `manifests = certManagerCRDs` installs the CRD itself, as a raw manifest.
- The served storage version (`cert-manager.io/v1`) is the default `apiVersion`.
- `metadata` is the standard Kubernetes ObjectMeta, whatever the CRD declares.

A typo is caught with its full path:

```
error: The option `resources."certificates.cert-manager.io".web-tls.spec.dnsName' does not exist.
```

## Other ways to register a CRD

| Function | Input | Pure |
|---|---|---|
| `nxube.lib.crd.fromNix` | a CRD attrset, or a list of them (`crd2nix` output) | yes |
| `nxube.lib.crd.fromJSON` | a JSON file with one CRD or a `List` | yes |
| `nxube.lib.crd.fromYAML { inherit pkgs; }` | a YAML file with one or more documents | no: import-from-derivation |
| `nxube.lib.crd.untyped` | a registered CRD: keep its kinds, accept any content | yes |
| `nxube.lib.crd.declare` | `{ group, kind, plural, versions, namespaced ? true }`, no CRD document | yes |

`fromYAML` builds the YAML-to-JSON conversion during evaluation. Where import-from-derivation
is disabled, such as `nix flake check --no-allow-import-from-derivation` or Hydra, evaluation
fails and says which file to vendor:

```
… while importing YAML file `/nix/store/…/cert-manager.crds.yaml' with import-from-derivation;
  without IFD (e.g. nix flake check --no-allow-import-from-derivation), vendor CRDs as Nix with
  `nix run <nxube>#crd2nix', and write values and manifests as .nix or .json files
```

Use `untyped` for CRDs whose schemas are huge or recursive, or when you need a field the
schema does not describe. `apiVersion`, `kind` and `metadata` stay typed:

```nix
{ nxube, ... }:
{
  crds = [ (nxube.crd.untyped (nxube.crd.fromNix (import ./cert-manager-certificate.nix))) ];
  resources."certificates.cert-manager.io".web-tls.spec.anything = "goes";
}
```

Registering the same CRD twice (for example from two packages) is fine. Registering two
different definitions under one name is an error.
