# A package with a Kubernetes version range.
kubernetesVersions: {
  package = { name = "legacy"; version = "0.9.0"; inherit kubernetesVersions; };
  resources.configmaps.legacy = { };
}
