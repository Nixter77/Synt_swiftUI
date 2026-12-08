//
//  FactoryGoldenTests.swift
//  Bit-exact render hashes for every factory preset (non-Init only).
//  History: recaptured in SYNT_30, SYNT_35/36/37, and SYNT_66 after the factory dynamics pass.
//
//  How to re-capture (factory only, never Init):
//    run Synt_swiftUITests -only-testing:Synt_swiftUITests/FactoryGoldenTests;
//    each mismatch prints "<name> changed: 0x<hash>" — paste the new values below.
//    Init lives in InitGoldenTests.swift and is never re-captured.
//

import Foundation
@testable import SynthCore
import Testing
@testable import Synt_swiftUI

@MainActor
struct FactoryGoldenTests {
    static let golden: [String: UInt64] = [
        "Clean Sub": 0x6574023df01f998e,
        "Velvet Acid": 0x5e66411fd83c1f4c,
        "Round Reese": 0xdd3a9c42c7242a4,
        "Wavetable Growl": 0x7812acad8015ba37,
        "Muted Funk": 0xfac2ec7bd7bf8521,
        "Soft 808": 0xcf31edd4c793a6f3,
        "Silk Lead": 0x7aa81ba9d45a096e,
        "Crystal Lead": 0xdc3de9e59caa0358,
        "Warm Mono": 0xfcc438b35de909ee,
        "Arp Cascade": 0xd827e1c1076b5d64,
        "Supersaw Soft": 0xbf7e909afb2a5fa1,
        "PWM Whisper": 0x72f5bda6691b4dbb,
        "Cloud Bed": 0x11df13cc57200b96,
        "Glass Horizon": 0x409cd1de20403a17,
        "Analog Drift": 0xb75e741ada627ca4,
        "Noir Pad": 0x2fea2721a2fd9868,
        "Air Choir": 0xd8342fedf56a5d28,
        "Slow Motion": 0x2bbb3f4095361b29,
        "Soft EP": 0x84427e95d3c95d3c,
        "Organ Soft": 0x64e7e70e44c520f2,
        "Clav Tick": 0xcd07a343497644ba,
        "Bell Keys": 0x72b50d30586decbd,
        "Rhodes Warm": 0x4447ce14589bf177,
        "Nylon Pluck": 0x7e9ac68275f3be83,
        "Steel Spark": 0xc4c74e16230f72ba,
        "Kalimba Soft": 0x455b61b2012160a0,
        "WT Pluck": 0x433436e7b33486c8,
        "Muted Guitar": 0xe3b19c9a80e86ddc,
        "Section Soft": 0x29aeeaa8f117983f,
        "Cello Warm": 0x34a87ccfb6d9355e,
        "High Ensemble": 0x237b31f51ae77a1e,
        "Tremolo Strings": 0xb6bb218ecfe81e10,
        "WT Orchestra": 0xc4b100e0adc13578,
        "Shimmer Rise": 0xa262b9995b11e0df,
        "Noise Sweep": 0x3bfcfbc985cb9606,
        "Glitch Arp": 0xe3ed8c1bfafd1515,
        "Deep Drone": 0x2a76ca2281e70365,
        "Space Pluck FX": 0x322fd0881b0a702b,
        // Showcase library (2026-10-13), captured at first add.
        "Rubber Wobble": 0xafba81e67ad69a70,
        "PWM Sub Pulse": 0x81c8ee47ae187ee0,
        "Snap Resonator": 0xe96bdb702acc9cad,
        "Vox Morph Lead": 0xa3947d48f932ae71,
        "Delayed Vibrato": 0x8acd0291b503d82f,
        "Fifth Sync Lead": 0xc819db05df3398,
        "Phase Cathedral": 0xa4ad14692da73d8c,
        "Breathing Glass": 0xf77688ee21f10624,
        "Tidal Pad": 0xd2a85d317b7ec314,
        "Phaser Rhodes": 0x95f2baa45f366f6e,
        "Wurli Tremolo": 0x1082cf0dc3dc78b4,
        "Velvet Clav": 0x6303e23400de6788,
        "Pan Ping Pluck": 0x2eb46d7968361994,
        "Flange Harp": 0xbb48d4a4b2803f4d,
        "Bit Pluck Arp": 0xb6e48155e316c6db,
        "Chamber Swell": 0xfbd0a2ff07c64c55,
        "Phased Violins": 0x1324a13e4ba6ee07,
        "Siren Drift": 0xc6b52f60b8d0f867,
        "Jet Flanger": 0xdd78bcfc6f49ebf0,
        "Random Bloom": 0x4e70fd2864742e90,
        // Library to 100 (2026-10-18), captured at first add.
        "Acid Squelch": 0x497035a6e06d9142,
        "Hollow Pulse Bass": 0xe8a66e50fbd5579c,
        "Fat Unison Bass": 0x2d97cbefbc2b86de,
        "Finger Pluck Bass": 0x235c808f493a9acb,
        "Wavefold Bass": 0xf638609c185b937a,
        "Dub Wobble": 0xe1fe32453296733c,
        "Chip Square Lead": 0x75f6ddf1598795ed,
        "Glide Saw Lead": 0xa503ccad296f171d,
        "Breathy Flute": 0x57a2ef02cfdc4d64,
        "Overdrive Lead": 0xb5d76a6a1cfd75ef,
        "Whistle Lead": 0xf1669a49fc6e2b62,
        "Nasal Band Lead": 0x9bf0b2e5a51bc636,
        "Soft Saw Pad": 0x4dce47d755f0cbc3,
        "Sine Glass Pad": 0x52fc2cfe6cb0086d,
        "Dark Choir": 0x7b0193eb5614a8e7,
        "Pulse Sweep Pad": 0x43f50f472104a38c,
        "Night Swell": 0x2053e509b3100086,
        "Toy Piano": 0x8a96cf08f5ea3e1b,
        "Digital EP": 0x4af7fd1129b77fc7,
        "Rotary Organ": 0x9491f564450913,
        "Bright Harpsi": 0xb3c59c3151a9793,
        "Mellow Vibes": 0x45e11e35e1127bf4,
        "Koto Pluck": 0x8efc31274c94b85d,
        "Marimba": 0x39ba35a01f85ce66,
        "Harp Glimmer": 0x429187069bc6b205,
        "Muted Synth Pluck": 0xe20655d9bd7c974e,
        "Echo Pluck": 0x17c75095df3cf3fe,
        "Slow Violas": 0x3ef4fd82a2789ce3,
        "Pizzicato": 0x2ed44eb538ca9e35,
        "Solo Cello": 0x1a1be2b9d4a7dbd0,
        "String Machine": 0x4ebc7c9bb3d5c0c1,
        "Brass Stab": 0x266f03b9d3eedf06,
        "Soft Horns": 0x6eee085873f2dc0f,
        "Trumpet Lead": 0x25398d3b400c2417,
        "Synth Brass Pad": 0xf5a85497a2850079,
        "Low Tuba": 0xe1a6cd1f557454c3,
        "Up Arp Pluck": 0x1eda2fc6ffa75ed2,
        "Down Arp Bells": 0x9a3a8d6acc6ff32f,
        "Random Sparkle": 0x1fa367585d54f5b8,
        "UpDown Bass Arp": 0xe8c4c545bffc7026,
        "Laser Zap": 0x5d272fc45df5a200,
        "Wind Gust": 0xa8d6b64e3c74b8ef,
        // Stage 8 demos, captured when the three patches were added.
        "Serial Glass Bass": 0x87322ec7e991183a,
        "Vowel Ah Lead": 0x6bbf8f43e1e88aa2,
        "MSEG Drift": 0x165d7f6838044b33,
    ]

    @Test func factoryPresetsRenderBitIdenticalToGolden() {
        let presets = SynthPreset.factoryPresets
        #expect(presets.count == Self.golden.count)
        #expect(Self.golden["Init"] == nil)
        for p in presets {
            let h = InitGoldenTests.renderHash(p)
            #expect(h == Self.golden[p.name], "\(p.name) changed: 0x\(String(h, radix: 16))")
        }
    }
}
