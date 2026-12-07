# mkReleases and manifest lookup (task 4.3).
{ lib, nxube }:
let
  releases = nxube.mkReleases {
    web = {
      namespace = "apps";
      standardLabels = false;
      resources.configmaps.settings = { };
    };
    multi = [
      { name = "custom-name"; }
      {
        standardLabels = false;
        manifests = [
          {
            apiVersion = "v1";
            kind = "ConfigMap";
            metadata = {
              name = "dup";
              namespace = "a";
            };
          }
          {
            apiVersion = "v1";
            kind = "ConfigMap";
            metadata = {
              name = "dup";
              namespace = "b";
            };
          }
          {
            apiVersion = "v1";
            kind = "ConfigMap";
            metadata = {
              name = "single";
              namespace = "a";
            };
          }
        ];
      }
    ];
  };
in
{
  testMkReleasesNameDefaultsToAttribute = {
    expr = releases.web.config.name;
    expected = "web";
  };

  testMkReleasesExplicitNameWins = {
    expr = releases.multi.config.name;
    expected = "custom-name";
  };

  testMkReleasesManifestLookup = {
    expr = releases.web.manifests.ConfigMap.settings;
    expected = {
      apiVersion = "v1";
      kind = "ConfigMap";
      metadata = {
        name = "settings";
        namespace = "apps";
      };
    };
  };

  testMkReleasesSameNameInTwoNamespaces = {
    expr = builtins.attrNames releases.multi.manifests.ConfigMap;
    expected = [
      "a/dup"
      "b/dup"
      "single"
    ];
  };

  # One kind, namespace and name in two API groups: the shared key fails
  # (tests/errors/cases/flake/ambiguous-kind.nix) but stays listed, and other
  # entries of the kind still work.
  testMkReleasesAmbiguousKindKeepsOthers =
    let
      r =
        (nxube.mkReleases {
          r = {
            standardLabels = false;
            resources.events.e.involvedObject = { };
            resources."events.events.k8s.io".e.eventTime = "2026-01-01T00:00:00.000000Z";
            resources.events.other.involvedObject = { };
          };
        }).r;
    in
    {
      expr = {
        names = builtins.attrNames r.manifests.Event;
        other = r.manifests.Event.other.apiVersion;
      };
      expected = {
        names = [
          "default/e"
          "other"
        ];
        other = "v1";
      };
    };
}
