# Change one feature of the cluster profile and keep the others
# (docs: Writing a package).
{ nxube, ... }:
{
  name = "features";

  profile.features = nxube.profiles.canonical-k8s.features // {
    ingress = {
      enabled = true;
      className = "nginx";
    };
  };
}
