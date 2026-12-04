# Standard app.kubernetes.io labels (task 3.4).
{ lib }:
rec {
  dnsLabel = "[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?";

  # Make a string a valid label value: allowed characters, at most 63, starting
  # and ending with an alphanumeric ("1.2.0+build.5" -> "1.2.0_build.5").
  labelValue =
    s:
    let
      replaced = lib.concatMapStrings (c: if builtins.match "[-A-Za-z0-9_.]" c != null then c else "_") (
        lib.stringToCharacters s
      );
      truncated = builtins.substring 0 63 replaced;
      m = builtins.match "[^A-Za-z0-9]*(.*[A-Za-z0-9])?[^A-Za-z0-9]*" truncated;
    in
    if m == null || builtins.head m == null then "" else builtins.head m;

  standard =
    {
      instance,
      name,
      version ? null,
    }:
    {
      "app.kubernetes.io/instance" = labelValue instance;
      "app.kubernetes.io/name" = labelValue name;
      "app.kubernetes.io/managed-by" = "nxube";
    }
    // lib.optionalAttrs (version != null) { "app.kubernetes.io/version" = labelValue version; };

  # Add labels to a manifest's metadata; labels already set win.
  apply =
    labels: m:
    m
    // {
      metadata = (m.metadata or { }) // {
        labels = labels // (m.metadata.labels or { });
      };
    };
}
