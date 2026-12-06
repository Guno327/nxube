# manifests.<Kind>.<key> fails, naming both apiVersions, when one kind,
# namespace and name exist in two API groups.
{ lib, nxube }:
let
  r =
    (nxube.mkReleases {
      r = {
        standardLabels = false;
        resources.events.e.involvedObject = { };
        resources."events.events.k8s.io".e.eventTime = "2026-01-01T00:00:00.000000Z";
      };
    }).r;
in
builtins.toJSON r.manifests.Event
