#!/bin/sh
# The single check entrypoint used locally and by CI: strict build, full test
# suite with the coverage gate, smoke verification with exported snapshots,
# and the repository safety audit. Fails on the first broken step.
set -eu

export PERCHHA_TLS_DEBUG=1

swift run pearchha-xcode-doctor --json --strict
swift test --disable-swift-testing --enable-xctest list

swift build -Xswiftc -warnings-as-errors
oauth_environment=$(mktemp "${TMPDIR:-/tmp}/pearchha-oauth.XXXXXX")
oauth_site=$(mktemp "${TMPDIR:-/tmp}/pearchha-oauth-site.XXXXXX")
trap 'rm -f "${oauth_environment}" "${oauth_site}"' 0 HUP INT TERM
sh scripts/write-oauth-environment.sh docs/Page/_data/oauth.yml "${oauth_environment}"
swift run pearchha-package-app --write-oauth-site "${oauth_site}" --oauth-env "${oauth_environment}" --replace
swift run pearchha-package-app --verify-oauth-site "${oauth_site}" --oauth-env "${oauth_environment}"
grep -F 'site.data.oauth.oauth_client_id' docs/Page/_layouts/default.html >/dev/null
grep -F 'site.data.oauth.oauth_redirect_uri' docs/Page/_layouts/default.html >/dev/null
# Keep test progress unbuffered so a hung test is identifiable in CI.
script -q -e /dev/null swift test --disable-swift-testing --enable-xctest -Xswiftc -warnings-as-errors --enable-code-coverage
coverage_path="$(swift test --disable-swift-testing --enable-xctest --enable-code-coverage --show-codecov-path)"
coverage_directory="$(dirname "$coverage_path")"
# SwiftPM may export only the last XCTest bundle. Export all bundles against
# the merged profile so the gate includes every tested production target.
set --
for test_binary in "$coverage_directory"/../*.xctest/Contents/MacOS/*; do
    if test -f "$test_binary"; then
        set -- "$@" -object "$test_binary"
    fi
done
if [ "$#" -eq 0 ]; then
    printf 'No XCTest binaries found beside %s\n' "$coverage_directory" >&2
    exit 1
fi
xcrun llvm-cov export -instr-profile "$coverage_directory/default.profdata" "$@" > .build/pearchha-codecov.json
# Keep the client regression floor at 90% while the push to 95% continues.
swift run pearchha-coverage-check \
    --coverage-json .build/pearchha-codecov.json \
    --line-target PearchHACore=95 \
    --line-target PearchHAClient=90 \
    --branch-target PearchHACore=90
PEARCHHA_SMOKE_SNAPSHOT_DIR=.build/pearchha-snapshots swift run pearchha-smoke
swift run pearchha-repo-audit
