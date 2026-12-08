{
  description = "ntfy, push notifications over HTTP, as a stack for homelab-ngx";

  # The homelab daemon builds nixosModules.default on its base module with
  # the nixpkgs homelab-stack.json recommends.
  outputs = _: {
    nixosModules.default = ./stack.nix;
  };
}
