{
  inputs,
  pkgs,
  username,
  site,
  ...
}: {
  environment.systemPackages = [
    pkgs.age
    inputs.agenix.packages."x86_64-linux".default
  ];

  age.identityPaths = ["/etc/ssh/id_ed25519"];

  age.secrets.hermes-weixin-env = {
    file = site.file "hermes-weixin-env.age";
    mode = "0600";
    owner = username;
    group = "users";
  };
  age.secrets.deepseek-api-key = {
    file = site.file "deepseek-api-key.age";
    mode = "0600";
    owner = username;
    group = "users";
  };

  age.secrets."private.org" = {
    symlink = false;
    file = site.file "private.age";

    path = "/home/${username}/.private.org";
    mode = "600";
    owner = username;
    group = "users";
  };

  age.secrets."misc.org" = {
    file = site.file "misc.age";
    mode = "600";
    path = "/home/${username}/.secrets/misc.org";
    owner = username;
  };

  age.secrets."bw" = {
    file = site.file "bw.age";
    path = "/home/${username}/.secrets/bw";
    mode = "600";
    owner = username;
    group = "users";
  };

  age.secrets.llama-env = {
    file = site.file "nixos-desktop/age/llama.env.age";
    mode = "0600";
    owner = username;
    group = "users";
  };
}
