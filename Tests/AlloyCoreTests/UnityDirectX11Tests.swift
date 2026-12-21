import Foundation
import Testing
@testable import AlloyCore

@Suite struct UnityDirectX11Tests {
    @Test func unityGamesWithBothDirectXStartOnDirectX11AndGetUnitysSwitch() throws {
        let unity = GameTraits(usage: [.d3d11, .d3d12], machine: .x64, isUnreal: false, isUnity: true)
        #expect(GraphicsDefaults.forcesDX11(unity, on: .dxmt))
        #expect(!GraphicsDefaults.forcesDX11(unity, on: .d3dMetal))
        #expect(!GraphicsDefaults.forcesDX11(GameTraits(usage: [.d3d12], machine: .x64, isUnreal: false, isUnity: true), on: .dxmt))

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("unity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = dir.appendingPathComponent("Timberborn.exe")
        #expect(!UnityGame.isUnity(program: exe))
        FileManager.default.createFile(atPath: dir.appendingPathComponent("UnityPlayer.dll").path, contents: Data())
        #expect(UnityGame.isUnity(program: exe))
    }

    @Test func aBlackUnityDirectX12PictureOffersDirectX11() throws {
        let lines = ["Initialize engine version: 6000.0", UnityGame.sharedHandleLine + ".", UnityGame.sharedHandleLine + "."]
        let finding = try #require(UnityGame.sharedHandleFinding(lines, gameName: "Timberborn"))
        #expect(finding.fixes == [.forceDX11, .addD3DMetal] && finding.detail.contains("Timberborn"))
        #expect(UnityGame.sharedHandleFinding(["all fine"], gameName: "X") == nil)
    }
}

@Suite struct ShaderModelChoiceTests {
    @Test func onlyProgramsThatAskForShaderModel66AreToldIt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = dir.appendingPathComponent("plain.exe"), asks = dir.appendingPathComponent("asks.exe"), wide = dir.appendingPathComponent("wide.exe")
        try Data(repeating: 7, count: 3_000_000).write(to: plain)
        var bytes = Data(repeating: 1, count: 2_500_000)
        bytes.append(Data("Shader Model 6.6 support not detected.".utf8))
        try bytes.write(to: asks)
        try Data("Requires SHADER MODEL 6.6".utf16.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] }).write(to: wide)
        #expect(ShaderModel.reported(.automatic, program: plain) == ("6.0", false))
        #expect(ShaderModel.reported(.automatic, program: asks) == ("6.6", true))
        #expect(ShaderModel.reported(.automatic, program: wide) == ("6.6", true))
        #expect(ShaderModel.reported(.older, program: asks).value == "6.0")
        #expect(ShaderModel.reported(.newest, program: plain).value == "6.6")
        let ff7 = dir.appendingPathComponent("ff7rebirth_.exe")
        try Data(repeating: 3, count: 1000).write(to: ff7)
        #expect(ShaderModel.reported(.automatic, program: ff7).value == "6.6")
        let comma = dir.appendingPathComponent("comma.exe")
        try Data("this video card does not support Shader Model 6,6".utf8).write(to: comma)
        #expect(ShaderModel.programAsksForNewest(comma))
    }
}
