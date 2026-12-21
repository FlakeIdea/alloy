import Foundation
import Testing
@testable import AlloyCore

/// Need for Speed Heat froze while loading (17 Dec): the report now carries the two threads that matter.
struct FreezeReportTests {
    @Test func reportsTheWaitingAndHoldingThreadsOnly() throws {
        let dir = TempDir()
        let capture = """
        Backtracing for thread 0820 in process 0510 (C:\\\\Games\\\\NeedForSpeedHeat.exe):
        Backtrace:
        =>0 0x000000017000a5d4 NtWaitForSingleObject+0x14() in ntdll (0x0000000000000000)
          1 0x0000000140123456 in needforspeedheat (+0x123456) (0x0000000000000000)
        Backtracing for thread 0abc in process 0510 (C:\\\\Games\\\\NeedForSpeedHeat.exe):
        Backtrace:
        =>0 0x000000017000aaaa NtDelayExecution+0x14() in ntdll (0x0000000000000000)
        Backtracing for thread 0c94 in process 0510 (C:\\\\Games\\\\NeedForSpeedHeat.exe):
        Backtrace:
        =>0 0x000000017000bbbb NtReadFile+0x14() in ntdll (0x0000000000000000)
        """
        dir.write("Logs/nfs-20261216-100157-threads-100600.txt", Data(capture.utf8))
        let path = dir.url.appendingPathComponent("Logs/nfs-20261216-100157-threads-100600.txt").path
        let log = [
            "0820:err:sync:RtlpWaitForCriticalSection section 000000003E596AC0 \"?\" wait timed out in thread 0820, blocked by 0c94, retrying (60 sec)",
            "[Alloy] Saved thread backtraces to \(path)",
        ]
        let text = try #require(FreezeCapture.stuckThreads(inLog: log))
        #expect(text.contains("Thread 0820 (waiting for the lock):"))
        #expect(text.contains("Thread 0c94 (holding the lock):"))
        #expect(text.contains("NtReadFile"))
        #expect(!text.contains("NtDelayExecution"))
        #expect(FreezeCapture.stuckThreads(inLog: [log[0]]) == nil)
        #expect(FreezeCapture.stuckThreads(inLog: ["[Alloy] Saved thread backtraces to /etc/passwd", log[0]]) == nil)
    }

    /// Forza Horizon 5 hung under Wine's loader lock; the capture had neither thread, and the report no section.
    @Test func aCaptureWithoutTheTwoThreadsStillReachesTheReport() throws {
        let dir = TempDir()
        dir.write("Logs/fh5-20261217-115830-threads-115945.txt", Data("winedbg: could not attach to process 0170\nBacktracing for thread 0024 in process 0170:\n=>0 0x1 in ntdll\n".utf8))
        let path = dir.url.appendingPathComponent("Logs/fh5-20261217-115830-threads-115945.txt").path
        let log = [
            "01bc:err:sync:RtlpWaitForCriticalSection section 00006FFFFFC4B440 \"loader.c: loader_section\" wait timed out in thread 01bc, blocked by 01b8, retrying (60 sec)",
            "[Alloy] Saved thread backtraces to \(path)",
        ]
        let text = try #require(FreezeCapture.stuckThreads(inLog: log))
        #expect(text.contains("Neither thread 01bc nor 01b8 is in the capture"))
        #expect(text.contains("could not attach"))
    }
}
