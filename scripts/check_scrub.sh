#!/usr/bin/env bash
set -euo pipefail

# Lightweight scrub check across all git-tracked (plus untracked non-ignored) repo files
# before publishing to a public remote. Excludes itself from pattern hits.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"

PATTERNS=(
  'BEGIN [A-Z0-9 ]*PRIVATE KEY'
  'ghp_[A-Za-z0-9]{20,}'
  'github_pat_[A-Za-z0-9_]{20,}'
  'AKIA[0-9A-Z]{16}'
  'AIza[0-9A-Za-z_-]{35}'
  'sk-[A-Za-z0-9]{20,}'
  'xox[baprs]-[A-Za-z0-9-]{10,}'
  'Authorization:[[:space:]]*(Bearer|Basic)[[:space:]]+[A-Za-z0-9._~+/-]{12,}'
)

FAILED=0
FILES="$(git ls-files --cached --others --exclude-standard | grep -v '^scripts/check_scrub\.sh$' || true)"

for pat in "${PATTERNS[@]}"; do
  while IFS= read -r file; do
    [[ -f "${file}" ]] || continue
    if grep -nEI -- "${pat}" "${file}" >/dev/null 2>&1; then
      echo "MATCH [${pat}] in ${file}:"
      grep -nEI -- "${pat}" "${file}" | head -n 5
      FAILED=1
    fi
  done <<< "${FILES}"
done

# Token-path literal: enforced in data/ only; documentation may reference the
# placeholder path /opt/antigravity/tokens/<plugin>/access_token.
while IFS= read -r file; do
  [[ -f "${file}" ]] || continue
  case "${file}" in data/*) ;; *) continue;; esac
  if grep -nF -- '/opt/antigravity/tokens/' "${file}" >/dev/null 2>&1; then
    echo "MATCH [/opt/antigravity/tokens/] in ${file}:"
    grep -nF -- '/opt/antigravity/tokens/' "${file}" | head -n 5
    FAILED=1
  fi
done <<< "${FILES}"

if [[ "${FAILED}" -ne 0 ]]; then
  echo "SCRUB CHECK FAILED"
  exit 1
fi

echo "SCRUB CHECK PASSED ($(echo "${FILES}" | wc -l) files scanned)"
