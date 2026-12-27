.PHONY: build test run
build:
	./Scripts/build.sh
test:
	./Scripts/test.sh
run: build
	open build/Recall.app
