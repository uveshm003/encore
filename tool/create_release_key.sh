#!/bin/bash
# Makes the key that release builds are signed with, and tells Gradle about it.
#
#   tool/create_release_key.sh
#
# Run it once. Android only installs an update signed with the same key as the
# version before, so losing this file or its password means never being able to
# update the app again. Keep a copy of both somewhere other than this computer.
set -euo pipefail

cd "$(dirname "$0")/.."
name=$(basename "$PWD")
folder="${KEYSTORE_DIR:-$HOME/keystores}"
keystore="$folder/$name-release.jks"
properties="android/key.properties"

for file in "$keystore" "$properties"; do
  if [ -e "$file" ]; then
    echo "$file is already there, so nothing was changed." >&2
    exit 1
  fi
done

read -r -p "Your name, as it should appear in the certificate: " owner
read -r -s -p "A password for the key (6 characters or more): " password; echo
read -r -s -p "The same password again: " again; echo
if [ "$password" != "$again" ]; then
  echo "Those were not the same. Nothing was made." >&2
  exit 1
fi
# These would be read as something else by keytool or by a properties file.
if [ -z "$owner" ] || [[ "$owner" == *[,=+\"\\\<\>\;]* ]]; then
  echo "The name is empty or has one of , = + \" \\ < > ; in it. Nothing was made." >&2
  exit 1
fi
if [ "${#password}" -lt 6 ] || LC_ALL=C grep -q '[^!-~]\|\\' <<< "$password"; then
  echo "The password needs 6 or more plain characters, with no spaces, accents or \\. Nothing was made." >&2
  exit 1
fi

# Readable by this user only, from the moment they exist.
umask 077
mkdir -p "$folder"
# By name rather than on the command line, where other programs could see it.
KEY_PASSWORD="$password" keytool -genkeypair -keystore "$keystore" \
  -storetype PKCS12 -alias "$name" -keyalg RSA -keysize 4096 -validity 10000 \
  -dname "CN=$owner" -storepass:env KEY_PASSWORD
printf 'storeFile=%s\nstorePassword=%s\nkeyAlias=%s\nkeyPassword=%s\n' \
  "$keystore" "$password" "$name" "$password" > "$properties"

echo
echo "Made $keystore and $properties."
echo "Now copy the keystore, and save its password, somewhere other than this computer."
