//
//  DeviceCaptureFormatsTests.swift
//  ControlRoomTests
//
//  Created by Claude on 12/8/26.
//

import AVFoundation
import AppKit
@testable import Control_Room
import XCTest

final class DeviceCaptureFormatsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("DeviceCaptureFormatsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Where captures are saved

    private func settings(savingTo location: SimCtl.IO.SaveLocation) -> CaptureSettings {
        CaptureSettings(imageFormat: .jpeg, videoFormat: .smallGif, display: .internal, mask: .ignored, saveURL: location)
    }

    func testTheDesktopIsStillTheDesktopAfterTheSettingsAreSavedAndReadBack() throws {
        // Choosing a file type saves the settings. Read back, "Desktop" used to become a relative URL,
        // which sent simulator captures nowhere and made a device recording end the app.
        let restored = CaptureSettings(rawValue: settings(savingTo: .desktop).rawValue)
        let desktop = try XCTUnwrap(FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first)

        XCTAssertTrue(restored.saveURL.url.isFileURL)
        XCTAssertEqual(restored.saveURL.url.path, desktop.path)
        XCTAssertEqual(restored.imageFormat, .jpeg)
        XCTAssertEqual(restored.videoFormat, .smallGif)
    }

    func testAChosenFolderSurvivesBeingSavedAndReadBack() {
        let folder = URL(fileURLWithPath: "/tmp/Control Room Captures", isDirectory: true)
        let restored = CaptureSettings(rawValue: settings(savingTo: .other(folder)).rawValue)

        XCTAssertTrue(restored.saveURL.url.isFileURL)
        XCTAssertEqual(restored.saveURL.url.path, folder.path)
    }

    func testAnythingThatIsNotAFolderFallsBackToTheDesktop() throws {
        let desktop = try XCTUnwrap(FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first)

        for stored in ["Desktop", "Movies", "", "https://example.com/captures"] {
            XCTAssertEqual(SimCtl.IO.SaveLocation(rawValue: stored).url.path, desktop.path, "stored as \"\(stored)\"")
        }
    }

    func testTheRecorderRefusesAnythingButAFileInsteadOfEndingTheApp() {
        let refused = expectation(description: "refused")
        var outcome: Result<URL, DeviceScreenRecorder.Failure>?

        DeviceScreenRecorder().start(deviceName: "Test iPad", to: URL(string: "Desktop/Movie.mov")!, onStarted: {}, onFinished: { result in
            outcome = result
            refused.fulfill()
        })

        wait(for: [refused], timeout: 10)
        XCTAssertEqual(outcome, .failure(.cannotRecord("There is no folder to save the movie in.")))
    }

    // MARK: - Screenshots

    func testTheFileExtensionSaysWhichImageTypeToSave() {
        XCTAssertEqual(DeviceCaptureFormats.imageFormat(for: URL(fileURLWithPath: "/tmp/Shot.png")), .png)
        XCTAssertEqual(DeviceCaptureFormats.imageFormat(for: URL(fileURLWithPath: "/tmp/Shot.JPEG")), .jpeg)
        XCTAssertEqual(DeviceCaptureFormats.imageFormat(for: URL(fileURLWithPath: "/tmp/Shot.tiff")), .tiff)
        XCTAssertEqual(DeviceCaptureFormats.imageFormat(for: URL(fileURLWithPath: "/tmp/Shot.bmp")), .bmp)
        XCTAssertEqual(DeviceCaptureFormats.imageFormat(for: URL(fileURLWithPath: "/tmp/Shot")), .png, "devicectl's own type when in doubt")
    }

    func testAPNGScreenshotIsRewrittenInTheChosenType() throws {
        let source = folder.appendingPathComponent("Capture.png")
        try makePNG(width: 6, height: 4).write(to: source)

        let signatures: [SimCtl.IO.ImageFormat: [[UInt8]]] = [
            .jpeg: [[0xFF, 0xD8, 0xFF]],
            .tiff: [[0x4D, 0x4D, 0x00, 0x2A], [0x49, 0x49, 0x2A, 0x00]],
            .bmp: [[0x42, 0x4D]]
        ]

        for (format, expected) in signatures {
            let destination = folder.appendingPathComponent("Shot.\(format.rawValue)")
            try DeviceCaptureFormats.convertScreenshot(at: source, to: destination, format: format)

            let data = try Data(contentsOf: destination)
            XCTAssertTrue(expected.contains { data.starts(with: $0) }, "\(format.rawValue) file has the wrong signature")

            let image = try XCTUnwrap(NSBitmapImageRep(data: data))
            XCTAssertEqual(image.pixelsWide, 6)
            XCTAssertEqual(image.pixelsHigh, 4)
        }
    }

    func testAnUnreadableScreenshotIsReported() throws {
        let source = folder.appendingPathComponent("Capture.png")
        try Data("not an image".utf8).write(to: source)

        XCTAssertThrowsError(try DeviceCaptureFormats.convertScreenshot(at: source, to: folder.appendingPathComponent("Shot.jpeg"), format: .jpeg))
    }

    // MARK: - Recordings

    func testOnlyGIFFormatsHaveAGIFSize() {
        XCTAssertEqual(DeviceCaptureFormats.gifMaxSize(for: .smallGif), 400)
        XCTAssertEqual(DeviceCaptureFormats.gifMaxSize(for: .mediumGif), 800)
        XCTAssertEqual(DeviceCaptureFormats.gifMaxSize(for: .largeGif), 1200)
        XCTAssertEqual(DeviceCaptureFormats.gifMaxSize(for: .fullGif), 1600)
        XCTAssertNil(DeviceCaptureFormats.gifMaxSize(for: .h264))
        XCTAssertNil(DeviceCaptureFormats.gifMaxSize(for: .h264Compressed))
    }

    func testAPlainMovieIsLeftAsItIs() throws {
        let movie = folder.appendingPathComponent("Recording.mov")
        try Data("movie".utf8).write(to: movie)

        XCTAssertEqual(try export(movie, as: .h264), movie)
        XCTAssertEqual(try Data(contentsOf: movie), Data("movie".utf8))
    }

    func testAMovieBecomesAGIFWhereTheMovieWas() throws {
        let movie = folder.appendingPathComponent("Recording.mov")
        try makeMovie(at: movie)

        let gif = try export(movie, as: .smallGif)

        XCTAssertEqual(gif.lastPathComponent, "Recording.gif")
        XCTAssertEqual(gif.deletingLastPathComponent().path, folder.path)
        XCTAssertTrue(try Data(contentsOf: gif).starts(with: Data("GIF8".utf8)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: movie.path), "only the GIF is kept")
    }

    func testAMovieThatCannotBeConvertedIsKept() throws {
        let movie = folder.appendingPathComponent("Recording.mov")
        try Data("not a movie".utf8).write(to: movie)

        XCTAssertThrowsError(try export(movie, as: .smallGif))
        XCTAssertTrue(FileManager.default.fileExists(atPath: movie.path))
    }

    // MARK: - Helpers

    private func export(_ movie: URL, as format: SimCtl.IO.VideoFormat) throws -> URL {
        let finished = expectation(description: "exported")
        var outcome: Result<URL, Error>?

        DeviceCaptureFormats.export(movie: movie, as: format) { result in
            outcome = result
            finished.fulfill()
        }

        wait(for: [finished], timeout: 60)
        return try XCTUnwrap(outcome).get()
    }

    private func makePNG(width: Int, height: Int) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    /// Writes a one-second H.264 QuickTime movie, the kind of file the device screen recorder produces.
    private func makeMovie(at url: URL) throws {
        let width = 64
        let height = 48
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])

        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        for frame in 0..<10 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32ARGB, nil, &buffer)
            let pixels = try XCTUnwrap(buffer)

            while input.isReadyForMoreMediaData == false {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }

            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }

        input.markAsFinished()

        let written = expectation(description: "movie written")
        writer.finishWriting { written.fulfill() }
        wait(for: [written], timeout: 30)
        XCTAssertEqual(writer.status, .completed)
    }
}
