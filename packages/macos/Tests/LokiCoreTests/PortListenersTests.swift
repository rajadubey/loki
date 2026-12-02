import Testing
@testable import LokiCore

struct PortListenersTests {
    private let lsof = "p715\ncrapportd\nf11\nn*:57129\np900\ncnode\nf20\nn127.0.0.1:8081\nf21\nn[::1]:8081\np901\ncnginx\nf6\nn127.0.0.1:9000\n"

    @Test func namesOtherProgramsOnOurPortsOnly() {
        #expect(parseListeners(lsof, ports: [8081, 9000, 3000]) == [8081: "node (pid 900)"])
    }

    @Test func failingLsofBlocksNothing() async {
        #expect(await portListeners([8081], runner: FakeRunner()).isEmpty)
    }

    @Test func errorNamesServiceAndProgram() {
        let m = Machine(ip: "10.0.0.5", services: ["web": Ports(local: 8081, remote: 80), "db": Ports(local: 5432, remote: 5432)])
        let e = PortsInUse(machine: m, listeners: [8081: "node (pid 900)"])
        #expect(e.taken.map(\.service) == ["web"])
        #expect(e.errorDescription?.hasPrefix("Port 8081 (web) is in use by node (pid 900).") == true)
    }
}
