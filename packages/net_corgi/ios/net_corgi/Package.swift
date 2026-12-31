// swift-tools-version: 5.9
import PackageDescription

/// 仅依赖宿主提供的 Flutter 引擎和系统文档选择器。
let package = Package(
    name: "net_corgi",
    platforms: [.iOS("15.0")],
    products: [.library(name: "net-corgi", targets: ["net_corgi"])],
    dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
    targets: [.target(name: "net_corgi", dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework")
    ])]
)
