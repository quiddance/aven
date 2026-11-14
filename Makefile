.DEFAULT_GOAL := help
PLATFORM ?= macos

.PHONY: help build setup-style lint format-check check-style format fix test-style

help:
	@echo 'make build PLATFORM=macos|ios|ios-simulator  Build Aven for an Apple destination (default macos)'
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
