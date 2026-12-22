import AppKit
import ImageIO

// A sibling of the scroll view stays put when the photo is magnified or panned.
final class PhotoInfo: Surface {
    private var load: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.74).cgColor
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        layer?.borderWidth = 1
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // Clear the previous shot immediately. A slow read must never label the next shot.
    func show(_ file: Media?) {
        load?.cancel()
        load = nil
        isHidden = true
        subviews = []
        guard let file else { return }
        load = Task { [weak self] in
            let data = await PhotoMetadata.read(file)
            guard !Task.isCancelled else { return }
            self?.display(data)
        }
    }

    private func display(_ data: PhotoMetadata) {
        let padding: CGFloat = 14
        let captionWidth: CGFloat = 66
        let lineHeight: CGFloat = 20
        let heading = label(data.heading, size: 15, weight: .semibold, color: .white)
        let values = data.rows.map { label($0.value, size: 13, color: .white) }
        let longest = values.map { $0.intrinsicContentSize.width }.max() ?? 0
        // Leave a few points for the text field's insets to avoid clipping the longest line.
        let width = min(360, ceil(max(heading.intrinsicContentSize.width, longest + captionWidth)) + 6)
        heading.frame = CGRect(x: padding, y: padding - 2, width: width, height: lineHeight)
        addSubview(heading)
        var y = heading.frame.maxY + 6
        for (row, value) in zip(data.rows, values) {
            let caption = label(row.title, size: 12, weight: .medium, color: .white.withAlphaComponent(0.7))
            caption.frame = CGRect(x: padding, y: y + 1, width: captionWidth, height: lineHeight)
            value.frame = CGRect(x: padding + captionWidth, y: y, width: width - captionWidth, height: lineHeight)
            addSubview(caption)
            addSubview(value)
            y += lineHeight
        }
        frame = CGRect(x: padding, y: Style.header + padding, width: width + 2 * padding, height: y + padding - 3)
        isHidden = false
    }
}

private struct PhotoMetadata {
    let heading: String
    var rows = [(title: String, value: String)]()

    private mutating func add(_ title: String, _ value: String?) {
        if let value, !value.isEmpty { rows.append((title, value)) }
    }

    private static let flashFiredMask = 1
    private static let belowSeaLevelRef = 1
    private static let pixelsPerMegapixel = 1_000_000.0

    // Read only the header, away from the main actor, and only for the open image.
    static func read(_ file: Media) async -> Self {
        var properties = Properties()
        if let source = CGImageSourceCreateWithURL(file.url as CFURL, nil) {
            properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? Properties ?? [:]
        }
        let exif = properties.group(kCGImagePropertyExifDictionary)
        let tiff = properties.group(kCGImagePropertyTIFFDictionary)
        let iptc = properties.group(kCGImagePropertyIPTCDictionary)
        let gps = properties.group(kCGImagePropertyGPSDictionary)
        let aux = properties.group(kCGImagePropertyExifAuxDictionary)

        var settings = [String]()
        if let length = exif.positive(kCGImagePropertyExifFocalLength) {
            settings.append("\(number(length)) mm")
        }
        if let f = exif.positive(kCGImagePropertyExifFNumber) { settings.append("ƒ/\(number(f))") }
        if let seconds = exif.positive(kCGImagePropertyExifExposureTime) {
            // Keep slow exposures like 0.4 s accurate while using familiar fractions for fast shutters.
            let reciprocal = 1 / seconds
            let shutter = reciprocal >= 10 || (seconds < 1 && reciprocal == reciprocal.rounded())
                ? "1/\(number(reciprocal.rounded()))" : number(seconds)
            settings.append("\(shutter) s")
        }
        let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first ?? exif[kCGImagePropertyExifISOSpeed] as? Int
        if let iso, iso > 0 { settings.append("ISO \(iso)") }

        var image = [file.fileExtension.uppercased(), Preview.sizeText(file.size)]
        if let w = properties[kCGImagePropertyPixelWidth] as? Int, let h = properties[kCGImagePropertyPixelHeight] as? Int {
            let orientation = (properties[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init)
            let dimensions = orientation?.swapsAxes == true ? "\(h) × \(w)" : "\(w) × \(h)"
            let megapixels = Double(w) * Double(h) / pixelsPerMegapixel
            if megapixels >= 1 {
                image.insert("\(megapixels.formatted(.number.precision(.fractionLength(0...1)))) MP", at: 0)
            }
            image.insert(dimensions, at: 0)
        }
        let summary = image.joined(separator: "  ·  ")
        var info = Self(heading: settings.isEmpty ? summary : settings.joined(separator: "   "))

        if let taken = captureDate(exif) {
            info.add("Taken", taken)
        } else if file.created != .distantPast {
            info.add("Created", file.created.formatted(date: .abbreviated, time: .shortened))
        }
        let make = tiff.text(kCGImagePropertyTIFFMake)
        let model = tiff.text(kCGImagePropertyTIFFModel)
        if let make, let model, !model.localizedCaseInsensitiveContains(make) {
            info.add("Camera", "\(make) \(model)")
        } else {
            info.add("Camera", model ?? make)
        }
        info.add("Lens", exif.text(kCGImagePropertyExifLensModel) ?? aux.text(kCGImagePropertyExifAuxLensModel))

        var details = [String]()
        if let equivalent = exif.positive(kCGImagePropertyExifFocalLenIn35mmFilm),
           equivalent != exif.positive(kCGImagePropertyExifFocalLength) {
            details.append("\(number(equivalent)) mm equiv.")
        }
        if let ev = exif[kCGImagePropertyExifExposureBiasValue] as? Double, ev != 0 {
            details.append("\(ev > 0 ? "+" : "")\(number(ev)) EV")
        }
        if let flash = exif[kCGImagePropertyExifFlash] as? Int, flash & flashFiredMask != 0 { details.append("Flash") }
        info.add("Exposure", details.joined(separator: "  ·  "))

        let place = [kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCCity, kCGImagePropertyIPTCProvinceState,
                     kCGImagePropertyIPTCCountryPrimaryLocationName].compactMap(iptc.text)
        info.add("Location", place.joined(separator: ", "))
        if let lat = gps[kCGImagePropertyGPSLatitude] as? Double, let lon = gps[kCGImagePropertyGPSLongitude] as? Double,
           let ns = gps.text(kCGImagePropertyGPSLatitudeRef), let ew = gps.text(kCGImagePropertyGPSLongitudeRef) {
            var position = String(format: "%.5f° %@   %.5f° %@", abs(lat), ns, abs(lon), ew)
            if let altitude = gps[kCGImagePropertyGPSAltitude] as? Double {
                let belowSeaLevel = gps[kCGImagePropertyGPSAltitudeRef] as? Int == belowSeaLevelRef
                position += "   \(number((belowSeaLevel ? -altitude : altitude).rounded())) m"
            }
            info.add("GPS", position)
        }
        if !settings.isEmpty { info.add("Image", summary) }
        let depth = (properties[kCGImagePropertyDepth] as? Int).map { "\($0)-bit" }
        let profile = properties.text(kCGImagePropertyProfileName) ?? properties.text(kCGImagePropertyColorModel)
        info.add("Color", [profile, depth].compactMap { $0 }.joined(separator: "  ·  "))
        info.add("Artist", tiff.text(kCGImagePropertyTIFFArtist) ?? iptc.text(kCGImagePropertyIPTCByline))
        info.add("Software", tiff.text(kCGImagePropertyTIFFSoftware))
        return info
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }

    // EXIF records the clock at the camera. Keep it in that time zone even after a trip.
    private static func captureDate(_ exif: Properties) -> String? {
        guard let stamp = exif.text(kCGImagePropertyExifDateTimeOriginal) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.gmt
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = formatter.date(from: stamp) else { return nil }
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("yMMMdjmmss")
        let offset = exif.text(kCGImagePropertyExifOffsetTimeOriginal)
        return formatter.string(from: date) + (offset.map { "  UTC\($0)" } ?? "")
    }
}

private typealias Properties = [CFString: Any]

private extension Dictionary where Key == CFString, Value == Any {
    func group(_ key: CFString) -> Properties { self[key] as? Properties ?? [:] }

    func text(_ key: CFString) -> String? {
        guard let value = (self[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    func positive(_ key: CFString) -> Double? {
        guard let value = self[key] as? Double, value > 0 else { return nil }
        return value
    }
}
