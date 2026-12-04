# Shared helpers a package can export for others (replaces library charts).
{ lib }:
{
  # Standard selector labels for a component.
  selectorLabels = name: { "app.kubernetes.io/name" = name; };

  # A container port list from { name = port; }.
  containerPorts = ports: lib.mapAttrsToList (name: containerPort: { inherit name containerPort; }) ports;
}
