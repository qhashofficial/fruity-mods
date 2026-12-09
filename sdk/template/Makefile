# Builds <id>.dylib (the id read from mod.json) next to this Makefile; OUT=<folder> puts it elsewhere, SDK=<folder> is
# the SDK's folder (the one holding include/) when this one was copied out of it.
SDK ?= ..
OUT ?= .
ID := $(shell sed -n 's/^ *"id": *"\([a-z0-9_]*\)".*/\1/p' mod.json)
SRC := $(wildcard *.c)
$(OUT)/$(ID).dylib: $(SRC) mod.json $(SDK)/include/fruitymods.h
	clang -arch arm64 -mmacosx-version-min=13.0 -dynamiclib -fvisibility=hidden -Wall -Werror -I$(SDK)/include -o $@ $(SRC)
