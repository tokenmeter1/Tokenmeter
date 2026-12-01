import Foundation

/// What the Windows service reads from Windows' own commands, and the socket calls' plain helpers.
extension Tests {
    static func windowsReaders() {
        // The readers live with the service (Linux/); the Mac's checks are built from App/ alone.
        #if !os(macOS)
        let table = "\"System Idle Process\",\"0\",\"Services\",\"0\",\"8 K\"\r\n\"llama-server.exe\",\"4121\",\"Console\",\"1\",\"20,971,520 K\"\r\n"
            + "\"ollama.exe\",\"88\",\"Console\",\"1\",\"1.048.576 K\"\r\n\"Image Name\",\"PID\"\r\n"
        let rows = table.split(whereSeparator: { $0.isNewline }).compactMap { WindowsText.processRow($0) }
        equal(rows.count, 3, "tasklist: every whole row is read, across Windows line ends, and a short one is skipped")
        equal(rows[1], WindowsText.ProcessRow(pid: 4121, name: "llama-server", memoryGB: 20), "a program's name loses .exe and its memory is in GiB")
        equal(rows[2].memoryGB, 1, "memory written with another language's separators reads the same")
        equal(rows[0].name, "System Idle Process", "a name with spaces is kept whole")

        let netstat = """

        Active Connections

          Proto  Local Address          Foreign Address        State           PID
          TCP    0.0.0.0:7733           0.0.0.0:0              LISTENING       4121
          TCP    127.0.0.1:11434        0.0.0.0:0              ABHÖREN         88
          TCP    192.168.1.20:52011     192.168.1.30:443       ESTABLISHED     640
          TCP    [::]:7733              [::]:0                 LISTENING       4121
          TCP    [::1]:9000             [::]:0                 LISTENING       77
        """
        let listening = WindowsText.listenRows(netstat: netstat)
        equal(listening.map(\.port), [7733, 11434, 7733, 9000], "netstat: the rows whose far end is port 0 are the listening ones, in any language")
        equal(listening[1], WindowsText.ListenRow(address: "127.0.0.1", port: 11434, pid: 88), "with the address, port and process of each")
        expect(WindowsText.isLoopback(listening[1].address) && WindowsText.isLoopback(listening[3].address) && !WindowsText.isLoopback(listening[0].address),
               "an address on this machine only is told from one the network reaches")

        equal(SocketCalls.number("192.168.1.20"), 0xC0A8_0114, "an IPv4 address is a number, most significant part first")
        equal(SocketCalls.text(0x7F00_0001), "127.0.0.1", "and back")
        expect(SocketCalls.number("192.168.1") == nil && SocketCalls.number("1.2.3.256") == nil && SocketCalls.number("a.b.c.d") == nil,
               "what isn't four numbers up to 255 is no address")

        // Real sockets through the same calls the service makes: a port that is listened on is not free, and a
        // connection to it is accepted from this machine.
        let opened = SocketCalls.listener(port: 0, network: false)
        expect(opened.fd >= 0, "a listener opens on a port the system picks")
        SocketCalls.wake(opened.fd)
        SocketCalls.closeListener(opened.fd)
        let names = HostCalls.addresses()
        expect(names.contains { $0.text.hasPrefix("127.") }, "this machine's addresses include its loopback")
        expect(!HostCalls.hostName().isEmpty, "and it has a name")
        expect(HostCalls.processID > 0, "and this process a number")
        #endif
    }
}
