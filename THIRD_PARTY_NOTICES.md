# Third-party notices

MBoard for macOS is MIT licensed (see [LICENSE](LICENSE)). It includes or downloads the following components.

## Shipped in MBoard.app

| Component | Use | License | Notice |
|---|---|---|---|
| Original MBoard core (see [LICENSE](LICENSE) for the author and source) | Burmese composition, completion and dictionary engine; native translator code (commit 9bb47192) | MIT | [LICENSE](LICENSE), [tools/local-translation/upstream-mboard-license.txt](tools/local-translation/upstream-mboard-license.txt) |
| ICU Burmese word-break dictionary | Burmese word list | Unicode / ICU license | [MBoard/Resources/BurmeseWords-LICENSE.txt](MBoard/Resources/BurmeseWords-LICENSE.txt) |
| [myWord](https://github.com/ye-kyaw-thu/myWord) by Ye Kyaw Thu | Burmese word frequencies | MIT | [MBoard/Resources/BurmeseWordFreq-LICENSE.txt](MBoard/Resources/BurmeseWordFreq-LICENSE.txt) |
| Masterpiece Yay Chan Zin font | Suggestion bar font | See the font's own terms; no licence file is included in this repository yet | `MBoard/Resources/MasterpieceYayChanZin.ttf` |
| [SentencePiece](https://github.com/google/sentencepiece) v0.2.0 (tarball SHA-256 pinned) | Tokenizer in `mboard-local-translator` | Apache 2.0 | [tools/local-translation/sentencepiece-LICENSE.txt](tools/local-translation/sentencepiece-LICENSE.txt) |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) v1.1.1 (tarball SHA-256 pinned) | `mboard-local-rewriter` | MIT, © The ggml authors | [tools/local-rewrite/llama.cpp-LICENSE.txt](tools/local-rewrite/llama.cpp-LICENSE.txt) |
| [nlohmann/json](https://github.com/nlohmann/json) (vendored by llama.cpp) | JSON handling in `mboard-local-rewriter` | MIT | [tools/local-rewrite/nlohmann-json-LICENSE.txt](tools/local-rewrite/nlohmann-json-LICENSE.txt) |

## Downloaded on request (not in the app or this repository)

| Model | Use | License | Pinned source |
|---|---|---|---|
| [MyanmarTranslator-210M-Pro](https://huggingface.co/freococo/MyanmarTranslator-210M-Pro) | Local Translate (424 MB) | Apache 2.0 | revision `a54829110fb5e663fadd427c13270fde8636060c`, files checked by SHA-256 |
| [Qwen3-4B-Instruct-2507 GGUF Q4_K_M](https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF) (Qwen3 © Alibaba Cloud, GGUF by Unsloth) | AI Writing panel (2.5 GB) | Apache 2.0 | revision `a06e946bb6b655725eafa393f4a9745d460374c9`, SHA-256 `3605803b…e597` |

MBoard → Local Models → **Local Model Licences…** shows the same summary in the app.

Ollama is not bundled. MBoard only connects to an Ollama server that you already run on this Mac.
