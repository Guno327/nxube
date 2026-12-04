# Deployment phases (design D5/D6, task 3.6). A resource's phase and weight are
# annotations, so rendered manifests describe themselves:
#   metadata.annotations."nxube.dev/phase"  = "pre-deploy";   # default: main
#   metadata.annotations."nxube.dev/weight" = "-5";           # default: 0
{ lib }:
rec {
  # In apply order. `test` runs only when tests are requested; the destroy
  # phases only on destroy.
  all = [
    "pre-deploy"
    "main"
    "post-deploy"
    "test"
    "pre-destroy"
    "post-destroy"
  ];

  phaseAnnotation = "nxube.dev/phase";
  weightAnnotation = "nxube.dev/weight";

  # Annotations to merge into a resource: `nxube.lib.phase "pre-deploy" { weight = -5; }`.
  annotations =
    phase:
    {
      weight ? null,
    }:
    {
      metadata.annotations = {
        ${phaseAnnotation} = phase;
      }
      // lib.optionalAttrs (weight != null) { ${weightAnnotation} = toString weight; };
    };

  phaseOf = m: m.metadata.annotations.${phaseAnnotation} or "main";

  weightOf =
    m:
    let
      w = m.metadata.annotations.${weightAnnotation} or "0";
    in
    if builtins.match "-?[0-9]+" w != null then lib.toInt w else null;

  # Validate an item's phase and weight; returns the item or throws with its location.
  check =
    context: i:
    let
      p = phaseOf i.manifest;
    in
    if !builtins.elem p all then
      throw "nxube: ${context}: ${i.location}: unknown phase `${p}' (one of: ${lib.concatStringsSep ", " all})"
    else if weightOf i.manifest == null then
      throw "nxube: ${context}: ${i.location}: weight `${i.manifest.metadata.annotations.${weightAnnotation}}' is not an integer"
    else
      i;

  # { <phase> = [ manifests ]; } for every phase (empty lists included).
  group = manifests: lib.genAttrs all (p: lib.filter (m: phaseOf m == p) manifests);
}
