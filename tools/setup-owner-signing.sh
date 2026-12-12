#!/usr/bin/env bash
# Run interactively on a trusted machine or a private GitHub Codespace.
# Never commit the private key or share the password in chat.
set -euo pipefail
umask 077
repo="MuneebARB/pocket-studio-toolchain"
for cmd in git gh keytool base64 sha256sum; do
  command -v "$cmd" >/dev/null || { echo "Missing required tool: $cmd"; exit 1; }
done
# Codespaces' automatic token may not permit secret management.
# Use the owner's own GitHub CLI authentication, not the injected token.
unset GH_TOKEN GITHUB_TOKEN
if ! gh auth status --hostname github.com >/dev/null 2>&1; then
  gh auth login --hostname github.com --git-protocol https --web
fi
owner="$(gh api user --jq .login)"
[[ "$owner" == "MuneebARB" ]] || { echo "Sign in as MuneebARB first."; exit 1; }
existing="$(gh secret list --repo "$repo" --json name --jq '.[].name')"
if grep -Eq '^POCKET_(KEYSTORE_B64|KEYSTORE_PASSWORD|KEY_ALIAS|SIGNER_SHA256)$' <<< "$existing"; then
  echo "Signing secrets already exist (possibly a partial setup). Stopping to avoid overwriting a permanent key."
  echo "Do not rotate or delete these secrets until you have checked the original key backup."
  exit 1
fi
root="$(git rev-parse --show-toplevel)"
cd "$root"
backup="$root/.pocket-owner-backup"
exclude="$(git rev-parse --git-path info/exclude)"
mkdir -p "$(dirname "$exclude")"
touch "$exclude"
grep -Fxq '/.pocket-owner-backup/' "$exclude" || printf '\n/.pocket-owner-backup/\n' >> "$exclude"
mkdir -p "$backup"
chmod 700 "$backup"
key="$backup/pocket-owner.p12"
if git ls-files -- "$backup" | grep -q .; then echo "Backup directory contains tracked files. Stop."; exit 1; fi
git check-ignore -q "$key" || { echo "Backup path is not ignored. Stop."; exit 1; }
alias="pocketowner"
read -rsp "Choose a strong signing password (at least 16 characters): " POCKET_PASSWORD
echo
read -rsp "Repeat signing password: " confirmation
echo
[[ "$POCKET_PASSWORD" == "$confirmation" && ${#POCKET_PASSWORD} -ge 16 ]] || { echo "Passwords do not match or are too short."; exit 1; }
unset confirmation
export POCKET_PASSWORD
trap 'unset POCKET_PASSWORD' EXIT
if [[ ! -f "$key" ]]; then
  keytool -genkeypair -storetype PKCS12 -keystore "$key" -storepass:env POCKET_PASSWORD -keypass:env POCKET_PASSWORD -alias "$alias" -keyalg RSA -keysize 3072 -validity 10000 -dname "CN=Pocket Studio Owner" -noprompt
fi
chmod 600 "$key"
fingerprint="$(keytool -exportcert -storetype PKCS12 -keystore "$key" -storepass:env POCKET_PASSWORD -alias "$alias" | sha256sum | cut -d' ' -f1)"
[[ "$fingerprint" =~ ^[0-9a-f]{64}$ ]]
printf '%s\n' "$fingerprint" > "$backup/certificate-sha256.txt"
echo
echo "Encrypted key backup: .pocket-owner-backup/pocket-owner.p12"
echo "Download this file to a safe location now, and keep its password separately."
echo "Do not commit or share the private key."
read -rp "Type BACKED-UP after saving the encrypted key outside this Codespace: " confirm
[[ "$confirm" == "BACKED-UP" ]] || { echo "No secrets uploaded. Run this script again with the same password and key."; exit 1; }
printf '%s' "$alias" | gh secret set POCKET_KEY_ALIAS --repo "$repo"
printf '%s' "$fingerprint" | gh secret set POCKET_SIGNER_SHA256 --repo "$repo"
printf '%s' "$POCKET_PASSWORD" | gh secret set POCKET_KEYSTORE_PASSWORD --repo "$repo"
base64 -w 0 "$key" | gh secret set POCKET_KEYSTORE_B64 --repo "$repo"
gh secret list --repo "$repo" --json name --jq '.[].name' | grep '^POCKET_'
echo "Permanent signing secrets configured. Certificate SHA256: $fingerprint"
echo "Keep your encrypted key backup and password permanently. Run Pocket Studio V1 workflow next."
