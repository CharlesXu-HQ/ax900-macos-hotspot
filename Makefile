CC = xcrun clang
CFLAGS = -Wall -Wextra -Werror -fobjc-arc -mmacosx-version-min=26.0
FRAMEWORKS = -framework Foundation -framework IOKit -framework IOUSBHost

.PHONY: all test
all: build/ax900-probe

build/ax900-probe: src/probe.m
	mkdir -p build
	$(CC) $(CFLAGS) $(FRAMEWORKS) $< -o $@

test: build/ax900-probe
	./build/ax900-probe --self-test
	/usr/bin/python3 -m unittest discover -s vm -p 'test_*.py'
	for script in vm/*.sh; do bash -n "$$script" || exit; done
