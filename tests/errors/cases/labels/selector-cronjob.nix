# The same for a CronJob's job template, whose selector is set explicitly.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    commonLabels.app = "shop";
    resources.cronjobs.nightly.spec = {
      schedule = "@daily";
      jobTemplate.spec = {
        manualSelector = true;
        selector.matchLabels.app = "nightly";
        template.metadata.labels.app = "nightly";
        template.spec = {
          restartPolicy = "Never";
          containers = [ { name = "c"; image = "busybox"; } ];
        };
      };
    };
  }
]
