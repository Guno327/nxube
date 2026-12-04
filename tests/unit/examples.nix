# Every example under examples/resources evaluates and renders (task 2.10).
{ lib, nxube }:
let
  summary =
    file:
    map (m: "${m.kind} ${m.metadata.namespace or "-"}/${m.metadata.name}") (
      (nxube.evalRelease { modules = [ file ]; }).config.rendered
    );
in
{
  testExampleTyped = {
    expr = summary ../../examples/resources/typed.nix;
    expected = [
      "ClusterRole -/hello-reader"
      "ConfigMap hello/hello-config"
      "Deployment hello/hello"
      "HorizontalPodAutoscaler hello/hello"
      "Service hello/hello"
    ];
  };

  testExampleManifests = {
    expr = summary ../../examples/resources/manifests.nix;
    expected = [
      "ConfigMap legacy-staging/settings"
      "ConfigMap legacy/settings"
      "Secret legacy/legacy-token"
      "ServiceAccount legacy/legacy"
    ];
  };

  testExampleCrds = {
    expr = summary ../../examples/resources/crds.nix;
    expected = [
      "Certificate web/web-tls"
      "CustomResourceDefinition -/certificates.cert-manager.io"
    ];
  };
}
