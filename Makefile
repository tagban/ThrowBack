# Builds the protocol core's tests and the command-line test client.
# Works with this Mac's clang and with Apple's gcc on the G5 (Xcode 3.1.4).
#
#   make            build/hlproto_test, build/hlformat_test and build/hlcli
#   make test       run the unit tests

CC      ?= cc
CFLAGS  ?= -O2 -g
CFLAGS  += -std=gnu99 -Wall -Wextra -Wno-unused-parameter -Icore
LDLIBS  += -lpthread

UNAME := $(shell uname -s)
ifeq ($(UNAME),Darwin)
LDLIBS  += -liconv
# The Objective-C client test needs Foundation (macOS only).
OBJC_TEST := build/hlobjc_test
endif

CORE    := core/hlproto.c core/hlconn.c core/hlformat.c
HEADERS := core/hlproto.h core/hlconn.h core/hlformat.h

all: build/hlproto_test build/hlformat_test build/hlcli $(OBJC_TEST)

build:
	mkdir -p build

build/hlproto_test: core/test/hlproto_test.c core/hlproto.c core/hlproto.h | build
	$(CC) $(CFLAGS) -o $@ core/test/hlproto_test.c core/hlproto.c

build/hlformat_test: core/test/hlformat_test.c core/hlformat.c core/hlformat.h core/hlproto.c | build
	$(CC) $(CFLAGS) -o $@ core/test/hlformat_test.c core/hlformat.c core/hlproto.c

build/hlcli: tools/hlcli.c $(CORE) $(HEADERS) | build
	$(CC) $(CFLAGS) -o $@ tools/hlcli.c $(CORE) $(LDLIBS)

build/hlobjc_test: tools/hlobjc_test.m app/HLClient.m app/HLClient.h $(CORE) $(HEADERS) | build
	$(CC) $(CFLAGS:-std=gnu99=) -fobjc-exceptions -Iapp -o $@ tools/hlobjc_test.m app/HLClient.m $(CORE) -framework Foundation

test: build/hlproto_test build/hlformat_test
	./build/hlproto_test
	./build/hlformat_test

clean:
	rm -rf build

.PHONY: all test clean
