# Genifer macOS app development recipes

default:
    @just --list

# Generate Genifer.xcodeproj from project.yml via XcodeGen
generate:
    scripts/prepare-local-runtime.sh
    xcodegen generate

# Run GeniferCore unit tests
test:
    swift test --package-path GeniferCore

# Build the macOS app bundle (Debug)
build: generate
    xcodebuild -project Genifer.xcodeproj -scheme GeniferApp -configuration Debug -derivedDataPath build build

# Build and launch the app
run: build
    open build/Build/Products/Debug/Genifer.app

# Remove generated Xcode project and build artifacts
clean:
    rm -rf Genifer.xcodeproj build GeniferCore/.build
