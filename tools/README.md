# B2 operator tools

This directory contains command-line tools for administering a B2 host and its
instances. The files are executable Bash scripts, but should be treated as an
operational interface: inspect their usage and effects before invoking them.

Run commands from the repository root so examples and relative paths remain
predictable:

```bash
sudo ./tools/host-swap-enable.sh 2G
sudo ./tools/instance-wp-lock.sh example.org
sudo ./tools/instance-wp-lock.sh example.org full
```

`USERNAME` normally identifies both the Linux account and the instance domain,
with its files stored under `/home/USERNAME`. Tools marked **root** change host
state or protected files and should be run with `sudo`. Tools marked **Docker**
require access to the Docker daemon.

## Host tools

| Tool | Arguments | Purpose | Access |
| --- | --- | --- | --- |
| `host-b2_listener-disable.sh` | none | Stop and disable the B2 listener service. | root |
| `host-b2_listener-enable.sh` | none | Install, enable and restart the B2 listener on `PRIVATE_IP:8000`. | root |
| `host-docker_images-export.sh` | `OUTPUT IMAGE...` | Export and gzip one or more Docker images. | Docker |
| `host-docker_images-import.sh` | `ARCHIVE` | Import Docker images from a tar or gzip archive. | Docker |
| `host-docker_images-unused.sh` | none | List Docker images unused by any container. | Docker/read |
| `host-fail2ban-diagnoseip.sh` | `IP [full]` | Diagnose which Fail2Ban filters match an IPv4 address. | root/read |
| `host-fail2ban-disable.sh` | none | Stop and disable Fail2Ban. | root |
| `host-fail2ban-enable.sh` | none | Deploy repository configuration and enable Fail2Ban. | root |
| `host-fail2ban-unbanip.sh` | `IP_PATTERN` | Unban an IPv4 address or wildcard pattern. | root |
| `host-gpg_keypair-generate.sh` | `[--passphrase-file FILE]` | Generate, install and export the GPG key pair used for backup encryption. | root |
| `host-gpg_private_key-import.sh` | `[--recipient RECIPIENT] PRIVATE_KEY_FILE` | Import a backup decryption key into root's GPG keyring. | root |
| `host-gpg_public_key-import.sh` | `[--recipient RECIPIENT] PUBLIC_KEY_FILE` | Import a backup encryption key into root's GPG keyring. | root |
| `host-hostname-set.sh` | `HOSTNAME` | Change the host name and update `/etc/hosts`. | root |
| `host-nginx-reload.sh` | none | Validate and reload NGINX in `nginx-proxy`. | Docker |
| `host-network_private_ip-set.sh` | `PRIVATE_IP MAC_ADDRESS` | Replace the host Netplan configuration for its private network. | root |
| `host-network_public_ip-add.sh` | `PUBLIC_IP` | Add a public IPv4 address to the failover Netplan configuration. | root |
| `host-network_public_ip-remove.sh` | `PUBLIC_IP` | Remove a public IPv4 address from the failover Netplan configuration. | root |
| `host-network_public_ip-set.sh` | `PUBLIC_IP` | Set the first public IPv4 address, refusing to replace an existing address. | root |
| `host-network_public_ip_firewall-disable.sh` | none | Remove failover-IP firewall rules from `iptables`. | root |
| `host-network_public_ip_firewall-enable.sh` | none | Restrict failover-IP input traffic to HTTP and HTTPS. | root |
| `host-ssl_certificates-export.sh` | `USERNAME [OUTPUT] [CERT_DIR]` | Export one instance's NGINX certificates. | root/read |
| `host-ssl_certificates-import.sh` | `USERNAME ARCHIVE [CERT_DIR]` | Back up and replace one instance's NGINX certificates. | root, Docker |
| `host-ssl_certificates-renew.sh` | none | Trigger certificate renewal in `letsencrypt-companion`. | Docker |
| `host-swap-disable.sh` | none | Disable `/swapfile` and remove its persistent entry. | root |
| `host-swap-enable.sh` | `[SIZE]` | Create or enable persistent swap; the default size is `2G`. | root |
| `host-swap-resize.sh` | `SIZE` | Resize persistent swap with rollback on failure. | root |

## Docker image archive formats

`host-docker_images-export.sh` passes all requested references to one
`docker save` command and compresses that stream with gzip. Its matching import
tool accepts that direct Docker tar archive, compressed or uncompressed:

```bash
./tools/host-docker_images-export.sh images.tar.gz \
  b2-equal:2.0-r2 mysql:5.7.44 phpmyadmin/phpmyadmin:5.2.1

./tools/host-docker_images-import.sh images.tar.gz
```

An instance stack backup created by `/instance/backup-stack` has a different
outer format: it is a compressed tar archive containing one independent Docker
`.tar` per image. Do not pass that outer archive to
`host-docker_images-import.sh`. Import it through
`/instance/import-backup-stack`, then load its missing images through
`/instance/integrate-backup-stack`.

See [B2 instance migration and offline recovery](../DOC/instance-migration.md)
for the complete recovery workflow and its limits.

## Backup encryption key pair

`host-gpg_keypair-generate.sh` defaults its recipient to the current hostname,
matching the lookup performed by `src/controllers/instance/backup.php`. It
installs the generated key in `/root/.gnupg` and exports armored copies to
`/root/b2/keyring/gpg-public-key.pgp` and
`/root/b2/keyring/gpg-private-key.pgp`. These identity, key-size, expiry and
output settings match the GPG key generation performed by the B2 installer.

Run it interactively on the B2 host so the passphrase is not exposed in the
process list or shell history:

```bash
sudo /root/b2/tools/host-gpg_keypair-generate.sh
```

For non-interactive provisioning, place the passphrase in a root-readable file
and pass its path with `--passphrase-file`. The output files and any matching
key already present in root's keyring cause the command to stop rather than
overwrite existing key material.

## Instance tools

| Tool | Arguments | Purpose | Access |
| --- | --- | --- | --- |
| `instance-eq-logrotate.sh` | `USERNAME [MAX_MB] [KEEP]` | Cap `equal.log` and retained archives near 100 MiB by default; keep five archives. | filesystem write |
| `instance-eq-version.sh` | `USERNAME` | Print the installed eQual version. | read |
| `instance-php-version.sh` | `USERNAME` | Print the PHP version from the instance container. | Docker/read |
| `instance-wp-lock.sh` | `USERNAME [full]` | Remove write permission from WordPress; uploads remain writable unless `full` is used. | root |
| `instance-wp-unlock.sh` | `USERNAME` | Restore owner and `www-data` permissions for WordPress maintenance. | root |
| `instance-wp-version.sh` | `USERNAME` | Print the installed WordPress version. | read |

## Safety notes

- There is currently no global `--dry-run` option.
- A successful syntax check does not make a command safe for the current host.
- Network, firewall, certificate, swap and permission tools can interrupt live
  services or applications.
- WordPress locking prevents updates and other writes until the matching
  unlock tool is run. By default, uploads remain writable; use the `full` mode
  to prevent uploads as well.
- When an agent proposes a mutating invocation, it should state the exact
  command, target and expected effect before execution.

For implementation details and exact validation rules, read the script itself.
