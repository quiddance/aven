.DEFAULT_GOAL := help

PLATFORM ?= macos

.PHONY: help build setup-style lint format-check check-style format fix test-style linux-build linux-run macos-build macos-run windows-run run-windows

help:
	@echo "make build-test [SUITE=sync]      Run a disposable test session"
	@echo "make build-status|build-audit     Inspect sessions or inventory compiler outputs"
	@echo "make chromium-pin                Print the effective local Chromium lock as JSON"
	@echo "make chromium-check              Compare the Chromium pin with Aven and upstream Stable"
	@echo "make build-clean                  Reconcile the recorded idle test session"
	@echo 'make build PLATFORM=macos|ios|ios-simulator  Build Aven for an Apple destination (default macos)'
	@echo 'make linux-build                  Build and relaunch the persistent Linux VM preview'
	@echo 'make linux-run                    Launch the latest built Linux VM preview'
	@echo 'make macos-build                  Build and relaunch the local Mac browser'
	@echo 'make macos-run                    Open the latest Mac build (no browser rebuild)'
	@echo 'make windows-run                  Open or activate installed Aven in Windows'
	@echo 'make setup-style                  Install development style tools'
	@echo 'make lint [FILES="path ..."]       Check Swift and Python lint rules'
	@echo 'make format-check [FILES="..."]    Check formatting without writing'
	@echo 'make check-style [FILES="..."]     Run both read-only checks'
	@echo 'make format FILES="path ..."       Format only the selected files'
	@echo 'make fix FILES="path ..."          Apply safe fixes, format, then lint'
	@echo 'make test-style                   Test the style command runner'

build:
ifeq ($(PLATFORM),macos)
	python3 tools/engine.py build
else ifeq ($(PLATFORM),ios)
	xcodegen generate --spec platforms/ios/project.yml
	xcodebuild -project platforms/ios/Aven.xcodeproj -scheme Aven -destination 'generic/platform=iOS' -derivedDataPath .build/apple CODE_SIGNING_ALLOWED=NO build
else ifeq ($(PLATFORM),ios-simulator)
	xcodegen generate --spec platforms/ios/project.yml
	xcodebuild -project platforms/ios/Aven.xcodeproj -scheme Aven -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/apple CODE_SIGNING_ALLOWED=NO build
else
	$(error Set PLATFORM to macos, ios, or ios-simulator)
endif

setup-style:
	HOMEBREW_NO_AUTO_UPDATE=1 brew bundle install --file=Brewfile --no-upgrade

lint format-check format fix:
	python3 tools/style.py $@ $(FILES)

check-style:
	python3 tools/style.py check $(FILES)

test-style:
	python3 -m unittest discover -s tools/tests -p test_style.py -v

linux-run:
	python3 tools/linux_run.py

linux-build:
	python3 tools/linux_run.py --build

macos-build:
	python3 tools/macos_run.py --build

macos-run:
	python3 tools/macos_run.py

windows-run:
	python3 tools/windows_run.py

run-windows: windows-run

.PHONY: chromium-check chromium-pin
chromium-pin:
	@python3 tools/chromium_host.py --pin

chromium-check:
	python3 tools/chromium_host.py

.PHONY: build-status build-test build-clean build-audit
build-status build-clean build-audit:
	python3 tools/build_sessions.py $(@:build-%=%)

export SUITE ?= sync
build-test:
	python3 tools/build_sessions.py test --suite "$$SUITE"
