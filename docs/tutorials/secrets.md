# Secrets

Everything nxube renders ends up in the Nix store, which any user of the machine can
read, and in caches you copy it to. Secret values must therefore never be part of a
release. Instead, a Secret holds a *reference* to a file or an environment variable, and
the deploy app reads the value at deploy time, on the machine where it runs.

## A package with secret references

The `api` example package reads a database password from a file and an API token from an
environment variable:

```nix
--8<-- "examples/secrets/package.nix"
```

`nxube.secretRef` takes exactly one of:

- `{ file = "/run/secrets/api-db-password"; }`: an absolute path, as a string. A Nix path
  (`/run/secrets/x` without quotes) is rejected, because Nix would copy the file into the
  store.
- `{ env = "API_TOKEN"; }`: the name of an environment variable.

Under `data`, the deploy app writes the base64 of the contents; under `stringData`, the
contents as they are. Contents are used exactly, including a trailing newline, so write
the file with `printf` rather than `echo` if the newline matters.

The pods consume the Secret like any other: `secretKeyRef` for environment variables, a
`secret` volume for files.

## What gets rendered

The release sets the file path and makes literal values an error:

```nix
--8<-- "examples/secrets/release.nix"
```

The rendered Secret holds only placeholders, `nxube-secret:v1:` followed by the base64 of
the reference:

```yaml
apiVersion: v1
data:
  db-password: nxube-secret:v1:eyJmaWxlIjoiL3J1bi9zZWNyZXRzL2FwaS1kYi1wYXNzd29yZCJ9
kind: Secret
...
stringData:
  api-token: nxube-secret:v1:eyJlbnYiOiJBUElfVE9LRU4ifQ==
```

Deploy with the deploy app, which resolves the placeholders. A placeholder under `data` is
not valid base64, so applying the rendered YAML with plain `kubectl apply` fails instead of
storing it as the password. `stringData` accepts any string: a Secret whose references are
all under `stringData` applies, with the placeholders stored as its values.

## Deploying

Provide the values where the deploy app runs, then deploy:

```console
$ sudo install -d -m 755 /run/secrets
$ printf '%s' "$DB_PASSWORD" | sudo install -m 600 -o "$USER" /dev/stdin /run/secrets/api-db-password
$ export API_TOKEN=...
$ nix run .#api.deploy
nxube: deploy release `api' (namespace api, context k8s)
namespace/api applied
phase main: 2 resources
  secret/api serverside-applied
  deployment.apps/api serverside-applied
deployment "api" successfully rolled out
release `api' deployed
```

The app resolves the references into a private temporary directory (mode 700, on tmpfs
when available) and removes it when it exits. `diff` and `validate` resolve them too,
because they compare and dry-run the real objects; `diff` masks Secret values in its
output. A missing value stops the app before it changes anything:

```
nxube: environment variable API_TOKEN (referenced by nxube.secretRef) is not set
```

`destroy` reads only the references of the destroy phases, so it works without the values
of the main phase.

## Rolling pods when a secret changes

Kubernetes does not restart pods when a Secret they use changes. The example adds
`nxube.configChecksum` to the pod template: a hash of the Secret's content, which here is
its references. Changing a reference (another file, another variable) changes the hash,
and the Deployment rolls. A new value behind the *same* reference does not; restart the
pods yourself in that case, for example with
`kubectl -n api rollout restart deployment/api`.

## Literal values

A Secret written with a literal value works, but the value is then in the store.
nxube warns about every literal key:

```
evaluation warning: nxube: release `x': Secret `default/s' (resources.secrets.s (<unknown-file>)) has literal stringData.a; the value will be world-readable in the Nix store. Use nxube.secretRef { file = "/run/secrets/..."; } or { env = "NAME"; } instead
```

The release option `secrets.literal` turns the warning into an error (`"error"`, as in the
example) or silences it (`"allow"`, for values that are not really secret).
