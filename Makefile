.PHONY: gen build test install render fixtures clean

DERIVED := $(HOME)/Library/Developer/Xcode/DerivedData/LTspiceQuickLook-cli
# Build products stay out of iCloud Drive (its extended attributes break code signing).
SPM := $(HOME)/Library/Developer/LTspiceQuickLook/spm
LTRENDER := $(SPM)/release/ltrender

gen:
	xcodegen generate

build: gen
	xcodebuild -project LTspiceQuickLook.xcodeproj -scheme LTspiceQuickLook -configuration Debug \
		-derivedDataPath "$(DERIVED)" build -quiet

test:
	cd LTspiceKit && swift test --scratch-path "$(SPM)"

install:
	scripts/install.sh

$(LTRENDER): $(shell find LTspiceKit/Sources -name '*.swift')
	cd LTspiceKit && swift build -c release --product ltrender --scratch-path "$(SPM)"

# make render FILE=path/to/file.asc  →  Fixtures/out/<name>.png
render: $(LTRENDER)
	@mkdir -p Fixtures/out
	$(LTRENDER) "$(FILE)" -o "Fixtures/out/$(basename $(notdir $(FILE))).png"

# Renders every calibration fixture to Fixtures/out.
fixtures: $(LTRENDER)
	@mkdir -p Fixtures/out
	@for f in Fixtures/calibration/*.asc; do \
		n=$$(basename "$$f" .asc); $(LTRENDER) "$$f" -o "Fixtures/out/$$n.png"; done

clean:
	rm -rf "$(SPM)" "$(DERIVED)" LTspiceQuickLook.xcodeproj Fixtures/out
