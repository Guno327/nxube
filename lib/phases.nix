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
  # Per-resource readiness timeout, read by the apps (same form as deploy.timeout).
  timeoutAnnotation = "nxube.dev/timeout";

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
    # No leading zeros (toInt rejects them) and at most 18 digits, so it fits in an int.
    if builtins.match "-?(0|[1-9][0-9]{0,17})" w != null then lib.toInt w else null;

  # Validate an item's phase and weight; returns the item or throws with its location.
  check =
    context: i:
    let
      p = phaseOf i.manifest;
      timeout = i.manifest.metadata.annotations.${timeoutAnnotation} or null;
    in
    if !builtins.elem p all then
      throw "nxube: ${context}: ${i.location}: unknown phase `${p}' (one of: ${lib.concatStringsSep ", " all})"
    else if weightOf i.manifest == null then
      throw "nxube: ${context}: ${i.location}: weight `${i.manifest.metadata.annotations.${weightAnnotation}}' is not an integer"
    else if timeout != null && builtins.match "0*[1-9][0-9]*[smh]" (toString timeout) == null then
      throw "nxube: ${context}: ${i.location}: timeout `${toString timeout}' is not a positive duration like 90s, 5m or 1h"
    else
      i;

  # Apply order of kinds within a phase and weight (design D5): CRDs, Namespaces,
  # cluster-wide config, RBAC, namespaced config and storage, Services,
  # workloads, routing. Unknown kinds and custom resources follow (custom
  # resources are always after their CRDs, which rank first); admission
  # webhooks go last, so the Services they call exist first.
  kindOrder = [
    "CustomResourceDefinition"
    "Namespace"
    "PriorityClass"
    "RuntimeClass"
    "StorageClass"
    "IngressClass"
    "GatewayClass"
    "ResourceQuota"
    "LimitRange"
    "ServiceAccount"
    "ClusterRole"
    "ClusterRoleBinding"
    "Role"
    "RoleBinding"
    "ConfigMap"
    "Secret"
    "PersistentVolume"
    "PersistentVolumeClaim"
    "Service"
    "PodTemplate"
    "Pod"
    "ReplicationController"
    "ReplicaSet"
    "Deployment"
    "StatefulSet"
    "DaemonSet"
    "Job"
    "CronJob"
    "HorizontalPodAutoscaler"
    "PodDisruptionBudget"
    "NetworkPolicy"
    "Ingress"
    "Gateway"
    "HTTPRoute"
    "GRPCRoute"
  ];
  lastKinds = [
    "ValidatingAdmissionPolicy"
    "ValidatingAdmissionPolicyBinding"
    "MutatingWebhookConfiguration"
    "ValidatingWebhookConfiguration"
  ];
  rankOf =
    let
      ranks = lib.listToAttrs (lib.imap0 (i: k: lib.nameValuePair k i) kindOrder);
      last = lib.listToAttrs (lib.imap0 (i: k: lib.nameValuePair k (1000 + i)) lastKinds);
    in
    kind: ranks.${kind} or last.${kind} or 500;

  phaseIndex = lib.listToAttrs (lib.imap0 (i: p: lib.nameValuePair p i) all);

  # [ phase weight kind-rank kind namespace name ]; the kind name breaks ties
  # between unknown kinds of the same rank.
  sortKey = m: [
    phaseIndex.${phaseOf m}
    (weightOf m)
    (rankOf m.kind)
    m.kind
    (m.metadata.namespace or "")
    m.metadata.name
  ];

  sort =
    manifests:
    map (x: x.m) (
      lib.sort (a: b: lib.compareLists lib.compare a.key b.key < 0) (
        map (m: {
          inherit m;
          key = sortKey m;
        }) manifests
      )
    );

  # { <phase> = [ manifests ]; } for every phase (empty lists included).
  group = manifests: lib.genAttrs all (p: lib.filter (m: phaseOf m == p) manifests);
}
