SHELL := /bin/bash
.PHONY: all build dmg install icon test bench run clean

all: build

## Build dist/DiskLens.app (ad-hoc signed)
build:
	./scripts/build_app.sh

## Build and create dist/DiskLens-1.0.0.dmg
dmg:
	./scripts/build_app.sh --dmg

## Build and install to /Applications
install:
	./scripts/build_app.sh --install

## Regenerate Resources/icon-1024.png and Resources/AppIcon.icns
icon:
	./scripts/make_icon.sh

## Run the engine + kit test suite
test:
	./scripts/test_kit.sh

## Run tests followed by real-world benchmarks (home directory and /)
bench:
	./scripts/test_kit.sh --bench --bench-root /

## Build and launch the app from dist/
run: build
	open dist/DiskLens.app

## Remove build outputs (keeps source and Resources)
clean:
	rm -rf .build dist
