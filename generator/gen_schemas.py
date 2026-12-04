"""Turn a Kubernetes OpenAPI v2 spec (swagger.json) into nxube schema files.

Output layout (all JSON, keys sorted, so reruns are byte-identical):
  meta.json          source version and URL
  kinds.json         "<group>/<version>/<Kind>" -> group, version, kind,
                     plural, namespaced, definition
  defs/<name>.json   one trimmed schema per definition; `$ref`s point at
                     other defs and are resolved lazily by lib/schema.nix

Usage: gen_schemas.py <swagger.json> <out-dir> <k8s-version> <source-url>
"""

import json
import os
import sys

# Schema keys the Nix converter understands; everything else is dropped.
KEEP = {
    "$ref",
    "additionalProperties",
    "description",
    "enum",
    "format",
    "items",
    "nullable",
    "properties",
    "required",
    "type",
    "x-kubernetes-embedded-resource",
    "x-kubernetes-int-or-string",
    "x-kubernetes-list-map-keys",
    "x-kubernetes-list-type",
    "x-kubernetes-preserve-unknown-fields",
}


def trim(node):
    if not isinstance(node, dict):
        return node
    out = {}
    for key, value in node.items():
        if key not in KEEP:
            continue
        if key == "properties":
            value = {name: trim(prop) for name, prop in value.items()}
        elif key in ("items", "additionalProperties") and isinstance(value, dict):
            value = trim(value)
        out[key] = value
    return out


def gvk_key(gvk):
    return f"{gvk['group']}/{gvk['version']}/{gvk['kind']}"


def collect_kinds(spec):
    """Creatable top-level kinds, from collection POST paths."""
    by_gvk = {}
    for name, definition in spec["definitions"].items():
        gvks = definition.get("x-kubernetes-group-version-kind", [])
        if len(gvks) == 1:
            by_gvk[gvk_key(gvks[0])] = name

    kinds = {}
    for path, item in spec["paths"].items():
        post = item.get("post")
        if not post or "{name}" in path:
            continue  # not creatable, or a subresource (status, scale, eviction)
        gvk = post.get("x-kubernetes-group-version-kind")
        if not gvk or post.get("x-kubernetes-action") != "post":
            continue
        key = gvk_key(gvk)
        if key not in by_gvk:
            continue
        kinds[key] = {
            "group": gvk["group"],
            "version": gvk["version"],
            "kind": gvk["kind"],
            "plural": path.rstrip("/").split("/")[-1],
            "namespaced": "/namespaces/{namespace}/" in path,
            "definition": by_gvk[key],
        }
    return kinds


def write_json(path, data):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1, sort_keys=True, ensure_ascii=False)
        f.write("\n")


def main(swagger, out, version, url):
    with open(swagger, encoding="utf-8") as f:
        spec = json.load(f)
    os.makedirs(os.path.join(out, "defs"))
    for name, definition in spec["definitions"].items():
        write_json(os.path.join(out, "defs", f"{name}.json"), trim(definition))
    write_json(os.path.join(out, "kinds.json"), collect_kinds(spec))
    write_json(
        os.path.join(out, "meta.json"),
        {"kubernetesVersion": version, "source": url, "definitions": len(spec["definitions"])},
    )


if __name__ == "__main__":
    main(*sys.argv[1:])
