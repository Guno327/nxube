# Test package (task 3.5): adapts to the cluster profile instead of a live cluster.
{
  config,
  lib,
  release,
  instance,
  nxube,
  ...
}:
let
  monitoring = release.hasApi "monitoring.coreos.com/v1";
in
{
  config = {
    package = {
      name = "monitored";
      version = "1.0.0";
    };

    # Always register the kind's types; the profile decides what is rendered.
    # (mkIf cannot hide a definition for an option that does not exist.)
    crds = [
      (nxube.crd.declare {
        group = "monitoring.coreos.com";
        kind = "ServiceMonitor";
        plural = "servicemonitors";
        versions = [ "v1" ];
      })
    ];

    resources = {
      persistentvolumeclaims.${instance.name}.spec = {
        accessModes = [ "ReadWriteOnce" ];
        storageClassName = release.profile.features.localStorage.storageClass;
        resources.requests.storage = "1Gi";
      };
      "servicemonitors.monitoring.coreos.com" = lib.mkIf monitoring {
        ${instance.name}.spec.endpoints = [ { port = "metrics"; } ];
      };
    };
  };
}
