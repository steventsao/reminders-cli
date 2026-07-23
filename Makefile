PREFIX ?= $(HOME)/.local
BIN := .build/release/reminders

.PHONY: build install uninstall clean

build:
	swift build -c release

install: build
	mkdir -p $(PREFIX)/bin
	cp $(BIN) $(PREFIX)/bin/reminders
	@echo "installed to $(PREFIX)/bin/reminders"

uninstall:
	rm -f $(PREFIX)/bin/reminders

clean:
	swift package clean
