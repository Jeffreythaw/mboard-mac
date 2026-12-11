import Darwin
import Foundation

/// Minimal ONNX Runtime C API client, loaded with `dlopen` from the runtime MBoard downloads on
/// first use (no link-time dependency, so the app stays small and builds without the SDK).
///
/// `OrtApi` is a struct of C function pointers whose order is ABI-stable (append-only). The
/// indices below come from `onnxruntime_c_api.h` of ONNX Runtime 1.24.2 and are exercised end
/// to end by the CI speech smoke test (`Tests/SpeechSmoke.swift`).
final class OnnxSpeechRuntime {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private enum Index {
        static let getErrorMessage = 2
        static let createEnv = 3
        static let createSession = 7
        static let run = 9
        static let createSessionOptions = 10
        static let setIntraOpNumThreads = 24
        static let createTensorWithDataAsOrtValue = 49
        static let getTensorMutableData = 51
        static let getTensorElementType = 60
        static let getTensorShapeElementCount = 64
        static let getTensorTypeAndShape = 65
        static let createCpuMemoryInfo = 69
        static let releaseEnv = 92
        static let releaseStatus = 93
        static let releaseMemoryInfo = 94
        static let releaseSession = 95
        static let releaseValue = 96
        static let releaseTensorTypeAndShapeInfo = 99
        static let releaseSessionOptions = 100
    }

    /// Oldest OrtApi version that has every function used here; newer runtimes serve it too.
    private static let apiVersion: UInt32 = 17
    private static let tensorFloat: Int32 = 1
    private static let tensorInt64: Int32 = 7

    private typealias StatusPtr = OpaquePointer?
    private typealias Release = @convention(c) (OpaquePointer?) -> Void

    private let library: UnsafeMutableRawPointer
    private let api: UnsafeRawPointer
    private var env: OpaquePointer?
    private var session: OpaquePointer?
    private var memoryInfo: OpaquePointer?

    /// Loads the runtime and the model. Throws with ORT's own message on failure.
    init(runtimePath: String, modelPath: String, threads: Int32 = 2) throws {
        guard let handle = dlopen(runtimePath, RTLD_NOW | RTLD_LOCAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "unknown"
            throw Failure(message: "Could not load ONNX Runtime: \(reason)")
        }
        library = handle
        typealias GetApiBase = @convention(c) () -> UnsafeRawPointer?
        typealias GetApi = @convention(c) (UInt32) -> UnsafeRawPointer?
        guard let sym = dlsym(handle, "OrtGetApiBase"),
              let base = unsafeBitCast(sym, to: GetApiBase.self)(),
              let apiPtr = unsafeBitCast(base.load(as: UnsafeRawPointer.self), to: GetApi.self)(Self.apiVersion) else {
            dlclose(handle)
            throw Failure(message: "This ONNX Runtime does not provide API version \(Self.apiVersion).")
        }
        api = apiPtr

        do {
            typealias CreateEnv = @convention(c) (Int32, UnsafePointer<CChar>, UnsafeMutablePointer<OpaquePointer?>) -> StatusPtr
            var newEnv: OpaquePointer?
            try "MBoardSpeech".withCString { logID in
                try check(fn(Index.createEnv, CreateEnv.self)(2 /* WARNING */, logID, &newEnv))
            }
            env = newEnv

            typealias CreateOptions = @convention(c) (UnsafeMutablePointer<OpaquePointer?>) -> StatusPtr
            typealias SetThreads = @convention(c) (OpaquePointer?, Int32) -> StatusPtr
            var options: OpaquePointer?
            try check(fn(Index.createSessionOptions, CreateOptions.self)(&options))
            defer { fn(Index.releaseSessionOptions, Release.self)(options) }
            try check(fn(Index.setIntraOpNumThreads, SetThreads.self)(options, threads))

            typealias CreateSession = @convention(c) (OpaquePointer?, UnsafePointer<CChar>, OpaquePointer?, UnsafeMutablePointer<OpaquePointer?>) -> StatusPtr
            var newSession: OpaquePointer?
            try modelPath.withCString { path in
                try check(fn(Index.createSession, CreateSession.self)(env, path, options, &newSession))
            }
            session = newSession

            typealias CreateCpuMemoryInfo = @convention(c) (Int32, Int32, UnsafeMutablePointer<OpaquePointer?>) -> StatusPtr
            var newInfo: OpaquePointer?
            try check(fn(Index.createCpuMemoryInfo, CreateCpuMemoryInfo.self)(1 /* OrtArenaAllocator */, 0 /* OrtMemTypeDefault */, &newInfo))
            memoryInfo = newInfo
        } catch {
            releaseAll()
            throw error
        }
    }

    deinit {
        releaseAll()
    }

    /// Runs the graph on 16 kHz mono samples (-1…1) and returns per-frame syllable ids.
    func frameIDs(samples: [Float]) throws -> [Int64] {
        guard !samples.isEmpty else { return [] }
        var audio = samples
        var shape: [Int64] = [1, Int64(audio.count)]

        typealias CreateTensor = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer, Int, UnsafePointer<Int64>, Int, Int32, UnsafeMutablePointer<OpaquePointer?>) -> StatusPtr
        typealias RunFn = @convention(c) (OpaquePointer?, OpaquePointer?, UnsafePointer<UnsafePointer<CChar>?>, UnsafePointer<OpaquePointer?>, Int, UnsafePointer<UnsafePointer<CChar>?>, Int, UnsafeMutablePointer<OpaquePointer?>) -> StatusPtr
        typealias GetShapeInfo = @convention(c) (OpaquePointer?, UnsafeMutablePointer<OpaquePointer?>) -> StatusPtr
        typealias GetCount = @convention(c) (OpaquePointer?, UnsafeMutablePointer<Int>) -> StatusPtr
        typealias GetType = @convention(c) (OpaquePointer?, UnsafeMutablePointer<Int32>) -> StatusPtr
        typealias GetData = @convention(c) (OpaquePointer?, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> StatusPtr

        return try audio.withUnsafeMutableBytes { bytes -> [Int64] in
            var input: OpaquePointer?
            try shape.withUnsafeMutableBufferPointer { dims in
                try check(fn(Index.createTensorWithDataAsOrtValue, CreateTensor.self)(
                    memoryInfo, bytes.baseAddress!, bytes.count, dims.baseAddress!, 2, Self.tensorFloat, &input))
            }
            defer { fn(Index.releaseValue, Release.self)(input) }

            var output: OpaquePointer?
            let inputName = strdup("audio"), outputName = strdup("ids")
            defer { free(inputName); free(outputName) }
            let inputNames: [UnsafePointer<CChar>?] = [UnsafePointer(inputName)]
            let outputNames: [UnsafePointer<CChar>?] = [UnsafePointer(outputName)]
            let inputs: [OpaquePointer?] = [input]
            try check(fn(Index.run, RunFn.self)(session, nil, inputNames, inputs, 1, outputNames, 1, &output))
            defer { fn(Index.releaseValue, Release.self)(output) }

            var info: OpaquePointer?
            try check(fn(Index.getTensorTypeAndShape, GetShapeInfo.self)(output, &info))
            defer { fn(Index.releaseTensorTypeAndShapeInfo, Release.self)(info) }
            var count = 0
            var type: Int32 = 0
            try check(fn(Index.getTensorShapeElementCount, GetCount.self)(info, &count))
            try check(fn(Index.getTensorElementType, GetType.self)(info, &type))
            guard type == Self.tensorInt64 else {
                throw Failure(message: "Unexpected model output type \(type).")
            }
            var raw: UnsafeMutableRawPointer?
            try check(fn(Index.getTensorMutableData, GetData.self)(output, &raw))
            guard let raw, count > 0 else { return [] }
            let typed = raw.bindMemory(to: Int64.self, capacity: count)
            return Array(UnsafeBufferPointer(start: typed, count: count))
        }
    }

    // MARK: - Helpers

    private func fn<T>(_ index: Int, _ type: T.Type) -> T {
        let pointer = api.load(fromByteOffset: index * MemoryLayout<UnsafeRawPointer>.size, as: UnsafeRawPointer.self)
        return unsafeBitCast(pointer, to: type)
    }

    private func check(_ status: StatusPtr) throws {
        guard let status else { return }
        typealias GetMessage = @convention(c) (OpaquePointer?) -> UnsafePointer<CChar>?
        let message = fn(Index.getErrorMessage, GetMessage.self)(status).map { String(cString: $0) } ?? "ONNX Runtime error"
        fn(Index.releaseStatus, Release.self)(status)
        throw Failure(message: message)
    }

    private func releaseAll() {
        if let memoryInfo { fn(Index.releaseMemoryInfo, Release.self)(memoryInfo) }
        if let session { fn(Index.releaseSession, Release.self)(session) }
        if let env { fn(Index.releaseEnv, Release.self)(env) }
        memoryInfo = nil
        session = nil
        env = nil
        // The runtime stays loaded for the life of the process (ORT does not support unload).
    }
}
