//
//  GPXDocument.swift
//  ControlRoom
//
//  Created by Itsuki on 12/07/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// GPX files, by their file extension.
    static let gpx = UTType(filenameExtension: "gpx", conformingTo: .xml) ?? .xml
}

/// A GPX file for the file exporter.
struct GPXDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.gpx] }

    var data: Data

    init(route: GPXRoute) {
        data = route.gpxData()
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
