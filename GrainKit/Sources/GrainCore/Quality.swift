import Foundation

/// Вертикальное разрешение видео.
public enum Resolution: Int, Sendable, Codable, CaseIterable, Comparable {
    case sd480 = 480
    case hd720 = 720
    case fhd1080 = 1080
    case uhd2160 = 2160

    public static func < (a: Resolution, b: Resolution) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .sd480: "480p"
        case .hd720: "720p"
        case .fhd1080: "1080p"
        case .uhd2160: "2160p"
        }
    }
}

/// Откуда снят материал. Определяет потолок качества сильнее, чем разрешение:
/// WEB-DLRip 1080p заметно хуже BDRemux 1080p.
public enum Source: String, Sendable, Codable, CaseIterable {
    case bdRemux, bluRay, bdRip, webDL, webDLRip, webRip, hdRip
    case hdtv, hdtvRip, dvdRip, dvd, satRip, tvRip, vhsRip
    case telesync, cam

    /// Грубый ранг источника, 0...100.
    public var tier: Int {
        switch self {
        case .bdRemux: 100
        case .bluRay: 95
        case .bdRip: 85
        case .webDL: 82
        case .webDLRip: 70
        case .webRip: 68
        case .hdRip: 60
        case .hdtv, .hdtvRip: 55
        case .dvd: 40
        case .dvdRip: 38
        case .satRip: 30
        case .tvRip: 28
        case .vhsRip: 12
        case .telesync: 5
        case .cam: 0
        }
    }

    /// Экранка: снято с экрана кинотеатра. Прячем по умолчанию.
    public var isScreener: Bool { self == .cam || self == .telesync }

    public var label: String {
        switch self {
        case .bdRemux: "BDRemux"
        case .bluRay: "Blu-ray"
        case .bdRip: "BDRip"
        case .webDL: "WEB-DL"
        case .webDLRip: "WEB-DLRip"
        case .webRip: "WEBRip"
        case .hdRip: "HDRip"
        case .hdtv: "HDTV"
        case .hdtvRip: "HDTVRip"
        case .dvdRip: "DVDRip"
        case .dvd: "DVD"
        case .satRip: "SATRip"
        case .tvRip: "TVRip"
        case .vhsRip: "VHSRip"
        case .telesync: "TS"
        case .cam: "CAMRip"
        }
    }
}

public enum VideoCodec: String, Sendable, Codable, CaseIterable {
    case h264, h265, av1, vc1, mpeg2, xvid, divx

    public var label: String {
        switch self {
        case .h264: "H.264"
        case .h265: "HEVC"
        case .av1: "AV1"
        case .vc1: "VC-1"
        case .mpeg2: "MPEG-2"
        case .xvid: "XviD"
        case .divx: "DivX"
        }
    }

    /// Умеет ли аппаратный декодер Apple тянуть этот кодек.
    /// Всё остальное декодируется программно и греет устройство.
    public var hasAppleHardwareDecoder: Bool { self == .h264 || self == .h265 }
}

public enum DynamicRange: String, Sendable, Codable, CaseIterable {
    case sdr, hdr10, hdr10plus, dolbyVision, hlg

    public var label: String {
        switch self {
        case .sdr: "SDR"
        case .hdr10: "HDR10"
        case .hdr10plus: "HDR10+"
        case .dolbyVision: "Dolby Vision"
        case .hlg: "HLG"
        }
    }
}
