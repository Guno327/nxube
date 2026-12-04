# CRD fixtures

`cert-manager-certificate.{yaml,json}`: the `certificates.cert-manager.io` CRD from
cert-manager v1.21.3 (`cert-manager.crds.yaml` release asset), Apache License 2.0,
https://github.com/cert-manager/cert-manager. The JSON file is the same document
converted with `yq -o=json`; tests check that the two stay equivalent.
