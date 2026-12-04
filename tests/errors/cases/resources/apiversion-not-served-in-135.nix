# admissionregistration.k8s.io/v1 MutatingAdmissionPolicy is new in 1.36.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { profile.kubernetesVersion = "1.35.11"; }
  { resources.mutatingadmissionpolicies.p.apiVersion = "admissionregistration.k8s.io/v1"; }
]
