//
//  DeviceCaptureFormats.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import AppKit

/// Saves device screenshots and screen recordings in the file types the simulator captures offer.
/// devicectl only writes PNG and the screen recorder only writes QuickTime movies, so anything else
/// is converted afterwards.
enum DeviceCaptureFormats {
    enum ConversionError: LocalizedError {
        case unreadableScreenshot
        case unwritableScreenshot

        var errorDescription: String? {
            switch self {
            case .unreadableScreenshot:
                return "The screenshot from the device could not be read."
            case .unwritableScreenshot:
                return "The screenshot could not be saved in that file type."
            }
        }
    }

    // MARK: - Screenshots

    /// The image type a screenshot file should hold, going by its extension. PNG when it isn't one we know.
    static func imageFormat(for url: URL) -> SimCtl.IO.ImageFormat {
        SimCtl.IO.ImageFormat(rawValue: url.pathExtension.lowercased()) ?? .png
    }

    /// Writes the PNG at `source` to `destination` as `format`.
    static func convertScreenshot(at source: URL, to destination: URL, format: SimCtl.IO.ImageFormat) throws {
        guard let bitmap = NSBitmapImageRep(data: try Data(contentsOf: source)) else {
            throw ConversionError.unreadableScreenshot
        }

        guard let data = bitmap.representation(using: format.nsFileType, properties: [:]) else {
            throw ConversionError.unwritableScreenshot
        }

        try data.write(to: destination, options: .atomic)
    }

    // MARK: - Recordings

    /// The longest side of a GIF in this format, or nil when the format isn't a GIF. The sizes are the
    /// ones simulator recordings use.
    static func gifMaxSize(for format: SimCtl.IO.VideoFormat) -> CGFloat? {
        switch format {
        case .smallGif:
            return 400
        case .mediumGif:
            return 800
        case .largeGif:
            return 1200
        case .fullGif:
            return 1600
        case .h264, .h264Compressed, .divider:
            return nil
        }
    }

    /// Turns a finished movie into the chosen format, in the movie's folder, and removes the movie.
    /// A plain H.264 recording is already what was asked for, so it is returned as it is.
    /// `completion` is called on the main queue.
    static func export(movie: URL, as format: SimCtl.IO.VideoFormat, completion: @escaping (Result<URL, Error>) -> Void) {
        if let maxSize = gifMaxSize(for: format) {
            Task {
                let result: Result<URL, Error>

                do {
                    let converted = try await movie.convertToGIF(maxSize: maxSize) { _ in }
                    result = converted.mapError { $0 as Error }.flatMap { gif in
                        Result { try replace(movie, with: gif, pathExtension: "gif") }
                    }
                } catch {
                    result = .failure(error)
                }

                await MainActor.run { completion(result) }
            }
        } else if format == .h264Compressed, FFMPEGConverter.available {
            let output = FileManager.default.temporaryDirectory.appendingPathComponent("ControlRoom-\(UUID().uuidString).mp4")

            FFMPEGConverter.convert(input: movie.path, output: output.path) { outcome in
                let result = Result<URL, Error> {
                    try outcome.get()
                    return try replace(movie, with: output, pathExtension: "mp4")
                }

                DispatchQueue.main.async { completion(result) }
            }
        } else {
            DispatchQueue.main.async { completion(.success(movie)) }
        }
    }

    /// Puts `converted` where the movie was, under the movie's name with a new extension, then removes the movie.
    private static func replace(_ movie: URL, with converted: URL, pathExtension: String) throws -> URL {
        let name = movie.deletingPathExtension().lastPathComponent + "." + pathExtension
        let destination = DeviceCtl.availableURL(forItemNamed: name, in: movie.deletingLastPathComponent())

        try FileManager.default.moveItem(at: converted, to: destination)
        try? FileManager.default.removeItem(at: movie)
        return destination
    }
}
