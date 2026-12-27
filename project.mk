app := nookshot
binary := nookshot
COVERAGE := 80
VERSION ?= $(shell dist/bin/$(binary) --version)

.PHONY: bundle gallery live-build

test: live-build

# Whether the live tests use the program that belongs to their sources.
live-build:
	live/build-test.sh

# Every view in every state as sheets of pictures, drawn without a window.
gallery:
	rm -rf dist/gallery
	mkdir -p dist/gallery
	NOOKSHOT_GALLERY="$(CURDIR)/dist/gallery" swift test --filter Gallery

bundle: contents := .build/bundle/$(app).app/Contents
bundle: build notices
	rm -rf .build/bundle
	mkdir -p "$(contents)/MacOS" "$(contents)/Resources" dist
	cp dist/bin/$(binary) "$(contents)/MacOS/$(binary)"
	cp packaging/Info.plist "$(contents)/Info.plist"
	cp packaging/icon.icns LICENSE NOTICES "$(contents)/Resources/"
	plutil -replace CFBundleShortVersionString -string "$(VERSION)" "$(contents)/Info.plist"
	plutil -replace CFBundleVersion -string "$(VERSION)" "$(contents)/Info.plist"
	plutil -lint "$(contents)/Info.plist"
	codesign --force --options runtime --entitlements packaging/entitlements.plist --sign - ".build/bundle/$(app).app"
	codesign --verify --strict ".build/bundle/$(app).app"
	ln -s /Applications .build/bundle/Applications
	hdiutil create -volname "$(app)" -srcfolder .build/bundle -format ULFO -ov "dist/$(binary)-v$(VERSION)-macos-universal.dmg"
