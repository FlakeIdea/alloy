import Foundation
import Testing
@testable import AlloyCore

/// Assetto Corsa's launcher under Wine Mono (16 Dec 2026 reports): CEF3 won't load, Microsoft's .NET is offered.
@Suite struct DotNetFrameworkTests {
    @Test func assettoCorsasLauncherFailureOffersMicrosoftsDotNet() {
        let log = """
        Unhandled Exception:
        System.TypeLoadException: Could not load type of field 'AC.Launcher.App:ACshf' (0) due to: Could not load file or assembly 'CEF3, Version=49.0.0.0, Culture=neutral, PublicKeyToken=<redacted> or one of its dependencies.
        """
        let found = DiagnosticService.analyze(log: log).first { $0.subject == "dotnetframework" }
        #expect(found?.fixes == [.installDotNetFramework])
        #expect(found?.title.contains("CEF3") == true)
    }

    @Test func otherLogsDoNotOfferIt() {
        #expect(!DiagnosticService.analyze(log: "err:module:import_dll Library MSVCP140.dll not found").contains { $0.subject == "dotnetframework" })
    }

    @Test func readsWineMonoFromTheUninstallerList() {
        let list = "{0A6C9F4E-1F51-5E4E-8F2E-7E0B1A2C3D4E}|||Wine Mono Runtime\r\n{12345678-0000-0000-0000-000000000000}|||Steam\r\n{DE624609-C6B5-486A-9274-EF0B854F6BC5}|||Wine Mono Windows Support\n"
        #expect(DotNetFramework.monoEntries(inUninstallerList: list) == ["{0A6C9F4E-1F51-5E4E-8F2E-7E0B1A2C3D4E}", "{DE624609-C6B5-486A-9274-EF0B854F6BC5}"])
    }

    @Test func readsTheReleaseNumber() {
        let out = "\r\nHKEY_LOCAL_MACHINE\\Software\\Microsoft\\NET Framework Setup\\NDP\\v4\\Full\r\n    Release    REG_DWORD    0x80ff4\r\n"
        #expect(DotNetFramework.release(inRegQuery: out) == 528372)
        #expect(DotNetFramework.release(inRegQuery: "ERROR: unable to find value") == nil)
    }
}
