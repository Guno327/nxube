# Raw manifests next to typed resources (docs: Resources).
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

  # Typed resources and manifests end up in the same set.
  resources.secrets.legacy-token.stringData.token = "replace-me";
}
