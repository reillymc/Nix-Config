# Initrd SSH host key

This is a dedicated ed25519 host key for the initrd SSH daemon that unlocks the
LUKS-encrypted `/persist` volume (systemd stage 1, port 2222).

It is intentionally not secret:

- `boot.initrd.secrets` embeds it in the Nix store and the unencrypted ESP, so
  any reader of this repo or the store can obtain it regardless.
- It must never be used as the system host key (`/etc/ssh/ssh_host_ed25519_key`).
- An attacker with physical access to the powered-off disk can already
  impersonate the pre-unlock sshd; LUKS passphrase treated as the secret.

Port 2222 must stay LAN-only and must never be port-forwarded to WAN.
