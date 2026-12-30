#!/bin/bash

# ============================================================
# Script Name: B2 Host Setup
# Description: This script automates the installation of all
#              required dependencies to configure and operate
#              as a B2 host.
#
# Repository: https://github.com/yesbabylon/b2
# Author: Yesbabylon
# Version: 1.0
# License: LGPL
#
# Usage:
#   - Run the script as a superuser or with sudo privileges.
#   - Ensure the system has outgoing internet connectivity.
#
# Notes:
#   - The script requires a Debian/Ubuntu based distribution.
#   - Logs will be generated in /var/log directory, if applicable.
#
# Tested with: Ubuntu 26.04
#
# ============================================================


print_help() {
    echo "Usage: $0"
    echo ""
    echo "Description:"
    echo "  This script expects a file named '.env' in the current directory."
    echo "  The file must contain the following environment variable definitions:"
    echo ""
    echo "  Variables:"
    echo "    HOSTNAME         - Identifier/name of the host (required)"
    echo "    BACKUP_HOST      - Hostname or IP address of the backup host API endpoint (required)"
    echo "    GPG_PASSPHRASE   - Passphrase for the PGP key (required - will be removed from .env)"
    echo "    PUBLIC_IP        - Fail-over / Public IPv4 address (required)"
    echo "    PRIVATE_IP       - Private IPv4 address used by b2-listener (optional)"
    echo "    ROOT_PASSWORD    - Password for the root account of the host (required - will be removed from .env)"
    echo ""
    echo "Example of a .env file:"
    echo "  BACKUP_HOST=backup.local"
    echo "  HOSTNAME=b2-host-01"
    echo "  GPG_PASSPHRASE=your-passphrase"
    echo "  PUBLIC_IP=192.168.1.1"
    echo "  PRIVATE_IP=10.0.0.1"
    echo "  ROOT_PASSWORD=your-root-password"
    echo ""
    echo "Note:"
    echo "  Ensure the .env file is properly formatted and accessible by the script."
    echo "  Feel free to use .env.example as template."
}


# Define constants for using some colors
GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m' # No Color

# A fresh Ubuntu host can still be running unattended-upgrades when this
# installer starts. Let APT wait for the dpkg frontend lock and stop the
# installation if the package operation still fails.
APT_LOCK_TIMEOUT_SECONDS=600

run_apt_get() {
    DEBIAN_FRONTEND=noninteractive apt-get \
        -o "DPkg::Lock::Timeout=$APT_LOCK_TIMEOUT_SECONDS" "$@" || {
        local exit_code=$?
        echo "Error: apt-get $* failed with exit code $exit_code." >&2
        exit "$exit_code"
    }
}

# Store current directory path
INSTALL_DIR=$(pwd)

# Check that script is started from valid directory
if [ "$INSTALL_DIR" != "/root/b2" ]; then
    echo "Error: Script must be run from /root/b2 directory. Current directory is $INSTALL_DIR."
    exit 1
fi

NGINX_IMAGE_VERSION="1.11-r1"
NGINX_IMAGE_DIR="$INSTALL_DIR/conf/docker/images/nginx/$NGINX_IMAGE_VERSION"
NGINX_COMPOSE_FILE="$INSTALL_DIR/conf/docker/nginx-proxy/docker-compose.yml"

for required_file in "$NGINX_IMAGE_DIR/build.sh" "$NGINX_IMAGE_DIR/maintenance.html" "$NGINX_COMPOSE_FILE"; do
    if [ ! -f "$required_file" ]; then
        echo "Error: Required NGINX file is missing: $required_file"
        exit 1
    fi
done


#####################
### Env variables ###
#####################

if [ ! -f .env ]
then
    echo ".env file is missing."
    print_help
    exit 0
else
    # auto export vars from .env file
    set -a
    . ./.env
    # stop auto export
    set +a

    REQUIRED_ENV_VARS=("HOSTNAME" "GPG_PASSPHRASE" "PUBLIC_IP" "ROOT_PASSWORD" "BACKUP_HOST")

    for var in "${REQUIRED_ENV_VARS[@]}"; do
        if [[ -z "${!var}" ]]; then
            print_help
            exit 0
        fi
    done
fi

# Set hostname before generating GPG key material
./tools/host-hostname-set.sh "$HOSTNAME"

# Define GPG mandatory constants
GPG_NAME="$(hostname)"
GPG_EXPIRY_DATE="0"
GPG_EMAIL="$(hostname)@b2.host"


########################
### Allow SSH access ###
########################

echo 'PermitRootLogin yes
PasswordAuthentication yes
PermitUserRC no
ClientAliveInterval 600
ClientAliveCountMax 0' > /etc/ssh/sshd_config.d/10-settings.conf

service ssh restart


#########################
### Set root password ###
#########################

echo "root:$ROOT_PASSWORD" | chpasswd

################################
### Assign Public IP (IPFO) ###
################################

if [[ "$PUBLIC_IP" != "0.0.0.0" && "$PUBLIC_IP" != "127.0.0.1" && -n "$PUBLIC_IP" ]]; then
    echo "network:
  version: 2
  vlans:
    veth0:
      id: 0
      link: ens3
      dhcp4: no
      addresses: [$PUBLIC_IP/24]" > /etc/netplan/51-failover.yaml

    chmod 600 /etc/netplan/51-failover.yaml
    netplan generate
    netplan apply
fi

############
### Base ###
############

# Make sure aptitude cache is up-to-date
run_apt_get update

# Set timezone to UTC (for sync with containers having UTC as default TZ)
timedatectl set-timezone UTC

# Allow using domains as user names
mv /etc/adduser.conf /etc/adduser.conf.orig
cp "$INSTALL_DIR"/conf/etc/adduser.conf /etc/adduser.conf

# Install Apache utilities (htpasswd), vnstat (bandwidth monitoring), PHP cli (for API), FTP service and sudo
run_apt_get install -y \
    apache2-utils \
    vnstat \
    php-cli \
    vsftpd \
    sudo \
    ca-certificates \
    curl \
    gnupg

# Custom FTP config
mv /etc/vsftpd.conf /etc/vsftpd.conf.orig
cp "$INSTALL_DIR"/conf/etc/vsftpd.conf /etc/vsftpd.conf

# Restart FTP service
systemctl restart vsftpd

# Add logrotate directive for nginx
cp "$INSTALL_DIR"/conf/etc/logrotate.d/nginx /etc/logrotate.d/nginx


######################
### Create gpg key ###
######################

# Create tmp key-gen.conf with command GPG_* params
sed -e "s/%GPG_NAME%/$GPG_NAME/g" \
    -e "s/%GPG_EMAIL%/$GPG_EMAIL/g" \
    -e "s/%GPG_EXPIRY_DATE%/$GPG_EXPIRY_DATE/g" \
    -e "s/%GPG_PASSPHRASE%/$GPG_PASSPHRASE/g" \
    ./conf/key-gen.conf >> ./key-gen.conf

# Create gpg key using configuration file
gpg --batch --generate-key ./key-gen.conf

# Remove tmp key-gen.conf
rm ./key-gen.conf

# Export private and public keys to pgp files
gpg --batch --pinentry-mode=loopback --yes --passphrase "$GPG_PASSPHRASE" --output ./keyring/gpg-private-key.pgp --armor --export-secret-key "$GPG_NAME"
gpg --output ./keyring/gpg-public-key.pgp --armor --export "$GPG_NAME"


######################
### Install Docker ###
######################


curl -fsSL https://get.docker.com -o get-docker.sh
sh ./get-docker.sh

# Configure Docker daemon defaults (logs limits)
mkdir -p /etc/docker
cp "$INSTALL_DIR"/conf/etc/docker/daemon.json /etc/docker/daemon.json

# Restart Docker to apply daemon configuration
systemctl restart docker

# Make sure docker starts on boot
systemctl enable docker

# Install the restricted SSH login shell and its exact sudo rule
groupadd --system b2-instance-shell
install -o root -g root -m 0755 "$INSTALL_DIR"/conf/ssh-login /usr/local/bin/ssh-login
install -d -o root -g root -m 0755 /etc/sudoers.d
install -o root -g root -m 0440 "$INSTALL_DIR"/conf/etc/sudoers.d/b2-instance-shell /etc/sudoers.d/b2-instance-shell
visudo -cf /etc/sudoers.d/b2-instance-shell

# Copy temporary self-signed certs (required for nginx to use correct https template)
mkdir -p /srv/docker/nginx/certs
cp "$INSTALL_DIR"/conf/default.crt /srv/docker/nginx/certs/
cp "$INSTALL_DIR"/conf/default.key /srv/docker/nginx/certs/
cp "$INSTALL_DIR"/conf/dhparam.pem /srv/docker/nginx/certs/

mkdir -p /srv/docker/nginx/htpasswd
mkdir -p /var/log/nginx

sh -c "echo '/usr/local/bin/ssh-login' >> /etc/shells"

# Create proxy network
docker network create proxynet

# Create portainer volume
docker volume create portainer_data

# Build the NGINX image selected for Ubuntu 26.04
(
    cd "$NGINX_IMAGE_DIR" || exit 1
    bash ./build.sh
)

# Start reverse proxy and let's encrypt companion
docker compose -f "$NGINX_COMPOSE_FILE" up -d

# wait for the services to be fully started (to prevent following files to be overwritten)
echo -e "${GREEN}(Waiting for services to be fully started)${NC}\n"
sleep 30

# make sure a default maintenance page is available
mkdir -p /srv/docker/nginx/html && cp "$NGINX_IMAGE_DIR/maintenance.html" /srv/docker/nginx/html

# add custom nginx conf in the newly created dir env
mkdir -p /srv/docker/nginx/conf.d && cp "$INSTALL_DIR"/conf/nginx.conf /srv/docker/nginx/conf.d/custom.conf

# B2 ACME HTTP-01 compatibility for b2-nginx:1.9-r1 & b2-nginx:1.11-r1:
# - /srv/docker/nginx/html, created above, is the host directory mounted as /usr/share/nginx/html inside nginx-proxy and acme-companion.
# - The legacy nginx.tmpl does not generate the HTTP-01 location, so install conf/vhost.d/default and keep ACME_HTTP_CHALLENGE_LOCATION unset on the
#   companion to prevent it from prepending a duplicate location block.
# Migration to b2-nginx:1.11-r2: stop creating file from conf/vhost.d/default; nginx-proxy 1.11.6 generates it by default.
mkdir -p /srv/docker/nginx/vhost.d
cp "$INSTALL_DIR"/conf/vhost.d/default /srv/docker/nginx/vhost.d/default

# force nginx to load new config
docker exec nginx-proxy nginx -s reload


####################
### Install cron ###
####################

run_apt_get install -y cron

PHP_SCRIPT="cron.php"
CRON_CMD="* * * * * cd /root/b2/src && /usr/bin/php $PHP_SCRIPT"

# Check if the cron job already exists
if ! crontab -l | grep -q "$PHP_SCRIPT"; then
    # If not, add the cron job
    (crontab -l 2>/dev/null; echo "$CRON_CMD") | crontab -
fi


###################
### Install F2B ###
###################

# Install F2B service (#memo - we need to do this after nginx init since F2B relies on nginx log folder)
run_apt_get install -y fail2ban

cp "$INSTALL_DIR"/conf/etc/fail2ban/jail.local /etc/fail2ban/jail.local
cp "$INSTALL_DIR"/conf/etc/fail2ban/action.d/* /etc/fail2ban/action.d/
cp "$INSTALL_DIR"/conf/etc/fail2ban/filter.d/* /etc/fail2ban/filter.d/

# make sure watch logs are present (f2b doesn't start jails targeting a non-existing file)
touch /etc/fail2ban/emptylog
touch /var/log/nginx/access.log

systemctl enable fail2ban
systemctl restart fail2ban


########################
### Install listener ###
########################

if [[ -n "${PRIVATE_IP:-}" ]]; then
    echo "B2 listener will listen on $PRIVATE_IP:8000."

    # Add a symbolic link for the b2 listener service
    ln -s /root/b2/conf/b2-listener.service /etc/systemd/system/b2-listener.service

    # Reload daemon to update after symlink added
    systemctl daemon-reload
else
    echo "PRIVATE_IP is not set; skipping b2-listener installation."
fi


#########################
### Install portainer ###
#########################

# #memo - portainer is not mandatory and should not be started automatically but only when needed

# Add a symbolic link for portainer
# ln -s /root/b2/conf/docker/portainer.service /etc/systemd/system/portainer.service

# Reload daemon to update after symlink added
# systemctl daemon-reload

# Enable the portainer service
# systemctl enable portainer.service

# Start the portainer service
# systemctl start portainer.service

# Alert portainer running
# echo -e "${RED}Portainer${NC} is running and listening on ${GREEN}http://$(hostname -I | cut -d' ' -f1):9000${NC}\n"


########################################
### Remove sensitive data from .env  ###
########################################

# Store hash version of the password
php -r 'echo password_hash($argv[1], PASSWORD_DEFAULT), PHP_EOL;' "$ROOT_PASSWORD" > "$INSTALL_DIR/secrets/host.secrets"
chmod 600 "$INSTALL_DIR/secrets/host.secrets"
chown root:root "$INSTALL_DIR/secrets/host.secrets"

sed -i '/GPG_PASSPHRASE=/d' "$INSTALL_DIR"/.env
sed -i '/ROOT_PASSWORD=/d' "$INSTALL_DIR"/.env


################
### Finished ###
################

echo "Setup is now finished."
echo -e "B2 listener is running on ${GREEN}${PRIVATE_IP}:8000${NC}."
