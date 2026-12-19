import Foundation

/// The pixel art, from github.com/pedrompeixoto/ai-observability-poc. Its
/// colors belong to the pictures, so they aren't design tokens. See "Agents"
/// in DESIGN.md.
nonisolated enum AgentArt {
    /// On a 48 × 48 grid.
    static let cat: [PixelLayer] = [
        PixelLayer(0x080F1C, "M41 28h5v3h1v4h1v5h-2v3h-3v2h-9v-5h7v-2h1v-4h-2v-4h1zM15 32h19v3h3v3h2v6h-2v2H14v-2h-4v-6h2v-3h3z"),
        PixelLayer(0x37475E, "M43 32h3v3h1v4h-2v3h-3v2h-8v-2h7v-2h2v-3h1v-3h-1zM16 33h16v3h3v3h2v4h-2v2h-8v-1h-3v1H15v-2h-3v-4h2v-3h2z"),
        PixelLayer(0x617792, "M44 35h3v1h-3zm-3 5h4v1h-4z"),
        PixelLayer(0x080F1C, "M8 2h7v1h2v2h2v2h2v1h6V7h2V5h2V3h2V2h7v2h2v11h1v3h1v4h1v6h-1v2h-2v2h-3v2h-4v1H13v-1H9v-2H6v-2H4v-2H3v-6h1v-4h1v-3h1V4h2z"),
        PixelLayer(0x60758F, "M9 3h5v1h2v2h2v2h2v1h8V8h2V6h2V4h2V3h5v2h2v11h1v3h1v4h1v4h-1v2h-2v2h-3v2h-4v1H14v-1h-4v-2H7v-2H5v-2H4v-4h1v-4h1v-3h1V5h2z"),
        PixelLayer(0x95A9C1, "M9 4h3v1H9zm25 0h4v1h-4zM12 11h7V9h10v2h7v2H12zM6 22h1v5H6z"),
        PixelLayer(0x35465D, "M38 15h2v3h1v3h2v6h-2v2h-2v2h-4v2H13v-2h20v-1h4v-3h2v-8h-1z"),
        PixelLayer(0x080F1C, "M12 16h24v1h2v2h1v8h-1v2h-2v1H12v-1h-2v-2H9v-8h1v-2h2z"),
        PixelLayer(0x26394E, "M12 17h24v1H13v1h-1zm-1 10h1v1h-1zm25 0h1v1h-1z"),
        PixelLayer(0xAFC0D3, "M6 23h2v1H6zm1 3h1v1H7zm33-3h2v1h-2zm0 3h1v1h-1z"),
    ]

    /// The front paws while the cat sits.
    static let leftPaw: [PixelLayer] = [
        PixelLayer(0x617792, "M15 39h5v1h3v3h-8z"),
        PixelLayer(0x26354A, "M18 42h1v2h-1zm3 0h1v2h-1z"),
    ]
    static let rightPaw: [PixelLayer] = [
        PixelLayer(0x617792, "M30 41h5v3h-7v-2h2z"),
        PixelLayer(0x26354A, "M31 42h1v2h-1zm3 0h1v2h-1z"),
    ]

    /// The keyboard a working cat types on, and a paw that's on its keys. The
    /// other paw is the same picture, moved by `typingReach`.
    static let catKeyboard: [PixelLayer] = [
        PixelLayer(0x080F1C, "M9 42h31v6H9z"),
        PixelLayer(0x4A607D, "M10 43h29v4H10z"),
        PixelLayer(0xA2B3CC, "M11 44h2v1h-2zm3 0h2v1h-2zm3 0h2v1h-2zm3 0h2v1h-2zm3 0h2v1h-2zm3 0h2v1h-2zm3 0h2v1h-2zm3 0h2v1h-2zm3 0h2v1h-2zM12 46h3v.5h-3zm4 0h16v.5H16zm17 0h3v.5h-3z"),
    ]
    static let typingPaw: [PixelLayer] = [
        PixelLayer(0x080F1C, "M13 38h7v1h1v6h-1v1h-7v-1h-1v-6h1z"),
        PixelLayer(0x95A9C1, "M13 39h7v6h-7z"),
        PixelLayer(0xC6D5E8, "M14 39h5v1h-5z"),
        PixelLayer(0x35465D, "M15 43h1v2h-1zm2 0h1v2h-1z"),
    ]
    static let typingReach: CGFloat = 16
    static let typingLift: CGFloat = -3

    /// A raised paw at the outer end of a wave. At the inner end it's the same
    /// picture, moved by `waveReach`, on its own arm.
    static let wavingPaw: [PixelLayer] = [
        PixelLayer(0x080F1C, "M2 15h6v1h1v1h1v6h-1v1h-1v1h-6v-1h-1v-1h-1v-6h1v-1h1z"),
        PixelLayer(0x95A9C1, "M2 16h6v1h1v6h-1v1h-6v-1h-1v-6h1z"),
    ]
    static let wavingPads = PixelPath("M3 20h4v3h-4zm-1-2h1v1h-1zm2-1h2v1h-2zm3 1h1v1h-1z")
    static let waveReach = CGPoint(x: 2, y: -3)
    static let outerArm: [PixelLayer] = [
        PixelLayer(0x080F1C, "M3 24h6v3h2v4h1v4h2v5H7v-5H5v-4H4v-4H3z"),
        PixelLayer(0x95A9C1, "M4 23h4v5h2v4h1v4h2v3H8v-3H6v-4H5v-4H4z"),
    ]
    static let innerArm: [PixelLayer] = [
        PixelLayer(0x080F1C, "M5 21h6v6h1v7h2v6H7v-5H6v-6H5z"),
        PixelLayer(0x95A9C1, "M6 20h4v8h1v7h2v4H8v-5H7v-6H6z"),
    ]

    static let collar = PixelPath("M21 36h8v2h-8z")
    static let ears = PixelPath("M10 6h2v1h2v2h2v2h-6zm26 0h2v5h-6V9h2V7h2zM42 29h4v3h-4z")

    static let workingEyes = PixelPath("M13 22h1v-1h5v1h1v4h-7zm14 0h1v-1h5v1h1v4h-7z")
    static let workingShine = PixelPath("M14 22h2v1h-2zm14 0h2v1h-2z")
    static let workingLids = PixelPath("M13 26h6v1h-6zm15 0h6v1h-6z")
    static let waitingEyes = PixelPath("M14 20h4v1h1v6h-1v1h-4v-1h-1v-6h1zm16 0h4v1h1v6h-1v1h-4v-1h-1v-6h1z")
    static let waitingShine = PixelPath("M14 21h1v2h-1zm16 0h1v2h-1z")
    static let waitingMark = PixelPath("M44 5h1v3h-1zm2 4h2v1h-2z")
    static let finishedEyes = PixelPath("M15 23h3v1h1v1h1v1h1v1h1v-1h1v-1h1v-1h1v-1h1v-1h1v-1h1v-1h4v2h-1v1h-1v1h-1v1h-1v1h-1v1h-1v1h-1v1h-1v1h-4v-1h-1v-1h-1v-1h-1v-1h-2z")
    static let idleEyes = PixelPath("M13 26h6v1h-6zm15 0h6v1h-6z")

    /// One row of three desks, 240 × 120.
    static let room: [PixelLayer] = [
        PixelLayer(0x162137, "M0 0h240v120h-240z"),
        PixelLayer(0x314462, "M0 10h3v3h3v3h228v-3h3v-3h3v93H0z"),
        PixelLayer(0x253B61, "M8 14h224v42H8z"),
        PixelLayer(0x30476C, "M11 45v-8h4v-4h3v8h10V31h7v8h9V29h5v-5h4v21zm77 0V28h8v5h8v12zm57 0V31h8v7h9v7zm61 0V24h4v-3h6v24z"),
        PixelLayer(0x1E3050, "M8 35h8v-7h9v13h9v-6h10v5h11V24h8v-4h8v18h9v-6h12v8h8V30h6v-8h14v18h13V28h8v7h9v9h11V25h12v-7h9v15h13v-5h12v15h8V30h11v9h6v17H8z"),
        PixelLayer(0x263B5D, "M17 29h2v20h-2zm38-4h3v26h-3zm9-4h2v15h-2zm37 10h2v22h-2zm6-8h3v27h-3zm28 7h2v20h-2zm27-4h2v24h-2zm12-7h2v13h-2zm22 10h2v19h-2zm20 2h2v19h-2z"),
        PixelLayer(0x4D6488, "M20 24h.5v4H20zm47-8h.5v4H67zm46 2h.5v4h-.5zm65-3h.5v3h-.5zm46 11h.5v4h-.5z"),
        PixelLayer(0x435E84, "M23 36h1v1h-1zm15 3h2v.5h-2zm20 1h2v1h-2zm6-4h2v.5h-2zm47-6h2v.5h-2zm27 6h2v1h-2zm5 4h1v1h-1zm27 5h2v1h-2zm31-9h2v1h-2zm18 3h1v1h-1z"),
        PixelLayer(0x6CC7FC, "M60 30h2v2h-2zm55-3h2v2h-2zm51 6h2v2h-2zm9-9h2v2h-2zm1 9h2v2h-2zm46 2h2v2h-2z"),
        PixelLayer(0xDC78CF, "M19 33h2v2h-2zm45-9h2v2h-2zm3 8h2v2h-2zm18 8h2v2h-2zm4-4h2v2h-2zm115-2h2v2h-2zm6 9h2v2h-2zm12 2h2v2h-2z"),
        PixelLayer(0x0D1729, "M6 11h228v3H6zm0 3h3v41H6zm224 0h4v41h-4zM6 54h228v4H6zm73-40h3v40h-3zm77 0h3v40h-3z"),
        PixelLayer(0x4A607F, "M6 57h228v.5H6zm75-43h.5v40H81zm77 0h.5v40h-.5z"),
        PixelLayer(0x3C5071, "M10 68h21v.5H10zm199 0h21v.5h-21z"),
        PixelLayer(0xC5D5EA, "M26 5h31v1H26zm78 0h31v1h-31zm78 0h31v1h-31z"),
        PixelLayer(0x435B7B, "M29 6h25v1H29zm78 0h25v1h-25zm78 0h25v1h-25z"),
        PixelLayer(0x293D59, "M0 86h240v18H0z"),
        PixelLayer(0x344B6A, "M0 86h240v.5H0zm0 11h240v.5H0zm15-10h.5v10H15zm104 0h.5v10h-.5zm104 0h.5v10h-.5z"),
        PixelLayer(0x121E31, "M0 103h240v17H0z"),
        PixelLayer(0x090F1D, "M0 119h240v1H0z"),
        PixelLayer(0x16283C, "M232 91h7v11h-7z"),
        PixelLayer(0x5B7595, "M233 92h5v9h-5z"),
        PixelLayer(0x65C479, "M235 89v-6h1v-4h2v-2h2v4h-2v3h-1v5zm0 0h-1v-3h-1v-3h-2v-2h-1v4h2v3h2v1z"),
    ]

    /// A desk is 72 wide and starts at the row's top.
    static let chair: [PixelLayer] = [
        PixelLayer(0x0C1424, "M6 71h5v2h3v11h10v4h-4v9h5v4H8v-4h5v-9H8v-9H6z"),
        PixelLayer(0x344763, "M7 72h4v2h2v12H9v-8H7zm7 13h9v2h-9zm1 3h2v10h-2zm-6 10h14v2H9z"),
        PixelLayer(0x61748D, "M7.5 72.5h3v.5h-3zM9.5 98.5h2v.5h-2zm11 0h2v.5h-2z"),
    ]

    static let monitor: [PixelLayer] = [
        PixelLayer(0x0B1322, "M33.5 60.5h35v24H54v2h5v2H43v-2h5v-2H33.5z"),
        PixelLayer(0x6B829F, "M34 61h34v23H34z"),
        PixelLayer(0xA0B2CA, "M34 61h34v.5H34zm0 .5h.5v22H34z"),
        PixelLayer(0x435A76, "M67.5 61.5h.5V84H34v-.5h33.5z"),
        PixelLayer(0x0B1425, "M35 62h32v21H35z"),
        PixelLayer(0x4A607D, "M49 84h4v3h-4z"),
        PixelLayer(0x97A9C1, "M49 85h.5v1.5H49zm-5.5 1.5h15v.5h-15z"),
    ]

    static let desk: [PixelLayer] = [
        PixelLayer(0x0A1221, "M4 86h66v6h-3v11H5V92H4z"),
        PixelLayer(0x647C9D, "M5 87h64v3H5z"),
        PixelLayer(0x8CA1BD, "M5.5 87h63v.5h-63z"),
        PixelLayer(0x415874, "M5 89.5h64v.5H5z"),
        PixelLayer(0x263951, "M7 91h58v2H7zm0 2h7v8H7zm51 0h7v8h-7z"),
        PixelLayer(0x3D5473, "M14 92h44v8H14z"),
        PixelLayer(0x536C8B, "M15 92.5h42v.5H15zm0 6h42v.5H15zm1-4h.5v.5H16zm39 0h.5v.5H55z"),
        PixelLayer(0x263951, "M61 84h4v.5h1v1h-.5v.5H65v1h-4z"),
        PixelLayer(0xA2B3CC, "M61.5 84.5h3v2h-3zm3 .5h1v.5h-1z"),
        PixelLayer(0xC6D5E8, "M62 84.5h2.5v.5H62z"),
    ]

    /// In front of the monitor, until the cat pulls it over to type.
    static let deskKeyboard: [PixelLayer] = [
        PixelLayer(0x263951, "M35 84.5h10v2H35z"),
        PixelLayer(0xA2B3CC, "M36 85h1v.5h-1zm2 0h1v.5h-1zm2 0h1v.5h-1zm2 0h2v.5h-2z"),
    ]

    static let questionMark = PixelPath("M1 0h3v1h1v2H4v1H3v1H2V3h2V1H1v1H0V1h1zm1 6h1v1H2z")
    static let checkmark = PixelPath("M5 1h2v1H6v1H5v1H4v1H3v1H2V5H1V4H0V3h2v1h1V3h1V2h1z")

    /// A session's collar, so cats can be told apart.
    static let collars: [UInt32] = [0x6A6FE0, 0x16998C, 0xD4752C, 0xB66989, 0x5389BF, 0xA7842A, 0x548B64, 0x9076B4]
}
