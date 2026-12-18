APP := dist/VirtualCanvas.app
CONTENTS := $(APP)/Contents

.PHONY: app run test bench
app:
	swift build -c release --product VirtualCanvas
	mkdir -p $(CONTENTS)/MacOS
	cp Resources/Info.plist $(CONTENTS)/
	cp "$$(swift build -c release --show-bin-path)/VirtualCanvas" $(CONTENTS)/MacOS/
	codesign --force --sign - $(APP)
run: app
	open $(APP)
test:
	swift test
bench:
	swift run -c release PenBench
