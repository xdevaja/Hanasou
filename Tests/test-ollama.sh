#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -module-cache-path .build/modules-dev Sources/Hanasou/InterfaceLanguage.swift Sources/Hanasou/OllamaLibrary.swift Tests/OllamaTest.swift -o .build/ollama-test
python3 Tests/ollama_fixture.py
