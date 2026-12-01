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
        "Clean Sub": 0xe9add3e6fc162f23,
        "Velvet Acid": 0x71071dfc27d790fc,
        "Round Reese": 0xea6dd16e726aed61,
        "Wavetable Growl": 0x5d26d2cba1ffb611,
        "Muted Funk": 0xb3f8484c98c8f5f7,
        "Soft 808": 0xb7ae05152a7d003,
        "Silk Lead": 0x2dceda8fcb9c3705,
        "Crystal Lead": 0xabca5c169561e1c4,
        "Warm Mono": 0xb66f314a87d179d0,
        "Arp Cascade": 0x88d51630ad04fb48,
        "Supersaw Soft": 0xda4a2a85b5a860ae,
        "PWM Whisper": 0xcf755974668905d9,
        "Cloud Bed": 0x3116069ac9bcfb2f,
        "Glass Horizon": 0xf9486b519adad62d,
        "Analog Drift": 0x971b16c85c4c6e22,
        "Noir Pad": 0xb172faf76746d1c2,
        "Air Choir": 0x8a2f69b3648419ed,
        "Slow Motion": 0x2233060c49013fcb,
        "Soft EP": 0xfef4891df8f158f6,
        "Organ Soft": 0xb26fa262a7cff564,
        "Clav Tick": 0x7d38c3afff27214a,
        "Bell Keys": 0x9f173e031aa67dd1,
        "Rhodes Warm": 0xa176b301d43b8a51,
        "Nylon Pluck": 0x8c3965f8af75f1c1,
        "Steel Spark": 0x6ee53b1952ed63c6,
        "Kalimba Soft": 0x46d01578df110936,
        "WT Pluck": 0xfcc712fdd48e51d6,
        "Muted Guitar": 0x857f8c2147b00d2a,
        "Section Soft": 0xd47686d529bda752,
        "Cello Warm": 0x57e03394085d872a,
        "High Ensemble": 0x708a6df4bced8943,
        "Tremolo Strings": 0xad5c99dc2b664996,
        "WT Orchestra": 0xd1b7dff64283aca4,
        "Shimmer Rise": 0x7723c1c475587012,
        "Noise Sweep": 0xf1b99ed99b23b14a,
        "Glitch Arp": 0xe1ce9a3f3b19bd87,
        "Deep Drone": 0x4cc32f9ef4af2ec9,
        "Space Pluck FX": 0x9c1bda7f8c872325,
        // Showcase library (2026-10-13), captured at first add.
        "Rubber Wobble": 0x6c4524d5e99739e2,
        "PWM Sub Pulse": 0xacc1dcae63631533,
        "Snap Resonator": 0xd1fc80160b4c182c,
        "Vox Morph Lead": 0x6ebfd5455e06e04a,
        "Delayed Vibrato": 0xdb3cb73d7b1531ed,
        "Fifth Sync Lead": 0xaa3729aabaab34f5,
        "Phase Cathedral": 0x9dbc85e42b820e49,
        "Breathing Glass": 0xce4ac206ce43c179,
        "Tidal Pad": 0x3667d7b75f5426f0,
        "Phaser Rhodes": 0x33a2c739f8eba050,
        "Wurli Tremolo": 0x7a7a2b762bd46815,
        "Velvet Clav": 0x953dfc5cd9cb044f,
        "Pan Ping Pluck": 0xa0cc1a337022a4ca,
        "Flange Harp": 0xa0400abacf7426,
        "Bit Pluck Arp": 0x37dfc10401ae56b7,
        "Chamber Swell": 0xd8609605c567bebf,
        "Phased Violins": 0x812d466ef2522128,
        "Siren Drift": 0x67e89795f7001da7,
        "Jet Flanger": 0xc61ebf257e47c377,
        "Random Bloom": 0x4666baffc165cfcf,
        // Library to 100 (2026-10-18), captured at first add.
        "Acid Squelch": 0x51455f76bf3b9edf,
        "Hollow Pulse Bass": 0xdf25ce5b5a92e037,
        "Fat Unison Bass": 0x576e27e0b146952b,
        "Finger Pluck Bass": 0x70105c3f77c1a04f,
        "Wavefold Bass": 0xd453d4d3440302f,
        "Dub Wobble": 0x7e931803fe45bf0c,
        "Chip Square Lead": 0x9c8ace662cd708d9,
        "Glide Saw Lead": 0xa241619f22810c8c,
        "Breathy Flute": 0x454798a2ec43689a,
        "Overdrive Lead": 0x4691a2eefbc86278,
        "Whistle Lead": 0x16ddd12a785f3fa2,
        "Nasal Band Lead": 0x9283a5d5e27c0919,
        "Soft Saw Pad": 0x2607abd72d63a301,
        "Sine Glass Pad": 0x3f69d7a460150f0e,
        "Dark Choir": 0xfdee5294f6f5bf39,
        "Pulse Sweep Pad": 0x100a1224918227e8,
        "Night Swell": 0x10f6f2f6ed8416b2,
        "Toy Piano": 0x5ab20cfc19618a34,
        "Digital EP": 0x108710b7228e5ffd,
        "Rotary Organ": 0xa74a56642c87f5ca,
        "Bright Harpsi": 0xafff5844ea0f8cd1,
        "Mellow Vibes": 0xee51dcbb37125520,
        "Koto Pluck": 0xfd6310ea13a32c31,
        "Marimba": 0xaa4da4a3bc9c43d9,
        "Harp Glimmer": 0x4f8da0edd3c665b8,
        "Muted Synth Pluck": 0x365c13b9c326a2b6,
        "Echo Pluck": 0xe364e63a4b82088d,
        "Slow Violas": 0xf111dd37125b1b1,
        "Pizzicato": 0xfb973eb54b3e831a,
        "Solo Cello": 0x3605b5e377f8f13c,
        "String Machine": 0xadab0c4123112186,
        "Brass Stab": 0xb0070934f07dcee8,
        "Soft Horns": 0x8edda6fe3c3659ad,
        "Trumpet Lead": 0xfba56f8d68fc7d37,
        "Synth Brass Pad": 0x68b8f795563d3ee6,
        "Low Tuba": 0xdce75980a6df5b3,
        "Up Arp Pluck": 0xe86d609daa1760d1,
        "Down Arp Bells": 0x9c1bda7f8c872325,
        "Random Sparkle": 0xbdd1f6d9af1c0e35,
        "UpDown Bass Arp": 0x9c1bda7f8c872325,
        "Laser Zap": 0xfc4b74324712de7f,
        "Wind Gust": 0xa0b7fff74db0cc61,
        // Stage 8 demos, captured when the three patches were added.
        "Serial Glass Bass": 0x550ab6c93a3bd6a7,
        "Vowel Ah Lead": 0x1abb706ab21ca894,
        "MSEG Drift": 0xbdcce4b1e99fa17e,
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
