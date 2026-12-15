// Adapted from MSpeech (MIT). Bound keyboard work and release encoder state per layer.
// Freococo MyanmarTranslator 210M Pro. Native inference based on the author's
// Apache-2.0 model definition. See THIRD_PARTY_NOTICES.md for the pinned release.
#import "EnglishTranslator.h"
#import <Accelerate/Accelerate.h>
#include <sentencepiece_processor.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <stdexcept>
#include <memory>
#include <vector>

namespace {
using Floats = std::vector<float>;
using Weight = const uint16_t *;
constexpr int width = 768, head = 64, inner = 2816, layers = 8, vocab = 65664;
constexpr int burmese = 65536, english = 65537, bos = 1, eos = 2, maxInput = 128, maxOutput = 192;

void require(bool ok) {
    if (!ok) throw std::runtime_error("Invalid translation model. Remove it and download it again.");
}

// Keep weights file-backed, expanding at most a tile at a time instead of
// materializing an additional 844 MB float32 copy on the device.
void expand(Weight source, float *dest, size_t count) {
    for (size_t i = 0; i < count; ++i) {
        uint32_t bits = uint32_t(source[i]) << 16;
        memcpy(dest + i, &bits, sizeof(bits));
    }
}

struct Weights {
    NSData *data;
    NSDictionary *header;
    size_t base;

    explicit Weights(NSString *path) {
        data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:nullptr];
        require(data.length == 421812880);
        uint64_t size;
        memcpy(&size, data.bytes, sizeof(size));
        require(size > 0 && size < 1024 * 1024 && size % 8 == 0);
        base = 8 + size;
        header = [NSJSONSerialization JSONObjectWithData:[data subdataWithRange:NSMakeRange(8, size)]
                                                 options:0 error:nullptr];
        require([header isKindOfClass:NSDictionary.class]);
    }

    Weight get(NSString *name, int rows, int cols = 0) {
        NSDictionary *entry = header[[name stringByAppendingString:@".weight"]];
        require([entry isKindOfClass:NSDictionary.class]);
        NSArray *shape = cols ? @[@(rows), @(cols)] : @[@(rows)];
        NSArray *range = entry[@"data_offsets"];
        require([@"BF16" isEqual:entry[@"dtype"]] && [shape isEqual:entry[@"shape"]] &&
                [range isKindOfClass:NSArray.class] && range.count == 2 &&
                [range[0] isKindOfClass:NSNumber.class] && [range[1] isKindOfClass:NSNumber.class]);
        size_t start = [range[0] unsignedLongLongValue], end = [range[1] unsignedLongLongValue];
        require(start % 2 == 0 && start < end && end <= data.length - base &&
                end - start == 2ULL * rows * std::max(cols, 1));
        return reinterpret_cast<Weight>((const uint8_t *)data.bytes + base + start);
    }
};

struct Attention {
    Weight q, kv, out, qNorm, kNorm;
    Floats keys, values;
};

struct Layer {
    Attention self, cross;
    Weight norm1, norm2, norm3, gateUp, down;

    void load(Weights &w, NSString *prefix, bool decoder) {
        auto get = [&](NSString *suffix, int rows, int cols = 0) {
            return w.get([prefix stringByAppendingString:suffix], rows, cols);
        };
        norm1 = get(@"norm1", width);
        norm2 = get(@"norm2", width);
        gateUp = get(@"mlp.gate_up", 2 * inner, width);
        down = get(@"mlp.down", width, inner);
        self.q = get(@"self_attn.qkv", 3 * width, width);
        self.kv = self.q + width * width;
        self.out = get(@"self_attn.out", width, width);
        self.qNorm = get(@"self_attn.q_norm", head);
        self.kNorm = get(@"self_attn.k_norm", head);
        if (decoder) {
            norm3 = get(@"norm3", width);
            cross.q = get(@"cross_attn.q_proj", width, width);
            cross.kv = get(@"cross_attn.kv_proj", 2 * width, width);
            cross.out = get(@"cross_attn.out", width, width);
            cross.qNorm = get(@"cross_attn.q_norm", head);
            cross.kNorm = get(@"cross_attn.k_norm", head);
        }
    }
};

void normalize(float *x, Weight weight, int n) {
    float sum = cblas_sdot(n, x, 1, x, 1);
    float scale = 1.f / std::sqrt(sum / n + 1e-6f);
    float factors[width];
    expand(weight, factors, n);
    for (int i = 0; i < n; ++i) x[i] *= scale * factors[i];
}

Floats normalized(Floats x, Weight w) {
    for (size_t i = 0; i < x.size(); i += width) normalize(x.data() + i, w, width);
    return x;
}

void prepareHeads(Floats &x, Weight norm, int position, bool rotary) {
    for (size_t i = 0; i < x.size(); i += head) {
        float *p = x.data() + i;
        normalize(p, norm, head);
        if (!rotary) continue;
        // Q and K use the same permutation, so interleaving the rotated pairs
        // preserves their dot product.
        for (int j = 0; j < head; j += 2) {
            float angle = (position + i / width) * std::pow(10000.f, -float(j) / head);
            float c = std::cos(angle), s = std::sin(angle), a = p[j], b = p[j+1];
            p[j] = a*c - b*s;
            p[j+1] = a*s + b*c;
        }
    }
}

struct Network {
    Weights weights;
    Weight embedding, encNorm, decNorm;
    std::array<Layer, layers> encoder, decoder;
    sentencepiece::SentencePieceProcessor tokenizer;
    static constexpr int tileRows = 64;
    Floats tile = Floats(tileRows * inner);

    explicit Network(NSString *directory)
        : weights([directory stringByAppendingPathComponent:@"model.safetensors"]) {
        embedding = weights.get(@"embed_tokens", vocab, width);
        encNorm = weights.get(@"enc_norm", width);
        decNorm = weights.get(@"dec_norm", width);
        for (int i = 0; i < layers; ++i) {
            encoder[i].load(weights, [NSString stringWithFormat:@"encoder.%d.", i], false);
            decoder[i].load(weights, [NSString stringWithFormat:@"decoder.%d.", i], true);
        }
        require(tokenizer.Load([directory stringByAppendingPathComponent:@"tokenizer.model"].fileSystemRepresentation).ok()
                && tokenizer.GetPieceSize() == 65536 && tokenizer.bos_id() == bos && tokenizer.eos_id() == eos);
    }

    Floats project(const Floats &x, Weight w, int out, int in = width) {
        int rows = int(x.size()) / in;
        Floats y(rows * out);
        for (int offset = 0; offset < out; offset += tileRows) {
            int count = std::min(tileRows, out - offset);
            expand(w + offset * in, tile.data(), count * in);
            if (rows == 1) {
                cblas_sgemv(CblasRowMajor, CblasNoTrans, count, in, 1, tile.data(), in,
                            x.data(), 1, 0, y.data() + offset, 1);
            } else {
                cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, rows, count, in,
                            1, x.data(), in, tile.data(), in, 0, y.data() + offset, out);
            }
        }
        return y;
    }

    Floats embed(const std::vector<int> &ids) {
        Floats x(ids.size() * width);
        for (size_t i = 0; i < ids.size(); ++i) {
            require(ids[i] >= 0 && ids[i] < vocab);
            expand(embedding + ids[i] * width, x.data() + i * width, width);
        }
        cblas_sscal(int(x.size()), std::sqrt(float(width)), x.data(), 1);
        return x;
    }

    void addKeys(Attention &attention, const Floats &x, bool rotary) {
        auto keys = project(x, attention.kv, width);
        auto values = project(x, attention.kv + width * width, width);
        prepareHeads(keys, attention.kNorm, int(attention.keys.size()) / width, rotary);
        // Encoder and cross-attention project the whole sequence once. Transfer
        // ownership instead of duplicating both buffers at the allocation peak.
        if (attention.keys.capacity() == 0) {
            attention.keys = std::move(keys);
            attention.values = std::move(values);
        } else {
            attention.keys.insert(attention.keys.end(), keys.begin(), keys.end());
            attention.values.insert(attention.values.end(), values.begin(), values.end());
        }
    }

    void attend(Floats &state, Weight norm, Attention &attention, bool self) {
        auto x = normalized(state, norm);
        auto q = project(x, attention.q, width);
        prepareHeads(q, attention.qNorm, int(attention.keys.size()) / width, self);
        if (self) addKeys(attention, x, true);
        int length = int(attention.keys.size()) / width;
        Floats scores(length), context(q.size());
        for (size_t i = 0; i < q.size(); i += head) {
            int h = i % width;
            cblas_sgemv(CblasRowMajor, CblasNoTrans, length, head, 0.125f,
                        attention.keys.data() + h, width, q.data() + i, 1, 0, scores.data(), 1);
            float highest = *std::max_element(scores.begin(), scores.end()), sum = 0;
            for (float &v : scores) { v = std::exp(v - highest); sum += v; }
            cblas_sgemv(CblasRowMajor, CblasTrans, length, head, 1.f / sum,
                        attention.values.data() + h, width, scores.data(), 1, 0, context.data() + i, 1);
        }
        auto delta = project(context, attention.out, width);
        cblas_saxpy(int(state.size()), 1, delta.data(), 1, state.data(), 1);
    }

    void feedForward(Floats &state, Weight norm, Layer &layer) {
        auto x = normalized(state, norm);
        auto gate = project(x, layer.gateUp, inner);
        auto up = project(x, layer.gateUp + width * inner, inner);
        for (size_t i = 0; i < gate.size(); ++i) gate[i] *= up[i] / (1.f + std::exp(-gate[i]));
        auto delta = project(gate, layer.down, width, inner);
        cblas_saxpy(int(state.size()), 1, delta.data(), 1, state.data(), 1);
    }

    std::vector<int> encode(NSString *text) {
        std::vector<int> ids;
        // Passing a C string would silently translate only the prefix before a NUL.
        if ([text rangeOfString:@"\0"].location != NSNotFound)
            throw std::runtime_error("The text contains an unsupported null character.");
        require(tokenizer.Encode(text.UTF8String, &ids).ok());
        return ids;
    }

    NSString *translate(NSString *text, int target, BOOL (^cancelled)(NSUInteger)) {
        auto ids = encode(text);
        if (ids.empty() || ids.size() > maxInput)
            throw std::runtime_error("Choose a shorter passage.");
        // Reuse the tokenizer and mapped weights, never the previous sentence's
        // attention buffers. Release them before allocating encoder scratch.
        for (auto &layer : decoder) {
            Floats().swap(layer.self.keys);
            Floats().swap(layer.self.values);
            Floats().swap(layer.cross.keys);
            Floats().swap(layer.cross.values);
        }
        ids.insert(ids.begin(), target);
        ids.push_back(eos);
        // Budget source, normalized input, gate/up and output before touching
        // their pages. Check each layer again as the decoder cache grows.
        const size_t encoderBytes = ids.size() * (3 * width + 2 * inner) * sizeof(float);
        const size_t crossBytes = ids.size() * 2 * width * sizeof(float);
        if (cancelled(encoderBytes)) return nil;
        auto source = embed(ids);
        for (auto &layer : encoder) {
            if (cancelled(encoderBytes)) return nil;
            layer.self.keys.clear();
            layer.self.values.clear();
            attend(source, layer.norm1, layer.self, true);
            Floats().swap(layer.self.keys);
            Floats().swap(layer.self.values);
            feedForward(source, layer.norm2, layer);
        }
        source = normalized(std::move(source), encNorm);
        for (auto &layer : decoder) {
            if (cancelled(crossBytes)) return nil;
            addKeys(layer.cross, source, false);
            layer.self.keys.reserve(maxOutput * width);
            layer.self.values.reserve(maxOutput * width);
        }
        Floats().swap(source);
        std::vector<int> result;
        std::vector<bool> seen(65536);
        int current = bos;
        for (int step = 0; step < maxOutput; ++step) {
            auto x = embed({current});
            for (auto &layer : decoder) {
                if (cancelled(65536 * sizeof(float))) return nil;
                attend(x, layer.norm1, layer.self, true);
                attend(x, layer.norm2, layer.cross, false);
                feedForward(x, layer.norm3, layer);
            }
            auto logits = project(normalized(std::move(x), decNorm), embedding, 65536);
            current = eos;
            for (int token = 4; token < 65536; ++token) {
                if (seen[token]) logits[token] *= logits[token] > 0 ? 1.f / 1.12f : 1.12f;
                if (logits[token] > logits[current]) current = token;
            }
            if (current == eos) {
                std::string output;
                require(tokenizer.Decode(result, &output).ok());
                return [NSString stringWithUTF8String:output.c_str()];
            }
            result.push_back(current);
            seen[current] = true;
        }
        throw std::runtime_error("Translation did not finish. Try a shorter transcript.");
    }
};

void report(NSError **out, const std::exception &e) {
    if (out) *out = [NSError errorWithDomain:@"MSpeech.Translation" code:1
        userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithUTF8String:e.what()]}];
}
}

@implementation EnglishTranslator {
    std::unique_ptr<Network> _network;
}
- (instancetype)initWithDirectory:(NSString *)directory error:(NSError **)error {
    if ((self = [super init])) {
        try { _network = std::make_unique<Network>(directory); }
        catch (const std::exception &e) { report(error, e); return nil; }
    }
    return self;
}

- (BOOL)fitsInput:(NSString *)text {
    try {
        auto ids = _network->encode(text);
        return !ids.empty() && ids.size() <= maxInput;
    } catch (const std::exception &) { return NO; }
}

- (NSString *)translate:(NSString *)text cancelled:(BOOL (^)(NSUInteger))cancelled error:(NSError **)error {
    try {
        NSString *output = _network->translate(text, self.translatesToBurmese ? burmese : english, cancelled);
        if (!output) {
            if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
            return nil;
        }
        if (!output.length) throw std::runtime_error("No translation was produced.");
        return output;
    } catch (const std::exception &e) { report(error, e); return nil; }
}
@end
