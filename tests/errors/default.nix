# Expected-failure tests: evaluation must fail with stderr matching `message` (ERE).
# `file` is relative to the repository root.
let
  case = file: message: { inherit file message; };
in
{
  module-type-error = case "tests/errors/cases/module-type-error.nix" "replicas.*is not of type .signed integer";

  # Task 2.1: converter errors name the option path and the expected type.
  schema-wrong-type = case "tests/errors/cases/schema/wrong-type.nix" "option .v\\.spec\\.replicas. is not of type .null or signed integer";
  schema-unknown-field = case "tests/errors/cases/schema/unknown-field.nix" "option .v\\.spec\\.replica. does not exist";
  schema-enum-violation = case "tests/errors/cases/schema/enum.nix" "v\\.policy. is not of type .null or one of \"Always\", \"Never\"";
  schema-missing-required = case "tests/errors/cases/schema/missing-required.nix" "option .v\\.name. was accessed but has no value defined";
  schema-missing-required-nullable = case "tests/errors/cases/schema/missing-required-nullable.nix" "option .v\\.name. was accessed but has no value defined";
  schema-list-item-type = case "tests/errors/cases/schema/list-item.nix" "v\\.ports\\.\"\\[definition 1-entry 1\\]\"\\.port. is not of type .null or signed integer";

  # Task 2.3: generated schemas enforce types.
  k8s-deployment-replicas-string = case "tests/errors/cases/k8s/deployment-replicas-string.nix" "option .v\\.spec\\.replicas. is not of type .null or signed integer";

  # Task 2.4: typed resources inside a release.
  resource-wrong-type = case "tests/errors/cases/resources/wrong-type.nix" "option .resources\\.deployments\\.web\\.spec\\.replicas. is not of type .null or signed integer";
  resource-unknown-field = case "tests/errors/cases/resources/unknown-field.nix" "option .resources\\.deployments\\.web\\.spec\\.replica. does not exist";
  resource-unknown-kind = case "tests/errors/cases/resources/unknown-kind.nix" "option .resources\\.deployment. does not exist";
  resource-version-specific-field = case "tests/errors/cases/resources/hpa-v1-field-on-v2.nix" "option .resources\\.horizontalpodautoscalers\\.web\\.spec\\.targetCPUUtilizationPercentage. does not exist";
  resource-unserved-apiversion = case "tests/errors/cases/resources/unserved-apiversion.nix" "resources\\.deployments\\.web.: apiVersion .apps/v1beta2. is not served for Deployment \\(served: apps/v1\\)";
  resource-missing-required-object = case "tests/errors/cases/resources/missing-required-object.nix" "option .resources\\.deployments\\.hello\\.spec\\.template. was accessed but has no value defined";
  resource-missing-required-list = case "tests/errors/cases/resources/missing-required-list.nix" "option .resources\\.pods\\.hello\\.spec\\.containers. was accessed but has no value defined";
  resource-unserved-apiversion-mkforce = case "tests/errors/cases/resources/unserved-apiversion-mkforce.nix" "resources\\.horizontalpodautoscalers\\.web.: apiVersion .autoscaling/v2beta1. is not served for HorizontalPodAutoscaler";
  resource-mkforce-apiversion-uses-its-schema = case "tests/errors/cases/resources/hpa-v2-field-on-mkforce-v1.nix" "option .resources\\.horizontalpodautoscalers\\.web\\.spec\\.metrics. does not exist";
  resource-conflicting-apiversion = case "tests/errors/cases/resources/conflicting-apiversion.nix" "option .resources\\.horizontalpodautoscalers\\.web\\.apiVersion. has conflicting definition values";
  resource-forced-kind = case "tests/errors/cases/resources/forced-kind.nix" "resources\\.configmaps\\.web.: kind .Secret. does not match the option's kind ConfigMap \\(set in .*\\); kind cannot be overridden";
  resource-null-name = case "tests/errors/cases/resources/null-name.nix" "release .demo.: resources\\.configmaps\\.web \\(.*\\) has no metadata\\.name \\(it is null or unset\\)";
  resource-forced-null-kind = case "tests/errors/cases/resources/forced-null-kind.nix" "resources\\.configmaps\\.web.: kind .null. does not match the option's kind ConfigMap \\(set in .*\\); kind cannot be overridden";
  resource-null-namespace = case "tests/errors/cases/resources/null-namespace.nix" "release .demo.: resources\\.configmaps\\.web \\(.*\\) has no metadata\\.namespace \\(it is null or unset\\), but ConfigMap is namespaced";

  # Task 2.5: the profile's Kubernetes version selects the schemas.
  version-apiversion-not-served = case "tests/errors/cases/resources/apiversion-not-served-in-135.nix" "resources\\.mutatingadmissionpolicies\\.p.: apiVersion .admissionregistration\\.k8s\\.io/v1. is not served for MutatingAdmissionPolicy";
  version-unsupported = case "tests/errors/cases/resources/unsupported-version.nix" "release .demo.: Kubernetes 1\\.30 \\(from profile .canonical-k8s.\\) has no shipped schemas; supported: 1\\.35, 1\\.36";
  version-unparsable = case "tests/errors/cases/resources/unparsable-version.nix" "cannot parse Kubernetes version .latest.";

  # Task 2.6: CRD-defined kinds.
  crd-invalid-field = case "tests/errors/cases/crds/invalid-field.nix" "option .resources\\.\"certificates\\.cert-manager\\.io\"\\.web-tls\\.spec\\.dnsName. does not exist";
  crd-wrong-type = case "tests/errors/cases/crds/wrong-type.nix" "option .resources\\.\"certificates\\.cert-manager\\.io\"\\.web-tls\\.spec\\.duration. is not of type .null or string";
  crd-not-registered = case "tests/errors/cases/crds/not-registered.nix" "option .resources\\.\"certificates\\.cert-manager\\.io\". does not exist";
  crd-not-a-crd = case "tests/errors/cases/crds/not-a-crd.nix" "expected a CustomResourceDefinition, got kind .ConfigMap. \\(oops\\)";
  crd-conflicting-registration = case "tests/errors/cases/crds/conflicting-registration.nix" "CRD .certificates\\.cert-manager\\.io. is registered more than once with different definitions";

  # Task 2.8: raw manifests and resource identity.
  manifest-invalid-field = case "tests/errors/cases/manifests/invalid-field.nix" "option .resources\\.services\\.\"front/web\"\\.spec\\.portz. does not exist";
  manifest-wrong-type = case "tests/errors/cases/manifests/wrong-type.nix" "option .resources\\.services\\.\"apps/web\"\\.spec\\.ports\\.\"\\[definition 1-entry 1\\]\"\\.port. is not of type .signed integer.*In .raw\\.nix.: \"eighty\"";
  manifest-unknown-kind = case "tests/errors/cases/manifests/unknown-kind.nix" "manifest ServiceMonitor .web. \\(apiVersion .monitoring\\.coreos\\.com/v1.\\) is not a kind known to Kubernetes 1\\.36 or a registered CRD";
  manifest-no-name = case "tests/errors/cases/manifests/no-name.nix" "a manifest of kind .ConfigMap. has no metadata\\.name";
  identity-duplicate-two-keys = case "tests/errors/cases/manifests/duplicate-two-keys.nix" "duplicate resource ConfigMap .apps/settings. with conflicting contents, defined at:.*resources\\.configmaps\\.a \\(modules/a\\.nix\\).*resources\\.configmaps\\.settings \\(modules/b\\.nix\\)";
  identity-duplicate-same-key = case "tests/errors/cases/manifests/duplicate-same-key.nix" "resources\\.configmaps\\.settings\\.data\\.x. has conflicting definition values:.*In .modules/[ab]\\.nix.: \"[12]\".*In .modules/[ab]\\.nix.: \"[12]\"";
  identity-duplicate-manifest-vs-typed = case "tests/errors/cases/manifests/duplicate-manifest-vs-typed.nix" "duplicate resource ConfigMap .apps/settings.*resources\\.configmaps\\.\"apps/settings\" \\(manifests in raw\\.nix\\).*resources\\.configmaps\\.settings \\(values/prod\\.nix\\)";
  identity-duplicate-manifest-no-namespace-vs-typed = case "tests/errors/cases/manifests/duplicate-manifest-no-namespace-vs-typed.nix" "duplicate resource ConfigMap .apps/settings. with conflicting contents, defined at:.*resources\\.configmaps\\.\"apps/settings\" \\(manifests in raw\\.nix\\).*resources\\.configmaps\\.settings \\(values/prod\\.nix\\)";
  identity-duplicate-two-manifests = case "tests/errors/cases/manifests/duplicate-two-manifests.nix" "release .demo.: duplicate resource ConfigMap .apps/settings. with conflicting contents, defined at:.*(resources\\.configmaps\\.\"apps/settings\" \\(manifests in more\\.nix; variant 1\\).*resources\\.configmaps\\.\"apps/settings\" \\(manifests in raw\\.nix; variant 2: differs from variant 1 in data, metadata\\.labels\\)|resources\\.configmaps\\.\"apps/settings\" \\(manifests in raw\\.nix; variant 1\\).*resources\\.configmaps\\.\"apps/settings\" \\(manifests in more\\.nix; variant 2: differs from variant 1 in data, metadata\\.labels\\))";
  flake-manifests-ambiguous-kind = case "tests/errors/cases/flake/ambiguous-kind.nix" "manifests\\.Event\\.\"default/e\" is ambiguous: Event .default/e. exists in (v1 and events\\.k8s\\.io/v1|events\\.k8s\\.io/v1 and v1)";

  # Task 3.1: packages and instances.
  package-missing-required = case "tests/errors/cases/packages/missing-required.nix" "release .demo., instance .web. \\(package .web. 1\\.2\\.0\\) is missing required value: image";
  package-wrong-type = case "tests/errors/cases/packages/wrong-type.nix" "option .instances\\.web\\.values\\.replicas. is not of type .positive integer";
  package-unknown-value = case "tests/errors/cases/packages/unknown-value.nix" "option .instances\\.web\\.values\\.replica. does not exist";
  package-resource-typo = case "tests/errors/cases/packages/resource-typo.nix" "option .instances\\.broken\\.resources\\.configmaps\\.c\\.dta. does not exist";
  package-duplicate-across-instances = case "tests/errors/cases/packages/duplicate-across-instances.nix" "duplicate resource ConfigMap .apps/shared.*instances\\.a\\.resources\\.configmaps\\.shared.*\\[package shared\\].*instances\\.b\\.resources\\.configmaps\\.shared.*\\[package shared\\]";

  # Task 3.2: layered values.
  values-conflict = case "tests/errors/cases/packages/values-conflict.nix" "option .instances\\.web\\.values\\.replicas. has conflicting definition values:.*fixtures/values/prod\\.nix";
  values-bad-file = case "tests/errors/cases/packages/values-bad-file.nix" "option .instances\\.web\\.values\\.replicas. is not of type .positive integer.*In .[^']*tests/fixtures/values/bad\\.nix.: \"five\"";
  values-yaml-path = case "tests/errors/cases/packages/values-yaml-path.nix" "values file .[^']*values\\.yaml.: YAML needs import-from-derivation; use .values = nxube\\.lib\\.importYAML";

  # Task 3.3: dependencies and shared values.
  global-typo = case "tests/errors/cases/packages/global-typo.nix" "release .demo.: global value .imageRegistyr. not declared by any package \\(declared: imageRegistry\\)";
  # Disabled packages still declare their globals, but do not hide typos.
  global-typo-disabled = case "tests/errors/cases/packages/global-typo-disabled.nix" "release .demo.: global value .imageRegistyr. not declared by any package \\(declared: imageRegistry\\)";
  global-typo-cycle = case "tests/errors/cases/packages/global-typo-cycle.nix" "release .demo.: global value .imageRegistyr. not declared by any package \\(declared: none\\)";
  dependency-wrong-value = case "tests/errors/cases/packages/dependency-wrong-value.nix" "option .instances\\.app\\.values\\.redis\\.size. is not of type .string";
  dependency-missing-required = case "tests/errors/cases/packages/dependency-missing-required.nix" "instance .site-frontend. \\(dependency of site\\) \\(package .web. 1\\.2\\.0\\) is missing required value: image";
  dependency-resource-typo = case "tests/errors/cases/packages/dependency-resource-typo.nix" "option .instances\\.site\\.dependencies\\.cache\\.resources\\.configmaps\\.c\\.dta. does not exist";

  # Task 3.4: names used in resource names and labels must be DNS labels.
  invalid-instance-name = case "tests/errors/cases/packages/invalid-instance-name.nix" "instance name .Cache_A. is not a valid DNS label";
  invalid-release-name = case "tests/errors/cases/packages/invalid-release-name.nix" "option .name. is not of type .string matching the pattern";
  invalid-instance-namespace = case "tests/errors/cases/packages/invalid-instance-namespace.nix" "option .instances\\.cache\\.namespace. is not of type .string matching the pattern";
  invalid-dependency-namespace = case "tests/errors/cases/packages/invalid-dependency-namespace.nix" "option .instances\\.site\\.dependencies\\.cache\\.namespace. is not of type .string matching the pattern";
  long-package-name = case "tests/errors/cases/packages/long-package-name.nix" "option .instances\\.x\\.package\\.name. is not of type .string matching the pattern";

  # Task 3.6: phases, assertions and warnings.
  package-assertion = case "tests/errors/cases/phases/package-assertion.nix" "release .demo., instance .db. \\(package .ha. 1\\.0\\.0\\): assertion failed:.*highAvailability needs replicas >= 2 \\(got 1\\)";
  release-assertion = case "tests/errors/cases/phases/release-assertion.nix" "release .demo.: assertion failed:.*namespace must not be default";
  unknown-phase = case "tests/errors/cases/phases/unknown-phase.nix" "release .demo.: resources\\.configmaps\\.c \\(jobs\\.nix\\): unknown phase .predeploy. \\(one of: pre-deploy, main";
  bad-weight = case "tests/errors/cases/phases/bad-weight.nix" "resources\\.configmaps\\.c.*: weight .high. is not an integer";
  weight-leading-zero = case "tests/errors/cases/phases/weight-leading-zero.nix" "release .demo.: resources\\.configmaps\\.c.*: weight .05. is not an integer";
  weight-too-large = case "tests/errors/cases/phases/weight-too-large.nix" "release .demo.: resources\\.configmaps\\.c.*: weight .99999999999999999999. is not an integer";
  common-annotation-phase = case "tests/errors/cases/phases/common-annotation-phase.nix" "release .demo.: resources\\.configmaps\\.[ab].*: unknown phase .bogus. \\(one of: pre-deploy, main";
  common-annotation-weight = case "tests/errors/cases/phases/common-annotation-weight.nix" "release .demo.: resources\\.configmaps\\.a.*: weight .high. is not an integer";
  bad-timeout = case "tests/errors/cases/phases/bad-timeout.nix" "resources\\.jobs\\.j.*: timeout .1m30s. is not a positive duration like 90s, 5m or 1h";
  zero-deploy-timeout = case "tests/errors/cases/phases/zero-deploy-timeout.nix" "deploy\\.timeout. is not of type .string matching the pattern 0\\*\\[1-9\\]";
  package-warning = (case "tests/errors/cases/phases/package-warning.nix" "nxube: release .demo., instance .w. \\(package .w. 1\\.0\\.0\\): this package is deprecated") // { abortOnWarn = true; };

  # Task 3.7: secrets.
  literal-secret-warning = (case "tests/errors/cases/secrets/literal-warning.nix" "nxube: release .demo.: Secret .apps/db. \\(resources\\.secrets\\.db \\(db\\.nix\\)\\) has literal stringData\\.password; the value will be world-readable in the Nix store") // { abortOnWarn = true; };
  literal-secret-in-package = (case "tests/errors/cases/secrets/literal-in-package.nix" "Secret .apps/app. \\(.*\\[package app\\]\\) has literal stringData\\.key") // { abortOnWarn = true; };
  literal-secret-error = case "tests/errors/cases/secrets/literal-error.nix" "literal Secret data is not allowed \\(secrets\\.literal = \"error\"\\):.*Secret .apps/db.*has literal data\\.password";
  secret-ref-nix-path = case "tests/errors/cases/secrets/ref-nix-path.nix" "give the path as a string; a Nix path would copy the secret into the store";
  secret-ref-both = case "tests/errors/cases/secrets/ref-both.nix" "expects exactly one of .*\\(got: env, file\\)";
  secret-ref-relative = case "tests/errors/cases/secrets/ref-relative.nix" "expected an absolute path string";

  # Task 3.9: example package assertion.
  example-autoscaling-bounds = case "tests/errors/cases/packages/example-autoscaling-bounds.nix" "instance .web. \\(package .web-app. 1\\.0\\.0\\): assertion failed:.*autoscaling\\.minReplicas \\(5\\) must not exceed autoscaling\\.maxReplicas \\(3\\)";

  # Task 3.10: supported Kubernetes versions.
  version-out-of-range = case "tests/errors/cases/versions/out-of-range.nix" "nxube: release .demo., instance .old. \\(package .legacy. 0\\.9\\.0\\) supports Kubernetes 1\\.30 to 1\\.34, but profile .canonical-k8s. is Kubernetes 1\\.36\\.6";
  version-below-min = case "tests/errors/cases/versions/below-min.nix" "\\(package .legacy. 0\\.9\\.0\\) supports Kubernetes 1\\.37 or later, but profile .canonical-k8s. is Kubernetes 1\\.36\\.6";
  version-dependency = case "tests/errors/cases/versions/dependency-out-of-range.nix" "instance .app-db. \\(dependency of app\\) \\(package .legacy. 0\\.9\\.0\\) supports Kubernetes up to 1\\.35";
  version-bad-format = case "tests/errors/cases/versions/bad-range-format.nix" "kubernetesVersions\\.min. is not of type .null or string matching the pattern";

  # Task 3.11: namespace management.
  owned-namespace-duplicate = case "tests/errors/cases/packages/owned-namespace-duplicate.nix" "Namespace .apps. is created by namespace\\.create and must not also be a resource \\(resources\\.namespaces\\.apps \\(ns\\.nix\\)\\)";
  invalid-namespace = case "tests/errors/cases/packages/invalid-namespace.nix" "option .namespace\\.name. is not of type .string matching the pattern";

  # Task 4.5: error locations.
  values-file-location = case "tests/errors/cases/packages/values-file-location.nix" "while rendering release .demo.*while evaluating release .demo., instance .web. \\(package .web. 1\\.2\\.0\\).*option .instances\\.web\\.values\\.replicas. is not of type .positive integer.*values/broken/values/prod\\.nix";
  flake-check-invalid = case "tests/errors/cases/packages/flake-check-invalid.nix" "while rendering release .bad..*option .resources\\.deployments\\.web\\.spec\\.replicas. is not of type .*releases/bad\\.nix";

  # Task 4.8: YAML inputs without import-from-derivation.
  yaml-crd-no-ifd = (case "tests/errors/cases/yaml/crd-no-ifd.nix" "while importing YAML file .[^ ]*cert-manager-certificate\\.yaml. with import-from-derivation; without IFD.*crd2nix.*\\.nix or \\.json.*allow-import-from-derivation") // { noIFD = true; };
  yaml-values-no-ifd = (case "tests/errors/cases/yaml/values-no-ifd.nix" "while importing YAML file .[^ ]*values\\.yaml. with import-from-derivation") // { noIFD = true; };

  # Image rules whose keys normalise to the same name must agree.
  images-conflicting-registries = case "tests/errors/cases/images/conflicting-registries.nix" "images\\.registries: keys .docker\\.io. and .index\\.docker\\.io. both mean .docker\\.io. but have different values";
  images-conflicting-replace = case "tests/errors/cases/images/conflicting-replace.nix" "images\\.replace: keys .docker\\.io/library/redis. and .redis. both mean .docker\\.io/library/redis. but have different values";
  # Keys and newName are names: a tag or digest there is an error, not ignored.
  images-replace-key-tag = case "tests/errors/cases/images/replace-key-tag.nix" "images\\.replace: key .nginx:1\\.25. has a tag or digest.*newTag.*digest";
  images-replace-key-digest = case "tests/errors/cases/images/replace-key-digest.nix" "images\\.replace: key .busybox@sha256:aaa. has a tag or digest";
  images-replace-newname-tag = case "tests/errors/cases/images/replace-newname-tag.nix" "images\\.replace\\.redis\\.newName: .bitnami/redis:7\\.4. has a tag or digest; set the tag with newTag or pin with digest";

  # Common labels never change selectors, so they must not change a pod template label a selector uses.
  labels-selector-deployment = case "tests/errors/cases/labels/selector-deployment.nix" "release .demo.: resources\\.deployments\\.web \\(web\\.nix\\): commonLabels\\.\"app\\.kubernetes\\.io/name\" = \"shop\" would change pod template label .app\\.kubernetes\\.io/name. \\(\"web\"\\) that Deployment .web. selects with spec\\.selector\\.matchLabels\\.\"app\\.kubernetes\\.io/name\" = \"web\"";
  labels-selector-cronjob = case "tests/errors/cases/labels/selector-cronjob.nix" "resources\\.cronjobs\\.nightly .*commonLabels\\.\"app\" = \"shop\" would change pod template label .app. \\(\"nightly\"\\) that CronJob .nightly. selects with spec\\.jobTemplate\\.spec\\.selector\\.matchLabels\\.\"app\" = \"nightly\"";
  labels-selector-replicationcontroller = case "tests/errors/cases/labels/selector-replicationcontroller.nix" "ReplicationController .web. selects with spec\\.selector\\.\"app\" = \"web\"";
  labels-reserved = case "tests/errors/cases/labels/reserved.nix" "release .demo.: commonLabels\\.\"nxube\\.dev/release\": labels under nxube\\.dev/ are reserved for nxube";
}
