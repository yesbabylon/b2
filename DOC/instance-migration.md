# B2 instance migration and offline recovery

## Scope

Migrating a B2 instance requires more than copying its Docker images. B2 keeps
the application data backup and the Docker stack backup as separate artifacts,
and neither artifact recreates the host infrastructure on its own.

A complete migration must account for:

- the instance data backup;
- the Docker images used by the instance;
- a compatible B2 checkout and the instance's Docker Compose configuration;
- instance secrets and certificates, when applicable; and
- host infrastructure such as the reverse proxy, shared Docker networks and
  system services.

Organization-specific retention periods, backup-host topology, recovery
objectives and release approvals are outside the scope of this guide.

## Backup boundaries

### Instance data backup

`/instance/backup` preserves application data. Depending on the instance type,
the resulting backup contains the database, application configuration and
filestore. It does not preserve Docker images or recreate the B2 host.

For the standard application templates, the filestore includes the persistent
`/home/<instance>/www` tree mounted at `/var/www/html`. This tree contains the
framework and application files actually installed in the instance.
For eQual, the backed-up `VERSION` file identifies the installed release.
Its major and minor version determine the image family needed for restore.
Configured backup exclusions, including Git metadata, are not preserved.

Data backups are encrypted by default. See the
[API documentation](api.md#post-instancebackup) for the supported options and
restore operation.

### Docker stack backup

`/instance/backup-stack` preserves the Docker image references used by the
instance's existing Docker Compose containers. Stopped containers are included.
An image that is only declared in a Compose file, but for which no container has
been created, is not discovered by this mechanism.

The stack backup does not include:

- containers or volumes;
- instance data;
- Docker Compose files or runtime configuration;
- B2 image manifests as a separate index;
- a B2 checksum for the outer archive; or
- host infrastructure images that are not part of the instance Compose project.

See the [Docker stack backup workflow](api.md#docker-stack-backup-workflow) for
the archive format and API operations.

### Host configuration

The target must have a compatible B2 installation and the configuration needed
to recreate the instance. The stack backup does not preserve the reverse proxy,
Portainer, ACME companion, systemd units, firewall rules, users, shared Docker
networks, certificates or host secrets.

Never place secrets or private keys in tracked files or in migration notes. Use
the dedicated host procedures for transferring certificates and installing
host-local secrets.

## Source-host procedure

The following sequence uses the local CLI. HTTP clients may invoke the same
instance routes through the B2 listener.

1. Record the instance type and the B2 Git revision or release used on the
   source host.
2. Inspect the image references associated with the instance:

   ```bash
   ./run.sh --route=/stacks
   ```

3. Create the data backup:

   ```bash
   ./run.sh --route=/instance/backup \
     --instance=example.org
   ```

4. Export the data backup according to the normal backup workflow.
5. Create the Docker stack backup:

   ```bash
   ./run.sh --route=/instance/backup-stack \
     --instance=example.org
   ```

6. Note the 13-digit `backup_id` contained in the returned filename, then export
   the stack backup:

   ```bash
   ./run.sh --route=/instance/export-backup-stack \
     --instance=example.org \
     --backup_id=YYYYMMDDSSSSS
   ```

7. Preserve any required certificates and host-local secrets through their
   dedicated procedures.

Creating a stack backup requires the referenced images to exist on the source
Docker host. Exporting it requires `BACKUP_HOST` to be configured.

## Target-host procedure

1. Install or check out a compatible B2 version on the target host.
2. Configure the host infrastructure and ensure that required shared Docker
   networks exist.
3. Recreate the instance account and configuration through the normal B2
   provisioning workflow. Do not initialize new application data over data that
   will be restored. Use the original instance type, password and required
   configuration values: the database created before restore must use the same
   credentials as the saved `.env` that the restore operation will put back in
   place.
4. Import the stack backup:

   ```bash
   ./run.sh --route=/instance/import-backup-stack \
     --instance=example.org \
     --backup_id=YYYYMMDDSSSSS
   ```

5. Load the missing Docker images:

   ```bash
   ./run.sh --route=/instance/integrate-backup-stack \
     --instance=example.org \
     --backup_id=YYYYMMDDSSSSS
   ```

6. Confirm that the instance Compose file selects the intended image tags.
   For eQual, select a family that matches the major and minor version in
   the data backup. For example, an eQual `2.1.x` backup requires a
   `b2-equal:2.1-rN` image.
   See the [eQual compatibility checks](docker-image-versioning.md#equal-compatibility-checks).
7. Create and start the containers without running the application initializer:

   ```bash
   cd /home/example.org
   docker compose up -d
   ```

   Wait until the database container accepts connections. The current restore
   controller connects to that running database before it replaces the saved
   configuration and filestore.

8. Import the data backup and restore it with `/instance/restore`. The restore
   operation stops and restarts the instance containers while replacing the
   saved files.
9. Restore required certificates and host-local secrets.
10. Verify the instance status, application version, PHP version, source
    repositories and exposed domains.

If the restored WordPress version is newer than the reference in its image
tag, verify the application's runtime requirements. During the same
maintenance window, select the current image qualified for that WordPress
version when one is available.

The exact provisioning and restore order can vary by instance type. Avoid
running an `init.sh` that installs fresh application data when the intention is
to restore an existing instance.

## Offline recovery conditions

Image recovery can be performed without a registry only when the stack backup
has already been created and remains readable. A complete offline recovery also
requires the relevant B2 source and configuration, the instance data backup,
and any required secrets or certificates.

Rebuilding an image from its Dockerfile is not an offline recovery mechanism.
The build may need its upstream image, operating-system repositories and other
network resources. Even a precise upstream tag does not guarantee that a later
rebuild will be byte-for-byte identical.

## Verification checklist

Before considering the migration complete, verify that:

- every image tag selected by the instance Compose file exists locally;
- `docker compose config` resolves without errors;
- all expected containers start and remain healthy;
- the restored application and database versions are correct;
- for eQual, the restored application's major and minor version matches the
  selected image family;
- persistent files and configuration are present;
- reverse-proxy routing and TLS certificates work as expected;
- host-local secrets have the expected ownership and permissions; and
- rollback artifacts are retained until the migrated instance has been
  validated.

Do not delete historical image revisions merely because the target instance is
running. First confirm that no active instance, backup or recovery procedure
still depends on them.
