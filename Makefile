.PHONY: build test run check package

build:
	swift build --product PearchHA

test:
	swift test --disable-swift-testing --enable-xctest

run:
	swift run PearchHA

check:
	sh scripts/check.sh

package:
	MACOS_SIGNING_IDENTITY=- MACOS_NOTARY_PROFILE= MACOS_UPDATE_PRIVATE_KEY= MACOS_UPDATE_PUBLIC_KEY= \
		sh scripts/package.sh "$$(date -u +%Y.%m.%d | sed 's/\.0/./g')"
