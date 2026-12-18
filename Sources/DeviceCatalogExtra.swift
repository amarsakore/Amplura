// Models missing from the generated catalog, by product ID. Names and built-in EQ presets come from
// QuickBuds' model list (https://github.com/spizganed/QuickBuds), which takes them from HeyMelody
// and realme Link. These are facts about the devices; no QuickBuds code is used.
//
// Noise control uses the brand's shared layout, as for any unknown model, so nothing that works
// today is taken away; the buds' own answers decide what shows.

extension DeviceCatalog {
    private static let realmePresets: [(UInt8, Int)] = [(0, 101), (1, 102), (2, 103), (3, 104)]

    private static func extra(_ name: String, _ brand: Brand, eq: [(UInt8, Int)] = []) -> DeviceModel {
        let base = brand == .realme ? genericRealme : generic
        return DeviceModel(name: name, brand: brand, modeTypes: base.modeTypes, setBits: base.setBits,
                           reportedBits: base.reportedBits, eqPresets: eq, features: nil)
    }

    static let extraModels: [String: DeviceModel] = [
        "050010": extra("OPPO Enco Quiet", .oppo),
        "050412": extra("realme Buds Wireless 2S", .realme),
        "050414": extra("OnePlus Bullets Wireless Z2", .oneplus),
        "050810": extra("OPPO Enco M32", .oppo),
        "050C12": extra("realme Buds Wireless 3 Neo", .realme, eq: realmePresets),
        "051812": extra("realme Buds Wireless 6 Neo", .realme, eq: realmePresets),
        "051C52": extra("realme Buds Wireless 6", .realme, eq: realmePresets),
        "060020": extra("realme Buds T100", .realme),
        "060412": extra("OPPO O-Free", .oppo),
        "060812": extra("realme Buds Air 3", .realme),
        "060C12": extra("realme Buds Q2s", .realme),
        "061010": extra("OPPO Enco W11", .oppo),
        "061012": extra("realme Buds Air 3S", .realme, eq: realmePresets),
        "061412": extra("realme Buds T100", .realme),
        "061812": extra("realme Buds Air 3 Neo", .realme),
        "061814": extra("OnePlus Buds N", .oneplus, eq: [(0, 11), (1, 12), (2, 14), (3, 13)]),
        "062812": extra("realme Buds T110", .realme),
        "062C10": extra("OPPO Enco W31 Lite", .oppo),
        "064412": extra("realme Buds T01", .realme),
        "065052": extra("realme Buds T200 Lite", .realme, eq: realmePresets),
        "065C12": extra("realme Buds Clip", .realme, eq: realmePresets),
        "066012": extra("realme TechLife Buds", .realme, eq: realmePresets),
        "06E410": extra("OnePlus Buds Clip", .oneplus, eq: [(0, 11), (2, 14), (3, 34), (4, 30)]),
    ]
}
