# Cluster profiles (design D8): what a release may assume about its target
# cluster, instead of querying it live. Extended with API helpers in task 3.5.
{
  # Canonical Kubernetes (`k8s` snap, 1.36-classic/stable) with default
  # features, as recorded on the reference cluster (docs/contributing/development.md).
  canonical-k8s = {
    name = "canonical-k8s";
    kubernetesVersion = "1.36.6";
    context = "k8s";
    # Features of a default `sudo k8s bootstrap`, as `sudo k8s status` reports them.
    features = {
      network = {
        enabled = true;
        cni = "cilium";
      };
      dns = {
        enabled = true;
        clusterDomain = "cluster.local";
      };
      gateway = {
        enabled = true;
        className = "ck-gateway";
      };
      ingress = {
        enabled = false;
        className = null;
      };
      loadBalancer.enabled = false;
      localStorage = {
        enabled = true;
        storageClass = "csi-rawfile-default";
      };
      metricsServer.enabled = true;
    };
    apiResources = [
      "admissionregistration.k8s.io/v1"
      "apiextensions.k8s.io/v1"
      "apiregistration.k8s.io/v1"
      "apps/v1"
      "authentication.k8s.io/v1"
      "authorization.k8s.io/v1"
      "autoscaling/v1"
      "autoscaling/v2"
      "batch/v1"
      "certificates.k8s.io/v1"
      "cilium.io/v2"
      "cilium.io/v2alpha1"
      "coordination.k8s.io/v1"
      "discovery.k8s.io/v1"
      "events.k8s.io/v1"
      "flowcontrol.apiserver.k8s.io/v1"
      "gateway.networking.k8s.io/v1"
      "gateway.networking.k8s.io/v1beta1"
      "k8sd.io/v1alpha"
      "metrics.k8s.io/v1beta1"
      "networking.k8s.io/v1"
      "node.k8s.io/v1"
      "policy/v1"
      "rbac.authorization.k8s.io/v1"
      "resource.k8s.io/v1"
      "scheduling.k8s.io/v1"
      "storage.k8s.io/v1"
      "v1"
    ];
  };
}
