# b2


The b2 project combines the configuration of services (Docker, Nginx, Let's Encrypt, Fail2Ban, GPG) and tasks (instance creation, backup, restore, etc.) to form the architecture of a host designed for running containerized eQual instances.

This repository contains scripts to automate the setup of a B2 host and simplify maintenance operations. 

For those wondering about the name "b2", **bītu** (𒂍) means "home" in Akkadian/old Babylonian.

For more information about the eQual framework, visit the [eQual GitHub repository](https://github.com/equalframework/equal) and the [official website](https://equal.run/).




## Install

The `./install.sh` script:
  - **sets up essential services** on an Ubuntu server
  - **installs a listener API service**, when `PRIVATE_IP` is configured, that allows the host and its instances to be managed through a [REST API](DOC/api.md).

### Prerequisite
* The b2 repository must be placed in the `/root` folder of the server.
* The `install.sh` script must be executed with **root privileges**.

### Steps performed by the script

1. Checks that the script runs from the correct directory and validates the required environment variables
2. Loads the host configuration from `.env`
3. Does base server configurations and installs base services that are needed (vnstat, php-cli, apache2-utils, vsftpd)
4. Creates the gpg keys for backup encryption
5. Installs Docker for instances
6. Installs cron and configure it, it'll start `./cron.php` every minute
7. Installs fail2ban
8. Installs the [API](./DOC/api.md) service configured to listen on `PRIVATE_IP:8000` (`PRIVATE_IP` is required on Ubuntu 24.04 and optional on Ubuntu 26.04)
9. Installs Portainer that will listen on :9000


### Usage

```bash
./config.sh
./install.sh
```

`config.sh` creates `.env` interactively. Alternatively, copy `.env.example`
to `.env` and replace every placeholder before running the installer.

### Scheduled maintenance

The installer adds a root crontab entry that runs `src/cron.php` every minute.
The PHP cron handler then evaluates the schedules declared in that file, using
the host's local time:

| Schedule | Controller | Operation |
| --- | --- | --- |
| `0 1 * * *` | `logrotate` | Rotate logs for every supported instance type. |
| `0 2 * * *` | `backup` | Create and attempt to export a backup for every active instance. |

The `logrotate` controller reads `INSTANCE_TYPE` from each instance's
`/home/INSTANCE/.env` file and dispatches to a type-specific function. Currently,
only `equal` is supported: `logrotate_equal()` runs
`tools/instance-eq-logrotate.sh`. By default, no action is taken while
`equal.log` is at most 100 MiB (`100 * 1024 * 1024` bytes). Above that limit,
the active log is truncated to its latest complete JSONL lines, up to roughly
100 MiB. The archive created from the removed older portion is also limited to
roughly 100 MiB and keeps the lines closest to the active log; anything older
is discarded. Existing oversized archives are truncated in the same way on the
next run, even when the active log is already below the limit. Five archives are
kept by default. Unsupported types are reported as `logrotate_not_supported`
and do not prevent other instances from being processed. Failures are likewise
reported per instance.

To support another instance type, add its handler function to
`src/controllers/logrotate.php` and register it in the controller's
`$handlers_by_instance_type` map.

The script expects a `.env` file with the following values (exported as environment variables):

```env
HOSTNAME=b2-host-01
BACKUP_HOST=backup.local
PUBLIC_IP=192.168.1.1
PRIVATE_IP=10.0.0.1
GPG_PASSPHRASE=your-passphrase-here
ROOT_PASSWORD=your-root-password
```
**Variables**:

- **`HOSTNAME`**  
  Identifier/name of the host (required).

- **`BACKUP_HOST`**  
  Hostname or IP address of the backup host API endpoint (required).

- **`GPG_PASSPHRASE`**  
  Passphrase for the PGP key (required).

- **`PUBLIC_IP`**  
  Fail-over / Public IPv4 address (required).

- **`PRIVATE_IP`**
  Private IPv4 address assigned to `ens4`. The B2 listener binds to this
  address on port `8000`. It is required on Ubuntu 24.04. On Ubuntu 26.04 it
  is optional; when omitted, the listener service is not installed.

- **`ROOT_PASSWORD`**  
  Password for the root account of the host (required).

**Note:** `GPG_PASSPHRASE` and `ROOT_PASSWORD` are automatically removed from
the `.env` file after the successful execution of the `install.sh` script.
`PRIVATE_IP` remains in the file because `b2-listener.service` reads it when
the service starts.

## Instance secrets

The `secrets/` directory is the host-local store for secrets required while initializing an instance. Secret files are named after the corresponding `INSTANCE_TYPE`. For example, FMT secrets are stored in:

```text
/root/b2/secrets/fmt.json
```

The directory itself is present in the repository through `secrets/.gitkeep`, but every other file in it is ignored by Git. Secret files must be created manually on the target host after B2 has been installed.

**Never add a secret file, real credentials, or an encoded copy of them directly to the repository.** Do not bypass the ignore rule with `git add -f`, and do not send these values through the instance creation API or command-line arguments. Base64 encoding does not protect a secret.

Create and protect the FMT secret file on the target host with:

```bash
mkdir -p /root/b2/secrets
chown root:root /root/b2/secrets
chmod 700 /root/b2/secrets

touch /root/b2/secrets/fmt.json
chown root:root /root/b2/secrets/fmt.json
chmod 600 /root/b2/secrets/fmt.json
```

The file must contain a JSON object whose values are strings. For example, using placeholder values only:

```json
{
  "EMAIL_SMTP_HOST": "smtp.example.com",
  "EMAIL_SMTP_PORT": "587",
  "EMAIL_SMTP_ENCRYPT": "tls",
  "EMAIL_SMTP_ACCOUNT_DISPLAYNAME": "Example application",
  "EMAIL_SMTP_ACCOUNT_USERNAME": "noreply@example.com",
  "EMAIL_SMTP_ACCOUNT_PASSWORD": "replace-on-target-host",
  "EMAIL_SMTP_ACCOUNT_EMAIL": "noreply@example.com",
  "GOOGLE_GMAIL_CLIENT_ID": "replace-on-target-host",
  "GOOGLE_GMAIL_CLIENT_SECRET": "replace-on-target-host",
  "MS_TENANT_ID": "replace-on-target-host",
  "MS_OUTLOOK_CLIENT_ID": "replace-on-target-host",
  "MS_OUTLOOK_CLIENT_SECRET": "replace-on-target-host"
}
```

During FMT initialization, `conf/instance/fmt/prepare.php` optionally reads `/root/b2/secrets/fmt.json`. Only explicitly allowed FMT keys are injected into the generated instance configuration; unknown keys are ignored. When the file is absent, initialization continues without host-provided FMT secrets. When it exists but is unreadable, contains invalid JSON, or contains a non-string value, initialization stops with an error.

## Repository structure



| **Path**                                  | **Description**                                            |
| ----------------------------------------- | ---------------------------------------------------------- |
| `AGENTS.md`                               | Guidance and safety rules for repository agents.           |
| `install.sh`                              | Installation script for the project (see Install section). |
| `README.md`                               | Main documentation for the project (this file).            |
| `secrets/`                                | Host-local instance secret files; only `.gitkeep` is committed. |
| `conf/`                                   | Directory containing configuration files.                  |
| ├── `b2-listener.service`                 | Systemd service file for the `b2-listener`.                |
| ├── `default.crt`                         | Default SSL certificate.                                   |
| ├── `default.key`                         | Default private SSL key.                                   |
| ├── `dhparam.pem`                         | Diffie-Hellman parameters for SSL.                         |
| ├── `docker/`                             | Docker-related configuration files.                        |
| │   ├── `images/<application>/<version>/` | Versioned Docker image build definitions.                   |
| │   │   ├── `Dockerfile`                  | Dockerfile for the selected application image.             |
| │   │   ├── `build.sh`                    | Script that builds and tags the image.                     |
| │   │   └── `manifest.json`               | Runtime component and path metadata.                       |
| │   ├── `nginx-proxy/docker-compose.yml`  | Docker Compose configuration for the NGINX proxy.          |
| │   ├── `portainer.service`               | Systemd service file for Portainer.                        |
| │   └── `portainer_start.sh`              | Script to start Portainer.                                 |
| ├── `etc/`                                | Additional system configuration files.                     |
| │   ├── `adduser.conf`                    | Configuration for the `adduser` command.                   |
| │   ├── `fail2ban/`                       | Fail2Ban configuration directory.                          |
| │   │   ├── `action.d/docker-action.conf` | Custom actions for Fail2Ban with Docker.                   |
| │   │   ├── `filter.d/`                   | Fail2Ban filters directory.                                |
| │   │   │   ├── `eq-login.conf`           | Fail2Ban filter for Equal login attempts.                  |
| │   │   │   ├── `nginx-req-limit.conf`    | Fail2Ban filter for NGINX request limits.                  |
| │   │   │   └── `wp-login.conf`           | Fail2Ban filter for WordPress login attempts.              |
| │   │   └── `jail.local`                  | Local configuration for Fail2Ban jails.                    |
| │   ├── `logrotate.d/nginx`               | Log rotation config for NGINX.                             |
| │   └── `vsftpd.conf`                     | Configuration for the VSFTPD service.                      |
| ├── `instance/`                    | Per-type assets for instance provisioning.                 |
| │   ├── `equal/`                          | `equal` assets (compose/config/scripts + `init.sh`).       |
| │   ├── `wordpress/`                      | `wordpress` assets (compose/config/scripts + `init.sh`).   |
| │   ├── `equalpress/`                     | `equalpress` assets (compose/config/scripts + `init.sh`).  |
| │   ├── `symbiose/`                       | `symbiose` assets (compose/config/scripts + `init.sh`).    |
| │   ├── `fmt/`                            | `fmt` assets (compose/config/scripts + `init.sh`).         |
| │   └── `mkdocs/`                         | `mkdocs` assets and Compose configuration.                 |
| ├── `key-gen.conf`                        | Configuration for key generation.                          |
| ├── `nginx.conf`                          | Main NGINX configuration file.                             |
| ├── `ssh-login`                           | Configuration or script for SSH login setup.               |
| └── `vhost.d/default`                     | Default virtual host configuration.                        |
| `DOC/`                                    | Documentation files directory.                             |
| ├── `api.md`                              | API documentation.                                         |
| ├── `cli-memo.md`                         | CLI memo for `run.sh` routes/actions and examples.         |
| ├── `docker-image-versioning.md`          | Docker image versioning and lifecycle policy.              |
| ├── `instance-migration.md`               | Instance migration and offline recovery guide.             |
| └── `folder-structure-proposals.md`       | Repository organization improvement proposals.             |
| `keyring/`                                | Directory containing cryptographic keys.                   |
| ├── `gpg-private-key.pgp`                 | Private GPG key.                                           |
| └── `gpg-public-key.pgp`                  | Public GPG key.                                            |
| `logs/`                                   | Directory for logs.                                        |
| ├── `b2-listener-error.log`               | Log file for errors in the b2-listener service (stderr).   |
| └── `b2-listener-output.log`              | Log file for output from the b2-listener service (stdout). |
| `src/`                                    | Main source code directory.                                |
| ├── `boot.lib.php`                        | Bootstrap library for the PHP scripts.                     |
| ├── `controllers/`                        | Controllers for handling application logic.                |
| │   ├── `instance/`                       | Controllers related to instances management.               |
| │   │   ├── `backup.php`                  | Controller to handle instance backups.                     |
| │   │   ├── `create.php`                  | Controller to create instances.                            |
| │   │   ├── `delete.php`                  | Controller to delete instances.                            |
| │   │   └── `status.php`                  | Controller to get the status of instances.                 |
| │   └── `logrotate.php`                   | Dispatch log rotation for all instances by instance type.  |
| ├── `helpers/`                            | Helper functions for various operations.                   |
| │   ├── `backup.php`                      | Helper for managing backups.                               |
| │   ├── `cron-handler.php`                | Helper to handle cron jobs.                                |
| │   └── `request-handler.php`             | Helper for handling HTTP requests.                         |
| ├── `cron.php`                            | Declare and run scheduled controller jobs.                 |
| ├── `listener.php`                        | Main script for the b2-listener service.                   |
| ├── `run.php`                             | Entry point for running the application.                   |
| └── `send.php`                            | Script to send requests or notifications.                  |
| `tools/`                                  | Host and instance administration tools.                    |
| ├── `README.md`                           | Usage, access requirements and safety notes for tools.      |
| ├── `host-b2_listener-disable.sh`         | Disable the b2-listener service.                           |
| ├── `host-b2_listener-enable.sh`          | Enable the b2-listener service.                            |
| ├── `host-docker_images-export.sh`        | Export Docker images to an archive.                        |
| ├── `host-docker_images-import.sh`        | Import Docker images from an archive.                      |
| ├── `host-docker_images-unused.sh`        | List Docker images unused by any container.                |
| ├── `host-fail2ban-disable.sh`            | Disable the Fail2Ban service.                              |
| ├── `host-fail2ban-diagnoseip.sh`         | Show why an IP address was banned by Fail2Ban.             |
| ├── `host-fail2ban-enable.sh`             | Enable the Fail2Ban service.                               |
| ├── `host-fail2ban-unbanip.sh`            | Unban an IP address from a Fail2Ban jail.                  |
| ├── `host-gpg_keypair-generate.sh`        | Generate the host GPG backup key pair.                     |
| ├── `host-gpg_private_key-import.sh`      | Import a private GPG backup key.                           |
| ├── `host-gpg_public_key-import.sh`       | Import a public GPG backup key.                            |
| ├── `host-hostname-set.sh`                | Set the host name.                                         |
| ├── `host-nginx-reload.sh`                | Reload the NGINX service.                                  |
| ├── `host-network_private_ip-set.sh`              | Configure the host private IP address.                     |
| ├── `host-network_public_ip-add.sh`               | Add a public IP address to the host.                        |
| ├── `host-network_public_ip-remove.sh`            | Remove a public IP address from the host.                   |
| ├── `host-network_public_ip-set.sh`               | Set the host's first public IP address.                     |
| ├── `host-network_public_ip_firewall-disable.sh`  | Disable firewall rules for public IP addresses.            |
| ├── `host-network_public_ip_firewall-enable.sh`   | Enable firewall rules for public IP addresses.             |
| ├── `host-ssl_certificates-export.sh`     | Export instance certificates from the host.                |
| ├── `host-ssl_certificates-import.sh`     | Import instance certificates into the host.                |
| ├── `host-ssl_certificates-renew.sh`      | Renew instance certificates on the host.                   |
| ├── `host-swap-disable.sh`                | Disable the host swap file while retaining it on disk.     |
| ├── `host-swap-enable.sh`                 | Create or enable the persistent host swap file.            |
| ├── `host-swap-resize.sh`                 | Safely resize the persistent host swap file.               |
| ├── `instance-eq-logrotate.sh`            | Rotate the eQual logs for an instance.                      |
| ├── `instance-eq-version.sh`              | Return the eQual version of an instance.                    |
| ├── `instance-php-version.sh`             | Return the PHP version of an instance.                      |
| ├── `instance-wp-lock.sh`                  | Lock WordPress, optionally including uploaded media.        |
| ├── `instance-wp-unlock.sh`                | Grant the instance owner and www-data WordPress access.     |
| └── `instance-wp-version.sh`              | Return the WordPress version of an instance.                |

## Swap management

Hosts with limited RAM can use a persistent swap file. The default size is
2 GiB; another size such as `4G` can be passed explicitly when the file is
created:

```bash
sudo ./tools/host-swap-enable.sh
sudo ./tools/host-swap-enable.sh 4G
```

The enable script is idempotent, creates a backup of `/etc/fstab` before
changing it, and refuses to overwrite an existing file that is not a valid
swap file. The size argument does not resize an existing `/swapfile`.

To disable the swap and remove its persistent `/etc/fstab` entry:

```bash
sudo ./tools/host-swap-disable.sh
```

The disable script keeps `/swapfile` on disk so that disabling swap does not
implicitly delete data. Use `swapon --show` to inspect the active swap areas.

To resize an existing swap file and leave it enabled persistently:

```bash
sudo ./tools/host-swap-resize.sh 4G
```

The resize script restores the previous swap file and `/etc/fstab` if the
operation fails. Enough free disk space must be available to hold the old and
new swap files temporarily.



## Examples

Examples of commands to be run under the `/src` folder:

* Create a backup for the instance "yesbabylon.com"
```
php run.php --route=instance/backup --instance=yesbabylon.com
```

* Export the backup "2025011158175" for instance "yesbabylon.com" to the backup host
```
php run.php --route=instance/export-backup --instance=yesbabylon.com --backup_id=2025011158175
```
