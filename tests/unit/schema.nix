# OpenAPI -> type converter: one test per JSON-schema construct (task 2.1).
{ lib, nxube }:
let
  ev = import ../eval-schema.nix { inherit lib nxube; };
  obj = properties: {
    type = "object";
    inherit properties;
  };
  str = {
    type = "string";
  };
  int = {
    type = "integer";
  };
in
{
  testSchemaObjectOptionalFieldsStripped = {
    expr = ev {
      schema = obj {
        a = str;
        b = int;
      };
      value.a = "x";
    };
    expected.a = "x";
  };

  testSchemaRequiredFieldPresent = {
    expr = ev {
      schema = obj { name = str; } // {
        required = [ "name" ];
      };
      value.name = "web";
    };
    expected.name = "web";
  };

  testSchemaNestedObject = {
    expr = ev {
      schema = obj { spec = obj { replicas = int; }; };
      value.spec.replicas = 3;
    };
    expected.spec.replicas = 3;
  };

  testSchemaArrayOfObjects = {
    expr = ev {
      schema = obj {
        ports = {
          type = "array";
          items = obj {
            port = int;
            name = str;
          };
        };
      };
      value.ports = [
        { port = 80; }
        {
          port = 443;
          name = "https";
        }
      ];
    };
    expected.ports = [
      { port = 80; }
      {
        port = 443;
        name = "https";
      }
    ];
  };

  testSchemaMapAdditionalProperties = {
    expr = ev {
      schema = obj {
        labels = {
          type = "object";
          additionalProperties = str;
        };
      };
      value.labels = {
        app = "web";
        tier = "frontend";
      };
    };
    expected.labels = {
      app = "web";
      tier = "frontend";
    };
  };

  testSchemaEnumAccepted = {
    expr = ev {
      schema = obj {
        policy = {
          type = "string";
          enum = [
            "Always"
            "Never"
          ];
        };
      };
      value.policy = "Never";
    };
    expected.policy = "Never";
  };

  testSchemaIntOrStringFormat = {
    expr = ev {
      schema = obj {
        a = {
          type = "string";
          format = "int-or-string";
        };
        b = {
          type = "string";
          format = "int-or-string";
        };
      };
      value = {
        a = 8080;
        b = "http";
      };
    };
    expected = {
      a = 8080;
      b = "http";
    };
  };

  testSchemaIntOrStringExtension = {
    expr = ev {
      schema = obj { port."x-kubernetes-int-or-string" = true; };
      value.port = 25;
    };
    expected.port = 25;
  };

  testSchemaQuantityRef = {
    expr = ev {
      schema = obj {
        cpu."$ref" = "#/definitions/io.k8s.apimachinery.pkg.api.resource.Quantity";
        mem."$ref" = "#/definitions/io.k8s.apimachinery.pkg.api.resource.Quantity";
      };
      value = {
        cpu = 2;
        mem = "512Mi";
      };
    };
    expected = {
      cpu = 2;
      mem = "512Mi";
    };
  };

  testSchemaNumberAcceptsIntAndFloat = {
    expr = ev {
      schema = obj {
        a.type = "number";
        b.type = "number";
      };
      value = {
        a = 1;
        b = 0.5;
      };
    };
    expected = {
      a = 1;
      b = 0.5;
    };
  };

  testSchemaPreserveUnknownFieldsUntyped = {
    expr = ev {
      schema = obj {
        config = {
          type = "object";
          "x-kubernetes-preserve-unknown-fields" = true;
        };
      };
      value.config = {
        anything = [
          1
          "two"
          { three = true; }
        ];
      };
    };
    expected.config.anything = [
      1
      "two"
      { three = true; }
    ];
  };

  testSchemaPreserveUnknownFieldsWithKnownProperties = {
    expr = ev {
      schema = obj { known = int; } // {
        "x-kubernetes-preserve-unknown-fields" = true;
      };
      value = {
        known = 1;
        extra.deep = "ok";
      };
    };
    expected = {
      known = 1;
      extra.deep = "ok";
    };
  };

  # `x-kubernetes-embedded-resource` implicitly allows apiVersion, kind and
  # metadata (typed as ObjectMeta) even when they are not listed.
  testSchemaEmbeddedResourceIdentityFields = {
    expr = ev {
      defs."io.k8s.apimachinery.pkg.apis.meta.v1.ObjectMeta" = obj {
        name = str;
        labels = {
          type = "object";
          additionalProperties = str;
        };
      };
      schema = obj {
        template = obj { spec = obj { x = int; }; } // {
          "x-kubernetes-embedded-resource" = true;
        };
      };
      value.template = {
        apiVersion = "v1";
        kind = "Pod";
        metadata.labels.a = "b";
        spec.x = 1;
      };
    };
    expected.template = {
      apiVersion = "v1";
      kind = "Pod";
      metadata.labels.a = "b";
      spec.x = 1;
    };
  };

  # An embedded resource's own `metadata` declaration does not narrow
  # ObjectMeta: labels stay allowed even if the schema lists only `name`.
  testSchemaEmbeddedResourceMetadataIsObjectMeta = {
    expr = ev {
      defs."io.k8s.apimachinery.pkg.apis.meta.v1.ObjectMeta" = obj {
        name = str;
        labels = {
          type = "object";
          additionalProperties = str;
        };
      };
      schema = obj {
        template = obj { metadata = obj { name = str; }; } // {
          "x-kubernetes-embedded-resource" = true;
        };
      };
      value.template.metadata.labels.a = "b";
    };
    expected.template.metadata.labels.a = "b";
  };

  # A required field with a schema `default` (kubebuilder +required plus
  # +kubebuilder:default) is optional: the API server applies the default.
  testSchemaRequiredWithDefaultIsOptional = {
    expr = ev {
      schema = obj {
        o = obj { x = int; } // {
          default = { x = 1; };
        };
        l = {
          type = "array";
          items = str;
          default = [ "a" ];
        };
        s = str // {
          default = "s";
        };
        other = str;
      } // {
        required = [
          "o"
          "l"
          "s"
        ];
      };
      value.other = "x";
    };
    expected.other = "x";
  };

  testSchemaRefResolved = {
    expr = ev {
      defs."io.example.v1.Port" = obj { port = int; };
      schema = obj { p."$ref" = "#/definitions/io.example.v1.Port"; };
      value.p.port = 9;
    };
    expected.p.port = 9;
  };

  # A self-referencing definition (like JSONSchemaProps) is cut to an untyped
  # JSON value at the first cycle instead of recursing forever.
  testSchemaRecursiveRefCutoff = {
    expr = ev {
      defs."io.example.v1.Node" = obj {
        name = str;
        child."$ref" = "#/definitions/io.example.v1.Node";
      };
      schema."$ref" = "#/definitions/io.example.v1.Node";
      value = {
        name = "root";
        child = {
          name = "kid";
          notInSchema = 1;
        };
      };
    };
    expected = {
      name = "root";
      child = {
        name = "kid";
        notInSchema = 1;
      };
    };
  };

  testSchemaMaxDepthCutoff = {
    expr =
      let
        type = nxube.schema.toType {
          maxDepth = 1;
          resolve = n: {
            A = obj { b."$ref" = "#/definitions/B"; };
            B = obj { x = int; };
          }.${n};
        } { "$ref" = "#/definitions/A"; };
      in
      (lib.evalModules {
        modules = [
          { options.v = lib.mkOption { inherit type; }; }
          { v.b.anything = "goes"; }
        ];
      }).config.v.b;
    expected.anything = "goes";
  };

  testSchemaNullable = {
    expr = ev {
      schema = obj { a = str // { nullable = true; }; } // { required = [ "a" ]; };
      value.a = null;
    };
    expected = { };
  };

  testSchemaAnyOfIsUntyped = {
    expr = ev {
      schema = obj { x.anyOf = [ int str ]; };
      value.x = [ "free" ];
    };
    expected.x = [ "free" ];
  };

  testStripNullsKeepsListNulls = {
    expr = nxube.schema.stripNulls {
      a = null;
      b.c = null;
      d = [ null { e = null; } ];
    };
    expected = {
      b = { };
      d = [ null { } ];
    };
  };
}
