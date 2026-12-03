#!/usr/bin/env swift
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Re-exports MBoardMY / MBoardEN / MBoardMenu as black+alpha template TIFFs
/// with 16×16 (1×) + 32×32 (2×) representations, preserving the current look.
/// Usage: swift tools/export-mode-icons.swift [ResourcesDir]

let resources = URL(
    fileURLWithPath: CommandLine.argc > 1 ? CommandLine.arguments[1] : "MBoard/Resources",
    isDirectory: true
)

func export(name: String) {
    let url = resources.appendingPathComponent(name)
    guard let img = NSImage(contentsOf: url) else {
        fputs("missing \(url.path)\n", stderr)
        exit(1)
    }
    let bitmaps = img.representations.compactMap { $0 as? NSBitmapImageRep }
    guard let r16 = bitmaps.first(where: { $0.pixelsWide == 16 && $0.pixelsHigh == 16 }),
          let r32 = bitmaps.first(where: { $0.pixelsWide == 32 && $0.pixelsHigh == 32 }),
          let cg32 = r32.cgImage,
          let cg16 = r16.cgImage else {
        fputs("expected 16+32 bitmap reps in \(name)\n", stderr)
        exit(1)
    }

    guard let dest = CGImageDestinationCreateWithURL(
        url as CFURL,
        UTType.tiff.identifier as CFString,
        2,
        nil
    ) else {
        fputs("destination failed \(name)\n", stderr)
        exit(1)
    }
    let props: CFDictionary = [
        kCGImagePropertyTIFFCompression: 5, // LZW
        kCGImagePropertyDPIWidth: 72,
        kCGImagePropertyDPIHeight: 72,
    ] as CFDictionary
    CGImageDestinationAddImage(dest, cg32, props)
    CGImageDestinationAddImage(dest, cg16, props)
    guard CGImageDestinationFinalize(dest) else {
        fputs("finalize failed \(name)\n", stderr)
        exit(1)
    }
    print("exported \(url.path) (16+32 black+alpha)")
}

for name in ["MBoardMY.tiff", "MBoardEN.tiff", "MBoardMenu.tiff"] {
    export(name: name)
}
print("done")
