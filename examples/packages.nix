# Packages whose values reference is built as `nix build .#docs.<name>`.
# (The examples of task 3.9 replace the test fixtures listed here.)
{
  web = ../tests/fixtures/packages/web.nix;
  redis = ../tests/fixtures/packages/redis.nix;
}
