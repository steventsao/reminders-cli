PREFIX ?= $(HOME)/.local
BIN := .build/release/reminders

.PHONY: build install uninstall clean universal package release

build:
	swift build -c release

universal:
	swift build -c release --arch arm64 --arch x86_64

# make release VERSION=1.1.0 — bumps version, tags, and creates a GitHub release
release: universal
	@test "$(VERSION)" || (echo "usage: make release VERSION=x.y.z" && exit 1)
	sed -i '' 's/static let version = "[^"]*"/static let version = "$(VERSION)"/' Sources/reminders/Commands.swift
	swift build -c release --arch arm64 --arch x86_64
	tar -czf /tmp/reminders-darwin-universal.tar.gz -C .build/apple/Products/Release reminders
	git add Sources/reminders/Commands.swift
	git commit -m "Bump version to $(VERSION)"
	git tag -a v$(VERSION) -m "v$(VERSION)"
	git push origin main v$(VERSION)
	gh release create v$(VERSION) /tmp/reminders-darwin-universal.tar.gz --title "v$(VERSION)" --generate-notes
	@shasum -a 256 /tmp/reminders-darwin-universal.tar.gz

install: build
	mkdir -p $(PREFIX)/bin
	cp $(BIN) $(PREFIX)/bin/reminders
	@echo "installed to $(PREFIX)/bin/reminders"

uninstall:
	rm -f $(PREFIX)/bin/reminders

clean:
	swift package clean
