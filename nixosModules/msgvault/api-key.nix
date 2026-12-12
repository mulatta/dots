{
  pkgs,
  owner ? "root",
  nginxOwner ? owner,
}:
{
  share = true;
  files.api-key = {
    secret = true;
    inherit owner;
  };
  files."nginx-auth.conf" = {
    secret = true;
    owner = nginxOwner;
  };
  runtimeInputs = [ pkgs.openssl ];
  script = ''
    key=$(openssl rand -hex 32)
    printf '%s' "$key" > "$out/api-key"
    printf 'proxy_set_header Authorization "Bearer %s";\n' "$key" > "$out/nginx-auth.conf"
  '';
}
