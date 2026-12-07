# Helper: render a release made of `modules` (forces full evaluation).
{ lib, nxube }:
modules:
builtins.toJSON (nxube.evalRelease { modules = [ { name = "demo"; namespace = "apps"; } ] ++ modules; }).config.rendered
