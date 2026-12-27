.PHONY: build test open-app run

build:
	xcodebuild -scheme "Nudge" build SYMROOT=$(PWD)/build \
		CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO

run-app:
	open "./build/Debug/Nudge Dev.app"

test:
	xcodebuild test \
		-project "Nudge.xcodeproj" \
		-scheme "Nudge" \
		-destination "platform=macOS" \
		-only-testing:NudgeTests \
		-enableCodeCoverage NO \
		CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO

run: build run-app
