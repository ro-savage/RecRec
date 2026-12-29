#!/bin/bash
# Inspect the complete Git index. Never print file contents, paths or credential values.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
umask 077
tmp="$(mktemp -d "${TMPDIR:-/tmp}/recrec-public.XXXXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT

# Use project exclusions even for files forcibly staged with git add -f.
git ls-files -ci -z --exclude-from=.gitignore > "$tmp/blocked"
if [[ -s "$tmp/blocked" ]]; then
    echo 'Blocked ignored file in the index. Review git ls-files -ci --exclude-from=.gitignore locally.' >&2
    exit 1
fi

# Extract exact staged blobs without running smudge filters or following symlinks.
mkdir "$tmp/snapshot"
git ls-files --stage -z > "$tmp/index"
while IFS= read -r -d '' entry; do
    IFS=' ' read -r mode oid stage <<< "${entry%%$'\t'*}"
    if [[ "$stage" != 0 || ( "$mode" != 100644 && "$mode" != 100755 ) ]]; then
        echo 'Resolve unmerged, symlink or submodule entries before publishing.' >&2
        exit 1
    fi
    file="$tmp/snapshot/${entry#*$'\t'}"
    mkdir -p "${file%/*}"
    git cat-file blob "$oid" > "$file"
done < "$tmp/index"

# Catch known token formats and credential assignments even without Gitleaks.
patterns='AIza[[:alnum:]_-]{32,}|GOCSPX-[[:alnum:]_-]{12,}|ya29[.][[:alnum:]_.-]{12,}|1//[[:alnum:]_-]{20,}'
patterns+='|[0-9]{5,}[-[:alnum:]_.]*[.]apps[.]googleusercontent[.]com|-----BEGIN [A-Z0-9 ]*(PRIVATE KEY|CERTIFICATE)-----'
patterns+='|gh[pousr]_[[:alnum:]_]{20,}|github_pat_[[:alnum:]_]{20,}|(AKIA|ASIA)[A-Z0-9]{16}|(hf_|sk-|xox[bopars]-)[[:alnum:]-]{15,}'
patterns+='|(api[_-]?key|client[_-]?secret|token|password|passwd|secret)["'\'']?[[:space:]]*[=:][[:space:]]*["'\''][[:alnum:]_.+/-]{12,}'
if grep -irEq -e "$patterns" "$tmp/snapshot"; then
    echo 'Potential credential detected in staged content. Publication blocked.' >&2
    exit 1
else
    [[ $? == 1 ]] || exit 1
fi

scanner="$(command -v gitleaks || true)"
if [[ -z "$scanner" && -x .build/secret-scan/gitleaks ]]; then
    scanner="$PWD/.build/secret-scan/gitleaks"
fi
if [[ -n "$scanner" ]]; then
    if ! "$scanner" dir --no-banner --redact --ignore-gitleaks-allow "$tmp/snapshot" >/dev/null 2>&1; then
        echo 'Gitleaks found a possible secret or could not finish. Publication blocked.' >&2
        exit 1
    fi
    echo 'Gitleaks passed.'
else
    echo 'Gitleaks unavailable. Only built-in checks ran.' >&2
fi
echo 'Staged paths and credential patterns passed.'
