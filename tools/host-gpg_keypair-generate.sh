#!/bin/bash

set -Eeuo pipefail

usage() {
    cat <<EOF
Usage: $0 [--passphrase-file FILE]

Generate the GPG key pair used to encrypt B2 instance backups. The key settings
match the B2 installer: the current hostname is used as the recipient, the
email is <hostname>@b2.host, RSA keys are 4096 bits and do not expire.

Options:
  --passphrase-file FILE     Read the passphrase from the first line of FILE
  -h, --help                 Show this help

Without --passphrase-file, the passphrase is requested twice without echoing it.
The generated key is installed in /root/.gnupg and exported to:
  /root/b2/keyring/gpg-public-key.pgp
  /root/b2/keyring/gpg-private-key.pgp
EOF
}

fail() {
    echo "Error: $*" >&2
    exit 1
}

install_dir="/root/b2"
output_dir="$install_dir/keyring"
recipient="$(hostname)"
email="${recipient}@b2.host"
expiry="0"
passphrase_file=""

while [ $# -gt 0 ]; do
    case "$1" in
        --passphrase-file)
            [ $# -ge 2 ] || fail "missing value for --passphrase-file."
            passphrase_file="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            usage >&2
            fail "unknown argument: $1"
            ;;
    esac
done

[ "$EUID" -eq 0 ] || fail "this tool must be run as root."

for command_name in awk gpg hostname install mktemp; do
    command -v "$command_name" >/dev/null 2>&1 || \
        fail "required command not found: $command_name"
done

[ -n "$recipient" ] || fail "recipient cannot be empty."
[[ "$recipient" != *$'\n'* && "$recipient" != *$'\r'* ]] || \
    fail "recipient cannot contain a newline."

if [ -n "$passphrase_file" ]; then
    [ -f "$passphrase_file" ] && [ -r "$passphrase_file" ] || \
        fail "passphrase file not found or not readable: $passphrase_file"
    IFS= read -r passphrase < "$passphrase_file" || true
else
    [ -t 0 ] || fail "interactive input is unavailable; use --passphrase-file."
    IFS= read -r -s -p "GPG passphrase: " passphrase
    echo
    IFS= read -r -s -p "Confirm GPG passphrase: " passphrase_confirmation
    echo
    [ "$passphrase" = "$passphrase_confirmation" ] || \
        fail "passphrases do not match."
    unset passphrase_confirmation
fi
[ -n "$passphrase" ] || fail "passphrase cannot be empty."

[ -d "$install_dir" ] || fail "B2 installation directory not found: $install_dir"
[ -d "$output_dir" ] || fail "B2 keyring directory not found: $output_dir"
public_key_file="$output_dir/gpg-public-key.pgp"
private_key_file="$output_dir/gpg-private-key.pgp"

[ ! -e "$public_key_file" ] || fail "output file already exists: $public_key_file"
[ ! -e "$private_key_file" ] || fail "output file already exists: $private_key_file"

gpg_home="/root/.gnupg"
if [ -L "$gpg_home" ] || { [ -e "$gpg_home" ] && [ ! -d "$gpg_home" ]; }; then
    fail "invalid root GPG home directory: $gpg_home"
fi
mkdir -p -- "$gpg_home"
chmod 700 "$gpg_home"

if gpg --homedir "$gpg_home" --batch --list-keys "$recipient" >/dev/null 2>&1; then
    fail "a GPG public key already matches recipient: $recipient"
fi

umask 077
temporary_dir="$(mktemp -d "$output_dir/.gpg-keypair.XXXXXX")"
temporary_gpg_home="$temporary_dir/gnupg"
mkdir -- "$temporary_gpg_home"
chmod 700 "$temporary_gpg_home"

cleanup() {
    passphrase=""
    rm -rf -- "$temporary_dir"
}
trap cleanup EXIT

identity="$recipient <$email>"

printf '%s\n' "$passphrase" | gpg \
    --homedir "$temporary_gpg_home" \
    --batch \
    --pinentry-mode loopback \
    --passphrase-fd 0 \
    --quick-generate-key "$identity" rsa4096 cert,sign "$expiry"

fingerprint="$(
    gpg --homedir "$temporary_gpg_home" --batch --with-colons \
        --list-secret-keys "$identity" |
        awk -F: '$1 == "fpr" { print $10; exit }'
)"
[ -n "$fingerprint" ] || fail "unable to determine the generated key fingerprint."

printf '%s\n' "$passphrase" | gpg \
    --homedir "$temporary_gpg_home" \
    --batch \
    --pinentry-mode loopback \
    --passphrase-fd 0 \
    --quick-add-key "$fingerprint" rsa4096 encrypt "$expiry"

temporary_public_key="$temporary_dir/gpg-public-key.pgp"
temporary_private_key="$temporary_dir/gpg-private-key.pgp"

gpg --homedir "$temporary_gpg_home" --batch --armor \
    --output "$temporary_public_key" --export "$fingerprint"
printf '%s\n' "$passphrase" | gpg \
    --homedir "$temporary_gpg_home" \
    --batch \
    --pinentry-mode loopback \
    --passphrase-fd 0 \
    --armor \
    --output "$temporary_private_key" \
    --export-secret-key "$fingerprint"

gpg --homedir "$gpg_home" --batch --import "$temporary_private_key"

install -m 600 -- "$temporary_public_key" "$public_key_file"
install -m 600 -- "$temporary_private_key" "$private_key_file"

passphrase=""

echo "GPG key pair generated for recipient: $recipient"
echo "Fingerprint: $fingerprint"
echo "Public key: $public_key_file"
echo "Private key: $private_key_file"
echo "Keep the private key and its passphrase secure."
