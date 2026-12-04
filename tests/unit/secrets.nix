# Deploy-time secret references (task 3.7).
{ lib, nxube }:
let
  inherit (nxube) secretRef secrets;
  render =
    modules:
    (nxube.evalRelease {
      modules = [
        {
          name = "demo";
          namespace = "apps";
          standardLabels = false;
        }
      ] ++ modules;
    }).config.rendered;
in
{
  # Expected values from coreutils `base64`.
  testBase64 = {
    expr = map secrets.toBase64 [
      ""
      "a"
      "ab"
      "abc"
      "x~ \"\\"
    ];
    expected = [
      ""
      "YQ=="
      "YWI="
      "YWJj"
      "eH4gIlw="
    ];
  };

  testSecretRefFile = {
    expr = secretRef { file = "/run/secrets/db"; };
    expected = "nxube-secret:v1:eyJmaWxlIjoiL3J1bi9zZWNyZXRzL2RiIn0=";
  };

  testSecretRefEnv = {
    expr = secretRef { env = "API_TOKEN"; };
    expected = "nxube-secret:v1:eyJlbnYiOiJBUElfVE9LRU4ifQ==";
  };

  # Spec: the rendered manifest holds only the placeholder.
  testSecretRenderedAsPlaceholder = {
    expr =
      let
        m = builtins.head (render [
          {
            resources.secrets.db = {
              data.password = secretRef { file = "/run/secrets/db"; };
              stringData.token = secretRef { env = "API_TOKEN"; };
            };
          }
        ]);
      in
      {
        inherit (m) data stringData;
        literal = secrets.literalKeys m;
      };
    expected = {
      data.password = "nxube-secret:v1:eyJmaWxlIjoiL3J1bi9zZWNyZXRzL2RiIn0=";
      stringData.token = "nxube-secret:v1:eyJlbnYiOiJBUElfVE9LRU4ifQ==";
      literal = [ ];
    };
  };

  testLiteralKeysDetected = {
    expr = secrets.literalKeys {
      apiVersion = "v1";
      kind = "Secret";
      data = {
        a = "YQ==";
        b = secretRef { env = "B"; };
      };
      stringData.c = "plain";
    };
    expected = [
      "data.a"
      "stringData.c"
    ];
  };

  testLiteralKeysOnlySecrets = {
    expr = secrets.literalKeys {
      apiVersion = "v1";
      kind = "ConfigMap";
      data.a = "1";
    };
    expected = [ ];
  };

  # With secrets.literal = "allow" nothing is reported and output is unchanged.
  testLiteralAllowed = {
    expr =
      (builtins.head (render [
        {
          secrets.literal = "allow";
          resources.secrets.s.stringData.k = "v";
        }
      ])).stringData;
    expected.k = "v";
  };
}
