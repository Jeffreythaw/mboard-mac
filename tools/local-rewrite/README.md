# Local Rewrite engine

AI Rewrite and Local Grammar pick an offline engine in this order:

1. Apple Intelligence (FoundationModels, macOS 26+, when `SystemLanguageModel.default` is available).
2. `mboard-local-rewriter`: llama.cpp v1.1.1 `llama-completion`, built static with Metal by `build.sh`
   (tarball pinned by SHA-256), shipped in MBoard.app at `Contents/Helpers`. It runs Qwen3-4B-Instruct-2507
   Q4_K_M (Apache 2.0, unsloth GGUF at revision a06e946, 2,497,281,120 bytes, SHA-256 3605803b…e597),
   downloaded from MBoard → Local Models into `~/Library/Application Support/MBoard/LocalModels/qwen3-4b-instruct-2507-q4km`.
   The model runs in a separate process with JSON-schema constrained output, a 120 s timeout and no network.
3. Ollama on 127.0.0.1:11434 with `qwen3:4b-instruct-2507-q4_K_M`, only if it answers.

Every engine's output passes the same fact/qualifier checks before a preview is shown.
For testing, `defaults write com.jeffreythaw.inputmethod.MBoard localRewriteEngine qwen` (or `apple`, `ollama`)
forces one engine; `defaults delete … localRewriteEngine` restores the automatic order.

Licences: llama.cpp (MIT, `llama.cpp-LICENSE.txt`), nlohmann/json (MIT, `nlohmann-json-LICENSE.txt`), Qwen3 (Apache 2.0).
