# Upstream OpenAPI v2 specs, one per supported Kubernetes minor (design D2).
# To add a minor: add an entry (hash from `nix store prefetch-file <url>`), run
# `nix run .#generate-schemas -- <minor>`, and commit schemas/k8s-<minor>/.
{
  "1.36" = {
    version = "v1.36.6";
    hash = "sha256-3O3iBj2h161i7LWvitttf6vQtSOFp/oASK+0kdrJBFA=";
  };
  "1.35" = {
    version = "v1.35.11";
    hash = "sha256-SDUAFJ7lLOV1PXX1Y5EB2YW7T16QLMBbG6didGXWJEY=";
  };
}
