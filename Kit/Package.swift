// swift-tools-version: 6.0
import PackageDescription

// The engine and everything that isn't Apple's own. It builds and is tested on Linux too, against a real Sunshine.
#if os(Linux)
let libraries: [Target] = []
let linked: [Target.Dependency] = []
let linker: [LinkerSetting] = ["ssl", "crypto", "expat", "opus"].map { .linkedLibrary($0) }
let apple: [Target] = [], products: [Product] = []
let probe: [Target] = [.executableTarget(name: "duo-probe", dependencies: ["DuoCore"], swiftSettings: [.swiftLanguageMode(.v5)])]
#else
let names = ["SSL", "Crypto", "Expat", "Opus"]
let libraries: [Target] = names.map { .binaryTarget(name: $0, path: "Binaries/\($0).xcframework") }
let linked: [Target.Dependency] = names.map { .target(name: $0) }
let linker: [LinkerSetting] = []
let probe: [Target] = []
let apple: [Target] = [.target(name: "PyroWave", exclude: ["LICENSE"], cSettings: [.headerSearchPath("."), .unsafeFlags(["-w"])],
                               cxxSettings: [.unsafeFlags(["-fobjc-arc", "-O2", "-w"])], linkerSettings: [.linkedFramework("Metal"), .linkedFramework("IOSurface")])]
let products: [Product] = [.library(name: "PyroWave", targets: ["PyroWave"])]
#endif

let engine: [CSetting] = [
    .headerSearchPath("engine"), .headerSearchPath("duo"), .headerSearchPath("enet/include"), .headerSearchPath("nanors"),
    .headerSearchPath("nanors/deps"), .headerSearchPath("nanors/deps/obl"),
    .define("NDEBUG"), .define("HAS_SOCKLEN_T"), .define("HAS_FCNTL"), .define("HAS_IOCTL"), .define("HAS_POLL"),
    .define("HAS_GETADDRINFO"), .define("HAS_GETNAMEINFO"), .define("HAS_INET_PTON"), .define("HAS_INET_NTOP"),
    .define("HAS_MSGHDR_FLAGS"), .unsafeFlags(["-O2", "-w"]),
]

let package = Package(
    name: "Kit",
    platforms: [.iOS("27.1")],
    products: products + [.library(name: "DuoCore", targets: ["DuoCore"])],
    targets: libraries + apple + probe + [
        .target(name: "CEngine", dependencies: linked, cSettings: engine, linkerSettings: linker),
        .target(name: "DuoCore", dependencies: ["CEngine"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "DuoCoreTests", dependencies: ["DuoCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ],
    cxxLanguageStandard: .cxx17
)
