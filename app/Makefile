# The manager app, Fruity Mods.app. A fragment: the top-level Makefile includes it (paths from the repo root).
#   make test-app       the Kit's unit tests (swift test)
#   make app            build/Fruity Mods.app with the platform and mods from build/platform and build/mods when built
#   make test-app-cli   the command line in a temporary home against the built app

APP_BUNDLE := build/Fruity Mods.app

test-app:
	swift test --package-path app

app:
	app/bundle.sh "$(APP_BUNDLE)"

test-app-cli: app
	app/Tests/app_cli.sh "$(APP_BUNDLE)"

.PHONY: test-app app test-app-cli
EXTRA_TESTS += test-app test-app-cli
