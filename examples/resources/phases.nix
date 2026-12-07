# A migration Job that must finish before the main phase (docs: Writing a package).
{ lib, nxube, ... }:
{
  resources.jobs.migrate = lib.mkMerge [
    {
      spec.template.spec = {
        restartPolicy = "Never";
        containers = [
          {
            name = "migrate";
            image = "shop/migrate:1.0.0";
          }
        ];
      };
    }
    (nxube.phase "pre-deploy" { weight = -5; })
  ];
}
