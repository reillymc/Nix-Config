{
  secrets,
  ...
}:
{
  age.secrets = {
    "bedrock/admin-password".file = secrets.admin-password;
    "bedrock/tailscale-auth-key".file = secrets.tailscale-auth-key;
  };
}
