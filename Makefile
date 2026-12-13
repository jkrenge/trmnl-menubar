APP = Menu Bar Viewer for TRMNL.app
BIN = "$(APP)/Contents/MacOS/TRMNL"
BUNDLE_ID = com.jkrenge.trmnl-menubar

# Signing settings live in local.mk (gitignored), so nothing personal is committed. See README.
-include local.mk
SIGN_IDENTITY ?= -

build: icon/AppIcon-1024.png
	rm -rf "$(APP)" build && mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources" build
	swiftc -O -parse-as-library -target arm64-apple-macos14 TRMNL.swift -o build/TRMNL-arm64
	swiftc -O -parse-as-library -target x86_64-apple-macos14 TRMNL.swift -o build/TRMNL-x86_64
	lipo -create build/TRMNL-arm64 build/TRMNL-x86_64 -output $(BIN)
	cp Info.plist "$(APP)/Contents/"
	mkdir -p build/Assets.xcassets/AppIcon.appiconset
	for s in 16 32 128 256 512; do \
		sips -z $$s $$s icon/AppIcon-1024.png --out build/Assets.xcassets/AppIcon.appiconset/$$s.png >/dev/null; \
		sips -z $$((s*2)) $$((s*2)) icon/AppIcon-1024.png --out build/Assets.xcassets/AppIcon.appiconset/$$s@2x.png >/dev/null; \
	done
	cp icon/Contents.json build/Assets.xcassets/AppIcon.appiconset/
	xcrun actool build/Assets.xcassets --compile "$(APP)/Contents/Resources" --platform macosx \
		--minimum-deployment-target 14.0 --app-icon AppIcon --output-partial-info-plist build/icon.plist >/dev/null
	codesign --force --options runtime --entitlements TRMNL.entitlements -s "$(SIGN_IDENTITY)" "$(APP)"

test: build
	$(BIN) --selftest

run: build
	open "$(APP)"

install: build
	rm -rf "/Applications/$(APP)"
	cp -R "$(APP)" /Applications/

# Redrawn only when the drawing script changes.
# Needs rsvg-convert (brew install librsvg); the PNG is committed, so a plain build does not.
icon/AppIcon-1024.png: icon/AppIcon.svg
	rsvg-convert -w 1024 -h 1024 $< -o $@

# Mac App Store package. Needs TEAM_ID, APPSTORE_IDENTITY, INSTALLER_IDENTITY and PROFILE in local.mk.
appstore: build
	@test -n "$(TEAM_ID)" -a -n "$(APPSTORE_IDENTITY)" -a -n "$(INSTALLER_IDENTITY)" -a -f "$(PROFILE)" \
		|| { echo "Set TEAM_ID, APPSTORE_IDENTITY, INSTALLER_IDENTITY and PROFILE in local.mk (see README)"; exit 1; }
	cp "$(PROFILE)" "$(APP)/Contents/embedded.provisionprofile"
	cp TRMNL.entitlements build/appstore.entitlements
	plutil -insert com.apple.application-identifier -string "$(TEAM_ID).$(BUNDLE_ID)" build/appstore.entitlements
	plutil -insert com.apple.developer.team-identifier -string "$(TEAM_ID)" build/appstore.entitlements
	codesign --force --options runtime --entitlements build/appstore.entitlements -s "$(APPSTORE_IDENTITY)" "$(APP)"
	productbuild --component "$(APP)" /Applications --sign "$(INSTALLER_IDENTITY)" build/MenuBarViewerForTRMNL.pkg
	@echo "Upload build/MenuBarViewerForTRMNL.pkg with the Transporter app."

# Developer ID release for GitHub and Homebrew. Needs TEAM_ID in local.mk and your Apple ID in Xcode → Settings → Accounts:
# Xcode signs with Developer ID and notarizes, so no certificate or notarytool login is set up by hand.
VERSION = $(shell plutil -extract CFBundleShortVersionString raw Info.plist)
ZIP = build/MenuBarViewerForTRMNL-$(VERSION).zip
release: build
	@test -n "$(TEAM_ID)" || { echo "Set TEAM_ID in local.mk (see README)"; exit 1; }
	mkdir -p build/TRMNL.xcarchive/Products/Applications
	cp -R "$(APP)" build/TRMNL.xcarchive/Products/Applications/
	plutil -create xml1 build/TRMNL.xcarchive/Info.plist
	plutil -insert ArchiveVersion -integer 2 build/TRMNL.xcarchive/Info.plist
	plutil -insert Name -string TRMNL build/TRMNL.xcarchive/Info.plist
	plutil -insert ApplicationProperties -json '{"ApplicationPath":"Applications/$(APP)","CFBundleIdentifier":"$(BUNDLE_ID)","CFBundleShortVersionString":"$(VERSION)","Team":"$(TEAM_ID)"}' build/TRMNL.xcarchive/Info.plist
	plutil -create xml1 build/developer-id.plist
	plutil -insert method -string developer-id build/developer-id.plist
	plutil -insert destination -string upload build/developer-id.plist
	plutil -insert teamID -string "$(TEAM_ID)" build/developer-id.plist
	xcodebuild -exportArchive -archivePath build/TRMNL.xcarchive -exportOptionsPlist build/developer-id.plist \
		-exportPath build/export -allowProvisioningUpdates
	@echo "Waiting for Apple to notarize (usually a few minutes)..."
	for i in $$(seq 60); do \
		xcodebuild -exportNotarizedApp -archivePath build/TRMNL.xcarchive -exportPath build/notarized >/dev/null 2>&1 && break; \
		sleep 20; \
	done
	spctl --assess --type execute "build/notarized/$(APP)"
	ditto -c -k --keepParent "build/notarized/$(APP)" $(ZIP)
	gh release create v$(VERSION) $(ZIP) --title "$(VERSION)" --generate-notes
	@echo "Update the cask in jkrenge/homebrew-tap: version \"$(VERSION)\", sha256 \"$$(shasum -a 256 $(ZIP) | cut -d' ' -f1)\""

.PHONY: build test run install appstore release
