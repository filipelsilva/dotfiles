{
  lib,
  pkgs,
  headless,
  ...
}:
{
  environment.systemPackages =
    with pkgs;
    [
      tor
    ]
    ++ lib.lists.optionals (!headless) (
      with pkgs;
      [
        tor-browser
      ]
    );
}
