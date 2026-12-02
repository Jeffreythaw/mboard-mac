#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
B=MBoard
CORE=($B/Core/BurmeseComposition.swift $B/Core/Completions.swift $B/Core/KeyboardLayout.swift $B/Core/LearnedWords.swift $B/Core/TextReplacements.swift)
mkdir -p build/tests
swiftc -framework Carbon $B/PyidaungsuKeyMap.swift $CORE Tests/TypingTests.swift -o build/tests/typing
swiftc -framework AppKit -framework CryptoKit $B/SmartSuggester.swift $B/AISuggester.swift $B/AIUserLearner.swift $B/UpdateChecker.swift $CORE Tests/SuggestionTests.swift -o build/tests/suggest
swiftc -framework AppKit $B/SmartSuggester.swift $B/AISuggester.swift $B/AIUserLearner.swift $CORE Tests/LearningTests.swift -o build/tests/learning
# BurmeseWords.txt is loaded from Bundle.main, which for a bare tool is the binary folder
cp $B/Resources/BurmeseWords.txt build/tests/
./build/tests/typing
./build/tests/suggest
./build/tests/learning
