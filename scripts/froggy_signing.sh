#!/usr/bin/env bash
# Each runner starts clean. Keep only encrypted PKCS12 material on a separate
# orphan branch. Never recreate the signer after the initial Froggy migration.
set -euo pipefail
umask 077
readonly key_ref=refs/heads/froggy-signing
readonly key_file=froggy-release.p12.gpg
readonly alias_name=froggy

fail() { printf '::error::%s\n' "$*" >&2; exit 1; }

check_password() {
  [[ -n "${FROGGY_SIGNING_PASSWORD:-}" ]] || fail 'Set the FROGGY_SIGNING_PASSWORD repository secret. Refusing to publish a temporary signer.'
  [[ ${#FROGGY_SIGNING_PASSWORD} -ge 32 ]] || fail 'Use a new random signing password of 40 or more characters.'
  [[ "$FROGGY_SIGNING_PASSWORD" != *$'\n'* && "$FROGGY_SIGNING_PASSWORD" != *$'\r'* ]] || fail 'The signing secret must be one line.'
}

decrypt_key() {
  printf '%s\n' "$FROGGY_SIGNING_PASSWORD" | gpg --quiet --batch --yes \
    --pinentry-mode loopback --no-symkey-cache --passphrase-fd 0 \
    --output "$work/release.p12" --decrypt "$work/$key_file" ||
    fail 'Cannot open the saved signing key. Restore the original secret instead of replacing the key.'
}

fingerprint() {
  keytool -exportcert -keystore "$work/release.p12" -storetype PKCS12 \
    -storepass:env FROGGY_SIGNING_PASSWORD -alias "$alias_name" | sha256sum | cut -d' ' -f1
}

load_key() {
  local version="$1" previous="$2" existing tree commit
  existing=$(git ls-remote --refs origin "$key_ref") || fail 'Could not check for an existing signing identity.'
  if [[ -n "$existing" ]]; then
    git fetch --no-tags --depth=1 origin "$key_ref"
    git show "FETCH_HEAD:$key_file" > "$work/$key_file"
    git show FETCH_HEAD:certificate.sha256 > "$work/certificate.sha256"
    decrypt_key
  else
    [[ "$version" == 5.5.9 && "$previous" == v5.5.8 ]] ||
      fail 'No Froggy signing backup was found. Restore the signing branch before releasing.'
    keytool -genkeypair -keystore "$work/release.p12" -storetype PKCS12 \
      -storepass:env FROGGY_SIGNING_PASSWORD -keypass:env FROGGY_SIGNING_PASSWORD \
      -alias "$alias_name" -keyalg RSA -keysize 3072 -sigalg SHA256withRSA \
      -validity 15000 -dname 'CN=Froggy, O=SuperAMAN' -noprompt
    fingerprint > "$work/certificate.sha256"
    printf '%s\n' "$FROGGY_SIGNING_PASSWORD" | gpg --quiet --batch --yes \
      --pinentry-mode loopback --no-symkey-cache --passphrase-fd 0 \
      --symmetric --cipher-algo AES256 --s2k-mode 3 --s2k-digest-algo SHA512 \
      --s2k-count 65011712 --output "$work/$key_file" "$work/release.p12"
    rm -f "$work/release.p12"
    decrypt_key
    [[ "$(fingerprint)" == "$(cat "$work/certificate.sha256")" ]] || fail 'Signing backup round-trip failed.'
    # Push exactly these two objects, with no working tree or job inputs.
    tree=$(
      for file in "$key_file" certificate.sha256; do
        printf '100644 blob %s\t%s\n' "$(git hash-object -w "$work/$file")" "$file"
      done | git mktree
    )
    commit=$(git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
      commit-tree "$tree" -m 'Preserve the encrypted Froggy signing identity')
    git push origin "$commit:$key_ref" || fail 'Signing backup was not saved. Nothing was published.'
  fi
  local expected actual
  expected=$(cat "$work/certificate.sha256")
  actual=$(fingerprint)
  [[ "$expected" =~ ^[0-9a-f]{64}$ && "$actual" == "$expected" ]] || fail 'The saved signing certificate changed.'
  printf 'Verified persistent certificate SHA-256: %s\n' "$actual"
}

sign_file() {
  "$tools/apksigner" sign --ks "$work/release.p12" --ks-type PKCS12 \
    --ks-key-alias "$alias_name" --ks-pass env:FROGGY_SIGNING_PASSWORD \
    --key-pass env:FROGGY_SIGNING_PASSWORD --v4-signing-enabled false \
    --out "$2" "$1"
}

verify_signer() {
  "$tools/apksigner" verify --verbose --print-certs "$1" > "$2"
  grep -Fxq 'Number of signers: 1' "$2" || fail 'Expected a single release signer.'
  local actual
  actual=$(awk '/certificate SHA-256 digest:/{print tolower($NF)}' "$2" | sort -u)
  [[ "$actual" == "$(cat "$work/certificate.sha256")" ]] || fail 'Unexpected APK certificate.'
}

main() {
  check_password
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' EXIT
  export GNUPGHOME="$work/gnupg"
  mkdir -m 700 "$GNUPGHOME"
  if [[ "${1:-}" == test-key ]]; then
    # Used only by the local test with a throwaway Git remote.
    load_key "$2" "$3"
    exit 0
  fi
  local version="$1" previous="$2" old_code new_code previous_cert
  local apk="release_out/Froggy-v$version-arm64-v8a.apk"
  tools=$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n 1)
  mkdir -p release_out
  for f in previous.apk candidate.apk; do
    "$tools/aapt" dump badging "$f" > "$work/$f.txt"
    grep -q "^package: name='com.amangamer.froggy' " "$work/$f.txt" || fail 'Wrong package ID.'
  done
  grep -q "^application-label:'Froggy'" "$work/candidate.apk.txt" ||
    grep -q "^application: label='Froggy'" "$work/candidate.apk.txt" || fail 'Wrong app label.'
  if grep -Ei "^application-label[^:]*:.*(mornye|moryne)" "$work/candidate.apk.txt"; then fail 'Old launcher label.'; fi
  grep '^package:' "$work/candidate.apk.txt" | grep -Fq "versionName='$version'" || fail 'Wrong release version.'
  old_code=$(sed -n "s/^package: .*versionCode='\([0-9]*\)'.*/\1/p" "$work/previous.apk.txt")
  new_code=$(sed -n "s/^package: .*versionCode='\([0-9]*\)'.*/\1/p" "$work/candidate.apk.txt")
  [[ "$new_code" =~ ^[0-9]+$ && "$old_code" =~ ^[0-9]+$ && "$new_code" -gt "$old_code" ]] ||
    fail 'Increment the Android version code and release version before publishing.'
  "$tools/apksigner" verify --print-certs previous.apk > "$work/previous-signing.txt"
  previous_cert=$(awk '/certificate SHA-256 digest:/{print tolower($NF)}' "$work/previous-signing.txt" | sort -u)
  load_key "$version" "$previous"
  if [[ "$previous" == v5.5.8 && "$version" == 5.5.9 ]]; then
    [[ "$previous_cert" == 37de6ffbf913d79b415aa169c8d4413a5c0f571e419ebfaf71814500a8326ca8 ]] ||
      fail 'The migration baseline no longer matches the original 5.5.8 APK.'
    # Use a private test copy of the old version to exercise an upgrade.
    # The public 5.5.8 release remains unchanged.
    sign_file previous.apk "$work/baseline.apk"
    verify_signer "$work/baseline.apk" "$work/baseline.txt"
    mv "$work/baseline.apk" upgrade-test.apk
  else
    [[ "$previous_cert" == "$(cat "$work/certificate.sha256")" ]] ||
      fail 'Previous release has a different signer. Refusing an incompatible update.'
    cp previous.apk upgrade-test.apk
  fi
  sign_file candidate.apk "$apk"
  verify_signer "$apk" release_out/SIGNING.txt
  printf 'Package: com.amangamer.froggy\nVersion code: %s\n' "$new_code" >> release_out/SIGNING.txt
  printf 'Verified version code increase: %s to %s\n' "$old_code" "$new_code"
  (cd release_out && sha256sum "Froggy-v$version-arm64-v8a.apk" > SHA256SUMS.txt)
}
main "$@"
