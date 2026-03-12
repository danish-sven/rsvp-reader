APP = RSVP Reader.app
SRC = rsvp.swift

build: rsvp

rsvp: $(SRC)
	swiftc -o rsvp $(SRC) -framework Cocoa -framework Carbon -O

app: rsvp
	@rm -rf "$(APP)"
	@mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	@cp rsvp "$(APP)/Contents/MacOS/"
	@cp Info.plist "$(APP)/Contents/"
	@cp icon.icns "$(APP)/Contents/Resources/"
	@codesign --force --sign - --identifier com.rsvp.reader "$(APP)"
	@echo "Built $(APP)"

install: app
	@cp -r "$(APP)" /Applications/
	@echo "Installed to /Applications/$(APP)"
	@echo "Open from Spotlight or Applications."

uninstall:
	@rm -rf "/Applications/$(APP)"
	@launchctl bootout gui/$$(id -u) ~/Library/LaunchAgents/com.rsvp.reader.plist 2>/dev/null || true
	@rm -f ~/Library/LaunchAgents/com.rsvp.reader.plist
	@echo "Uninstalled."

autostart: install
	@mkdir -p ~/Library/LaunchAgents
	@printf '%s\n' \
		'<?xml version="1.0" encoding="UTF-8"?>' \
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
		'<plist version="1.0">' \
		'<dict>' \
		'    <key>Label</key>' \
		'    <string>com.rsvp.reader</string>' \
		'    <key>ProgramArguments</key>' \
		'    <array><string>/Applications/RSVP Reader.app/Contents/MacOS/rsvp</string></array>' \
		'    <key>RunAtLoad</key>' \
		'    <true/>' \
		'    <key>KeepAlive</key>' \
		'    <false/>' \
		'</dict>' \
		'</plist>' > ~/Library/LaunchAgents/com.rsvp.reader.plist
	@launchctl bootstrap gui/$$(id -u) ~/Library/LaunchAgents/com.rsvp.reader.plist 2>/dev/null || true
	@echo "RSVP Reader will start on login."

clean:
	@rm -f rsvp
	@rm -rf "$(APP)"

.PHONY: build app install uninstall autostart clean
