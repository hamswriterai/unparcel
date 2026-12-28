.PHONY: build test package
build:
	./Scripts/build.sh

test:
	./Scripts/test.sh

package: build test
	./Scripts/package.sh
