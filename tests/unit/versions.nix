# Schema version selection from the cluster profile (task 2.5).
{ lib, nxube }:
let
  eval = modules: (nxube.evalRelease { modules = [ { name = "demo"; } ] ++ modules; }).config;
  map1 = {
    resources.mutatingadmissionpolicies.p = {
      apiVersion = "admissionregistration.k8s.io/v1";
      spec.reinvocationPolicy = "Never";
    };
  };
in
{
  testVersionDefaultFollowsCanonicalProfile = {
    expr = {
      inherit (eval [ ]) kubernetesMinor;
      profile = (eval [ ]).profile.name;
    };
    expected = {
      kubernetesMinor = "1.36";
      profile = "canonical-k8s";
    };
  };

  testVersionProfileOverrideSelectsSchema = {
    expr = (eval [ { profile.kubernetesVersion = "1.35.11"; } ]).kubernetesMinor;
    expected = "1.35";
  };

  testVersionWholeProfileReplaced = {
    expr = (eval [ { profile = nxube.profiles.canonical-k8s // { kubernetesVersion = "v1.35.0"; }; } ]).kubernetesMinor;
    expected = "1.35";
  };

  testVersionApiServedIn136 = {
    expr = (builtins.head (eval [ map1 ]).rendered).apiVersion;
    expected = "admissionregistration.k8s.io/v1";
  };

  testVersionPreferredDiffersPerMinor = {
    expr = {
      v136 = nxube.registries."1.36".mutatingadmissionpolicies.preferredApiVersion;
      v135 = nxube.registries."1.35".mutatingadmissionpolicies.preferredApiVersion;
    };
    expected = {
      v136 = "admissionregistration.k8s.io/v1";
      v135 = "admissionregistration.k8s.io/v1beta1";
    };
  };
}
