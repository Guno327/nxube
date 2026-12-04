# Raw manifests next to typed resources (docs: Resources).
{ nxube, ... }:
{
  name = "legacy";
  namespace = "legacy";

  manifests = [
    # Any Kubernetes object as an attrset; validated like a typed resource.
    {
      apiVersion = "v1";
      kind = "ConfigMap";
      metadata.name = "settings";
      data.MODE = "compat";
    }
    # Objects in other namespaces keep them.
    {
      apiVersion = "v1";
      kind = "ConfigMap";
      metadata = {
        name = "settings";
        namespace = "legacy-staging";
      };
      data.MODE = "staging";
    }
    # `List` objects are expanded.
    {
      apiVersion = "v1";
      kind = "List";
      items = [
        {
          apiVersion = "v1";
          kind = "ServiceAccount";
          metadata.name = "legacy";
        }
      ];
    }
  ];

  # Typed resources and manifests end up in the same set. The token is read at
  # deploy time, so it never enters the Nix store.
  resources.secrets.legacy-token.stringData.token = nxube.secretRef { env = "LEGACY_TOKEN"; };
}
