#!/usr/bin/env bash
# Verify backup recovery across clean runner checkouts without any real secrets.
set -euo pipefail
script="$(cd "$(dirname "$0")" && pwd)/froggy_signing.sh"
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT
cd "$sandbox"
git init -q --bare remote.git
export FROGGY_SIGNING_PASSWORD
FROGGY_SIGNING_PASSWORD=$(openssl rand -hex 24)
for runner in first second; do
  git init -q "$runner"
  git -C "$runner" remote add origin "$sandbox/remote.git"
done
(cd first && bash "$script" test-key 5.5.9 v5.5.8) > first.log
(cd second && bash "$script" test-key 5.5.10 v5.5.9) > second.log
cmp first.log second.log
[[ $(git --git-dir=remote.git ls-tree --name-only froggy-signing) == $'certificate.sha256\nfroggy-release.p12.gpg' ]]
if (cd second && FROGGY_SIGNING_PASSWORD="$(openssl rand -hex 24)" bash "$script" test-key 5.5.10 v5.5.9) &>/dev/null; then exit 1; fi
if (cd second && FROGGY_SIGNING_PASSWORD='' bash "$script" test-key 5.5.10 v5.5.9) &>/dev/null; then exit 1; fi
git init -q --bare empty.git
git -C second remote set-url origin "$sandbox/empty.git"
if (cd second && bash "$script" test-key 5.5.10 v5.5.9) &>/dev/null; then exit 1; fi
echo "PASS: key recovery, certificate continuity and refusal on missing or incorrect credentials"
