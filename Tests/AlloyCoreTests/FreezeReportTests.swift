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
}
