import Foundation

/// Installing on another machine: how a destination reads, who is offered, what the other machine is.
extension Tests {
    static func remoteInstall() {
        typealias Target = RemoteInstall.Target
        equal(RemoteInstall.target("j@studio.local"), Target(user: "j", host: "studio.local", port: nil), "user@machine")
        equal(RemoteInstall.target(" spark "), Target(user: nil, host: "spark", port: nil), "a bare name or alias")
        equal(RemoteInstall.target("ssh://j@10.0.0.7:2222/"), Target(user: "j", host: "10.0.0.7", port: 2222), "an SSH address with its port")
        equal(RemoteInstall.target("j@[fd00::7]:2222"), Target(user: "j", host: "fd00::7", port: 2222), "IPv6 in brackets")
        equal(RemoteInstall.target("j@studio:2222")?.text, "j@studio:2222", "written back as typed")
        for bad in ["", "-oProxyCommand=evil", "j@-host", "a b", "host;rm", "j@host:port", "$(id)@host", "host:99999", "j@`id`"] {
            expect(RemoteInstall.target(bad) == nil, "“\(bad)” is no destination")
        }
        equal(RemoteInstall.sshArguments(Target(user: "j", host: "studio", port: 2222), command: "uname -s"),
              ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-p", "2222", "j@studio", "uname -s"], "SSH never asks, and takes the port")

        let config = "Host spark dgx\n  HostName 192.168.1.50\n  User j\nHost *.corp !bad\n  User x\nhost=rack\nHost github.com\n"
        equal(RemoteInstall.hosts(sshConfig: config), ["spark", "dgx", "rack", "github.com"], "the SSH configuration's hosts, without patterns")
        let known = "studio.local,192.168.1.30 ssh-ed25519 AAAA\n|1|abc=|def= ssh-rsa AAAA\n[rack.lan]:2222 ssh-ed25519 AAAA\n# note\n@cert-authority *.x ssh-rsa AAAA\n"
        equal(RemoteInstall.hosts(knownHosts: known), ["studio.local", "192.168.1.30", "rack.lan:2222"], "the hosts connected to before; hashed ones say nothing")
        let offered = RemoteInstall.candidates(sshConfig: config, knownHosts: known, engines: ["192.168.1.60", "studio.local"], known: ["192.168.1.30:7733", "dgx"])
        equal(offered.map(\.target), ["spark", "rack", "192.168.1.60", "studio.local", "rack.lan:2222"], "offered once each, without code hosts, this machine and members")
        equal(offered.map(\.source), ["SSH configuration", "SSH configuration", "a server under Engines", "a server under Engines", "connected to before"], "and where each is known from")

        equal(RemoteInstall.platform(uname: "Linux\nx86_64\n"), "linux-x86_64", "a Linux PC")
        equal(RemoteInstall.platform(uname: "Linux\naarch64\n"), "linux-aarch64", "a DGX Spark")
        equal(RemoteInstall.platform(uname: "Darwin\narm64\n"), "macos-arm64", "a Mac")
        expect(RemoteInstall.platform(uname: "FreeBSD\namd64\n") == nil && RemoteInstall.platform(uname: "Linux\nriscv64") == nil && RemoteInstall.platform(uname: "") == nil,
               "nothing the service isn't built for")
        let files = ["tokenmeter-service-0.7.9-linux-aarch64.tar.gz", "tokenmeter-service-0.7.14-linux-aarch64.tar.gz", "tokenmeter-service-0.8.0-macos-arm64.tar.gz", "notes.txt"]
        equal(RemoteInstall.best(of: files, platform: "linux-aarch64"), "tokenmeter-service-0.7.14-linux-aarch64.tar.gz", "the latest package for a platform")
        expect(RemoteInstall.best(of: files, platform: "linux-x86_64") == nil, "none when there is none")

        equal(RemoteInstall.command(from: "192.168.1.30:7733"), "curl -fsS http://192.168.1.30:7733/mesh/install.sh | sh", "the command to paste")
        let script = RemoteInstall.script(from: "192.168.1.30:7733")
        expect(script.hasPrefix("#!/bin/sh\n") && script.contains("/mesh/package?platform=$platform") && script.contains("join \"192.168.1.30:7733\""),
               "its script fetches the package from this machine and asks to join it")
        expect(RemoteInstall.installCommand(package: "p.tar.gz", platform: "macos-arm64").contains("sh ./install.sh --login; cd; rm -rf \"${HOME:?}/.tokenmeter/incoming\"")
               && RemoteInstall.installCommand(package: "p.tar.gz", platform: "linux-x86_64").contains("sh ./install.sh; cd; rm"), "a Mac's service starts at login, which needs no password")
        expect(ServiceInstallerSources.linuxInstall.hasPrefix("#!/bin/sh") && ServiceInstallerSources.macInstall.contains("LaunchDaemons")
               && ServiceInstallerSources.linuxUnit.contains("ExecStart="), "the installers a service carries")
    }
}
