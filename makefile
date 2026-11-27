NAME := Ksign
PLATFORM := iphoneos
SCHEMES := Ksign
TMP := $(TMPDIR)/$(NAME)
STAGE := $(TMP)/stage
APP := $(TMP)/Build/Products/Release-$(PLATFORM)
APP_ENTITLEMENTS := Ksign/Supporting\ Files/Feather.entitlements
SHARE_ENTITLEMENTS := ShareExtension/ShareExtension.entitlements

.PHONY: all clean $(SCHEMES)

all: $(SCHEMES)

clean:
	rm -rf "$(TMP)"
	rm -rf packages
	rm -rf Payload

deps:
	rm -rf deps || true
	mkdir -p deps
	curl -L -o deps/server.crt https://backloop.dev/backloop.dev-cert.crt || true
	curl -L -o deps/server.key1 https://backloop.dev/backloop.dev-key.part1.pem || true
	curl -L -o deps/server.key2 https://backloop.dev/backloop.dev-key.part2.pem || true
	cat deps/server.key1 deps/server.key2 > deps/server.pem 2>/dev/null || true
	rm -f deps/server.key1 deps/server.key2
	echo "*.backloop.dev" > deps/commonName.txt

$(SCHEMES): deps
	xcodebuild \
	    -project Ksign.xcodeproj \
	    -scheme "$@" \
	    -configuration Release \
	    -arch arm64 \
	    -sdk $(PLATFORM) \
	    -derivedDataPath $(TMP) \
	    -skipPackagePluginValidation \
	    CODE_SIGNING_ALLOWED=NO \
	    ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES=NO

	rm -rf Payload
	rm -rf "$(STAGE)/"
	mkdir -p "$(STAGE)/Payload"

	cp -R "$(APP)/$@.app" "$(STAGE)/Payload/$@.app"

	chmod -R 0755 "$(STAGE)/Payload/$@.app"
	cp deps/* "$(STAGE)/Payload/$@.app/" || true

	# 由内向外 ad-hoc 签名，保留 App Group（侧载工具靠签名里的 entitlement 注册分组）
	find "$(STAGE)/Payload/$@.app" -depth \( -name '*.framework' -o -name '*.dylib' \) -print0 \
	  | xargs -0 -I{} codesign --force --sign - --timestamp=none "{}" || true

	@if [ -d "$(STAGE)/Payload/$@.app/PlugIns/ShareExtension.appex" ]; then \
		codesign --force --sign - --timestamp=none \
		  --entitlements $(SHARE_ENTITLEMENTS) \
		  "$(STAGE)/Payload/$@.app/PlugIns/ShareExtension.appex"; \
	fi

	codesign --force --sign - --timestamp=none \
	  --entitlements $(APP_ENTITLEMENTS) \
	  "$(STAGE)/Payload/$@.app"

	# 保留 ad-hoc 签名：侧载工具从中读取 App Group 等 entitlement
	ln -sf "$(STAGE)/Payload" Payload

	mkdir -p packages
	find "$(STAGE)/Payload/$@.app" -name '.DS_Store' -delete 2>/dev/null || true
	find "$(STAGE)/Payload/$@.app" -name '__MACOSX' -type d -exec rm -rf {} + 2>/dev/null || true
	zip -r9 -X "packages/$@.ipa" Payload
