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
        "Clean Sub": 0x287c047a795f89ce,
        "Velvet Acid": 0xdee0c15a3ce1455f,
        "Round Reese": 0xdd9b930ce48e5c9a,
        "Wavetable Growl": 0xfce75c096e291d1f,
        "Muted Funk": 0x396a04d43824f5a0,
        "Soft 808": 0x9af4977e0946c14f,
        "Silk Lead": 0x9d95a9ece8b1c3b1,
        "Crystal Lead": 0xc9d0501aa1dd87b7,
        "Warm Mono": 0x61440549f6e2c8d7,
        "Arp Cascade": 0xd050910f6c767d4d,
        "Supersaw Soft": 0xd5d3f0ea8829e536,
        "PWM Whisper": 0x4a85452a8233feb9,
        "Cloud Bed": 0x9d2fb1ed24c0063a,
        "Glass Horizon": 0x871e2db3138246ed,
        "Analog Drift": 0x41866fa62286b0b4,
        "Noir Pad": 0xdb15d891d1f7e3ff,
        "Air Choir": 0x6dc65f1ddc912455,
        "Slow Motion": 0xf2ed7c0aff350b89,
        "Soft EP": 0x49aa46dddffd25bf,
        "Organ Soft": 0xe7cadab2db0896d6,
        "Clav Tick": 0xd86063dfa74d8329,
        "Bell Keys": 0x37ce46bfbc7d7416,
        "Rhodes Warm": 0x7da302e6d6e16cfe,
        "Nylon Pluck": 0x769ddf8ac24d7ff6,
        "Steel Spark": 0xe687ca634d3f1be7,
        "Kalimba Soft": 0x9a8129877d82d51a,
        "WT Pluck": 0x9ceb7fe655b2be2b,
        "Muted Guitar": 0x81f0b4d74b886384,
        "Section Soft": 0xef5e8ba2c23b47a1,
        "Cello Warm": 0x5f319235015d3133,
        "High Ensemble": 0x424e3bdad9865999,
        "Tremolo Strings": 0xb47a76906c65439,
        "WT Orchestra": 0xf23d41e476919fd3,
        "Shimmer Rise": 0xa71c48b6213932a5,
        "Noise Sweep": 0x82af775e5be1e0d4,
        "Glitch Arp": 0x1abfa8e15f3cfbf6,
        "Deep Drone": 0x4dbaf34beaa66563,
        "Space Pluck FX": 0x9c1bda7f8c872325,
        // Showcase library (2026-10-13), captured at first add.
        "Rubber Wobble": 0xf58dd6dfbd487d24,
        "PWM Sub Pulse": 0x1ac34846044ef72e,
        "Snap Resonator": 0xf4643d1d4afb336e,
        "Vox Morph Lead": 0xb0510bd9fe4febf5,
        "Delayed Vibrato": 0x6639f6bca12f7e29,
        "Fifth Sync Lead": 0xf594baac36fded38,
        "Phase Cathedral": 0xccbc712c481ad35,
        "Breathing Glass": 0xeabfc413ac7ebd0d,
        "Tidal Pad": 0xc6d6be70073e5f95,
        "Phaser Rhodes": 0xbffdb2e4da6c88fe,
        "Wurli Tremolo": 0xa8e8f014ee263440,
        "Velvet Clav": 0x446a86745e9fd9bc,
        "Pan Ping Pluck": 0x88e514a1ecfc290a,
        "Flange Harp": 0x82f0e57e144ec92d,
        "Bit Pluck Arp": 0x457b584d52bab6a3,
        "Chamber Swell": 0x8692b244c8bcb3fc,
        "Phased Violins": 0xa54001033c07fedb,
        "Siren Drift": 0xd7b3f5ac9dae6f4b,
        "Jet Flanger": 0x22895897c268c69c,
        "Random Bloom": 0x206c11cbfee5912f,
        // Library to 100 (2026-10-18), captured at first add.
        "Acid Squelch": 0x737beff52873ddaa,
        "Hollow Pulse Bass": 0x76fea8b0e93aa56,
        "Fat Unison Bass": 0x12d6711135a3be4e,
        "Finger Pluck Bass": 0x1adddc7893db6359,
        "Wavefold Bass": 0x9e198514a1e4c6e5,
        "Dub Wobble": 0x5640a60cff2aa64a,
        "Chip Square Lead": 0x9a10f180dcad7cb0,
        "Glide Saw Lead": 0xcec3c924a52c7870,
        "Breathy Flute": 0xf354becb68a6d20c,
        "Overdrive Lead": 0x2e65407e82e1c1a4,
        "Whistle Lead": 0x61f949f9a17e1c3a,
        "Nasal Band Lead": 0x8fe22d9a42e28e1e,
        "Soft Saw Pad": 0x57507cea4e310ee8,
        "Sine Glass Pad": 0x216c2af885c05ce4,
        "Dark Choir": 0xfdee5294f6f5bf39,
        "Pulse Sweep Pad": 0x1b51b1abbd83cbaf,
        "Night Swell": 0xe5031e7aa9522bf3,
        "Toy Piano": 0x9b2ed0339e9688c8,
        "Digital EP": 0x722d7aa1eb2d25f5,
        "Rotary Organ": 0xf383b2776e48a297,
        "Bright Harpsi": 0x27a090c0d7362332,
        "Mellow Vibes": 0xe25a4a33eea3457a,
        "Koto Pluck": 0x367b95777e831504,
        "Marimba": 0x2e053890d75e4c3e,
        "Harp Glimmer": 0xfd90664856e311cf,
        "Muted Synth Pluck": 0x61e2dd0a9ff23335,
        "Echo Pluck": 0xd13582c979ad329d,
        "Slow Violas": 0x1a3047b108dbb024,
        "Pizzicato": 0x2b94fe3d79a2b48e,
        "Solo Cello": 0xb8d99cd324074b08,
        "String Machine": 0x44ebf2894b26dde4,
        "Brass Stab": 0xcc21302318782782,
        "Soft Horns": 0x212fff07b15f77be,
        "Trumpet Lead": 0xfb4bb784cd009cab,
        "Synth Brass Pad": 0x133d9f9e9d0cf3ba,
        "Low Tuba": 0x18b6f849f1bebc8e,
        "Up Arp Pluck": 0x4dacf05010cb0042,
        "Down Arp Bells": 0x9c1bda7f8c872325,
        "Random Sparkle": 0xb8332e0c34e17732,
        "UpDown Bass Arp": 0x9c1bda7f8c872325,
        "Laser Zap": 0xae631cdbe06814b5,
        "Wind Gust": 0xbdb45542de9abf3f,
        // Stage 8 demos, captured when the three patches were added.
        "Serial Glass Bass": 0x75cc10c06f4ea95c,
        "Vowel Ah Lead": 0xc925927aee6968b1,
        "MSEG Drift": 0xda2c57d6c1520dce,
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
