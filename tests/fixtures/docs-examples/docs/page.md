# Scanner fixture for checks.docs-examples-scanner

Includes only: accepted.

```nix
--8<-- "examples/sections.nix"
```

```nix title="a section"
--8<-- "examples/sections.nix:kept"

--8<-- "examples/sections.nix:gone"
```

Code written into the page (line 17):

```nix
{ a = 1; }
```

An include mixed with code (line 25), indented in a list:

- item

  ```nix
  --8<-- "examples/sections.nix"
  b = 2;
  ```

An empty block (line 32):

```nix
```

Other languages are not scanned:

```console
$ nix build
```
