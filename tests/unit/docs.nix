# Generated values reference (task 3.8).
{ lib, nxube }:
let
  web = nxube.valuesDoc ../fixtures/packages/web.nix;
  app = nxube.valuesDoc ../fixtures/packages/app.nix;
  has = doc: s: lib.hasInfix s doc;
in
{
  testValuesDocHeader = {
    expr = lib.hasPrefix "# Package `web` 1.2.0\n\nA minimal web server\n" web;
    expected = true;
  };

  # Spec: every value with its type, default and description.
  testValuesDocListsEveryValue = {
    expr = map (has web) [
      "### `values.image`\n\nContainer image.\n\n- **Type:** string\n- **Default:** _required_\n"
      "### `values.replicas`\n\nNumber of pods.\n\n- **Type:** positive integer, meaning >0\n- **Default:** `1`\n"
      "### `values.ingress.enable`"
      "### `values.ingress.host`"
      "- **Default:**\n\n    ```nix\n    {\n      http = 80;\n    }\n    ```\n"
      "- **Example:** `true`"
    ];
    expected = lib.replicate 6 true;
  };

  testValuesDocEntryCount = {
    expr = builtins.length (lib.filter (lib.hasPrefix "### ") (lib.splitString "\n" web));
    expected = 5;
  };

  testValuesDocComputedDefault = {
    expr = has web "- **Default:** `\"example.airgap\"`";
    expected = true;
  };

  testValuesDocGlobals = {
    expr = map (has app) [
      "## Shared values (global)\n\n### `global.imageRegistry`\n\n- **Type:** null or string\n- **Default:** `null`"
      "### `values.redis.enable`\n\nDeploy the bundled redis."
    ];
    expected = [
      true
      true
    ];
  };

  testValuesDocNoValues = {
    expr = nxube.valuesDoc {
      package = {
        name = "empty";
        version = "0.1.0";
      };
    };
    expected = "# Package `empty` 0.1.0\n\nDefaults computed from the instance or release are shown for an instance\nnamed `example` in a release named `docs`.\n\n";
  };
}
