import Foundation
import AppKit

public enum InterfaceCategory: String, Codable, CaseIterable, Identifiable {
    case desktop = "Desktop"
    case broadcast = "Broadcast"
    case rack = "Rack"
    case inline = "Inline"

    public var id: String { rawValue }
}

public struct AudioInterfaceProfile: Codable, Identifiable, Equatable, Hashable {
    public let id: String
    public let brand: String
    public let model: String
    public let displayName: String
    public let shortName: String
    public let category: InterfaceCategory
    public let imageName: String
    public let preampChannels: Int
    public let maxGainDb: Int
    public let tagline: String
    public let matchTokens: [String]
    public let usbVendorID: UInt16?
    public let usbProductIDs: [UInt16]
    public let suggestedMicIDs: [String]

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

public enum InterfaceLibrary {
    public static let all: [AudioInterfaceProfile] = [
        // Top 10 Focusrite
        AudioInterfaceProfile(
            id: "focusrite-scarlett-solo-3rd",
            brand: "Focusrite",
            model: "Scarlett Solo (3rd Gen)",
            displayName: "Focusrite Scarlett Solo (3rd Gen)",
            shortName: "Scarlett Solo 3rd",
            category: .desktop,
            imageName: "focusrite-scarlett-solo-3rd",
            preampChannels: 1,
            maxGainDb: 56,
            tagline: "Single-XLR Air preamp · compact solo creator staple",
            matchTokens: ["scarlett solo 3rd", "scarlett solo (3rd", "scarlett solo usb", "scarlett solo"],
            usbVendorID: 0x1235,
            usbProductIDs: [0x8211],
            suggestedMicIDs: ["shure-sm7b", "rode-podmic", "at-2020", "elgato-wave-dx"]
        ),
        AudioInterfaceProfile(
            id: "focusrite-scarlett-solo-4th",
            brand: "Focusrite",
            model: "Scarlett Solo (4th Gen)",
            displayName: "Focusrite Scarlett Solo (4th Gen)",
            shortName: "Scarlett Solo 4th",
            category: .desktop,
            imageName: "focusrite-scarlett-solo-4th",
            preampChannels: 1,
            maxGainDb: 57,
            tagline: "Refreshed 4th Gen Solo · 120 dB dynamic range, clean Air mode",
            matchTokens: ["scarlett solo 4th", "scarlett solo (4th", "scarlett solo gen 4"],
            usbVendorID: 0x1235,
            usbProductIDs: [0x8218],
            suggestedMicIDs: ["shure-sm7db", "shure-sm7b", "rode-nt1-gen5", "rode-podmic"]
        ),
        AudioInterfaceProfile(
            id: "focusrite-scarlett-2i2-3rd",
            brand: "Focusrite",
            model: "Scarlett 2i2 (3rd Gen)",
            displayName: "Focusrite Scarlett 2i2 (3rd Gen)",
            shortName: "Scarlett 2i2 3rd",
            category: .desktop,
            imageName: "focusrite-scarlett-2i2-3rd",
            preampChannels: 2,
            maxGainDb: 56,
            tagline: "Dual XLR Air preamps · classic desk studio workhorse",
            matchTokens: ["scarlett 2i2 3rd", "scarlett 2i2 (3rd", "scarlett 2i2 usb", "scarlett 2i2"],
            usbVendorID: 0x1235,
            usbProductIDs: [0x8210],
            suggestedMicIDs: ["shure-sm7b", "shure-sm7db", "rode-podmic", "neumann-tlm103"]
        ),
        AudioInterfaceProfile(
            id: "focusrite-scarlett-2i2-4th",
            brand: "Focusrite",
            model: "Scarlett 2i2 (4th Gen)",
            displayName: "Focusrite Scarlett 2i2 (4th Gen)",
            shortName: "Scarlett 2i2 4th",
            category: .desktop,
            imageName: "focusrite-scarlett-2i2-4th",
            preampChannels: 2,
            maxGainDb: 69,
            tagline: "69 dB gain preamps · drives SM7B directly with Auto Gain & Clip Safe",
            matchTokens: ["scarlett 2i2 4th", "scarlett 2i2 (4th", "scarlett 2i2 gen 4"],
            usbVendorID: 0x1235,
            usbProductIDs: [0x8219],
            suggestedMicIDs: ["shure-sm7b", "ev-re20", "neumann-tlm103", "rode-podmic"]
        ),
        AudioInterfaceProfile(
            id: "focusrite-scarlett-4i4-3rd",
            brand: "Focusrite",
            model: "Scarlett 4i4 (3rd Gen)",
            displayName: "Focusrite Scarlett 4i4 (3rd Gen)",
            shortName: "Scarlett 4i4 3rd",
            category: .desktop,
            imageName: "focusrite-scarlett-4i4-3rd",
            preampChannels: 2,
            maxGainDb: 56,
            tagline: "2 Air preamps + rear line inputs · ideal for SM7B or dbx 286s chain",
            matchTokens: ["scarlett 4i4 3rd", "scarlett 4i4 (3rd", "scarlett 4i4 usb", "scarlett 4i4"],
            usbVendorID: 0x1235,
            usbProductIDs: [0x8212],
            suggestedMicIDs: ["shure-sm7b", "shure-sm7db", "rode-podmic", "ev-re20", "neumann-tlm103"]
        ),
        AudioInterfaceProfile(
            id: "focusrite-scarlett-4i4-4th",
            brand: "Focusrite",
            model: "Scarlett 4i4 (4th Gen)",
            displayName: "Focusrite Scarlett 4i4 (4th Gen)",
            shortName: "Scarlett 4i4 4th",
            category: .desktop,
            imageName: "focusrite-scarlett-4i4-4th",
            preampChannels: 2,
            maxGainDb: 69,
            tagline: "69 dB motorized preamps + dual line inputs & loopback routing",
            matchTokens: ["scarlett 4i4 4th", "scarlett 4i4 (4th", "scarlett 4i4 gen 4"],
            usbVendorID: 0x1235,
            usbProductIDs: [0x821a],
            suggestedMicIDs: ["shure-sm7b", "ev-re20", "neumann-tlm103", "sennheiser-mkh416"]
        ),
        AudioInterfaceProfile(
            id: "focusrite-scarlett-18i20-4th",
            brand: "Focusrite",
            model: "Scarlett 18i20 (4th Gen)",
            displayName: "Focusrite Scarlett 18i20 (4th Gen)",
            shortName: "Scarlett 18i20",
            category: .rack,
            imageName: "focusrite-scarlett-18i20-4th",
            preampChannels: 8,
            maxGainDb: 69,
            tagline: "Flagship 1U rack · 8 remote-controlled 69 dB preamps & dual headphone outs",
            matchTokens: ["scarlett 18i20 4th", "scarlett 18i20 (4th", "scarlett 18i20"],
            usbVendorID: 0x1235,
            usbProductIDs: [0x821d, 0x8215],
            suggestedMicIDs: ["shure-sm7b", "ev-re20", "neumann-tlm103", "earthworks-ethos"]
        ),
        AudioInterfaceProfile(
            id: "focusrite-vocaster-one",
            brand: "Focusrite",
            model: "Vocaster One",
            displayName: "Focusrite Vocaster One",
            shortName: "Vocaster One",
            category: .broadcast,
            imageName: "focusrite-vocaster-one",
            preampChannels: 1,
            maxGainDb: 70,
            tagline: "70 dB solo podcast interface · built-in Auto Gain & one-tap mute",
            matchTokens: ["vocaster one"],
            usbVendorID: 0x1235,
            usbProductIDs: [0x8220],
            suggestedMicIDs: ["shure-sm7b", "rode-podmic", "at-2040", "elgato-wave-dx"]
        ),
        AudioInterfaceProfile(
            id: "focusrite-vocaster-two",
            brand: "Focusrite",
            model: "Vocaster Two",
            displayName: "Focusrite Vocaster Two",
            shortName: "Vocaster Two",
            category: .broadcast,
            imageName: "focusrite-vocaster-two",
            preampChannels: 2,
            maxGainDb: 70,
            tagline: "Dual 70 dB host/guest podcast console with Bluetooth mix-minus",
            matchTokens: ["vocaster two", "vocaster"],
            usbVendorID: 0x1235,
            usbProductIDs: [0x8221],
            suggestedMicIDs: ["shure-sm7b", "rode-podmic", "ev-re20", "at-2040"]
        ),
        AudioInterfaceProfile(
            id: "focusrite-clarett-plus-2pre",
            brand: "Focusrite",
            model: "Clarett+ 2Pre",
            displayName: "Focusrite Clarett+ 2Pre",
            shortName: "Clarett+ 2Pre",
            category: .desktop,
            imageName: "focusrite-clarett-plus-2pre",
            preampChannels: 2,
            maxGainDb: 57,
            tagline: "Studio-grade all-analog Air preamps & ultra-low-noise conversion",
            matchTokens: ["clarett+ 2pre", "clarett plus 2pre", "clarett 2pre", "clarett"],
            usbVendorID: 0x1235,
            usbProductIDs: [0x8217, 0x820c],
            suggestedMicIDs: ["neumann-tlm103", "shure-sm7b", "sennheiser-mkh416", "earthworks-ethos"]
        ),

        // Top 10 Other Popular Creator / Studio Interfaces
        AudioInterfaceProfile(
            id: "elgato-wave-xlr",
            brand: "Elgato",
            model: "Wave XLR",
            displayName: "Elgato Wave XLR",
            shortName: "Wave XLR",
            category: .broadcast,
            imageName: "elgato-wave-xlr",
            preampChannels: 1,
            maxGainDb: 75,
            tagline: "75 dB ultra-quiet creator preamp · capacitive mute & Clipguard heritage",
            matchTokens: ["wave xlr"],
            usbVendorID: 0x0fd9,
            usbProductIDs: [0x007c, 0x009a],
            suggestedMicIDs: ["elgato-wave-dx", "shure-sm7b", "rode-podmic", "shure-mv7-plus"]
        ),
        AudioInterfaceProfile(
            id: "rode-rodecaster-pro-2",
            brand: "RØDE",
            model: "RØDECaster Pro II",
            displayName: "RØDE RØDECaster Pro II",
            shortName: "RØDECaster Pro II",
            category: .broadcast,
            imageName: "rode-rodecaster-pro-2",
            preampChannels: 4,
            maxGainDb: 76,
            tagline: "76 dB Revolution preamps · flagship 6-fader broadcast production deck",
            matchTokens: ["rodecaster pro ii", "rødecaster pro ii", "rodecaster pro 2", "rødecaster pro 2", "rodecaster pro"],
            usbVendorID: 0x19f7,
            usbProductIDs: [0x002d],
            suggestedMicIDs: ["rode-podmic", "shure-sm7b", "rode-podmic-usb", "rode-nt1-gen5"]
        ),
        AudioInterfaceProfile(
            id: "rode-rodecaster-duo",
            brand: "RØDE",
            model: "RØDECaster Duo",
            displayName: "RØDE RØDECaster Duo",
            shortName: "RØDECaster Duo",
            category: .broadcast,
            imageName: "rode-rodecaster-duo",
            preampChannels: 2,
            maxGainDb: 76,
            tagline: "Compact 2-XLR Revolution preamp deck · full Pro II power in half the footprint",
            matchTokens: ["rodecaster duo", "rødecaster duo"],
            usbVendorID: 0x19f7,
            usbProductIDs: [0x0037],
            suggestedMicIDs: ["rode-podmic", "shure-sm7b", "rode-nt1-gen5", "shure-mv7-plus"]
        ),
        AudioInterfaceProfile(
            id: "audient-id4-mk2",
            brand: "Audient",
            model: "iD4 MKII",
            displayName: "Audient iD4 MKII",
            shortName: "Audient iD4",
            category: .desktop,
            imageName: "audient-id4-mk2",
            preampChannels: 1,
            maxGainDb: 58,
            tagline: "Console-grade Class-A Audient preamp inside brushed metal wedge",
            matchTokens: ["audient id4", "id4 mkii", "id4 mk2", "id4"],
            usbVendorID: 0x2708,
            usbProductIDs: [0x0009],
            suggestedMicIDs: ["neumann-tlm103", "lewitt-lct440-pure", "shure-sm7b", "at-2020"]
        ),
        AudioInterfaceProfile(
            id: "audient-evo-4",
            brand: "Audient",
            model: "EVO 4",
            displayName: "Audient EVO 4",
            shortName: "EVO 4",
            category: .desktop,
            imageName: "audient-evo-4",
            preampChannels: 2,
            maxGainDb: 58,
            tagline: "Smartgain dual-XLR desktop interface · effortless clean vocal levels",
            matchTokens: ["audient evo 4", "evo 4", "evo4"],
            usbVendorID: 0x2708,
            usbProductIDs: [0x0006],
            suggestedMicIDs: ["at-2020", "rode-podmic", "shure-sm7b", "lewitt-lct440-pure"]
        ),
        AudioInterfaceProfile(
            id: "ua-volt-2",
            brand: "Universal Audio",
            model: "Volt 2",
            displayName: "Universal Audio Volt 2",
            shortName: "UA Volt 2",
            category: .desktop,
            imageName: "ua-volt-2",
            preampChannels: 2,
            maxGainDb: 55,
            tagline: "Vintage 610 tube preamp mode with retro brushed silver & walnut sides",
            matchTokens: ["volt 2", "volt 276", "volt 1", "volt 176", "volt 4"],
            usbVendorID: 0x2b5a,
            usbProductIDs: [0x0022],
            suggestedMicIDs: ["shure-sm7b", "neumann-tlm103", "ev-re20", "at-2020"]
        ),
        AudioInterfaceProfile(
            id: "ua-apollo-twin-x",
            brand: "Universal Audio",
            model: "Apollo Twin X",
            displayName: "Universal Audio Apollo Twin X",
            shortName: "Apollo Twin X",
            category: .desktop,
            imageName: "ua-apollo-twin-x",
            preampChannels: 2,
            maxGainDb: 65,
            tagline: "Elite Thunderbolt studio converter · Unison preamps & flagship monitoring",
            matchTokens: ["apollo twin x", "apollo twin", "apollo solo", "universal audio apollo"],
            usbVendorID: 0x2b5a,
            usbProductIDs: [],
            suggestedMicIDs: ["neumann-tlm103", "shure-sm7b", "sennheiser-mkh416", "ev-re20"]
        ),
        AudioInterfaceProfile(
            id: "ssl-2-plus-mk2",
            brand: "Solid State Logic",
            model: "SSL 2+ MKII",
            displayName: "SSL 2+ MKII",
            shortName: "SSL 2+ MKII",
            category: .desktop,
            imageName: "ssl-2-plus-mk2",
            preampChannels: 2,
            maxGainDb: 64,
            tagline: "Dual 64 dB SSL preamps with analog Legacy 4K saturation console vibe",
            matchTokens: ["ssl 2+ mkii", "ssl 2+", "ssl 2 mkii", "ssl 2", "solid state logic"],
            usbVendorID: 0x31e9,
            usbProductIDs: [0x0003, 0x0002],
            suggestedMicIDs: ["shure-sm7b", "neumann-tlm103", "ev-re20", "rode-nt1-gen5"]
        ),
        AudioInterfaceProfile(
            id: "motu-m2",
            brand: "MOTU",
            model: "M2",
            displayName: "MOTU M2",
            shortName: "MOTU M2",
            category: .desktop,
            imageName: "motu-m2",
            preampChannels: 2,
            maxGainDb: 60,
            tagline: "ESS Sabre32 DAC clarity · razor-fast color OLED metering & low latency",
            matchTokens: ["motu m2", "motu m4", "motu"],
            usbVendorID: 0x07fd,
            usbProductIDs: [0x0008, 0x000b],
            suggestedMicIDs: ["shure-sm7b", "rode-nt1-gen5", "neumann-tlm103", "at-2020"]
        ),
        AudioInterfaceProfile(
            id: "shure-mvx2u",
            brand: "Shure",
            model: "MVX2U",
            displayName: "Shure MVX2U",
            shortName: "Shure MVX2U",
            category: .inline,
            imageName: "shure-mvx2u",
            preampChannels: 1,
            maxGainDb: 60,
            tagline: "60 dB pocket inline XLR-to-USB-C adapter built specifically for SM7B",
            matchTokens: ["mvx2u", "shure mvx"],
            usbVendorID: 0x14ed,
            usbProductIDs: [0x1013],
            suggestedMicIDs: ["shure-sm7b", "shure-sm7db", "shure-mv7-plus", "rode-podmic"]
        )
    ]

    public static func profile(id: String?) -> AudioInterfaceProfile? {
        guard let id = id, !id.isEmpty else { return nil }
        return all.first { $0.id == id }
    }

    public static func search(_ query: String, brand: String? = nil, category: InterfaceCategory? = nil) -> [AudioInterfaceProfile] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return all.filter { iface in
            if let b = brand, !b.isEmpty, iface.brand.caseInsensitiveCompare(b) != .orderedSame {
                return false
            }
            if let cat = category, iface.category != cat {
                return false
            }
            if q.isEmpty { return true }
            return iface.displayName.lowercased().contains(q)
                || iface.brand.lowercased().contains(q)
                || iface.model.lowercased().contains(q)
                || iface.tagline.lowercased().contains(q)
                || iface.category.rawValue.lowercased().contains(q)
        }
    }

    public static func detect(
        deviceName: String,
        manufacturer: String = "",
        uid: String = "",
        modelUID: String = "",
        usbVendorID: UInt16? = nil,
        usbProductID: UInt16? = nil
    ) -> AudioInterfaceProfile? {
        // 1. Exact USB VID:PID match when available
        if let vid = usbVendorID, let pid = usbProductID {
            if let exact = all.first(where: { $0.usbVendorID == vid && $0.usbProductIDs.contains(pid) }) {
                return exact
            }
        }

        // 2. Longest token match across deviceName, manufacturer, uid, modelUID
        let haystack = "\(deviceName) \(manufacturer) \(uid) \(modelUID)".lowercased()
        let tokenPairs: [(String, AudioInterfaceProfile)] = all.flatMap { iface in
            iface.matchTokens.map { ($0.lowercased(), iface) }
        }.sorted { $0.0.count > $1.0.count }

        for (token, iface) in tokenPairs {
            if haystack.contains(token) {
                return iface
            }
        }

        // 3. Brand-family sensible fallback for unlisted models
        if haystack.contains("scarlett") || (haystack.contains("focusrite") && !haystack.contains("vocaster")) {
            return profile(id: "focusrite-scarlett-4i4-3rd")
        }
        if haystack.contains("rodecaster") || haystack.contains("rødecaster") || haystack.contains("rode caster") {
            return profile(id: "rode-rodecaster-pro-2")
        }
        if haystack.contains("audient") {
            return profile(id: "audient-id4-mk2")
        }
        if haystack.contains("universal audio") || haystack.contains("apollo") {
            return profile(id: "ua-apollo-twin-x")
        }
        return nil
    }
}

public enum InterfaceImageLoader {
    private static let cache = NSCache<NSString, NSImage>()

    public static func imageURL(forImageName name: String) -> URL? {
        if let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Interfaces") {
            return url
        }
        if let resURL = Bundle.main.resourceURL {
            let candidates = [
                resURL.appendingPathComponent("VoxCore_VoxCoreCore.bundle/Contents/Resources/Interfaces/\(name).png"),
                resURL.appendingPathComponent("VoxCore_VoxCoreCore.bundle/Interfaces/\(name).png"),
                resURL.appendingPathComponent("Interfaces/\(name).png")
            ]
            for url in candidates where FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    public static func image(forImageName name: String) -> NSImage? {
        if let cached = cache.object(forKey: name as NSString) {
            return cached
        }
        guard let url = imageURL(forImageName: name),
              let img = NSImage(contentsOf: url) else {
            return nil
        }
        cache.setObject(img, forKey: name as NSString)
        return img
    }
}
