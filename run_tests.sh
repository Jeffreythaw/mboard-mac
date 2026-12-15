#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
./scripts/check-naming.sh
B=MBoard
CORE=($B/Core/TypingOptions.swift $B/Core/AccentRole.swift $B/Core/RewriteActivity.swift $B/Core/KeyboardIconAnimation.swift $B/Core/AIKeyPool.swift $B/Core/BurmeseComposition.swift $B/Core/Completions.swift $B/Core/KeyboardLayout.swift $B/Core/LearnedWords.swift $B/Core/PrivateFiles.swift $B/Core/TextReplacements.swift $B/Core/ArithmeticSuggestion.swift $B/Core/RewriteMasking.swift $B/Core/RewriteSecretGuard.swift $B/Core/RewritePrompt.swift $B/Core/RewriteConfig.swift $B/Core/RewriteResponse.swift $B/Core/AutoGrammar.swift $B/Core/LocalEditCheck.swift $B/Core/LocalWritingAction.swift $B/Core/EnglishAutocorrect.swift)
mkdir -p build/tests
# Foundation-only rewrite suite (runs on Linux CI agents without AppKit)
swiftc $B/Core/AccentRole.swift $B/Core/RewriteActivity.swift $B/Core/KeyboardIconAnimation.swift $B/Core/AIKeyPool.swift $B/Core/RewriteMasking.swift $B/Core/RewriteSecretGuard.swift $B/Core/RewritePrompt.swift $B/Core/RewriteConfig.swift $B/Core/RewriteResponse.swift Tests/RewriteTests.swift -o build/tests/rewrite
./build/tests/rewrite
# Foundation-only Auto Grammar suite (opt-in sentence correction; no network)
swiftc $B/Core/AccentRole.swift $B/Core/RewriteActivity.swift $B/Core/KeyboardIconAnimation.swift $B/Core/AIKeyPool.swift $B/Core/RewriteMasking.swift $B/Core/RewriteSecretGuard.swift $B/Core/RewritePrompt.swift $B/Core/RewriteConfig.swift $B/Core/RewriteResponse.swift $B/Core/AutoGrammar.swift $B/Core/LocalEditCheck.swift $B/Core/LocalWritingAction.swift Tests/AutoGrammarTests.swift -o build/tests/autogrammar
./build/tests/autogrammar
# Remaining suites need macOS frameworks (Carbon / AppKit) or Core types that pull KeyboardLayout/CGFloat
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Skipping AppKit/Carbon/arithmetic suites on $(uname -s) — rewrite + auto-grammar suites passed"
  exit 0
fi
swiftc -framework Carbon $B/PyidaungsuKeyMap.swift $CORE Tests/TypingTests.swift -o build/tests/typing
swiftc -framework AppKit -framework CryptoKit $B/SmartSuggester.swift $B/AISuggester.swift $B/AIUserLearner.swift $B/UpdateChecker.swift $CORE Tests/SuggestionTests.swift -o build/tests/suggest
swiftc -framework AppKit $B/SmartSuggester.swift $B/AISuggester.swift $B/AIUserLearner.swift $CORE Tests/LearningTests.swift -o build/tests/learning
swiftc $CORE Tests/ArithmeticSuggestionTests.swift -o build/tests/arithmetic
swiftc $CORE Tests/EnglishAutocorrectTests.swift -o build/tests/autocorrect
# BurmeseWords.txt is loaded from Bundle.main, which for a bare tool is the binary folder
cp $B/Resources/BurmeseWords.txt $B/Resources/BurmeseWordFreq.txt build/tests/
./build/tests/typing
./build/tests/suggest
./build/tests/learning
./build/tests/arithmetic
./build/tests/autocorrect
swiftc $B/Core/PopupPlacement.swift Tests/PopupPlacementTests.swift -o build/tests/placement
./build/tests/placement
swiftc $B/Core/LocalEditCheck.swift $B/Core/LocalWritingAction.swift Tests/LocalEditCheckTests.swift -o build/tests/editcheck
./build/tests/editcheck
swiftc $B/Core/LocalEditCheck.swift $B/Core/LocalWritingAction.swift Tests/LocalWritingActionTests.swift -o build/tests/writingactions
./build/tests/writingactions
swiftc $B/Core/PrivateFiles.swift Tests/PrivateFilesTests.swift -o build/tests/privatefiles
./build/tests/privatefiles
