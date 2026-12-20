.PHONY: build debug release test run clean

build: release

release:
	@./scripts/build-app.sh release

debug:
	@./scripts/build-app.sh debug

test:
	@cd rust && cargo test

run: debug
	@open build/Folio.app

clean:
	@rm -rf build rust/target swift/.build swift/Sources/FolioCoreFFI swift/Sources/Folio/Bindings
