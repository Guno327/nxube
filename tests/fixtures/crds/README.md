# CRD fixtures

`cert-manager-certificate.{yaml,json}`: the `certificates.cert-manager.io` CRD from
cert-manager v1.21.3 (`cert-manager.crds.yaml` release asset), Apache License 2.0,
https://github.com/cert-manager/cert-manager. The JSON file is the same document
converted with `yq -o=json`; tests check that the two stay equivalent.

`widget-list.yaml`: a made-up `widgets.example.com` CRD wrapped in a `kind: List`, the
form `kubectl get crd -o yaml` prints, followed by an empty `List` (`items:` with no value).
