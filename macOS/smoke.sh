#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build
swiftc Nodes.swift TestNodes.swift -o build/tests
build/tests
