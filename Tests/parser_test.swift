import Foundation

@main
struct ParserTest {
    static func main() throws {
    // Fixture mirroring wkkyy00.github.io/Packages: Chinese UTF-8 names,
    // duplicate stanza, multi-arch variants, continuation lines.
    let fixture = """
    Package: com.example.wechat
    Version: 1.0-2
    Architecture: iphoneos-arm64
    Name: 8031-8033微信插件
    Description: 微信增强
     第二行说明
    Filename: ./debs/wechat_1.0-2.deb
    Icon: https://example.com/icon.png

    Package: com.example.wechat
    Version: 1.0-2
    Architecture: iphoneos-arm64
    Name: 8031-8033微信插件
    Description: 微信增强
    Filename: ./debs/wechat_1.0-2.deb

    Package: com.example.wechat
    Version: 1.0-2
    Architecture: iphoneos-arm64e
    Name: 8031-8033微信插件
    Filename: ./debs/wechat_1.0-2_arm64e.deb

    Package: Wen.cpu.RlPNDlP
    Version: 1.0
    Architecture: iphoneos-arm64
    Name: 虚拟内存优化
    Filename: ./debs/vm.deb

    """

    let packages = APTParser.parsePackages(Data(fixture.utf8))
    precondition(packages.count == 2, "dedupe failed: \(packages.count)")
    precondition(packages[0].name == "8031-8033微信插件", "Chinese name mojibake: \(packages[0].name)")
    precondition(packages[0].descriptionText.contains("第二行说明"), "continuation line lost")
    precondition(packages[1].name == "虚拟内存优化")

    // Lossy UTF-8: truncated multi-byte char must not kill the whole index.
    var broken = Data("Package: a.b\nVersion: 1\nName: 红包".utf8)
    broken.removeLast()
    broken.append(Data("\nFilename: ./a.deb\n".utf8))
    let parsed = APTParser.parsePackages(broken)
    precondition(parsed.count == 1 && parsed[0].name.hasPrefix("红"), "lossy decode failed")

    let release = APTParser.parseRelease(Data("Origin: wkk's 🏠\nLabel: wkk's 🏠\n".utf8))
    precondition(release["Label"] == "wkk's 🏠")

    print("parser tests OK (\(packages.count) packages, Chinese UTF-8 intact, dedupe works)")
    }
}
